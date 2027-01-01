//! One of Claude's tools at work on a store's records. What each tool may see of them is in crates/tools.
use crate::{
    directory::now,
    fault::{Fault, Outcome},
    rows::Rows,
    runtime::{self, new_id},
};
use records::{Record, json, moment};
use serde::{Deserialize, Serialize};
use serde_json::{Value, json};
use std::{cell::Cell, collections::BTreeMap, panic::Location};
use tools::{
    Day, Edit, Records, Row, Shared,
    propose::{self, PROPOSERS, Stamp},
};
use worker::Storage;

/// What Claude is told.
#[derive(Serialize, Deserialize)]
pub enum Told {
    Answer(Value),
    /// Why it couldn't be done, in our own words.
    Wrong(String),
}

/// What the server writes has this in the place of a device.
const SERVER: &str = "c1a0de00-0000-4000-8000-000000000000";

pub fn told(
    rows: &Rows,
    storage: &Storage,
    tool: &str,
    sent: &Value,
    share: &[String],
) -> Outcome<Told> {
    let shared = Shared::of(share.iter().map(String::as_str));
    let held = Held::of(rows)?;
    let today = held.today()?;
    if let Some(tool) = tools::TOOLS.iter().find(|one| one.name == tool) {
        let answer = tool.answer(&held, today, shared, sent);
        held.need_whole()?;
        return Ok(match answer {
            Ok(answer) => Told::Answer(answer),
            Err(wrong) => Told::Wrong(wrong.0.into()),
        });
    }
    let Some(proposer) = PROPOSERS.iter().find(|one| one.name == tool) else {
        return Err(Fault::Broken(Location::caller()));
    };
    let old = rows.find(propose::KIND, propose::ID)?;
    // Later than the one before, also if the clock stands still, because the later edit wins everywhere.
    let now = old.as_ref().map_or(now(), |old| now().max(old.came_at + 1));
    let (id, now) = (new_id(), moment::text(now));
    let stamp = Stamp { id: &id, now: &now };
    let made = proposer.make(&held, today, shared, &stamp, sent);
    held.need_whole()?;
    let made = match made {
        Ok(made) => made,
        Err(refusal) => return Ok(Told::Wrong(refusal.text().into())),
    };
    let record = json!({
        "kind": propose::KIND, "id": propose::ID, "schema": 1, "edited_at": now, "device_id": SERVER,
        "body": made.body,
    });
    // It goes the same way as a record from a phone, so nothing comes in here that the app can't read.
    let record = json::parse(&record.to_string()).map_err(|_| broken())?;
    let record = records::read(&record, runtime::sha256)?.map_err(|_| broken())?;
    runtime::transaction(storage, || rows.put(&record, old))?;
    Ok(Told::Answer(made.answer))
}

/// Deletes a proposal that waited for too long, or that was answered a while ago. A phone hears of it like of any
/// other change.
pub fn forget_old_proposal(rows: &Rows) -> Outcome {
    let Some(old) = rows.find(propose::KIND, propose::ID)? else {
        return Ok(());
    };
    let is_old = old.came_at <= now() - propose::WAITS_DAYS * moment::DAY_MS;
    let last = old.record()?;
    if last.body.is_some() && is_old {
        let edited_at = moment::text(now());
        let gone = Record {
            edited_at,
            body: None,
            ..last
        };
        rows.put(&gone, Some(old))?;
    }
    Ok(())
}

#[track_caller]
fn broken() -> Fault {
    Fault::Broken(Location::caller())
}

/// A record without its body, which would take too much memory for all of them.
struct Known {
    version: i64,
    id: String,
    edited_at: String,
    device_id: String,
    is_deleted: bool,
}

/// A store's records, for the tools.
struct Held<'a> {
    rows: &'a Rows,
    kinds: BTreeMap<String, Vec<Known>>,
    /// Why one couldn't be opened. An answer without it would look whole.
    failed: Cell<Option<Fault>>,
}

