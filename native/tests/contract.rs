//! Exercise the actual C boundary and round-trip each snapshot through JSON,
//! just as Flutter does. No network, phone or platform SDK is required.
use serde_json::{json, Value};
use std::ffi::{CStr, CString};
use zetu_core::{zetu_call, zetu_free};

fn call(request: Value) -> Value {
    let input = CString::new(request.to_string()).unwrap();
    unsafe {
        let output = zetu_call(input.as_ptr());
        let reply = serde_json::from_slice(CStr::from_ptr(output).to_bytes()).unwrap();
        zetu_free(output);
        reply
    }
}

fn plan() -> Value {
    call(json!({"op":"plan","from":[500,900],"to":[800,600]}))["routes"].take()
}

fn start() -> Value {
    call(json!({"op":"start","trip":1,"route":plan()[0]}))["state"].take()
}

fn event(state: &Value, action: &str) -> Value {
    call(json!({
        "op":"event","state":state,"trip":1,"revision":state["revision"],
        "action":action,"seconds":15
    }))
}

#[test]
fn reference_geometry_and_borders() {
    let routes = plan();
    assert_eq!(routes.as_array().unwrap().len(), 3);
    assert_eq!(routes[0]["meters"], 8600);
    assert_eq!(routes[0]["seconds"], 1080);
    assert_eq!(
        routes[0]["points"],
        json!([[500.0, 900.0], [500.0, 600.0], [800.0, 600.0]])
    );
    assert_ne!(routes[0]["points"], routes[1]["points"]);
    assert_ne!(routes[1]["points"], routes[2]["points"]);
    assert_eq!(start()["road"], "湖滨路");
    assert_eq!(start()["turn"], "right");
    assert_eq!(start()["heading"], 0.0);
    for from in [
        [0.0, 0.0],
        [100.0, 100.0],
        [1200.0, 1600.0],
        [711.23, 250.0],
    ] {
        for to in [
            [100.0, 100.0],
            [800.0, 1500.0],
            [0.0, 500.0],
            [1200.0, 1600.0],
        ] {
            let response = call(json!({"op":"plan","from":from,"to":to}));
            let routes = response["routes"].as_array().unwrap();
            assert_eq!(routes.is_empty(), from == to);
            for route in routes {
                let reply = call(json!({"op":"start","trip":1,"route":route}));
                assert_eq!(reply["state"]["position"], json!(from));
                let finish = call(json!({"op":"event","trip":1,"revision":1,"action":"tick",
                    "state":reply["state"],"seconds":100000}));
                assert_eq!(finish["state"]["position"], json!(to));
            }
        }
    }
}

#[test]
fn hundred_ticks_have_one_arrival_and_distinct_cues() {
    let mut state = start();
    let mut cues = Vec::new();
    for _ in 0..100 {
        let mut reply = event(&state, "tick");
        if let Some(cue) = reply["speech"].as_str() {
            assert_eq!(reply["cancel"], true);
            cues.push(cue.to_owned());
        }
        state = reply["state"].take();
    }
    for expected in [
        "前方 300 米，右转进入湖滨路",
        "现在右转进入湖滨路",
        "已到达目的地",
    ] {
        assert_eq!(
            cues.iter().filter(|cue| *cue == expected).count(),
            1,
            "{cues:?}"
        );
    }
    assert_eq!(state["phase"], "arrived");
    assert_eq!(state["heading"], 90.0);
    assert_eq!(state["meters"], 0);
}

