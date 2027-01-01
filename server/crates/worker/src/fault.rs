//! What goes back to a caller, and what can go wrong: what the caller and the log get to know about it.
use crate::log;
use serde_json::{Value, json};
use std::panic::Location;
use worker::{Response, ResponseBody};

pub enum Fault {
    /// The caller's mistake: a status, and a code that a device or script can act on.
    Refused(u16, Value),
    /// Ours. The place is for the log.
    Broken(&'static Location<'static>),
}

pub type Outcome<T = ()> = Result<T, Fault>;
/// What a request gets if all went well: JSON, or nothing if there is nothing to say.
pub type Answer = Outcome<ResponseBody>;

pub fn refuse<T>(status: u16, code: &str) -> Outcome<T> {
    Err(Fault::Refused(status, json!({ "error": code })))
}

/// The request makes no sense at this place in it.
pub fn bad_request<T>(at: &str) -> Outcome<T> {
    Err(Fault::Refused(
        400,
        json!({ "error": "bad_request", "at": at }),
    ))
}

pub fn answer(json: Value) -> Answer {
    Ok(ResponseBody::Body(json.to_string().into_bytes()))
}

/// The only way an answer leaves. `no-store`, because almost all of them are about one user. If we
/// failed, `event` is the name of that in the log.
pub fn respond(answer: Answer, event: &str) -> worker::Result<Response> {
    let (status, body) = match answer {
        Ok(ResponseBody::Empty) => (202, ResponseBody::Empty),
        Ok(body) => (200, body),
        Err(Fault::Refused(status, why)) => (status, text(&why)),
        Err(Fault::Broken(at)) => {
            log::failed(event, at);
            (500, text(&json!({ "error": "internal" })))
        }
    };
    let mut response = Response::builder()
        .with_status(status)
        .with_header("content-type", "application/json")?
        .with_header("cache-control", "no-store")?;
    if status == 429 {
        response = response.with_header("retry-after", "600")?;
    }
    if status == 405 {
        response = response.with_header("allow", "POST")?;
    }
    Ok(response.body(body))
}

fn text(json: &Value) -> ResponseBody {
    ResponseBody::Body(json.to_string().into_bytes())
}

macro_rules! broken_by {
    ($($error:ty),*) => {$(
        impl From<$error> for Fault {
            #[track_caller] // the line with the `?`, not this one
            fn from(_: $error) -> Self {
                Self::Broken(Location::caller())
            }
        }
    )*};
}
broken_by!(
    worker::Error,
    serde_json::Error,
    wasm_bindgen::JsValue,
    &records::Unknown
);
