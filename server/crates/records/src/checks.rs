//! What the app checks in a record beyond its schema. It refuses a whole file over one of these, so
//! the server doesn't take such a record either. `vectors/records.json` has a case for each.
use crate::json::Value;

/// The runtime has its own, so this crate doesn't bring one.
pub type Sha256 = fn(&[u8]) -> Vec<u8>;

/// Where a record that fits its schema breaks one of these rules, as a JSON pointer.
pub fn wrong(record: &Value, body: &Value, sha256: Sha256) -> Option<String> {
    let kind = text(record, "kind");
    let flags = flags(kind, body);
    if let Some((at, _)) = flags.iter().find(|(_, flag)| !is_rising(flag, report_key)) {
        return Some(format!("#/body/{at}"));
    }
    if let Some(at) = wrong_part(kind, body) {
        return Some(format!("#/body/{at}"));
    }
    if fixed_id(kind, body, sha256).is_some_and(|id| id != text(record, "id")) {
        return Some("#/id".into());
    }
    if last_edit(kind, body, &flags).is_some_and(|last| last > text(record, "edited_at")) {
        return Some("#/edited_at".into());
    }
    None
}

pub fn text<'a>(value: &'a Value, name: &str) -> &'a str {
    value.get(name).and_then(Value::as_text).unwrap_or_default()
}

/// Two copies of one report have the same time and device.
pub fn report_key(report: &Value) -> (&str, &str) {
    (text(report, "at"), text(report, "device_id"))
}

/// Whether each item comes after the one before it, so none is there twice.
fn is_rising<'a, Key: Ord>(items: &'a [Value], key: fn(&'a Value) -> Key) -> bool {
    items.is_sorted_by(|a, b| key(a) < key(b))
}

/// What stays on until it is taken back, each with its place in the body: a list of reports.
fn flags<'a>(kind: &str, body: &'a Value) -> Vec<(String, &'a [Value])> {
    let (one, named) = match kind {
        "day_feel" => ("ill", "emergency"),
        "pain_issue" | "pain_check" => ("", "signs"),
        _ => return Vec::new(),
    };
    let one = body.get(one).map(|flag| (one.into(), flag.items()));
    let named = body.get(named).into_iter().flat_map(|signs| {
        signs
            .fields()
            .map(move |(name, flag)| (format!("{named}/{name}"), flag.items()))
    });
    one.into_iter().chain(named).collect()
}

