//! Stateless native core for the offline demo.

mod ffi;
mod journey;
mod policy;
mod route;

pub use ffi::{zetu_call, zetu_free};
use journey::{Event, State};
use policy::{Asset, Capabilities};
use route::{Point, Route};
use serde::Deserialize;
use serde_json::{json, Value};

#[derive(Deserialize)]
#[serde(tag = "op", rename_all = "camelCase")]
enum Request {
    Plan {
        from: Point,
        to: Point,
    },
    Start {
        trip: u64,
        route: Route,
    },
    Event {
        state: Box<State>,
        #[serde(flatten)]
        event: Event,
    },
    Asset(Asset),
    Capabilities(Capabilities),
}

type Result<T> = std::result::Result<T, &'static str>;

fn dispatch(request: Request) -> Result<Value> {
    Ok(match request {
        Request::Plan { from, to } => json!({ "routes": route::plan(from, to)? }),
        Request::Start { trip, route } => json!(State::start(trip, route)?),
        Request::Event { state, event } => json!(state.advance(event)?),
        Request::Asset(asset) => {
            asset.validate()?;
            json!({ "valid": true })
        }
        Request::Capabilities(capabilities) => json!({ "enabled": capabilities.enabled() }),
    })
}