#[test]
fn reroute_failure_retry_and_late_callbacks() {
    let state = event(&start(), "tick")["state"].take();
    let mut reroute = event(&state, "reroute");
    assert_eq!(reroute["cancel"], true);
    let mut current = reroute["state"].take();
    assert_eq!(current["road"], "");
    assert_eq!(current["revision"], 2);
    assert_eq!(current["phase"], "rerouting");
    current = event(&current, "offline")["state"].take();
    assert_eq!(current["phase"], "paused");
    assert_eq!(event(&current, "success")["state"], current);
    current = event(&current, "resume")["state"].take();
    assert_eq!(current["revision"], 3);
    current = event(&current, "success")["state"].take();
    assert_eq!(current["phase"], "guiding");
    assert_ne!(current["route"], state["route"]);
    assert_eq!(current["position"], state["position"]);
    for patch in [
        json!({"revision":1}),
        json!({"trip":2}),
        json!({"service":"other"}),
        json!({"crs":"unknown"}),
    ] {
        let mut request =
            json!({"op":"event","trip":1,"revision":3,"state":current,"action":"end"});
        request
            .as_object_mut()
            .unwrap()
            .extend(patch.as_object().unwrap().clone());
        let next = call(request);
        assert_eq!(next["state"], current);
        assert_eq!(next["cancel"], false);
        assert_eq!(next["speech"], Value::Null);
    }
    let ended = event(&current, "end");
    assert_eq!(ended["cancel"], true);
    assert_eq!(ended["speech"], Value::Null);
    assert_eq!(event(&ended["state"], "tick")["state"]["phase"], "ended");
}

#[test]
fn audio_and_pauses_never_replay_expired_instructions() {
    let mut state = start();
    for action in ["weak", "offline", "pause"] {
        let reply = event(&state, action);
        assert_eq!(reply["state"]["phase"], "paused");
        assert_eq!(reply["state"]["road"], "");
        assert_eq!(reply["cancel"], true);
        assert_eq!(event(&reply["state"], "tick")["state"], reply["state"]);
        state = event(&reply["state"], "resume")["state"].take();
        assert_eq!(state["phase"], "guiding");
    }
    for (block, release) in [("mute", "unmute"), ("interrupt", "ready")] {
        let mut blocked = event(&state, block);
        assert_eq!(blocked["cancel"], true);
        for _ in 0..35 {
            blocked = event(&blocked["state"], "tick");
            assert_eq!(blocked["speech"], Value::Null);
        }
        let resumed = event(&blocked["state"], release);
        assert_eq!(resumed["speech"], Value::Null);
    }
    let tick = |s: &Value| {
        call(json!({"op":"event","state":s,"trip":1,"revision":1,"sequence":1,"action":"tick"}))
    };
    let updated = tick(&state);
    assert_eq!(tick(&updated["state"])["state"], updated["state"]);
}

#[test]
fn policy_rejects_invalid_files_and_unverified_capabilities() {
    let image = json!({"op":"asset","kind":"image","format":"WEBP","bytes":5242880,"width":4096,"height":1,"frames":1,"visible":true});
    assert_eq!(call(image.clone())["valid"], true);
    for (key, value) in [
        ("bytes", json!(5242881)),
        ("height", json!(4097)),
        ("format", json!("gif")),
        ("frames", json!(2)),
        ("visible", json!(false)),
    ] {
        let mut bad = image.clone();
        bad[key] = value;
        assert!(call(bad)["error"].is_string());
    }
    let mut audio =
        json!({"op":"asset","kind":"audio","format":"m4a","bytes":2097152,"durationMs":5000});
    assert_eq!(call(audio.clone())["valid"], true);
    audio["durationMs"] = json!(5001);
    assert!(call(audio)["error"].is_string());
    let full = json!(["map", "locate", "search", "plan", "navigation", "unknown"]);
    let enabled = call(json!({"op":"capabilities","installed":full,"licensed":full,
        "verified":["map","locate","plan","unknown"],"permitted":full}));
    assert_eq!(enabled["enabled"], json!(["map", "locate", "plan"]));
}

#[test]
fn malformed_input_fails_closed() {
    for input in [std::ptr::null(), c"not-json".as_ptr(), c"{}".as_ptr()] {
        unsafe {
            let output = zetu_call(input);
            let reply: Value = serde_json::from_slice(CStr::from_ptr(output).to_bytes()).unwrap();
            zetu_free(output);
            assert!(reply["error"].is_string());
            zetu_free(std::ptr::null_mut());
        }
    }
    let mut route = plan()[0].take();
    route["crs"] = json!("unknown");
    assert!(call(json!({"op":"start","trip":1,"route":route}))["error"].is_string());
}
