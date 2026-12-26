//! Everything about one user, in an object of its own.
use crate::{
    crash,
    directory::{Caller, News},
    fault::{Answer, Fault, Outcome, answer, bad_request, refuse},
    file, http,
    log::Facts,
    object, runtime,
};
use futures_util::lock::Mutex;
use records::json::{self, Value};
use records::{Record, Refused, Verdict, verdict};
use serde::{Deserialize, Serialize};
use serde_json::json;
use std::panic::Location;
use wasm_bindgen_futures::{JsFuture, future_to_promise};
use worker::{
    Conditional, DurableObject, Env, HttpMetadata, Request, Response, ResponseBody, Result,
    SqlStorage, SqlStorageValue, State, durable_object,
};

/// The most bytes one sync can send.
const MAX_SYNC_BYTES: usize = 4 * 1024 * 1024;
const MAX_CHANGES: usize = 500;
/// An answer to a sync stops adding new records past this, and also copies for stale changes. The
/// phone asks for the rest.
const PAGE_BYTES: usize = 4 * 1024 * 1024;

/// What a store can be asked.
///
/// One that was never opened, or was wiped, has nothing to give and stays empty. So a request that
/// was under way during a delete can't leave data behind.
#[derive(Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub enum Call {
    /// Makes an empty store.
    Open,
    /// Takes in what the device changed, and returns what is newer than its cursor. Its request comes
    /// after this line, as it was sent.
    Sync { store_id: String, news: News },
    /// The export file.
    Export,
    /// Writes the export file to a new object in R2. Never replaces one. `None` if there is no store.
    BackUp { key: String, store_id: String },
    /// Fills this store from a backup, and checks that it gives the same file again.
    Fill { key: String },
    /// Removes everything. A backup under way finishes first, so that it can be deleted after this.
    Wipe,
}

#[derive(Serialize, Deserialize)]
pub enum Filled {
    Same(file::Facts),
    NotEmpty,
    BadBackup,
}

/// Its name is a random store ID, so that a restore can fill a new one beside it. Tokens and users
/// are in `Directory`, which decides who gets here.
pub fn store(env: &Env, store_id: &str) -> Result<worker::Stub> {
    env.durable_object("STORES")?.get_by_name(store_id)
}

/// Sends what the device sent on to its store. Also returns the counts for the log.
pub async fn sync(env: &Env, caller: Caller, request: &Request, facts: &mut Facts) -> Answer {
    let stub = store(env, &caller.store_id);
    let mut body = object::line(&Call::Sync {
        store_id: caller.store_id,
        news: caller.news,
    })?;
    let line = body.len();
    http::read(request, MAX_SYNC_BYTES, &mut body).await?;
    facts.insert("bytes".into(), (body.len() - line).into());
    let answer = object::send(stub, body).await?;
    if let Some(counts) = answer.headers().get(COUNTS)? {
        facts.extend(serde_json::from_str::<Facts>(&counts)?);
    }
    Ok(answer.into_parts().1)
}

/// The start of the answer to a sync. The results and changes follow.
#[derive(Serialize)]
struct Synced {
    store_id: String,
    #[serde(flatten)]
    news: News,
    cursor: i64,
    more: bool,
}

/// A header between the store and the Worker.
const COUNTS: &str = "x-counts";

#[derive(Serialize, Default)]
struct Counts {
    saved: usize,
    stale: usize,
    refused: usize,
    sent: usize,
}

#[durable_object]
pub struct UserStore {
    state: State,
    env: Env,
    sql: SqlStorage,
    /// Held while a backup is written.
    backup: Mutex<()>,
}

impl DurableObject for UserStore {
    fn new(state: State, env: Env) -> Self {
        crash::drop_other_hooks();
        let sql = state.storage().sql();
        let store = Self {
            state,
            env,
            sql,
            backup: Mutex::new(()),
        };
        if matches!(store.status(), Ok(Some(_))) {
            // If it fails, so does whatever needs the table.
            let _ = store.create_table();
        }
        store
    }