/// The latest edit inside the body, which its record can't be older than.
fn last_edit<'a>(kind: &str, body: &'a Value, flags: &[(String, &'a [Value])]) -> Option<&'a str> {
    let stamped: &[_] = match kind {
        "day_feel" => &["feel"],
        "pain_issue" => &["closing"],
        "pain_check" => &["during", "this_morning"],
        _ => &[],
    };
    let stamped = stamped.iter().filter_map(|name| body.get(name));
    let reports = flags.iter().flat_map(|(_, flag)| *flag);
    let cleared = reports.clone().filter_map(|report| report.get("cleared"));
    let all = stamped.chain(reports).chain(cleared);
    all.map(|part| text(part, "at")).max()
}

/// The ID that a kind with one record per day, week, issue or the like must have. The same parts give
/// the same ID on every device, see `RecordID.made` in packages/Store.
fn fixed_id(kind: &str, body: &Value, sha256: Sha256) -> Option<String> {
    let fields: &[_] = match kind {
        "profile" => &[],
        "availability" => &["date"],
        "plan_week" | "first_plan" => &["week_start"],
        "hand_move" => &["planned_session_id"],
        // Without a subject, that part is empty.
        "notice" => &["key", "subject_id"],
        "daily_metric" | "day_feel" => &["day"],
        "pick_start" => &["pick_id"],
        "run_effort" => &["workout_uuid"],
        "health_day" => &["kind", "day"],
        // One that was typed has an ID of its own.
        "result" if body.get("source").is_some() => &["source", "source_key"],
        // After a session it can't be checked: it can be made before the workout is known.
        "pain_check" if text(body, "moment") == "morning" => &["issue_id", "moment", "day"],
        _ => return None,
    };
    let parts = fields.iter().map(|name| text(body, name));
    let named = std::iter::once(kind)
        .chain(parts)
        .map(|part| format!("{}:{part}", part.len()));
    let hash = sha256(named.collect::<String>().as_bytes());
    let mut id = String::new();
    for (i, byte) in hash.into_iter().take(16).enumerate() {
        if matches!(i, 4 | 6 | 8 | 10) {
            id.push('-');
        }
        let byte = match i {
            6 => byte & 0x0f | 0x80, // UUID version 8: made by the app's own rule
            8 => byte & 0x3f | 0x80,
            _ => byte,
        };
        id += &format!("{byte:02x}");
    }
    Some(id)
}

/// The place of a list that isn't in order, a range that doesn't go up, or something there twice.
fn wrong_part(kind: &str, body: &Value) -> Option<String> {
    let as_text = |item| Value::as_text(item).unwrap_or_default();
    match kind {
        "plan_week" => {
            let sessions = body.get("session_ids")?.items();
            (!is_rising(sessions, as_text)).then(|| "session_ids".into())
        }
        "health_day" if is_weight(text(body, "kind")) => Some("kind".into()),
        // A second lock, for a kind that the list below doesn't have yet.
        "health_day" => text(body, "unit")
            .eq_ignore_ascii_case("kg")
            .then(|| "unit".into()),
        "run_effort" => {
            let efforts = body.get("efforts")?.items();
            (!is_rising(efforts, |effort| text(effort, "what"))).then(|| "efforts".into())
        }
        "exercise" => Some(format!("rules/{}", wrong_rules(body.get("rules")?)?)),
        "routine_version" => first(body, "workouts", |workout| {
            first(workout, "slots", wrong_slot)
        }),
        "lift_event" if text(body, "kind") == "started" => {
            Some(format!("payload/{}", wrong_start(body.get("payload")?)?))
        }
        _ => None,
    }
}

/// The body weight, and what gives it away, alone or together with something else that comes here. It goes to no
/// server: `HealthDay.isWeight` in packages/Store has the same names, and `docs/health.md` says why.
fn is_weight(kind: &str) -> bool {
    let names = [
        "BodyMass",
        "BodyMassIndex",
        "LeanBodyMass",
        "BodyFatPercentage",
        "WaistCircumference",
        "HipCircumference",
        "BasalEnergyBurned",
        "ActiveEnergyBurned",
        "PhysicalEffort",
        "RunningPower",
    ];
    names.iter().any(|name| kind.eq_ignore_ascii_case(name))
}

/// The place in the first item of a list that has something wrong in it.
fn first(value: &Value, name: &str, wrong: impl Fn(&Value) -> Option<String>) -> Option<String> {
    let mut items = value.get(name)?.items().iter().enumerate();
    items.find_map(|(i, item)| Some(format!("{name}/{i}/{}", wrong(item)?)))
}

fn wrong_rules(rules: &Value) -> Option<String> {
    let lists = ["main_muscles", "helper_muscles"];
    let wrong = lists.into_iter().find(|name| {
        let muscles = rules.get(name).map(Value::items).unwrap_or_default();
        !is_rising(muscles, |muscle| muscle.as_text().unwrap_or_default())
    });
    wrong.map(Into::into)
}

fn wrong_slot(slot: &Value) -> Option<String> {
    let falls = |target: &Value| {
        let number = |name| target.get(name).and_then(Value::as_count);
        number("high").is_some_and(|high| Some(high) <= number("low"))
    };
    if falls(slot.get("target")?) {
        return Some("target/high".into());
    }
    let backoffs = slot.get("scheme")?.get("target")?;
    falls(backoffs).then(|| "scheme/target/high".into())
}

fn wrong_start(start: &Value) -> Option<String> {
    let exercises = start.get("exercises")?.items();
    let is_twice = |items: Vec<&Value>| {
        let mut ids: Vec<_> = items.iter().map(|item| text(item, "id")).collect();
        ids.sort_unstable();
        ids.windows(2).any(|pair| pair.first() == pair.last())
    };
    let sets = exercises.iter().filter_map(|exercise| exercise.get("sets"));
    if is_twice(exercises.iter().collect()) || is_twice(sets.flat_map(Value::items).collect()) {
        return Some("exercises".into());
    }
    first(start, "exercises", |exercise| {
        let rules = exercise.get("rules").and_then(wrong_rules);
        let slot = exercise.get("slot").and_then(wrong_slot);
        rules
            .map(|at| format!("rules/{at}"))
            .or(slot.map(|at| format!("slot/{at}")))
    })
}
