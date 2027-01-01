//! A record: what the server takes from a device, and its text in a sync and in the export file.
use crate::{
    checks::{self, Sha256},
    json::{self, Value},
    kinds::{self, LOADED},
    schema::Unknown,
};

/// The most bytes one record's body can take.
const MAX_BODY_BYTES: usize = 1024 * 1024;

/// A record as it is kept.
#[derive(Clone, Debug, PartialEq)]
pub struct Record {
    pub kind: String,
    pub id: String,
    pub schema: i64,
    pub edited_at: String,
    pub device_id: String,
    /// Its JSON text, or `None` if it was deleted.
    pub body: Option<String>,
}

/// Why a record wasn't taken: `invalid`, `newer_app` or `too_large`. `at` says where, for the device
/// that sent it. Never log it.
#[derive(Debug, PartialEq)]
pub struct Refused {
    pub reason: &'static str,
    pub at: String,
}

fn refused(reason: &'static str, at: impl Into<String>) -> Refused {
    let at = at.into();
    Refused { reason, at }
}

/// Reads a record from a device, and refuses one that the app could not read back. The outer error
/// means that our own schemas can't be read.
pub fn read(value: &Value, sha256: Sha256) -> Result<Result<Record, Refused>, &'static Unknown> {
    let kinds = LOADED.as_ref()?;
    Ok(check(kinds, value, sha256))
}

fn check(kinds: &kinds::Kinds, value: &Value, sha256: Sha256) -> Result<Record, Refused> {
    if let Some(wrong) = kinds.library.wrong(&kinds.record, value) {
        return Err(refused("invalid", format!("#{wrong}")));
    }
    let text = |name| value.get(name).and_then(Value::as_text).unwrap_or_default();
    let kind = text("kind");
    let Some((_, schemas)) = kinds.bodies.iter().find(|(known, _)| *known == kind) else {
        return Err(refused("newer_app", "#/kind"));
    };
    let number = value.get("schema").and_then(Value::as_count).unwrap_or(0);
    let Some((_, schema)) = schemas
        .iter()
        .find(|(known, _)| i64::from(*known) == number)
    else {
        return Err(refused("newer_app", "#/schema"));
    };
    let body = match value.get("body") {
        None => None,
        Some(body) => {
            // First, because it limits the depth, and a schema for any JSON goes as deep as the body.
            let text = json::canonical(body).ok_or_else(|| refused("invalid", "#/body"))?;
            if text.len() > MAX_BODY_BYTES {
                return Err(refused("too_large", "#/body"));
            }
            if let Some(wrong) = kinds.library.wrong(schema, body) {
                return Err(refused("invalid", format!("#/body{wrong}")));
            }
            if let Some(wrong) = checks::wrong(value, body, sha256) {
                return Err(refused("invalid", wrong));
            }
            Some(text)
        }
    };
    Ok(Record {
        kind: kind.into(),
        id: text("id").into(),
        schema: number,
        edited_at: text("edited_at").into(),
        device_id: text("device_id").into(),
        body,
    })
}

/// Reads a record's line in a backup. Its schema was checked when it came in. The backup's checksum
/// covers the rest, and an old backup must stay readable if a schema gets stricter.
pub fn read_line(line: &str) -> Option<Record> {
    let value = json::parse(line).ok()?;
    let text = |name| value.get(name)?.as_text().map(Into::into);
    Some(Record {
        kind: text("kind")?,
        id: text("id")?,
        schema: value.get("schema")?.as_count()?,
        edited_at: text("edited_at")?,
        device_id: text("device_id")?,
        body: match value.get("body") {
            Some(body) => Some(json::canonical(body)?),
            None => None,
        },
    })
}

/// What `Record::text` wrote, without reading its body, which takes long.
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Parts<'a> {
    /// `None` if it was deleted.
    pub body: Option<&'a str>,
    pub device_id: &'a str,
    pub edited_at: &'a str,
}

pub fn parts(text: &str) -> Option<Parts<'_>> {
    // What comes after the body has no text of a person in it, so the last one is the real one.
    let (first, rest) = text.rsplit_once(r#","device_id":""#)?;
    let (device_id, rest) = rest.split_once(r#"","edited_at":""#)?;
    let (edited_at, _) = rest.split_once('"')?;
    let body = match first.strip_prefix(r#"{"body":"#) {
        None if first == r#"{"deleted":true"# => None,
        body => Some(body?),
    };
    Some(Parts {
        body,
        device_id,
        edited_at,
    })
}

impl Record {
    /// Its line in the export file, and its text in a sync. See schemas/README.md.
    pub fn text(&self) -> String {
        let Record {
            kind,
            id,
            schema,
            edited_at,
            device_id,
            body,
        } = self;
        let (name, content) = match body {
            Some(body) => ("body", body.as_str()),
            None => ("deleted", "true"),
        };
        format!(
            r#"{{"{name}":{content},"device_id":"{device_id}","edited_at":"{edited_at}","id":"{id}","kind":"{kind}","schema":{schema}}}"#
        )
    }
}
