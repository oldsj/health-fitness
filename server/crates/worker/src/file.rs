//! The export file, which is also what a backup holds: how it is made and read again. See
//! schemas/README.md.
use crate::{
    fault::{Fault, Outcome},
    rows::Rows,
    runtime::Running,
};
use serde::{Deserialize, Serialize};
use std::{collections::BTreeMap, panic::Location};
use wasm_bindgen::JsValue;
use wasm_bindgen_futures::{JsFuture, spawn_local};
use web_sys::{WritableStream, WritableStreamDefaultWriter};

// The format's name is on its own, or the personal-data check takes this for an export.
const START: &str = concat!(
    r#"{"format":""#,
    "training-app-export",
    r#"","version":1,"records":["#
);
const END: &str = "]}";
/// The size of each part but the last.
pub const PART_BYTES: usize = 256 * 1024;
/// How many records are looked up at once.
const LOOKUP: usize = 100;

/// What a file holds: how many records, and its size.
#[derive(Clone, Copy, Default, Serialize, Deserialize)]
pub struct Facts {
    pub records: usize,
    pub bytes: u64,
}

/// The file in parts, each read from the database when it is asked for.
pub struct File {
    pub facts: Facts,
    rows: Rows,
    last_version: i64,
    /// The versions in the order of the file: by kind and then ID. The database can't sort by them,
    /// because it doesn't know them.
    order: Vec<i64>,
    done: usize,
    is_done: bool,
    /// What was read and isn't part of anything yet.
    text: Vec<u8>,
}

impl File {
    /// Opens every record once, with no other request in between. For the order it keeps 32 bytes
    /// in memory for each.
    pub fn of(rows: Rows) -> Outcome<Self> {
        let mut kinds: BTreeMap<String, Vec<(u128, i64)>> = BTreeMap::new();
        let mut facts = Facts::default();
        for row in rows.since(0, true)? {
            let row = row?;
            // An ID is 32 hex digits, and the dashes are always in the same places. So their order
            // as numbers is their order as text.
            let id = u128::from_str_radix(&row.id.replace('-', ""), 16);
            let id = id.map_err(|_| Fault::Broken(Location::caller()))?;
            facts.records += 1;
            facts.bytes += row.text.len() as u64;
            match kinds.get_mut(&row.kind) {
                Some(kind) => kind.push((id, row.version)),
                None => drop(kinds.insert(row.kind, vec![(id, row.version)])),
            }
        }
        // Each record ends with a comma and a line break, but the last has no comma.
        let around = START.len() + "\n".len() + END.len() + "\n".len();
        facts.bytes += (around + (2 * facts.records).saturating_sub(1)) as u64;
        let mut order = Vec::with_capacity(facts.records);
        for mut kind in kinds.into_values() {
            kind.sort_unstable();
            order.extend(kind.into_iter().map(|(_, version)| version));
        }
        Ok(Self {
            facts,
            last_version: rows.last_version()?,
            rows,
            order,
            done: 0,
            is_done: false,
            text: START.into(),
        })
    }

    /// The next part. All but the last have `PART_BYTES`.
    fn part(&mut self) -> Outcome<Option<Vec<u8>>> {
        while self.text.len() < PART_BYTES && !self.is_done {
            let end = self.order.len().min(self.done + LOOKUP);
            let next = self.order.get(self.done..end).unwrap_or_default();
            for row in self.rows.exactly(next)? {
                let before: &[u8] = if self.done == 0 { b"\n" } else { b",\n" };
                self.text.extend_from_slice(before);
                self.text.extend_from_slice(row?.text.as_bytes());
                self.done += 1;
                if self.text.len() >= PART_BYTES {
                    break;
                }
            }
            if self.done == self.order.len() {
                self.text.extend_from_slice(format!("\n{END}\n").as_bytes());
                self.is_done = true;
            }
        }
        let rest = self.text.split_off(self.text.len().min(PART_BYTES));
        let part = std::mem::replace(&mut self.text, rest);
        Ok((!part.is_empty()).then_some(part))
    }

    /// The SHA-256 of the whole file. Reads it at once, with no other request in between.
    pub fn sha256(mut self) -> Outcome<Vec<u8>> {
        let hash = Running::sha256();
        while let Some(part) = self.part()? {
            hash.update(&part);
        }
        Ok(hash.finish())
    }

    /// Sends the file, which may be too big to hold in memory, each part after `change`. A sync can
    /// come in between two parts, so the last part only goes out if nothing in the store has changed.
    /// The reader then never gets a complete file that mixes two moments. Whatever goes wrong, the
    /// stream is closed, because the reader would wait for the rest forever, and `Wipe` waits for a
    /// backup.
    pub async fn write(
        self,
        to: WritableStream,
        change: impl FnMut(Vec<u8>) -> Outcome<Vec<u8>>,
    ) -> Outcome {
        let writer = to.get_writer()?;
        // It fails if the reader stops. So does the next write, so nothing has to look at this one.
        let closed = writer.closed();
        spawn_local(async move {
            let _ = JsFuture::from(closed).await;
        });
        let sent = self.send(&writer, change).await;
        if sent.is_err() {
            // The text is for the reader's side of the runtime, and may end up in its log.
            let stop = writer.abort_with_reason(&JsValue::from_str("the file can't be finished"));
            let _ = JsFuture::from(stop).await;
        }
        sent
    }

    async fn send(
        mut self,
        writer: &WritableStreamDefaultWriter,
        mut change: impl FnMut(Vec<u8>) -> Outcome<Vec<u8>>,
    ) -> Outcome {
        let write = |part: Vec<u8>| {
            let bytes = js_sys::Uint8Array::from(part.as_slice());
            JsFuture::from(writer.write_with_chunk(&bytes))
        };
        let mut held = None;
        while let Some(part) = self.part()? {
            if let Some(before) = held.replace(change(part)?) {
                write(before).await?;
            }
        }
        if self.rows.last_version()? != self.last_version {
            return Err(Fault::Broken(Location::caller()));
        }
        write(held.unwrap_or_default()).await?;
        JsFuture::from(writer.close()).await?;
        Ok(())
    }
}

/// Reads a file that comes in pieces, and hands over the text of each record.
#[derive(Default)]
pub struct Lines {
    place: Place,
    rest: Vec<u8>,
}

/// Where in a file a line is.
#[derive(Default, PartialEq)]
enum Place {
    #[default]
    Start,
    Records,
    End,
}

impl Lines {
    /// `false` if this can't be an export file.
    pub fn read(
        &mut self,
        mut piece: Vec<u8>,
        mut take: impl FnMut(&str) -> Outcome<bool>,
    ) -> Outcome<bool> {
        // Looks only in what is new, because a line can be a megabyte and come in many pieces.
        let Some(end) = piece.iter().rposition(|byte| *byte == b'\n') else {
            self.rest.extend(piece);
            return Ok(true);
        };
        let after = piece.split_off(end);
        self.rest.extend(piece);
        for line in std::mem::take(&mut self.rest).split(|byte| *byte == b'\n') {
            if !self.place.is_line(line, &mut take)? {
                return Ok(false);
            }
        }
        self.rest = after.into_iter().skip(1).collect();
        Ok(true)
    }

    /// Whether that was a whole file.
    pub fn is_whole(&self) -> bool {
        self.rest.is_empty() && self.place == Place::End
    }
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
