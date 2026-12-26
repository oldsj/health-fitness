//! An older version of a record as a new edit. It comes from no screen, so nobody is asked whether they
//! mean it. That's why it never takes a stop or a limit away: where it could, it is refused.
use crate::{
    checks::report_key,
    json::{self, Value},
    kinds::{self, Merge},
    merge::merged_body,
    record::Record,
};
use std::collections::BTreeSet;

/// Why a version isn't put back.
#[derive(Debug, PartialEq)]
pub enum NotPutBack {
    /// The record already says the same.
    NoChange,
    /// The record is of a kind that is only added.
    OnlyAdded,
    /// A stop or a limit comes from something that differs, so this could take one away.
    FewerLimits,
}

/// The new edit, made at a time after the current version. Every device takes it like any other.
///
/// A check-in, a sore spot or a day's feel keeps every report of a sign. A sign that was on in the older
/// version and is off now gets a new report, so it is on again. A sore spot that is open stays open,
/// because closing it takes back its signs, and only the user can say that.
pub fn put_back(old: &Record, current: &Record, at: &str) -> Result<Record, NotPutBack> {
    if old.body == current.body {
        return Err(NotPutBack::NoChange);
    }
    let rule = kinds::merge_rule(&old.kind);
    if rule == Some(Merge::AddOnly) {
        return Err(NotPutBack::OnlyAdded);
    }
    let read = |record: &Record| json::parse(record.body.as_deref()?).ok();
    // A deletion takes away everything that the record said.
    let mut body = read(old).ok_or(NotPutBack::FewerLimits)?;
    let now = read(current).unwrap_or_else(|| Value::Object(Vec::new()));
    let fields = body.fields().chain(now.fields()).map(|(name, _)| name);
    let could_loosen = fields
        .collect::<BTreeSet<_>>()
        .into_iter()
        .any(|name| could_loosen(&old.kind, name, body.get(name), now.get(name)));
    if could_loosen {
        return Err(NotPutBack::FewerLimits);
    }
    let mut schema = old.schema;
    if rule == Some(Merge::ByField) {
        say_again(&mut body, &now, at, &old.device_id);
        body = merged_body(&old.kind, body, &now);
        schema = schema.max(current.schema);
    }
    let body = json::canonical(&body);
    if body == current.body {
        return Err(NotPutBack::NoChange);
    }
    Ok(Record {
        schema,
        edited_at: at.into(),
        body,
        ..old.clone()
    })
}

/// Whether the older value of a field could take a stop or a limit away.
///
/// packages/Core works out limits from nearly everything that is saved, and often in both directions: a
/// longer run last week allows more today. So a field comes back only if no limit comes from it, or if
/// the older value is plainly the more careful one. Any field that isn't named here is refused.
fn could_loosen(kind: &str, field: &str, old: Option<&Value>, now: Option<&Value>) -> bool {
    if old == now {
        return false;
    }
    let number = |value: Option<&Value>| match value {
        Some(Value::Number(number)) => Some(*number),
        _ => None,
    };
    let answer = |answer: Option<&Value>| answer.and_then(|answer| answer.get("value")).cloned();
    match (kind, field) {
        // Whatever the older version says, `say_again` and the merge keep the more careful side.
        ("day_feel", "ill" | "emergency")
        | ("pain_check", "signs" | "workout_uuid")
        | ("pain_issue", "signs" | "closing") => false,
        // An answer that is only in the current version stays.
        ("day_feel", "feel") | ("pain_check", "during" | "this_morning") if old.is_none() => false,
        ("day_feel", "feel") => {
            let feels = ["fine", "tired", "ill"];
            let rank = |feel: Option<Value>| {
                let feel = feel?;
                feels
                    .iter()
                    .position(|known| Some(*known) == feel.as_text())
            };
            // Without an answer now, any answer could allow more.
            now.is_none() || rank(answer(old)) < rank(answer(now))
        }
        // More pain can allow more too: a sore spot that is no better than in its first week stops the running,
        // and with more pain in that week it is better. So no other number is plainly the more careful one.
        ("pain_check", "during" | "this_morning") => now.is_none() || answer(old) != answer(now),
        ("pain_issue", "note")
        | ("exercise", "name" | "note" | "archived")
        | ("profile", "distance_unit" | "weight_unit" | "week_pattern") => false,
        // Without one, the app works out its own, which can be higher.
        ("profile", "hr_ceiling") => match (number(old), number(now)) {
            (Some(old), Some(now)) => old > now,
            _ => true,
        },
        ("profile", "lifts_train_legs") => old != Some(&Value::Bool(true)),
        // An accepted risk allows bigger steps.
        ("goal", "risk") => old.is_some(),
        // What to do and when. Today's limits hold whatever the plan says.
        (
            "availability" | "goal" | "gym" | "hand_move" | "issued_plan" | "plan_week"
            | "planned_session",
            _,
        ) => false,
        _ => true,
    }
}

/// Gives what differs from the current version the time of the new edit, because each part merges by its
/// own time.
fn say_again(body: &mut Value, now: &Value, at: &str, device: &str) {
    let word = |name: &str, value: &str| (Some(name.into()), Value::Text(Some(value.into())));
    let stamp = || vec![word("at", at), word("device_id", device)];
    let is_closed = |body: &Value| body.get("closing").is_some_and(|it| it.get("on").is_some());
    let opens_again = is_closed(now) && !is_closed(body);
    let Value::Object(fields) = body else {
        return;
    };
    if opens_again {
        fields.retain(|(name, _)| name.as_deref() != Some("closing"));
        fields.push((Some("closing".into()), Value::Object(stamp())));
    }
    for (name, value) in fields {
        let name = name.as_deref().unwrap_or_default();
        let now = now.get(name);
        match name {
            "feel" | "during" | "this_morning" => {
                let said = value.get("value").cloned();
                if said.as_ref() != now.and_then(|now| now.get("value")) {
                    let said = said.map(|said| (Some("value".into()), said));
                    *value = Value::Object(stamp().into_iter().chain(said).collect());
                }
            }
            "ill" => report_again(value, now, &stamp),
            "signs" | "emergency" => {
                if let Value::Object(signs) = value {
                    for (sign, flag) in signs {
                        let now = now.and_then(|now| now.get(sign.as_deref()?));
                        report_again(flag, now, &stamp);
                    }
                }
            }
            _ => {}
        }
    }
}

/// Reports a sign again if it was on and isn't any more.
fn report_again(
    flag: &mut Value,
    now: Option<&Value>,
    stamp: &impl Fn() -> Vec<(json::Text, Value)>,
) {
    let is_on = |flag: &Value| flag.items().iter().any(|it| it.get("cleared").is_none());
    if !is_on(flag) || now.is_some_and(is_on) {
        return;
    }
    if let Value::List(reports) = flag {
        reports.push(Value::Object(stamp()));
        reports.sort_by(|a, b| report_key(a).cmp(&report_key(b)));
    }
}
