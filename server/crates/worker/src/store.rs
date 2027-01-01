//! Everything about one user, in an object of its own.
use crate::{
    backup, crash,
    directory::{Caller, News, now},
    fault::{Answer, Fault, Outcome, answer, bad_request, refuse},
    file::{self, File},
    history, http,
    log::{self, Facts},
    look, object,
    rows::{Rows, create_tables, remove_expired},
    runtime,
    seal::Unopened,
};
use futures_util::lock::Mutex;
use records::json::{self, Value};
use records::moment::DAY_MS;
use records::{Refused, Verdict, is_reading, verdict};
use serde::{Deserialize, Serialize};
use serde_json::json;
use worker::{DurableObject, Env, Request, Response, ResponseBody, Result, State, durable_object};

/// The most bytes one sync can send.
const MAX_SYNC_BYTES: usize = 4 * 1024 * 1024;
const MAX_CHANGES: usize = 500;
/// An answer to a sync stops adding new records past this, and also copies for stale changes. The
/// phone asks for the rest.
const PAGE_BYTES: usize = 4 * 1024 * 1024;

/// What a store can be asked.
///
/// One that was never opened, or was wiped, has nothing to give and stays empty. So a request that
/// was under way during a delete can't leave data behind. Without its keys a store does nothing but
/// `Wipe`.
#[derive(Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub enum Call {
    /// Makes an empty store.
    Open,
    /// Takes in what the device changed, and returns what is newer than its cursor. Its request comes
    /// after this line, as it was sent.
    Sync {
        user_id: String,
        store_id: String,
        news: News,
    },
    /// The export file.
    Export,
    /// Writes a backup, see backup.rs. `None` if there is no store.
    BackUp { key: String, store_id: String },
    /// Fills this store from a backup, and checks that it gives the same file again.
    Fill { key: String },
    /// What changed after a time, see history.rs. No route asks for this yet, or for `PutBack`.
    Changed { since: i64, below: Option<i64> },
    /// Makes a new edit from a version that was replaced or deleted.
    PutBack { version: i64, instead_of: i64 },
    /// Uses one of Claude's tools on these records, see look.rs. The only thing that it can write is a
    /// proposal.
    Claude {
        tool: String,
        sent: serde_json::Value,
        share: Vec<String>,
    },
    /// Removes everything. A backup under way finishes first, so that it can be deleted after this.
    Wipe,
}

/// The size of a backup, and of the older versions, which aren't in it. Nothing limits how many of those
/// there are, so the log of each night has it.
#[derive(Serialize, Deserialize)]
pub struct BackedUp {
    #[serde(flatten)]
    pub file: file::Facts,
    pub kept: i64,
    pub kept_bytes: i64,
}

#[derive(Serialize, Deserialize)]
pub enum Filled {
    Same(file::Facts),
    NotEmpty,
    BadBackup,
    /// None of the Worker's keys opens it.
    UnknownKey,
}

/// Its name is a random store ID, so that a restore can fill a new one beside it. Users and devices
/// are in `Directory`, which decides who gets here.
pub fn store(env: &Env, store_id: &str) -> Result<worker::Stub> {
    env.durable_object("STORES")?.get_by_name(store_id)
}

