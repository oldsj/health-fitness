//! What changed in a store, and how to undo it. Every version that was replaced or deleted is kept for
//! 90 days, see rows.rs. It is in no sync, export or backup. A reading from Apple Health has no older
//! versions, so it can't be undone and isn't named here.
use crate::{
    directory::now,
    fault::{Answer, Fault, answer, refuse},
    rows::{KEPT_DAYS, Rows},
    runtime,
};
use records::{
    NotPutBack, Verdict, json, keeps_versions,
    moment::{self, DAY_MS},
    put_back, verdict,
};
use serde::Serialize;
use serde_json::json;
use std::{collections::HashMap, panic::Location};

/// How many changes are in one answer.
const PAGE: usize = 500;

/// A record that this store got a new version of.
#[derive(Serialize)]
struct Change {
    version: i64,
    kind: String,
    id: String,
    at: String,
    deleted: bool,
    /// The version that was there at the time that was asked for. `None` if there was no such record.
    before: Option<i64>,
}

/// What changed after `since`, the last change first. `below` is the lowest version of the answer
/// before this one, if that said `more`. What came with a restore isn't a change.
pub fn changed(rows: &Rows, since: i64, below: Option<i64>) -> Answer {
    if since < now() - KEPT_DAYS * DAY_MS {
        return refuse(422, "too_long_ago");
    }
    let mut before = HashMap::new();
    for kept in rows.kept(None)? {
        let kept = kept?;
        if kept.row.came_at <= since && since < kept.replaced_at {
            before.insert((kept.row.kind, kept.row.id), kept.row.version);
        }
    }
    let (mut changes, mut more) = (Vec::new(), false);
    for row in rows.newest_first(below)? {
        let row = row?;
        // The clock may have been set back a little between two versions, but never by a day.
        if row.came_at < since - DAY_MS {
            break;
        }
        if row.came_at <= since || !keeps_versions(&row.kind) {
            continue;
        }
        if changes.len() == PAGE {
            more = true;
            break;
        }
        changes.push(Change {
            version: row.version,
            deleted: row.record()?.body.is_none(),
            at: moment::text(row.came_at),
            before: before.remove(&(row.kind.clone(), row.id.clone())),
            kind: row.kind,
            id: row.id,
        });
    }
    answer(json!({ "changes": changes, "more": more }))
}

/// Makes a new edit from a kept version, if `instead_of` is still the record's version. To every
/// device it is an edit like any other: the next version, from the device that the old one was from,
/// and later than the one it replaces, which is kept in turn. `put_back` says what it never does.
pub fn undo(rows: &Rows, version: i64, instead_of: i64) -> Answer {
    let Some(old) = rows.kept(Some(version))?.next().transpose()? else {
        return refuse(404, "not_kept");
    };
    let current = rows.find(&old.row.kind, &old.row.id)?;
    let current = current.ok_or(Fault::Broken(Location::caller()))?;
    if current.version != instead_of {
        return refuse(409, "changed_since");
    }
    let (old, new) = (old.row.record()?, current.record()?);
    // The same rule as `stamp` in packages/Store.
    let after = js_sys::Date::parse(&new.edited_at) as i64 + 1;
    let edit = match put_back(&old, &new, &moment::text(now().max(after))) {
        Ok(edit) => edit,
        Err(NotPutBack::NoChange) => {
            return answer(json!({ "version": current.version, "changed": false }));
        }
        Err(NotPutBack::OnlyAdded) => return refuse(422, "only_added"),
        Err(NotPutBack::FewerLimits) => return refuse(422, "fewer_limits"),
    };
    // The same checks as for an edit from a device, so nothing comes in this way that a device
    // would refuse.
    let text = json::parse(&edit.text()).unwrap_or(json::Value::Null);
    match records::read(&text, runtime::sha256)? {
        Ok(edit) if verdict(&edit, &new) == Verdict::Replace => {
            let version = rows.put(&edit, Some(current))?;
            answer(json!({ "version": version, "changed": true }))
        }
        _ => refuse(422, "cannot_change"),
    }
}
