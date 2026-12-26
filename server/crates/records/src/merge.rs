//! What happens when two versions of a record meet, the same as `Record.merged` in packages/Store. If
//! the two differed, the phone and the server would send a record back and forth forever.
use crate::{
    checks::{report_key, text},
    json::{self, Value},
    kinds::{self, Merge},
    record::Record,
};
use std::{cmp::Ordering, collections::BTreeMap};

/// What becomes of a record that comes in when there is another version of it.
#[derive(Debug, PartialEq)]
pub enum Verdict {
    /// It holds everything that counts in the old one.
    Replace,
    /// The old one has something that this one lacks. The phone gets it, merges, and sends the result,
    /// which then holds both.
    Stale,
    /// It would change something that never changes.
    Refuse,
}

pub fn verdict(next: &Record, old: &Record) -> Verdict {
    if merged(next, old).as_ref() != Some(next) {
        return Verdict::Stale;
    }
    let is_added = kinds::merge_rule(&next.kind) == Some(Merge::AddOnly);
    if is_added && !can_be_made_twice(next) && !is_same_edit(next, old) {
        return Verdict::Refuse;
    }
    Verdict::Replace
}

/// Whether two devices can each make this record before they hear of each other. Its ID says so,
/// because the app works that out from the content. Any other ID was drawn at random, once, on one
/// device, so a second version of such a visit, set or answer is nobody's.
fn can_be_made_twice(record: &Record) -> bool {
    match record.kind.as_str() {
        "first_plan" | "notice" | "pick_start" => true,
        // Two devices that both merge the same two lifts. UUID version 8.
        "lift_event" => record.id.as_bytes().get(14) == Some(&b'8'),
        _ => false,
    }
}

/// The same edit, perhaps in an older format.
fn is_same_edit(a: &Record, b: &Record) -> bool {
    order(a, b) == Ordering::Equal
}

/// By time, then device, then content, so that everybody agrees on the order.
fn order(a: &Record, b: &Record) -> Ordering {
    fn key(record: &Record) -> (&str, &str, &str) {
        let body = record.body.as_deref().unwrap_or_default();
        (&record.edited_at, &record.device_id, body)
    }
    key(a).cmp(&key(b))
}

/// Both versions as one. `None` if a body can't be read.
pub fn merged(a: &Record, b: &Record) -> Option<Record> {
    let schema = a.schema.max(b.schema);
    let (earlier, later) = match order(a, b) {
        Ordering::Less => (a, b),
        Ordering::Greater => (b, a),
        Ordering::Equal => {
            let same = a.clone();
            return Some(Record { schema, ..same });
        }
    };
    match (kinds::merge_rule(&a.kind)?, &later.body, &earlier.body) {
        (Merge::AddOnly, ..) => Some(earlier.clone()),
        (Merge::ByField, Some(new), Some(old)) => {
            let (new, old) = (json::parse(new).ok()?, json::parse(old).ok()?);
            Some(Record {
                schema,
                body: Some(json::canonical(&merged_body(&a.kind, new, &old))?),
                ..later.clone()
            })
        }
        _ => Some(later.clone()),
    }
}

/// An older version as a new edit, made at a time after the current version. Every device takes it
/// like any other edit. `None` for a kind that is only added: nothing was ever changed there.
///
/// No edit may drop a report of a sign, so all of them stay. And a sore spot that is open stays open,
/// because closing it takes back its signs, and only the user can say that.
pub fn put_back(old: &Record, current: &Record, at: &str) -> Option<Record> {
    let next = Record {
        edited_at: at.into(),
        ..old.clone()
    };
    match (kinds::merge_rule(&old.kind)?, &old.body, &current.body) {
        (Merge::AddOnly, ..) => None,
        (Merge::ByField, Some(old), Some(current_body)) => {
            let (mut body, current_body) =
                (json::parse(old).ok()?, json::parse(current_body).ok()?);
            answer_again(&mut body, &current_body, at, &next.device_id);
            Some(Record {
                schema: next.schema.max(current.schema),
                body: Some(json::canonical(&merged_body(
                    &next.kind,
                    body,
                    &current_body,
                ))?),
                ..next
            })
        }
        _ => Some(next),
    }
}

