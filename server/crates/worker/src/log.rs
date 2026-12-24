//! The only place that logs. Pass route names, store, user and device IDs, counts and timings. Never
//! a body, a record's ID, a code, a token or a sender's address.
use serde_json::{Map, Value, json};
use std::panic::Location;

pub type Facts = Map<String, Value>;

#[expect(clippy::disallowed_macros, reason = "the one place")]
pub fn log(event: &str, facts: Value) {
    let mut line = json!({ "event": event });
    if let (Some(line), Value::Object(facts)) = (line.as_object_mut(), facts) {
        line.extend(facts);
    }
    worker::console_log!("{line}");
}

/// Something of ours went wrong. An error's text can quote what a device sent, so this gets the line
/// of code and nothing else.
#[expect(clippy::disallowed_macros, reason = "the one place")]
pub fn failed(event: &str, at: &Location) {
    let line = json!({ "event": event, "at": format!("{}:{}", at.file(), at.line()) });
    worker::console_error!("{line}");
}
