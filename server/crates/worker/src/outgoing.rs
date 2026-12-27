//! Requests to other services, and how much of an answer we are willing to read.
use crate::fault::{Fault, Outcome};
use futures_util::StreamExt;
use std::panic::Location;
use worker::{Fetch, Request, RequestInit, RequestRedirect};

const TIME_LIMIT_MS: u32 = 10_000;
const MAX_BYTES: usize = 1_000_000;

/// Refuses redirects (they would lead to another address), slow answers and large ones.
pub async fn get(url: &str) -> Outcome<Vec<u8>> {
    let mut init = RequestInit::new();
    init.with_redirect(RequestRedirect::Manual); // `RequestRedirect::Error` doesn't exist on Workers.
    let request = Request::new_with_init(url, &init)?;
    let limit = web_sys::AbortSignal::timeout_with_u32(TIME_LIMIT_MS).into();
    let mut answer = Fetch::Request(request).send_with_signal(&limit).await?;
    if answer.status_code() != 200 {
        return Err(Fault::Broken(Location::caller()));
    }
    let (mut stream, mut all) = (answer.stream()?, Vec::new());
    while let Some(piece) = stream.next().await {
        all.extend(piece?);
        if all.len() > MAX_BYTES {
            return Err(Fault::Broken(Location::caller())); // dropping the stream closes the connection
        }
    }
    Ok(all)
}