/// Gives the answers that differ from the current ones the time of the new edit, because each merges
/// by its own time.
fn answer_again(body: &mut Value, current: &Value, at: &str, device: &str) {
    let word = |name: &str, value: &str| (Some(name.into()), Value::Text(Some(value.into())));
    let stamp = || vec![word("at", at), word("device_id", device)];
    let mut again = Vec::new();
    for name in ["feel", "during", "this_morning"] {
        let value = |body: &Value| body.get(name)?.get("value").cloned();
        if let Some(said) = value(body).filter(|said| Some(said) != value(current).as_ref()) {
            let mut answer = stamp();
            answer.push((Some("value".into()), said));
            again.push((name, answer));
        }
    }
    let is_closed = |body: &Value| body.get("closing").is_some_and(|it| it.get("on").is_some());
    if is_closed(current) && !is_closed(body) {
        again.push(("closing", stamp()));
    }
    if let Value::Object(fields) = body {
        for (name, answer) in again {
            fields.retain(|(field, _)| field.as_deref() != Some(name));
            fields.push((Some(name.into()), Value::Object(answer)));
        }
    }
}

/// How one part of a body merges with the same part of the earlier edit.
type Rule = fn(&Value, &Value) -> Value;

/// The parts with a rule of their own. The rest comes from the later edit.
fn parts(kind: &str) -> &'static [(&'static str, Rule)] {
    match kind {
        "day_feel" => &[
            ("feel", later_answer),
            ("ill", merged_flag),
            ("emergency", merged_signs),
        ],
        "pain_issue" => &[("closing", later_closing), ("signs", merged_signs)],
        "pain_check" => &[
            ("workout_uuid", lower),
            ("during", later_answer),
            ("this_morning", later_answer),
            ("signs", merged_signs),
        ],
        _ => &[],
    }
}

fn merged_body(kind: &str, later: Value, earlier: &Value) -> Value {
    let Value::Object(mut fields) = later else {
        return later;
    };
    for (name, rule) in parts(kind) {
        let Some(old) = earlier.get(name) else {
            continue;
        };
        match fields
            .iter_mut()
            .find(|(field, _)| field.as_deref() == Some(name))
        {
            Some((_, new)) => *new = rule(new, old),
            None => fields.push((Some((*name).into()), old.clone())),
        }
    }
    Value::Object(fields)
}

fn lower(a: &Value, b: &Value) -> Value {
    let is_lower = a.as_text() <= b.as_text();
    if is_lower { a.clone() } else { b.clone() }
}

/// The later one by its own time, then its device, then what it says.
fn later_answer(a: &Value, b: &Value) -> Value {
    let said = |answer: &Value| answer.get("value").and_then(json::canonical);
    let is_b = (report_key(a), said(a)) < (report_key(b), said(b));
    if is_b { b.clone() } else { a.clone() }
}

fn later_closing(a: &Value, b: &Value) -> Value {
    let is_b = (report_key(a), json::canonical(a)) < (report_key(b), json::canonical(b));
    if is_b { b.clone() } else { a.clone() }
}

/// Signs by name.
fn merged_signs(a: &Value, b: &Value) -> Value {
    let mut signs: BTreeMap<_, _> = a
        .fields()
        .map(|(name, flag)| (name, flag.clone()))
        .collect();
    for (name, flag) in b.fields() {
        let both = signs.get(name).map(|known| merged_flag(known, flag));
        signs.insert(name, both.unwrap_or_else(|| flag.clone()));
    }
    let signs = signs.into_iter();
    Value::Object(
        signs
            .map(|(name, flag)| (Some(name.into()), flag))
            .collect(),
    )
}

/// Every report that either has, each once, and taken back if it is in either.
fn merged_flag(a: &Value, b: &Value) -> Value {
    let mut reports = BTreeMap::new();
    for report in a.items().iter().chain(b.items()) {
        let cleared: &mut Option<&Value> = reports.entry(report_key(report)).or_default();
        *cleared = match (*cleared, report.get("cleared")) {
            (Some(one), Some(other)) => Some(stronger(one, other)),
            (one, other) => one.or(other),
        };
    }
    let word = |name: &str, value: &str| (Some(name.into()), Value::Text(Some(value.into())));
    let reports = reports.into_iter().map(|((at, device), cleared)| {
        let mut fields = vec![word("at", at), word("device_id", device)];
        fields.extend(cleared.map(|cleared| (Some("cleared".into()), cleared.clone())));
        Value::Object(fields)
    });
    Value::List(reports.collect())
}

/// Of two ways to take one report back, the one after which the rules are more careful. Of the same
/// kind, the first.
fn stronger<'a>(a: &'a Value, b: &'a Value) -> &'a Value {
    let reasons = ["issue_closed", "mistake", "passed", "doctor"];
    let rank = |cleared| {
        let reason = text(cleared, "reason");
        reasons.iter().position(|known| *known == reason)
    };
    let is_b = (rank(a), text(b, "at"), text(b, "on")) < (rank(b), text(a, "at"), text(a, "on"));
    if is_b { b } else { a }
}
