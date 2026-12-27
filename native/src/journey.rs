use crate::route::{Frame, Route, Turn, CRS, SERVICE};
use crate::Result;
use serde::{Deserialize, Serialize};

#[derive(Serialize, Deserialize, PartialEq, Eq, Clone, Copy)]
#[serde(rename_all = "lowercase")]
enum Phase {
    Guiding,
    Rerouting,
    Paused,
    Arrived,
    Ended,
}

#[derive(Deserialize)]
#[serde(rename_all = "lowercase")]
enum Action {
    Tick,
    Mute,
    Unmute,
    Reroute,
    Success,
    Failure,
    Weak,
    Offline,
    Pause,
    Resume,
    End,
    Interrupt,
    Ready,
}

#[derive(Deserialize)]
pub struct Event {
    trip: u64,
    revision: u64,
    action: Action,
    seconds: Option<u32>,
    service: Option<String>,
    crs: Option<String>,
    sequence: Option<u64>,
}

#[derive(Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct State {
    trip: u64,
    revision: u64,
    route: Route,
    seconds: u32,
    phase: Phase,
    reason: String,
    muted: bool,
    interrupted: bool,
    pending_reroute: bool,
    sequence: u64,
}

#[derive(Serialize)]
struct Snapshot {
    #[serde(flatten)]
    state: State,
    #[serde(flatten)]
    frame: Frame,
}

#[derive(Serialize)]
pub struct Reply {
    state: Snapshot,
    speech: Option<String>,
    cancel: bool,
}

impl State {
    pub fn start(trip: u64, route: Route) -> Result<Reply> {
        route.validate()?;
        if trip == 0 {
            return Err("行程编号无效");
        }
        let state = State {
            trip,
            revision: 1,
            seconds: route.seconds,
            route,
            phase: Phase::Guiding,
            reason: String::new(),
            muted: false,
            interrupted: false,
            pending_reroute: false,
            sequence: 0,
        };
        Ok(state.reply(true, Some("模拟导航开始".into())))
    }

    // Recompute every display field instead of trusting stale values supplied
    // by the caller. Never let a stale instruction survive a loss of guidance.
    fn reply(self, cancel: bool, speech: Option<String>) -> Reply {
        let mut frame = self.route.sample(self.seconds);
        if !matches!(self.phase, Phase::Guiding | Phase::Arrived) {
            frame.turn = Turn::Straight;
            frame.road = "";
            frame.distance = 0;
        }
        let speech = speech.filter(|_| !self.muted && !self.interrupted);
        Reply {
            state: Snapshot { state: self, frame },
            cancel: cancel || speech.is_some(),
            speech,
        }
    }

    fn reroute(&mut self) -> Result<()> {
        self.revision = self.revision.checked_add(1).ok_or("路线版本无效")?;
        self.pending_reroute = true;
        self.phase = Phase::Rerouting;
        self.reason = "正在重新规划".into();
        Ok(())
    }

    fn pause(&mut self, reason: &str) {
        self.phase = Phase::Paused;
        self.reason = reason.into();
    }

    pub fn advance(mut self, event: Event) -> Result<Reply> {
        self.route.validate()?;
        if self.seconds > self.route.seconds {
            return Err("行程已失效，请重新规划");
        }
        if matches!(self.phase, Phase::Arrived | Phase::Ended)
            || event.trip != self.trip
            || event.revision != self.revision
            || event.service.as_deref().is_some_and(|s| s != SERVICE)
            || event.crs.as_deref().is_some_and(|s| s != CRS)
            || event.sequence.is_some_and(|n| n <= self.sequence)
        {
            return Ok(self.reply(false, None));
        }
        if let Some(sequence) = event.sequence {
            self.sequence = sequence;
        }
        let guiding = self.phase == Phase::Guiding;
        let mut speech = None;
        let mut cancel = true;
        match event.action {
            Action::End => {
                self.phase = Phase::Ended;
                self.reason.clear();
                self.pending_reroute = false;
            }
            Action::Mute => self.muted = true,
            Action::Unmute => {
                self.muted = false;
                cancel = false;
            }
            Action::Interrupt => self.interrupted = true,
            Action::Ready => {
                self.interrupted = false;
                cancel = false;
            }
            Action::Pause if self.phase != Phase::Paused => self.pause("导航已暂停"),
            Action::Weak => self.pause("定位信号弱，导航已暂停"),
            Action::Offline if self.pending_reroute => {
                self.pause("网络不可用，重新规划失败，导航已暂停")
            }
            Action::Offline => self.pause("网络不可用，导航已暂停"),
            Action::Reroute if guiding => {
                self.reroute()?;
                speech = Some("已偏离路线，正在重新规划".into());
            }
            Action::Failure if self.phase == Phase::Rerouting => {
                self.pause("重新规划失败，导航已暂停")
            }
            Action::Resume if self.phase == Phase::Paused => {
                if self.pending_reroute {
                    self.reroute()?;
                } else {
                    self.phase = Phase::Guiding;
                    self.reason.clear();
                }
            }
            Action::Success if self.phase == Phase::Rerouting => {
                let frame = self.route.sample(self.seconds);
                if let Some(route) = self.route.diversion(&frame)? {
                    self.seconds = route.seconds;
                    self.route = route;
                    self.pending_reroute = false;
                    self.phase = Phase::Guiding;
                    self.reason.clear();
                    speech = Some(format!(
                        "路线已更新，{}",
                        instruction(&self.route.sample(self.seconds), None)
                    ));
                } else {
                    self.pause("重新规划失败，导航已暂停");
                }
            }
            Action::Tick if guiding => {
                let old = self.route.sample(self.seconds);
                self.seconds = self.seconds.saturating_sub(event.seconds.unwrap_or(15));
                let new = self.route.sample(self.seconds);
                cancel = new.leg != old.leg;
                if self.seconds == 0 {
                    self.phase = Phase::Arrived;
                    speech = Some("已到达目的地".into());
                    cancel = true;
                } else {
                    // Pick only the most urgent crossed threshold. Old cues
                    // are discarded even when the output is muted or interrupted.
                    let previous = if new.leg == old.leg {
                        old.distance
                    } else {
                        u32::MAX
                    };
                    for threshold in [120, 300, 1000] {
                        if new.distance <= threshold && threshold < previous {
                            speech = Some(instruction(&new, Some(threshold)));
                            break;
                        }
                    }
                }
            }
            _ => cancel = false,
        }
        Ok(self.reply(cancel, speech))
    }
}

fn instruction(frame: &Frame, threshold: Option<u32>) -> String {
    let meters = threshold.unwrap_or(frame.distance);
    let when = if meters <= 120 {
        "现在".to_owned()
    } else {
        format!("前方 {meters} 米，")
    };
    let action = match frame.turn {
        Turn::Left => "左转进入",
        Turn::Right => "右转进入",
        Turn::Straight => "直行进入",
        Turn::Arrive => return format!("前方 {meters} 米，到达目的地"),
    };
    format!("{when}{action}{}", frame.road)
}
