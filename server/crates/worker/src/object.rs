//! How the Worker and the two kinds of objects talk: a request whose first line is the call as JSON,
//! and sometimes what a device sent after it.
use crate::fault::{Answer, Fault, Outcome, respond};
use serde::{Serialize, de::DeserializeOwned};
use serde_json::Value;
use std::panic::Location;
use worker::{Method, Request, RequestInit, Response, Result, Stub};

/// The line of a call. Whatever comes after it can be added.
pub fn line(call: &impl Serialize) -> Outcome<Vec<u8>> {
    let mut line = serde_json::to_vec(call)?;
    line.push(b'\n');
    Ok(line)
}

/// Sends a call. A refusal comes back as one, and so does a failure, which the object has logged.
#[track_caller]
pub fn send(object: Result<Stub>, body: Vec<u8>) -> impl Future<Output = Outcome<Response>> {
    let at = Location::caller(); // the log names the place that asked
    let sent = async move {
        let body = js_sys::Uint8Array::from(body.as_slice());
        let mut init = RequestInit::new();
        init.with_method(Method::Post).with_body(Some(body.into()));
        let request = Request::new_with_init("https://object/", &init)?;
        let mut answer = object?.fetch_with_request(request).await?;
        let refusal: Option<Value> = match answer.status_code() {
            200 | 500 => None,
            _ => Some(answer.json().await?),
        };
        Ok::<_, worker::Error>((answer, refusal))
    };
    async move {
        match sent.await {
            Ok((answer, None)) if answer.status_code() == 200 => Ok(answer),
            Ok((answer, Some(why))) => Err(Fault::Refused(answer.status_code(), why)),
            _ => Err(Fault::Broken(at)),
        }
    }
}

/// Sends a call, and reads what it returns.
#[track_caller]
pub fn ask<T: DeserializeOwned>(
    object: Result<Stub>,
    call: &impl Serialize,
) -> impl Future<Output = Outcome<T>> {
    let at = Location::caller();
    let sent = line(call).map(|line| send(object, line));
    async move {
        let mut answer = sent?.await.map_err(|fault| match fault {
            Fault::Broken(_) => Fault::Broken(at),
            refused => refused,
        })?;
        answer.json().await.map_err(|_| Fault::Broken(at))
    }
}

/// Answers a call that came to an object of this class.
pub async fn receive<C: DeserializeOwned>(
    class: &str,
    mut request: Request,
    work: impl AsyncFnOnce(C, &[u8]) -> Answer,
) -> Result<Response> {
    let mut event = format!("{class}_failed");
    let answer = async {
        let sent = request.bytes().await?;
        let end = sent
            .iter()
            .position(|byte| *byte == b'\n')
            .unwrap_or(sent.len());
        let (line, rest) = sent.split_at_checked(end).unwrap_or_default();
        let call: Value = serde_json::from_slice(line)?;
        let name = call.as_object().and_then(|call| call.keys().next());
        let name = name
            .map(String::as_str)
            .or(call.as_str())
            .unwrap_or_default()
            .to_owned();
        let call: C = serde_json::from_value(call)?;
        event = format!("{class}.{name}_failed");
        work(call, rest.strip_prefix(b"\n").unwrap_or(rest)).await
    }
    .await;
    respond(answer, &event)
}