    async fn fetch(&self, request: Request) -> Result<Response> {
        let mut counts = None;
        let mut response =
            object::receive("UserStore", request, async |call, sent: &[u8]| match call {
                Call::Open => {
                    if self.status()?.is_none() {
                        self.create_table()?;
                        self.set_status(READY)?;
                    }
                    answer(json!(null))
                }
                Call::Sync { store_id, news } => {
                    self.need_ready()?;
                    let (text, counted) = self.sync(store_id, news, sent)?;
                    counts = Some(serde_json::to_string(&counted)?);
                    Ok(ResponseBody::Body(text.into_bytes()))
                }
                Call::Export => {
                    self.need_ready()?;
                    self.export()
                }
                Call::BackUp { key, store_id } => answer(json!(self.back_up(key, store_id).await?)),
                Call::Fill { key } => answer(json!(self.fill(&key).await?)),
                Call::Wipe => {
                    let _backup = self.backup.lock().await;
                    self.state.storage().delete_all().await?;
                    answer(json!(null))
                }
            })
            .await?;
        if let Some(counts) = counts {
            response.headers_mut().set(COUNTS, &counts)?;
        }
        Ok(response)
    }
}

const STATUS: &str = "state";
const READY: &str = "ready";
/// While a restore writes to it.
const FILLING: &str = "filling";

impl UserStore {
    fn status(&self) -> Outcome<Option<String>> {
        Ok(runtime::word(&self.state.storage(), STATUS)?)
    }

    fn set_status(&self, status: &str) -> Outcome {
        Ok(runtime::set_word(&self.state.storage(), STATUS, status)?)
    }

    fn is_ready(&self) -> Outcome<bool> {
        Ok(self.status()?.as_deref() == Some(READY))
    }

    /// If it isn't, it was deleted since the token was checked.
    fn need_ready(&self) -> Outcome {
        if self.is_ready()? {
            Ok(())
        } else {
            refuse(401, "unauthorized")
        }
    }

