//! What is closed has no way into an answer. Every question is asked twice: once with everything there, and once
//! with only what may be seen. The answers have to be the same.
use super::world::{DEVICE, World, clock, every_way, exported, id, output, questions};
use crate::{MAX_BYTES, Shared, TOOLS, listed::LISTED, open::Group, open::Open, propose};
use serde_json::{Value, json};

const TODAY: &str = "2026-03-04";
const MARK: &str = "zqx";

/// Every kind of record with every field, and picks that hold a reason of each group.
fn world() -> World {
    let mut world = exported();
    world.0.retain(|record| record.kind != "pick");
    let mut output_today = output("2");
    let race = output("9");
    output_today["goal"] = race["goal"].clone();
    output_today["goal"]["verdict"] = json!("on_hold");
    output_today["pain"] = output("5")["pain"].clone();
    output_today["pain"][0]["issueID"] = json!(id(3));
    let reasons = json!([
        {"ill": {}}, {"emergency": {"_0": ["chest_pain"], "isCleared": false}}, {"noCheckIn": {"issueID": id(3)}},
        {"soreSpot": {"issueID": id(3), "area": "knee", "state": "worse", "cause": MARK}}, {"nothingSaysFine": {}},
        {"recoveryForLevel": {"_0": "recoveryLow", "_1": "relaxed"}},
        {"caution": {"points": 98, "_1": [{"soreSpot": {}}, {"recovery": {"_0": "sleptShort"}}, {"tired": {}}]}},
    ]);
    output_today["rulesFired"][0]["reasons"] = reasons;
    let missing = json!([{"painCheckIn": {"issueID": id(3)}}, {"feel": {}}, {"hoursAsleep": {}}, {"training": {}}]);
    output_today["missing"] = missing;
    world.pick(2, output_today, 420, DEVICE);
    world.pick(901, output("5"), 420, DEVICE);
    world.pick(902, race, 420, DEVICE);
    world.add_saved("sore_and_ill");
    for (number, (day, feel)) in [("2026-03-01", "tired"), ("2026-03-02", "fine")]
        .into_iter()
        .enumerate()
    {
        let body = json!({"day": day, "emergency": {}, "feel": {"value": feel}});
        world.add("day_feel", id(920 + number), body);
    }
    for (number, day) in ["2026-03-01", "2026-03-02", "2026-03-03", TODAY]
        .into_iter()
        .enumerate()
    {
        world.run(910 + number, day, 5.0 + number as f64, 31.0);
    }
    // All of it was said before the picks, so that they stand.
    let records = world.0.iter_mut();
    records.for_each(|record| said_before(&mut record.body));
    world
}

fn said_before(value: &mut Value) {
    if value.get("device_id").is_some() {
        value["device_id"] = DEVICE.into();
        value["at"] = clock("2026-03-01", 360).into();
    }
    match value {
        Value::Object(fields) => fields.values_mut().for_each(said_before),
        Value::Array(items) => items.iter_mut().for_each(said_before),
        _ => {}
    }
}

/// Only what may be seen. A closed reason stays as one that nobody knows, because it is said that there is one.
fn seen(open: &Open, value: &Value, shared: Shared) -> Option<Value> {
    let named =
        |name: &str, open: &Open| Some((name.to_string(), seen(open, value.get(name)?, shared)?));
    match open {
        Open::Never => None,
        Open::With(group, open) => shared.has(*group).then(|| seen(open, value, shared))?,
        Open::Fields(fields) => {
            let fields = fields.iter().filter_map(|(name, open)| named(name, open));
            Some(Value::Object(fields.collect()))
        }
        Open::Cases(cases) => {
            let case = cases.iter().find_map(|(name, open)| named(name, open))?;
            Some(Value::Object([case].into_iter().collect()))
        }
        Open::Tagged(tag, cases) => {
            let (_, open) = cases.iter().find(|(name, _)| value[tag] == **name)?;
            let mut inside = seen(open, value, shared)?;
            inside[tag] = value[tag].clone();
            Some(inside)
        }
        Open::List(open) => {
            let items = value.as_array()?.iter();
            let unknown = || json!({"neverHeardOf": {}});
            Some(
                items
                    .map(|item| seen(open, item, shared).unwrap_or_else(unknown))
                    .collect(),
            )
        }
        Open::Either(all) => all.iter().find_map(|open| seen(open, value, shared)),
        Open::Word(words) => words
            .iter()
            .any(|word| value == word)
            .then(|| value.clone()),
        _ => Some(value.clone()),
    }
}

