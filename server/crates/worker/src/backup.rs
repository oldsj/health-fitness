//! A backup in R2: the export file in parts, each sealed. R2 has a user ID and a time in its name, the
//! store's ID and a count of records beside it, and its size. Nothing else there can be read.
//!
//! The keys come from the backup's own name, so whoever restores it needs only that and the Worker's
//! secret. Each part knows its number and how many there are, so none can be changed, moved, left out
//! or put into another backup.
use crate::{
    fault::{Fault, Outcome},
    file::{Facts, File, Lines, PART_BYTES},
    runtime::{self, Running, hex},
    seal::{EXTRA, Keys, Unopened},
};
use futures_util::StreamExt;
use std::panic::Location;
use wasm_bindgen_futures::{JsFuture, future_to_promise};
use worker::{Bucket, Conditional, Env};

const SEALED_PART_BYTES: usize = PART_BYTES + EXTRA;

fn bucket(env: &Env) -> Outcome<Bucket> {
    Ok(env.bucket("BACKUPS")?)
}

fn keys(env: &Env, name: &str) -> Outcome<Keys> {
    Ok(Keys::of(env)?.only_for(&format!("backup {name}")))
}

fn place(part: u64, parts: u64) -> String {
    format!("part {part} of {parts}")
}

/// Writes a file to a new object. Never replaces one.
pub async fn write(env: &Env, name: String, store_id: String, file: File) -> Outcome {
    let keys = keys(env, &name)?;
    let bucket = bucket(env)?;
    let parts = file.facts.bytes.div_ceil(PART_BYTES as u64);
    let bytes = file.facts.bytes + parts * EXTRA as u64;
    let records = file.facts.records.to_string();
    let (readable, writable) = runtime::pipe(bytes)?;
    // Beside the upload, which reads what this writes. It says how it ended and never fails, so
    // nothing is left over if the upload fails first.
    let written = future_to_promise(async move {
        let hash = Running::md5();
        let mut part = 0;
        let sent = file.write(writable, |text| {
            part += 1;
            let sealed = keys.seal(&place(part, parts), &text)?;
            hash.update(&sealed);
            Ok(sealed)
        });
        let is_sent = sent.await.is_ok();
        Ok(is_sent.then(|| hex(&hash.finish())).into())
    });
    let saved = bucket
        .put(&name, readable)
        .only_if(Conditional {
            etag_does_not_match: Some("*".into()),
            ..Default::default()
        })
        .custom_metadata([("store_id".into(), store_id), ("records".into(), records)])
        .execute()
        .await?;
    let sent = JsFuture::from(written).await?.as_string();
    // Without one, a backup with this name exists.
    let Some(saved) = saved else {
        return Err(Fault::Broken(Location::caller()));
    };
    let has = saved.checksum().md5.map(|hash| hex(&hash));
    if sent.is_none() || has != sent {
        bucket.delete(name).await?;
        return Err(Fault::Broken(Location::caller()));
    }
    Ok(())
}

/// What a backup held, once all of it has been read.
pub struct Contents {
    /// How many records were noted beside it.
    pub records: Option<usize>,
    /// Of the file inside.
    pub sha256: Vec<u8>,
}

/// Reads a backup, and hands over the text of each record.
pub async fn read(
    env: &Env,
    name: &str,
    mut take: impl FnMut(&str) -> Outcome<bool>,
) -> Outcome<Result<Contents, Unopened>> {
    let keys = keys(env, name)?;
    let Some(backup) = bucket(env)?.get(name).execute().await? else {
        return Ok(Err(Unopened::Damaged));
    };
    let noted = backup.custom_metadata()?;
    let parts = backup.size().div_ceil(SEALED_PART_BYTES as u64);
    let Some(body) = backup.body() else {
        return Ok(Err(Unopened::Damaged));
    };
    let mut stream = body.stream()?;
    let hash = Running::sha256();
    let mut lines = Lines::default();
    let mut sealed = Vec::new();
    let (mut part, mut is_over) = (0, false);
    while !is_over {
        match stream.next().await {
            Some(piece) => sealed.extend(piece?),
            None => is_over = true,
        }
        while sealed.len() >= SEALED_PART_BYTES || (is_over && !sealed.is_empty()) {
            let rest = sealed.split_off(sealed.len().min(SEALED_PART_BYTES));
            part += 1;
            let text = match keys.open(&place(part, parts), &sealed) {
                Ok(text) => text,
                Err(why) => return Ok(Err(why)),
            };
            sealed = rest;
            hash.update(&text);
            if !lines.read(text, &mut take)? {
                return Ok(Err(Unopened::Damaged));
            }
        }
    }
    if part != parts || !lines.is_whole() {
        return Ok(Err(Unopened::Damaged));
    }
    Ok(Ok(Contents {
        records: noted.get("records").and_then(|count| count.parse().ok()),
        sha256: hash.finish(),
    }))
}

/// What the store holds that was filled from this backup, if that gives the same file again.
pub fn compare(contents: &Contents, file: File) -> Outcome<Option<Facts>> {
    let facts = file.facts;
    let is_same = contents.records == Some(facts.records) && file.sha256()? == contents.sha256;
    Ok(is_same.then_some(facts))
}
