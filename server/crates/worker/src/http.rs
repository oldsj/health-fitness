//! What comes in with a request.
use crate::fault::{Fault, Outcome, bad_request, refuse};
use futures_util::StreamExt;
use records::json::{self, Value};
use serde_json::json;
use worker::{ByteStream, Request};

/// Adds a body to `to`, and stops as soon as it is too big, whatever its header says.
pub async fn read(request: &Request, max_bytes: usize, to: &mut Vec<u8>) -> Outcome {
    let too_large = || {
        let why = json!({ "error": "too_large", "max_bytes": max_bytes });
        Err(Fault::Refused(413, why))
    };
    let length = request.headers().get("content-length")?;
    if length.is_some_and(|length| {
        length
            .parse()
            .is_ok_and(|length: u64| length > max_bytes as u64)
    }) {
        return too_large();
    }
    let Some(body) = request.inner().body() else {
        return Ok(());
    };
    let (mut body, start) = (ByteStream::from(body), to.len());
    while let Some(piece) = body.next().await {
        let Ok(piece) = piece else {
            return not_json();
        };
        to.extend(piece);
        if to.len() - start > max_bytes {
            return too_large();
        }
    }
    match to.get(start..).map(std::str::from_utf8) {
        Some(Ok(_)) => Ok(()),
        _ => not_json(),
    }
}

fn not_json<T>() -> Outcome<T> {
    refuse(400, "bad_request")
}

/// Reads a small JSON object. Refuses other fields, because a misspelled one would do the wrong thing.
pub async fn read_object(request: &Request, fields: &[&str]) -> Outcome<Value> {
    let mut body = Vec::new();
    read(request, 4096, &mut body).await?;
    let text = str::from_utf8(&body).unwrap_or_default();
    let Ok(value) = json::parse(if text.is_empty() { "{}" } else { text }) else {
        return not_json();
    };
    let Value::Object(given) = &value else {
        return not_json();
    };
    let names = given
        .iter()
        .map(|(name, _)| name.as_deref().unwrap_or("\u{fffd}"));
    match names.into_iter().find(|name| !fields.contains(name)) {
        Some(other) => bad_request(&format!("#/{other}")),
        None => Ok(value),
    }
}

/// The ID in a field, or a refusal that names the field.
pub fn need_id<'a>(value: Option<&'a str>, field: &str) -> Outcome<&'a str> {
    match value {
        Some(id) if records::is_id(id) => Ok(id),
        _ => bad_request(&format!("#/{field}")),
    }
}

/// Where a guess came from. Cloudflare sets this header, and a sender can't change it. For IPv6 it is
/// the /64, because one home or phone has all of the addresses in it.
pub fn source(request: &Request) -> Outcome<String> {
    let address = request.headers().get("cf-connecting-ip")?;
    let address = address.unwrap_or_else(|| "unknown".into());
    if !address.contains(':') {
        return Ok(address);
    }
    let mut halves = address
        .split("::")
        .map(|half| half.split(':').collect::<Vec<_>>());
    let (head, tail) = (
        halves.next().unwrap_or_default(),
        halves.next().unwrap_or_default(),
    );
    let zeros = vec!["0"; 8_usize.saturating_sub(head.len() + tail.len())];
    let parts: Vec<_> = [head, zeros, tail].concat().into_iter().take(4).collect();
    Ok(parts.join(":"))
}