/// When and where each answer in a record was given.
fn stamps(value: &Value, said: &mut Vec<Value>) {
    if let Some(device) = value.get("device_id") {
        said.push(json!({"at": value["at"], "device_id": device}));
    }
    let inside = value.as_object().into_iter().flat_map(|all| all.values());
    let inside = inside.chain(value.as_array().into_iter().flatten());
    inside.for_each(|inside| stamps(inside, said));
}

/// The same record with a mark in every closed field that it doesn't have.
fn marked(open: &Open, value: &mut Value) {
    match open {
        Open::With(_, open) => marked(open, value),
        Open::Fields(fields) => {
            let Some(object) = value.as_object_mut() else {
                return;
            };
            for (name, open) in *fields {
                match (open, object.get_mut(*name)) {
                    (Open::Never, None) => drop(object.insert((*name).into(), MARK.into())),
                    (open, Some(inside)) => marked(open, inside),
                    _ => {}
                }
            }
        }
        Open::Cases(cases) => {
            for (name, open) in *cases {
                value
                    .get_mut(name)
                    .into_iter()
                    .for_each(|inside| marked(open, inside));
            }
        }
        Open::Tagged(tag, cases) => {
            let case = cases.iter().find(|(name, _)| value[tag] == **name);
            case.into_iter().for_each(|(_, open)| marked(open, value));
        }
        Open::List(open) => {
            let items = value.as_array_mut().into_iter().flatten();
            items.for_each(|item| marked(open, item));
        }
        Open::Typed => *value = format!("{MARK} {}", value.as_str().unwrap_or_default()).into(),
        _ => {}
    }
}

#[test]
fn nothing_closed_reaches_an_answer() {
    nothing_closed_of(world());
    // The same when the pick may not stand anymore.
    let mut later = world();
    later.say("pain_check", TODAY, 500, DEVICE);
    nothing_closed_of(later);
    // And when the suggestion was used, and the app says why it changed a day.
    let mut used = world();
    let of_kind = |kind: &str| used.0.iter().position(|record| record.kind == kind);
    let proposal = of_kind(propose::KIND).unwrap();
    let answer = of_kind(propose::ANSWER_KIND).unwrap();
    used.0[answer].id = used.0[proposal].body["proposal_id"]
        .as_str()
        .unwrap()
        .into();
    nothing_closed_of(used);
}

/// A suggestion is closed as a record, but `week` tells Claude its days again and what became of them. So this is
/// one of those without all that it must not tell.
fn told_of_a_suggestion(kind: &str, body: &Value, shared: Shared) -> Option<Value> {
    let mut told = body.clone();
    let fields = told.as_object_mut()?;
    match kind {
        propose::KIND => {
            fields.remove("says");
            fields.get_mut("made_from")?.as_object_mut()?.remove("days");
        }
        propose::ANSWER_KIND => {
            let days = fields.get_mut("days").and_then(Value::as_array_mut);
            for day in days.into_iter().flatten() {
                let is_open = |group: &Group| shared.has(*group) && day["group"] == group.name();
                if !Group::ALL.iter().any(is_open) {
                    day.as_object_mut()?.remove("group");
                }
            }
        }
        _ => return None,
    }
    Some(told)
}