impl<'a> Held<'a> {
    fn of(rows: &'a Rows) -> Outcome<Held<'a>> {
        let mut kinds: BTreeMap<String, Vec<Known>> = BTreeMap::new();
        for row in rows.newest_first(None)? {
            let row = row?;
            let parts = records::parts(&row.text).ok_or_else(broken)?;
            let known = Known {
                version: row.version,
                id: row.id,
                edited_at: parts.edited_at.into(),
                device_id: parts.device_id.into(),
                is_deleted: parts.body.is_none(),
            };
            kinds.entry(row.kind).or_default().push(known);
        }
        Ok(Held {
            rows,
            kinds,
            failed: Cell::new(None),
        })
    }

    fn need_whole(&self) -> Outcome {
        self.failed.take().map_or(Ok(()), Err)
    }

    /// Opens some of a kind, one after the other.
    fn open(
        &self,
        kind: &str,
        wanted: impl Fn(&Known) -> bool,
        mut take: impl FnMut(Edit<'_>, &str),
    ) {
        let known = self.kinds.get(kind).into_iter().flatten();
        let known: Vec<_> = known.filter(|known| wanted(known)).collect();
        let versions: Vec<_> = known.iter().map(|known| known.version).collect();
        let mut opened = || {
            for (row, known) in self.rows.exactly(&versions)?.zip(&known) {
                let row = row?;
                let parts = records::parts(&row.text).ok_or_else(broken)?;
                let edit = Edit {
                    edited_at: &known.edited_at,
                    device_id: &known.device_id,
                    body: parts.body,
                };
                take(edit, &known.id);
            }
            Ok(())
        };
        if let Err(fault) = opened() {
            self.failed.set(Some(fault));
        }
    }

    /// The date where the person is, as far as we know: in the time zone of the last workout or night that
    /// has one. Without any it is the date in UTC.
    fn today(&self) -> Outcome<Day> {
        let kinds = ["workout", "run_session", "daily_metric", "lift_event"];
        // The latest ones are enough: only some events of a lift have a zone.
        let latest = kinds.iter().flat_map(|kind| {
            let known = self.kinds.get(*kind).into_iter().flatten();
            known.filter(|known| !known.is_deleted).take(40)
        });
        let mut latest: Vec<_> = latest.collect();
        latest.sort_by(|a, b| b.edited_at.cmp(&a.edited_at));
        let versions: Vec<_> = latest.iter().map(|known| known.version).collect();
        for row in self.rows.exactly(&versions)? {
            let record = row?.record()?;
            let body: Value = serde_json::from_str(&record.body.unwrap_or_default())?;
            let inside = body.get("payload").and_then(|payload| payload.get("tz"));
            let zone = body.get("tz").or(inside).and_then(Value::as_str);
            let day = zone.and_then(|zone| runtime::day_in(zone, now()));
            if let Some(day) = day.and_then(|day| Day::parse(&day)) {
                return Ok(day);
            }
        }
        let day = moment::text(now());
        Day::parse(day.get(..10).unwrap_or_default()).ok_or_else(broken)
    }
}

impl Records for Held<'_> {
    fn edits(&self, kind: &str, since: &str, take: &mut dyn FnMut(Edit<'_>)) {
        self.open(
            kind,
            |known| known.edited_at.as_str() >= since,
            |edit, _| take(edit),
        );
    }

    fn each(&self, kind: &str, since: Option<&str>, take: &mut dyn FnMut(Row<'_>)) {
        let wanted = |known: &Known| {
            !known.is_deleted && since.is_none_or(|since| known.edited_at.as_str() >= since)
        };
        self.open(kind, wanted, |edit, id| give(edit, id, take));
    }

    fn one(&self, kind: &str, id: &str, take: &mut dyn FnMut(Row<'_>)) {
        let wanted = |known: &Known| !known.is_deleted && known.id == id;
        self.open(kind, wanted, |edit, id| give(edit, id, take));
    }
}

fn give(edit: Edit<'_>, id: &str, take: &mut dyn FnMut(Row<'_>)) {
    if let Some(body) = edit.body {
        take(Row {
            id,
            edited_at: edit.edited_at,
            device_id: edit.device_id,
            body,
        });
    }
}
