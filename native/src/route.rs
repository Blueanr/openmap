//! Geometry and travel estimates for the fictional town only. A real provider
//! must own both routing and road matching for its own coordinate system.
use crate::Result;
use serde::{Deserialize, Serialize};

pub type Point = [f64; 2];
pub const SERVICE: &str = "demo";
pub const CRS: &str = "local-grid";
const VERTICAL: [&str; 11] = [
    "水杉路",
    "桃林街",
    "兰亭路",
    "梧桐路",
    "云杉大道",
    "花溪路",
    "松风路",
    "栖霞路",
    "桂香路",
    "石桥街",
    "长青路",
];
const HORIZONTAL: [&str; 15] = [
    "听泉路",
    "安宁街",
    "晴川路",
    "明月街",
    "东风路",
    "湖滨路",
    "春晓街",
    "长乐路",
    "南山路",
    "和平街",
    "朝阳路",
    "白露路",
    "景明街",
    "远山路",
    "星河街",
];

#[derive(Serialize, Deserialize)]
pub struct Route {
    service: String,
    crs: String,
    name: String,
    pub points: Vec<Point>,
    pub meters: u32,
    pub seconds: u32,
}

fn valid([x, y]: Point) -> bool {
    (0.0..=1200.0).contains(&x) && (0.0..=1600.0).contains(&y)
}

fn intersection([x, y]: Point) -> Point {
    [
        (x / 100.0).round().clamp(1.0, 11.0) * 100.0,
        (y / 100.0).round().clamp(1.0, 15.0) * 100.0,
    ]
}

fn distance(a: Point, b: Point) -> f64 {
    (b[0] - a[0]).hypot(b[1] - a[1])
}

fn length(points: &[Point]) -> f64 {
    points
        .windows(2)
        .map(|pair| distance(pair[0], pair[1]))
        .sum()
}

fn heading(a: Point, b: Point) -> f64 {
    (b[0] - a[0])
        .atan2(a[1] - b[1])
        .to_degrees()
        .rem_euclid(360.0)
}

fn street(a: Point, b: Point) -> &'static str {
    for (axis, names) in [(0, VERTICAL.as_slice()), (1, HORIZONTAL.as_slice())] {
        if a[axis] == b[axis] && a[axis] % 100.0 == 0.0 {
            let n = (a[axis] / 100.0) as usize;
            if n > 0 && n <= names.len() {
                return names[n - 1];
            }
        }
    }
    "连接道"
}

// Remove duplicate intersections and collinear intermediate points, including
// a needless turn back when the car starts partway along a grid road.
fn compact(points: &[Point]) -> Vec<Point> {
    let mut result = Vec::<Point>::new();
    for &p in points {
        while let [.., a, b] = result.as_slice() {
            if !(a[0] == b[0] && b[0] == p[0] || a[1] == b[1] && b[1] == p[1]) {
                break;
            }
            result.pop();
        }
        if result.last() != Some(&p) {
            result.push(p);
        }
    }
    result
}

pub fn plan(from: Point, to: Point) -> Result<Vec<Route>> {
    if !valid(from) || !valid(to) {
        return Err("请在模拟地图范围内选点");
    }
    if distance(from, to) < 0.001 {
        return Ok(Vec::new());
    }
    let a = intersection(from);
    let b = intersection(to);
    let mut candidates = Vec::new();
    let mut add = |via: &[Point]| {
        let points = compact(&[&[from, a], via, &[b, to]].concat());
        if !candidates.contains(&points) {
            candidates.push(points);
        }
    };
    add(&[[a[0], b[1]]]);
    add(&[[b[0], a[1]]]);
    // Detours along the streets just outside the bounding rectangle. For
    // opposite corners of the map also allow a central cross street.
    for x in [a[0].min(b[0]) - 100.0, a[0].max(b[0]) + 100.0] {
        if a[1] != b[1] && (100.0..=1100.0).contains(&x) {
            add(&[[x, a[1]], [x, b[1]]]);
        }
    }
    for y in [a[1].min(b[1]) - 100.0, a[1].max(b[1]) + 100.0] {
        if a[0] != b[0] && (100.0..=1500.0).contains(&y) {
            add(&[[a[0], y], [b[0], y]]);
        }
    }
    if a[0] != b[0] && a[1] != b[1] {
        add(&[[600.0, a[1]], [600.0, b[1]]]);
    }
    if a == b {
        candidates = vec![vec![from, to]];
    }
    let mut routes = Vec::new();
    for (index, points) in candidates.into_iter().take(3).enumerate() {
        let units = length(&points);
        // The reference trip spans 600 units, 8.6 km and 18 simulated minutes.
        let meters = (units * 43.0 / 3.0).round().max(1.0) as u32;
        let seconds = (units * [1.8, 2.0, 1.9][index]).round().max(1.0) as u32;
        routes.push(Route {
            service: SERVICE.into(),
            crs: CRS.into(),
            name: ["推荐路线", "备选一", "备选二"][index].into(),
            points,
            meters,
            seconds,
        });
    }
    Ok(routes)
}