fn nothing_closed_of(mut whole: World) {
    for record in &mut whole.0 {
        if record.kind == propose::KIND {
            record.body["says"] = MARK.into();
        }
        let (_, open) = LISTED
            .iter()
            .find(|(kind, _)| *kind == record.kind)
            .unwrap();
        marked(open, &mut record.body);
        record.body["neverHeardOf"] = MARK.into();
    }
    // Our own squat, so that there is a name to ask for. The person calls it something else.
    let squat = "11f7ca7a-0000-4000-8000-000000000001";
    for record in &mut whole.0 {
        let renamed = |text: &str| text.replace("0c0c0c0c-0000-4000-8001-000000000001", squat);
        record.id = renamed(&record.id);
        record.body = serde_json::from_str(&renamed(&record.body.to_string())).unwrap();
    }
    for shared in every_way() {
        let mut open_only = whole.clone();
        for record in &mut open_only.0 {
            if let Some(told) = told_of_a_suggestion(&record.kind, &record.body, shared) {
                record.body = told;
                continue;
            }
            let (_, open) = LISTED
                .iter()
                .find(|(kind, _)| *kind == record.kind)
                .unwrap();
            // That something was said, and when and where, may count. What it was may not.
            let mut said = Vec::new();
            stamps(&record.body, &mut said);
            record.body = seen(open, &record.body, shared).unwrap_or(json!({}));
            record.body["neverHeardOf"] = said.into();
        }
        for (tool, input) in questions("asked") {
            let answer = whole.ask_as(shared, &tool, TODAY, input.clone()).unwrap();
            let without = open_only
                .ask_as(shared, &tool, TODAY, input.clone())
                .unwrap();
            assert_eq!(answer, without, "{tool} {input} {shared:?}");
            let text = answer.to_string();
            assert!(text.len() <= MAX_BYTES);
            if !shared.pain_and_illness {
                for feeling in ["tired", "fine", "being ill", "\"feels\"", "felt"] {
                    assert!(
                        !text.contains(feeling),
                        "{tool} {input} says {feeling}: {text}"
                    );
                }
            }
            // IDs, times and typed names are there both times, so look for them.
            for closed in [
                MARK,
                "0c0c0c0c",
                "11f7ca7a",
                "00:00",
                ".000Z",
                "T06",
                "com.example",
            ] {
                assert!(
                    !text.contains(closed),
                    "{tool} {input} says {closed}: {text}"
                );
            }
        }
    }
}

/// A closed reason, a new one, and one of another closed group all sound the same.
#[test]
fn a_closed_reason_does_not_say_which() {
    let with = |reasons: Value| {
        let mut world = World::default();
        let mut output = output("2");
        output["rulesFired"][0]["reasons"] = reasons;
        world.pick(1, output, 420, DEVICE);
        world
            .ask_as(Shared::default(), "today", TODAY, json!({}))
            .unwrap()
    };
    let ill = with(json!([{"ill": {}}]));
    assert!(ill["limit"].is_string());
    assert!(ill.get("because").is_none() && ill.get("decided_by").is_none());
    assert_eq!(
        ill,
        with(json!([{"soreSpot": {"area": "knee", "state": "stop"}}]))
    );
    assert_eq!(ill, with(json!([{"nothingSaysFine": {}}])));
    assert_eq!(ill, with(json!([{"neverHeardOf": {}}])));
    let signs = json!([{"caution": {"points": 2, "_1": [{"tired": {}}]}}]);
    assert_eq!(ill, with(signs));
    let time = json!([{"shortOfTime": {"minutes": 25, "needed": 40}}]);
    assert_eq!(ill, with(time));
}

/// The questions above are only a proof if the answers say something.
#[test]
fn what_is_shared_does_reach_an_answer() {
    let world = world();
    let said = |tool, input| world.ask(tool, TODAY, input).to_string();
    let today = said("today", json!({}));
    for word in [
        "knee",
        "worse",
        "being ill",
        "a warning sign",
        "a short night",
        "feels tired",
        "nobody said they feel fine",
        "recovery_score_of_100",
        "check-in",
    ] {
        assert!(today.contains(word), "{word}: {today}");
    }
    let spots = said("sore_spots", json!({}));
    for word in [
        "knee",
        "left",
        "the_app_said",
        "worse",
        "pain_during_training",
        "reported_on_the_watch_on",
        "OK",
    ] {
        assert!(spots.contains(word), "{word}: {spots}");
    }
    let before = said("before", json!({"of": "runs"}));
    assert!(
        before.contains(r#""tired":1"#) && before.contains(r#""felt":"fine""#),
        "{before}"
    );
    assert!(said("goal", json!({})).contains("on hold because of a sore spot"));
    assert!(said("runs", json!({})).contains("average_heart_rate"));
    assert!(said("nights", json!({})).contains("sleeping_heart_rate"));
    assert!(said("lifts", json!({})).contains("Squat"));
    assert_eq!(TOOLS.len(), 9);
}