/// Sends what the device sent on to its store. Also returns the counts for the log.
pub async fn sync(env: &Env, caller: Caller, request: &Request, facts: &mut Facts) -> Answer {
    let stub = store(env, &caller.store_id);
    let mut body = object::line(&Call::Sync {
        user_id: caller.user_id,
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

const SECOND: i64 = 1000;
const HOUR: i64 = 3600 * SECOND;

/// How long until the next day starts, in UTC. A store does its daily work then.
fn until_midnight() -> i64 {
    DAY_MS - now().rem_euclid(DAY_MS)
}

#[durable_object(alarm)]
pub struct UserStore {
    state: State,
    env: Env,
    /// Held while a backup is written.
    backup: Mutex<()>,
}

impl DurableObject for UserStore {
    fn new(state: State, env: Env) -> Self {
        crash::drop_other_hooks();
        let store = Self {
            state,
            env,
            backup: Mutex::new(()),
        };
        if matches!(store.status(), Ok(Some(_))) {
            // If it fails, so does whatever needs the tables.
            let _ = create_tables(&store.state.storage().sql());
            let storage = store.state.storage();
            let _alarm = store.state.block_concurrency_while(async move {
                if storage.get_alarm().await?.is_none() {
                    storage.set_alarm(until_midnight()).await?;
                }
                Ok(())
            });
        }
        store
    }

    async fn fetch(&self, request: Request) -> Result<Response> {
        let mut counts = None;
        let mut response =
            object::receive("UserStore", request, async |call, sent: &[u8]| match call {
                Call::Open => {
                    if self.status()?.is_none() {
                        self.rows()?;
                        create_tables(&self.state.storage().sql())?;
                        self.set_status(READY)?;
                        self.state.storage().set_alarm(until_midnight()).await?;
                    }
                    answer(json!(null))
                }
                Call::Sync {
                    user_id,
                    store_id,
                    news,
                } => {
                    self.need_ready()?;
                    let (text, counted) = self.sync(&user_id, store_id, news, sent)?;
                    counts = Some(serde_json::to_string(&counted)?);
                    Ok(ResponseBody::Body(text.into_bytes()))
                }
                Call::Export => {
                    self.need_ready()?;
                    self.export()
                }
                Call::BackUp { key, store_id } => answer(json!(self.back_up(key, store_id).await?)),
                Call::Fill { key } => answer(json!(self.fill(&key).await?)),
                Call::Changed { since, below } => {
                    self.need_ready()?;
                    history::changed(&self.rows()?, since, below)
                }
                Call::PutBack {
                    version,
                    instead_of,
                } => {
                    self.need_ready()?;
                    let rows = self.rows()?;
                    let undo = || history::undo(&rows, version, instead_of);
                    runtime::transaction(&self.state.storage(), undo)
                }
                Call::Claude { tool, sent, share } => {
                    self.need_ready()?;
                    let rows = self.rows()?;
                    let told = look::told(&rows, &self.state.storage(), &tool, &sent, &share)?;
                    answer(json!(told))
                }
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

    async fn alarm(&self) -> Result<Response> {
        let next = match self.daily() {
            Ok(true) => until_midnight(),
            Ok(false) => SECOND,
            Err(fault) => {
                if let Fault::Broken(at) = fault {
                    log::failed("UserStore.alarm_failed", at);
                }
                HOUR
            }
        };
        // After a `Wipe` nothing may be left, and that includes this.
        if matches!(self.status(), Ok(Some(_))) {
            self.state.storage().set_alarm(next).await?;
        }
        Response::empty()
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

    /// If it isn't, it was deleted since the sign-in was checked.
    fn need_ready(&self) -> Outcome {
        if self.is_ready()? {
            Ok(())
        } else {
            refuse(401, "unauthorized")
        }
    }

    /// The records, if we have the keys that they are sealed with.
    #[track_caller]
    fn rows(&self) -> Outcome<Rows> {
        Rows::of(&self.state, &self.env)
    }

    fn sync(
        &self,
        user_id: &str,
        store_id: String,
        news: News,
        sent: &[u8],
    ) -> Outcome<(String, Counts)> {
        let request = json::parse(str::from_utf8(sent).unwrap_or_default());
        let request = request.unwrap_or(Value::Null);
        let (cursor, changes) = read_sync(&request)?;
        let skipped = request.get("skips").map(Value::items).unwrap_or_default();
        let with_readings = !skipped.iter().filter_map(Value::as_text).any(is_reading);
        let rows = self.rows()?;
        let before = rows.last_version()?;
        // A cursor from another store means nothing here, and neither does one this store never gave. The
        // phone must not start again by itself for another user, or it would send its records to them.
        let is_ours = request.get("store_id").and_then(Value::as_text) == Some(&store_id);
        if !is_ours || cursor > before {
            let why = json!({ "error": "store_changed", "user_id": user_id, "store_id": store_id });
            return Err(Fault::Refused(409, why));
        }

        let mut counts = Counts::default();
        let mut results = Vec::new();
        runtime::transaction(&self.state.storage(), || {
            let mut copied = 0;
            for (base_version, record) in &changes {
                results.push(apply(
                    &rows,
                    *base_version,
                    *record,
                    &mut counts,
                    &mut copied,
                )?);
            }
            Ok::<_, Fault>(())
        })?;

        let (mut newer, mut size) = (Vec::new(), 0);
        let (mut last, mut is_more) = (cursor, false);
        for row in rows.since(cursor, with_readings)? {
            let row = row?;
            if row.version > before {
                break;
            }
            if newer.len() == MAX_CHANGES || size > PAGE_BYTES {
                is_more = true;
                break;
            }
            let text = format!(r#"{{"version":{},"record":{}}}"#, row.version, row.text);
            size += text.len();
            newer.push(text);
            last = row.version;
        }
        counts.sent = newer.len();
        let first = Synced {
            store_id,
            news,
            cursor: if is_more { last } else { rows.last_version()? },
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

    fn export(&self) -> Answer {
        let file = File::of(self.rows()?)?;
        let (readable, writable) = runtime::pipe(file.facts.bytes)?;
        self.state.wait_until(async move {
            // Fails if the device stops reading, which is nothing to act on.
            let _ = file.write(writable, Ok).await;
        });
        Ok(ResponseBody::Stream(readable))
    }

    async fn back_up(&self, key: String, store_id: String) -> Outcome<Option<BackedUp>> {
        let _backup = self.backup.lock().await;
        if !self.is_ready()? {
            return Ok(None);
        }
        let rows = self.rows()?;
        let (kept, kept_bytes) = rows.kept_size()?;
        let file = File::of(rows)?;
        let done = BackedUp {
            file: file.facts,
            kept,
            kept_bytes,
        };
        backup::write(&self.env, key, store_id, file).await?;
        Ok(Some(done))
    }

    async fn fill(&self, key: &str) -> Outcome<Filled> {
        if self.status()?.is_some() {
            return Ok(Filled::NotEmpty);
        }
        let rows = self.rows()?;
        create_tables(&self.state.storage().sql())?;
        self.set_status(FILLING)?;
        let mut version = 0;
        let read = backup::read(&self.env, key, |line| {
            let Some(record) = records::read_line(line) else {
                return Ok(false);
            };
            version += 1;
            rows.restore(version, &record)?;
            Ok(true)
        });
        let contents = match read.await? {
            Ok(contents) => contents,
            Err(Unopened::UnknownKey) => return Ok(Filled::UnknownKey),
            Err(Unopened::Damaged) => return Ok(Filled::BadBackup),
        };
        let Some(facts) = backup::compare(&contents, File::of(rows)?)? else {
            return Ok(Filled::BadBackup);
        };
        self.set_status(READY)?;
        self.state.storage().set_alarm(until_midnight()).await?;
        Ok(Filled::Same(facts))
    }

    /// What a store does by itself once a day. `false` if there is more to do.
    fn daily(&self) -> Outcome<bool> {
        if !self.is_ready()? {
            return Ok(true);
        }
        remove_expired(&self.state.storage().sql())?;
        let rows = self.rows()?;
        runtime::transaction(&self.state.storage(), || look::forget_old_proposal(&rows))?;
        rows.use_newest_key()
    }
}

/// Takes in one change, and says what became of it.
fn apply(
    rows: &Rows,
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
    let old = rows.find(&next.kind, &next.id)?;
    if let Some(old) = &old {
        let version = old.version;
        if old.text == next.text() {
            counts.saved += 1;
            return Ok(format!(r#"{{"status":"saved","version":{version}}}"#));
        }
        let verdict = verdict(&next, &old.record()?);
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
            *copied += old.text.len();
            return Ok(format!(
                r#"{{"status":"stale","version":{version},"record":{}}}"#,
                old.text
            ));
        }
    }
    counts.saved += 1;
    let version = rows.put(&next, old)?;
    Ok(format!(r#"{{"status":"saved","version":{version}}}"#))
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
