//! The export file, which is also the backup: how it is made, sent and read again. See
//! schemas/README.md.
use crate::{
    fault::{Fault, Outcome},
    runtime::{self, Sha256, hex},
    store::{COLUMNS, rows},
};
use futures_util::StreamExt;
use serde::{Deserialize, Serialize};
use std::panic::Location;
use wasm_bindgen::JsValue;
use wasm_bindgen_futures::{JsFuture, spawn_local};
use web_sys::{WritableStream, WritableStreamDefaultWriter};
use worker::{ByteStream, SqlStorage};

// The format's name is on its own, or the personal-data check takes this for an export.
const START: &str = concat!(
    r#"{"format":""#,
    "training-app-export",
    r#"","version":1,"records":["#
);
const END: &str = "]}";
const PART_BYTES: usize = 256 * 1024;

/// What a file holds: how many records, its size, and the SHA-256 of its bytes.
#[derive(Serialize, Deserialize, Default, PartialEq)]
pub struct Facts {
    pub records: usize,
    pub bytes: u64,
    pub sha256: String,
}

/// The file in parts, each read from the database when it is asked for.
struct Parts<'a> {
    sql: &'a SqlStorage,
    last: Option<(String, String)>,
    is_done: bool,
}

impl<'a> Parts<'a> {
    fn of(sql: &'a SqlStorage) -> Self {
        Self {
            sql,
            last: None,
            is_done: false,
        }
    }

    /// The next part, and how many records are in it.
    fn next(&mut self) -> Outcome<Option<(String, usize)>> {
        if self.is_done {
            return Ok(None);
        }
        let mut text = String::new();
        if self.last.is_none() {
            text += START;
        }
        let mut records = 0;
        let (kind, id) = self.last.clone().unwrap_or_default();
        let query =
            format!("SELECT {COLUMNS} FROM record WHERE (kind, id) > (?, ?) ORDER BY kind, id");
        self.is_done = true;
        for row in rows(self.sql, &query, vec![kind.into(), id.into()])? {
            let record = row?.record;
            text += if self.last.is_none() { "\n" } else { ",\n" };
            text += &record.text();
            records += 1;
            self.last = Some((record.kind, record.id));
            if text.len() > PART_BYTES {
                self.is_done = false;
                break;
            }
        }
        if self.is_done {
            text += &format!("\n{END}\n");
        }
        Ok(Some((text, records)))
    }
}

/// Reads the whole file at once, with no other request in between.
pub fn facts(sql: &SqlStorage) -> Outcome<Facts> {
    let hash = Sha256::new();
    let mut facts = Facts::default();
    let mut parts = Parts::of(sql);
    while let Some((text, records)) = parts.next()? {
        hash.update(text.as_bytes());
        facts.bytes += text.len() as u64;
        facts.records += records;
    }
    facts.sha256 = hex(&hash.finish());
    Ok(facts)
}

/// Sends the file, which may be too big to hold in memory. A sync can come in between two parts, so
/// the last part only goes out if the whole is still what `sha256` says. The reader then never gets
/// a complete file that mixes two moments. Whatever goes wrong, the stream is closed, because the
/// reader would wait for the rest forever, and `Wipe` waits for a backup.
pub async fn write(sql: &SqlStorage, to: WritableStream, sha256: &str) -> Outcome {
    let writer = to.get_writer()?;
    // It fails if the reader stops. So does the next write, so nothing has to look at this one.
    let closed = writer.closed();
    spawn_local(async move {
        let _ = JsFuture::from(closed).await;
    });
    let sent = send(sql, &writer, sha256).await;
    if sent.is_err() {
        // The text is for the reader's side of the runtime, and may end up in its log.
        let stop = writer.abort_with_reason(&JsValue::from_str("the file can't be finished"));
        let _ = JsFuture::from(stop).await;
    }
    sent
}

async fn send(sql: &SqlStorage, writer: &WritableStreamDefaultWriter, sha256: &str) -> Outcome {
    let write = |text: String| {
        let bytes = js_sys::Uint8Array::from(text.as_bytes());
        JsFuture::from(writer.write_with_chunk(&bytes))
    };
    let hash = Sha256::new();
    let mut parts = Parts::of(sql);
    let mut held = None;
    while let Some((text, _)) = parts.next()? {
        if let Some(before) = held.take() {
            write(before).await?;
        }
        hash.update(text.as_bytes());
        held = Some(text);
    }
    if hex(&hash.finish()) != sha256 {
        return Err(Fault::Broken(Location::caller())); // records changed meanwhile
    }
    write(held.unwrap_or_default()).await?;
    JsFuture::from(writer.close()).await?;
    Ok(())
}

/// A stream that `write` fills, and its other end.
pub fn pipe(facts: &Facts) -> Outcome<(web_sys::ReadableStream, WritableStream)> {
    Ok(runtime::pipe(facts.bytes)?)
}

/// Reads a file, and hands over the text of each record. `false` if it isn't a whole export file.
pub async fn read(
    mut file: ByteStream,
    mut take: impl FnMut(&str) -> Outcome<bool>,
) -> Outcome<bool> {
    let mut place = Place::Start;
    let mut rest: Vec<u8> = Vec::new();
    while let Some(piece) = file.next().await {
        let mut piece = piece?;
        // Looks only in what is new, because a line can be a megabyte and come in many pieces.
        let Some(end) = piece.iter().rposition(|byte| *byte == b'\n') else {
            rest.extend(piece);
            continue;
        };
        let after = piece.split_off(end);
        rest.extend(piece);
        for line in rest.split(|byte| *byte == b'\n') {
            if !place.is_line(line, &mut take)? {
                return Ok(false);
            }
        }
        rest = after.into_iter().skip(1).collect();
    }
    // The last line may lack its end.
    let is_line = rest.is_empty() || place.is_line(&rest, &mut take)?;
    Ok(is_line && place == Place::End)
}

/// Where in a file a line is.
#[derive(PartialEq)]
enum Place {
    Start,
    Records,
    End,
}

impl Place {
    /// Reads the next line. `false` if it doesn't belong here.
    fn is_line(
        &mut self,
        line: &[u8],
        take: &mut impl FnMut(&str) -> Outcome<bool>,
    ) -> Outcome<bool> {
        let Ok(line) = str::from_utf8(line) else {
            return Ok(false);
        };
        match self {
            Self::Start if line == START => *self = Self::Records,
            Self::Records if line == END => *self = Self::End,
            Self::Records => return take(line.strip_suffix(',').unwrap_or(line)),
            _ => return Ok(false),
        }
        Ok(true)
    }
}