    fn create_table(&self) -> Outcome {
        // `version` counts up over the whole store. It is the cursor too: each change gets the next one.
        self.sql.exec(
            "CREATE TABLE IF NOT EXISTS record (
               kind TEXT NOT NULL, id TEXT NOT NULL, version INTEGER NOT NULL UNIQUE,
               schema INTEGER NOT NULL, edited_at TEXT NOT NULL, device_id TEXT NOT NULL, body TEXT,
               PRIMARY KEY (kind, id))",
            None,
        )?;
        Ok(())
    }

    fn sync(&self, store_id: String, news: News, sent: &[u8]) -> Outcome<(String, Counts)> {
        let request = json::parse(str::from_utf8(sent).unwrap_or_default());
        let request = request.unwrap_or(Value::Null);
        let (cursor, changes) = read_sync(&request)?;
        let before = self.last_version()?;
        // A cursor from another store means nothing here, and neither does one this store never gave.
        let is_ours = request.get("store_id").and_then(Value::as_text) == Some(&store_id);
        if !is_ours || cursor > before {
            let why = json!({ "error": "store_changed", "store_id": store_id });
            return Err(Fault::Refused(409, why));
        }

        let mut counts = Counts::default();
        let mut results = Vec::new();
        runtime::transaction(&self.state.storage(), || {
            let mut copied = 0;
            for (base_version, record) in &changes {
                results.push(self.apply(*base_version, *record, &mut counts, &mut copied)?);
            }
            Ok::<_, Fault>(())
        })?;

        let query = format!(
            "SELECT {COLUMNS} FROM record WHERE version > ? AND version <= ? ORDER BY version"
        );
        let (mut newer, mut size) = (Vec::new(), 0);
        let (mut last, mut is_more) = (cursor, false);
        for row in rows(&self.sql, &query, vec![cursor.into(), before.into()])? {
            if newer.len() == MAX_CHANGES || size > PAGE_BYTES {
                is_more = true;
                break;
            }
            let row = row?;
            let text = format!(
                r#"{{"version":{},"record":{}}}"#,
                row.version,
                row.record.text()
            );
            size += text.len();
            newer.push(text);
            last = row.version;
        }
        counts.sent = newer.len();
        let first = Synced {
            store_id,
            news,
            cursor: if is_more { last } else { self.last_version()? },
            more: is_more,
        };
        let first = serde_json::to_string(&first)?;
        let first = first.strip_suffix('}').unwrap_or_default();
        let (results, newer) = (results.join(","), newer.join(","));
        Ok((
            format!(r#"{first},"results":[{results}],"changes":[{newer}]}}"#),
            counts,
        ))
    }

    /// Takes in one change, and says what became of it.
    fn apply(
        &self,
        base_version: i64,
        record: Option<&Value>,
        counts: &mut Counts,
        copied: &mut usize,
    ) -> Outcome<String> {
        let mut refused = |why: Refused| {
            counts.refused += 1;
            let why = json!({ "status": "refused", "reason": why.reason, "at": why.at });
            Ok(why.to_string())
        };
        let next = match records::read(record.unwrap_or(&Value::Null), runtime::sha256)? {
            Ok(record) => record,
            Err(why) => return refused(why),
        };
        let query = format!("SELECT {COLUMNS} FROM record WHERE kind = ? AND id = ?");
        let values = vec![next.kind.as_str().into(), next.id.as_str().into()];
        let old = rows(&self.sql, &query, values)?.next().transpose()?;
        if let Some(Row {
            version,
            record: old,
        }) = old
        {
            if old == next {
                counts.saved += 1;
                return Ok(format!(r#"{{"status":"saved","version":{version}}}"#));
            }
            let verdict = verdict(&next, &old);
            if verdict == Verdict::Refuse {
                let (reason, at) = ("invalid", "#/id".into());
                return refused(Refused { reason, at });
            }
            if version != base_version || verdict == Verdict::Stale {
                counts.stale += 1;
                // No version either. With it the phone could write over a record that it never saw.
                if *copied > PAGE_BYTES {
                    return Ok(r#"{"status":"stale"}"#.into());
                }
                let copy = old.text();
                *copied += copy.len();
                return Ok(format!(
                    r#"{{"status":"stale","version":{version},"record":{copy}}}"#
                ));
            }
        }
        counts.saved += 1;
        let version = self.last_version()? + 1;
        self.put(next, version)?;
        Ok(format!(r#"{{"status":"saved","version":{version}}}"#))
    }

    fn last_version(&self) -> Outcome<i64> {
        let mut rows = self
            .sql
            .exec("SELECT coalesce(max(version), 0) FROM record", None)?
            .raw();
        match rows.next().transpose()?.as_deref() {
            Some([SqlStorageValue::Integer(version)]) => Ok(*version),
            _ => Err(Fault::Broken(Location::caller())),
        }
    }

    fn put(&self, record: Record, version: i64) -> Outcome {
        self.sql.exec(
            "INSERT OR REPLACE INTO record (kind, id, version, schema, edited_at, device_id, body)
             VALUES (?, ?, ?, ?, ?, ?, ?)",
            vec![
                record.kind.into(),
                record.id.into(),
                version.into(),
                record.schema.into(),
                record.edited_at.into(),
                record.device_id.into(),
                record.body.into(),
            ],
        )?;
        Ok(())
    }

    fn export(&self) -> Answer {
        let facts = file::facts(&self.sql)?;
        let (readable, writable) = file::pipe(&facts)?;
        let sql = self.sql.clone();
        self.state.wait_until(async move {
            // Fails if the device stops reading, which is nothing to act on.
            let _ = file::write(&sql, writable, &facts.sha256).await;
        });
        Ok(ResponseBody::Stream(readable))
    }

    async fn back_up(&self, key: String, store_id: String) -> Outcome<Option<file::Facts>> {
        let _backup = self.backup.lock().await;
        if !self.is_ready()? {
            return Ok(None);
        }
        let facts = file::facts(&self.sql)?;
        let (readable, writable) = file::pipe(&facts)?;
        // Beside the upload, which reads what this writes. It says how it ended and never fails, so
        // nothing is left over if the upload fails first.
        let (sql, sha256) = (self.sql.clone(), facts.sha256.clone());
        let written = future_to_promise(async move {
            Ok(file::write(&sql, writable, &sha256).await.is_ok().into())
        });
        // R2 compares the checksum too, and keeps nothing if it is wrong.
        let saved = self
            .env
            .bucket("BACKUPS")?
            .put(key, readable)
            .only_if(Conditional {
                etag_does_not_match: Some("*".into()),
                ..Default::default()
            })
            .sha256(runtime::from_hex(&facts.sha256))
            .http_metadata(HttpMetadata {
                content_type: Some("application/json".into()),
                ..Default::default()
            })
            .custom_metadata([
                ("store_id".into(), store_id),
                ("records".into(), facts.records.to_string()),
                ("sha256".into(), facts.sha256.clone()),
            ])
            .execute()
            .await?;
        // Without one, a backup with this name exists.
        if saved.is_none() || !JsFuture::from(written).await?.is_truthy() {
            return Err(Fault::Broken(Location::caller()));
        }
        Ok(Some(facts))
    }

    async fn fill(&self, key: &str) -> Outcome<Filled> {
        if self.status()?.is_some() {
            return Ok(Filled::NotEmpty);
        }
        self.create_table()?;
        self.set_status(FILLING)?;
        let Some(backup) = self.env.bucket("BACKUPS")?.get(key).execute().await? else {
            return Ok(Filled::BadBackup);
        };
        let Some(body) = backup.body() else {
            return Ok(Filled::BadBackup);
        };
        let mut version = 0;
        let is_whole = file::read(body.stream()?, |line| {
            let Some(record) = records::read_line(line) else {
                return Ok(false);
            };
            version += 1;
            self.put(record, version)?;
            Ok(true)
        })
        .await?;
        let facts = file::facts(&self.sql)?;
        let noted = backup.custom_metadata()?;
        let is_same = noted.get("sha256") == Some(&facts.sha256)
            && noted.get("records") == Some(&facts.records.to_string());
        if !is_whole || !is_same {
            return Ok(Filled::BadBackup);
        }
        self.set_status(READY)?;
        Ok(Filled::Same(facts))
    }
}

/// The version that the device changed, and the record as it sent it.
type Change<'a> = (i64, Option<&'a Value>);

/// The cursor and the changes of a sync.
fn read_sync(request: &Value) -> Outcome<(i64, Vec<Change<'_>>)> {
    let is_nothing = match request {
        Value::Null | Value::Bool(false) => true,
        Value::Number(number) => *number == 0.0,
        Value::Text(text) => text.as_deref() == Some(""),
        _ => false,
    };
    if is_nothing {
        return bad_request("#");
    }
    if !matches!(request.get("store_id"), Some(Value::Text(_))) {
        return bad_request("#/store_id");
    }
    let Some(cursor) = request.get("cursor").and_then(Value::as_count) else {
        return bad_request("#/cursor");
    };
    let changes = match request.get("changes") {
        Some(Value::List(changes)) if changes.len() <= MAX_CHANGES => changes,
        _ => return bad_request("#/changes"),
    };
    let changes = changes.iter().enumerate().map(|(i, change)| {
        match change.get("base_version").and_then(Value::as_count) {
            Some(version) => Ok((version, change.get("record"))),
            None => bad_request(&format!("#/changes/{i}/base_version")),
        }
    });
    Ok((cursor, changes.collect::<Outcome<_>>()?))
}

// MARK: Rows

pub struct Row {
    pub version: i64,
    pub record: Record,
}

pub const COLUMNS: &str = "version, kind, id, schema, edited_at, device_id, body";

/// The records that a query for `COLUMNS` finds, each read when it is asked for. A body can be too
/// long for SQLite to put into a JSON text, so the values come as they are. Both whole numbers are
/// far below 2^53: the version counts changes, and a schema's number is one of ours.
pub fn rows(
    sql: &SqlStorage,
    query: &str,
    values: Vec<SqlStorageValue>,
) -> Outcome<impl Iterator<Item = Outcome<Row>> + use<>> {
    use SqlStorageValue::{Integer, Null, String};
    Ok(sql.exec(query, values)?.raw().map(|row| {
        let [
            Integer(version),
            String(kind),
            String(id),
            Integer(schema),
            String(edited_at),
            String(device_id),
            body,
        ] = <[SqlStorageValue; 7]>::try_from(row?)
            .map_err(|_| Fault::Broken(Location::caller()))?
        else {
            return Err(Fault::Broken(Location::caller()));
        };
        let body = match body {
            String(body) => Some(body),
            Null => None,
            _ => return Err(Fault::Broken(Location::caller())),
        };
        let record = Record {
            kind,
            id,
            schema,
            edited_at,
            device_id,
            body,
        };
        Ok(Row { version, record })
    }))
}