#[derive(Serialize, Deserialize, PartialEq, Eq, Clone, Copy)]
#[serde(rename_all = "lowercase")]
pub enum Turn {
    Left,
    Right,
    Straight,
    Arrive,
}

#[derive(Serialize)]
pub struct Frame {
    pub leg: usize,
    pub position: Point,
    pub heading: f64,
    pub meters: u32,
    pub distance: u32,
    pub turn: Turn,
    pub road: &'static str,
}

impl Route {
    pub fn validate(&self) -> Result<()> {
        if self.service != SERVICE || self.crs != CRS {
            return Err("路线来源或坐标系不匹配");
        }
        if !(2..=8).contains(&self.points.len())
            || self.meters == 0
            || self.seconds == 0
            || !self.points.iter().copied().all(valid)
            || self.points.windows(2).any(|pair| pair[0] == pair[1])
        {
            return Err("路线已失效，请重新规划");
        }
        Ok(())
    }

    pub fn sample(&self, seconds_left: u32) -> Frame {
        let fraction = f64::from(seconds_left) / f64::from(self.seconds);
        let total = length(&self.points);
        let mut offset = total * (1.0 - fraction);
        let mut leg = 0;
        for pair in self.points.windows(2).take(self.points.len() - 2) {
            let size = distance(pair[0], pair[1]);
            if offset + 1e-9 < size {
                break;
            }
            offset = (offset - size).max(0.0);
            leg += 1;
        }
        let a = self.points[leg];
        let b = self.points[leg + 1];
        let size = distance(a, b);
        let bearing = heading(a, b);
        let (turn, road) = if let Some(&c) = self.points.get(leg + 2) {
            let delta = (heading(b, c) - bearing + 180.0).rem_euclid(360.0) - 180.0;
            let turn = if delta < -20.0 {
                Turn::Left
            } else if delta > 20.0 {
                Turn::Right
            } else {
                Turn::Straight
            };
            (turn, street(b, c))
        } else {
            (Turn::Arrive, street(a, b))
        };
        let position = if seconds_left == 0 {
            b
        } else {
            std::array::from_fn(|i| a[i] + (b[i] - a[i]) * (offset / size))
        };
        Frame {
            leg,
            position,
            heading: bearing,
            meters: (f64::from(self.meters) * fraction).round() as u32,
            distance: ((size - offset) / total * f64::from(self.meters)).round() as u32,
            turn,
            road,
        }
    }

    pub fn diversion(&self, frame: &Frame) -> Result<Option<Route>> {
        let destination = *self.points.last().unwrap();
        let mut routes = plan(frame.position, destination)?;
        // Prefer a changed road sequence, then avoid sending the car back along
        // the same road. A final short connector may have no alternative.
        routes.sort_by_key(|route| {
            let initial = heading(route.points[0], route.points[1]);
            let change = (initial - frame.heading + 180.0).rem_euclid(360.0) - 180.0;
            (
                route.points[1..] == self.points[frame.leg + 1..],
                change.abs() > 135.0,
            )
        });
        Ok(routes.into_iter().next())
    }
}
