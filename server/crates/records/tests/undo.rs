//! An older version that comes back as a new edit never takes a stop or a limit away.
use records::json::{Value, canonical, parse};
use records::{NotPutBack, Record, Verdict, merged, put_back, read_line, verdict};

const DEVICE: &str = "0c0c0c0c-0000-4000-8000-00000000000a";
const FIRST: &str = "2026-03-01T00:00:00.000Z";
const SECOND: &str = "2026-03-02T00:00:00.000Z";
const NOW: &str = "2026-03-03T00:00:00.000Z";

fn items(file: &str, name: &str) -> Vec<Value> {
    parse(file).unwrap().get(name).unwrap().items().to_vec()
}

fn record(value: &Value) -> Record {
    read_line(&canonical(value).unwrap()).unwrap()
}

/// Its body as the app would write it, or `None` for a deletion.
fn version(kind: &str, edited_at: &str, body: Option<&str>) -> Record {
    Record {
        kind: kind.into(),
        id: "0c0c0c0c-0000-4000-8000-000000000001".into(),
        schema: 1,
        edited_at: edited_at.into(),
        device_id: DEVICE.into(),
        body: body.map(|body| canonical(&parse(body).unwrap()).unwrap()),
    }
}

/// What comes back for these two bodies.
fn undo(kind: &str, old: Option<&str>, now: Option<&str>) -> Result<Record, NotPutBack> {
    put_back(&version(kind, FIRST, old), &version(kind, SECOND, now), NOW)
}

fn stamp(at: &str) -> String {
    format!(r#""at":"{at}","device_id":"{DEVICE}""#)
}

/// The names of the signs that are on.
fn signs_on(record: &Record) -> Vec<String> {
    let body = parse(record.body.as_deref().unwrap()).unwrap();
    let is_on = |flag: &Value| flag.items().iter().any(|it| it.get("cleared").is_none());
    let named = ["signs", "emergency"]
        .iter()
        .filter_map(|name| body.get(name));
    let named = named
        .flat_map(Value::fields)
        .filter(|(_, flag)| is_on(flag));
    let ill = body.get("ill").is_some_and(is_on).then(|| "ill".into());
    named.map(|(name, _)| name.into()).chain(ill).collect()
}

#[test]
fn every_device_takes_it_and_no_sign_goes_off() {
    let at = "2026-12-01T00:00:00.000Z";
    let mut count = 0;
    for case in items(include_str!("../../../../vectors/records.json"), "merged") {
        let title = case.get("title").unwrap().as_text().unwrap();
        let [a, b, current] = ["a", "b", "merged"].map(|name| record(case.get(name).unwrap()));
        for old in [a, b] {
            let Ok(back) = put_back(&old, &current, at) else {
                continue;
            };
            count += 1;
            for known in [&old, &current] {
                assert_eq!(verdict(&back, known), Verdict::Replace, "{title}");
                assert_eq!(merged(known, &back).as_ref(), Some(&back), "{title}");
                for sign in known.body.iter().flat_map(|_| signs_on(known)) {
                    assert!(signs_on(&back).contains(&sign), "{title}: {sign}");
                }
            }
        }
    }
    assert!(count > 4);
}

#[test]
fn a_sign_that_was_taken_back_is_on_again() {
    let cleared = format!(r#""cleared":{{"at":"{SECOND}","on":"2026-03-02","reason":"mistake"}}"#);
    let (on, off, again) = (
        format!("[{{{}}}]", stamp(FIRST)),
        format!("[{{{},{cleared}}}]", stamp(FIRST)),
        format!("[{{{},{cleared}}},{{{}}}]", stamp(FIRST), stamp(NOW)),
    );
    let bodies = [
        ("pain_issue", r#"{"signs":{"numb":FLAG}}"#),
        ("pain_check", r#"{"signs":{"numb":FLAG}}"#),
        ("day_feel", r#"{"emergency":{"fainted":FLAG}}"#),
        ("day_feel", r#"{"emergency":{},"ill":FLAG}"#),
    ];
    for (kind, body) in bodies {
        let [old, now, back] = [&on, &off, &again].map(|flag| body.replace("FLAG", flag));
        let expected = version(kind, NOW, Some(&back));
        assert_eq!(undo(kind, Some(&old), Some(&now)), Ok(expected), "{kind}");
    }
}

#[test]
fn a_sore_spot_opens_again_but_never_closes() {
    let sign = format!(r#""swelling":[{{{}}}]"#, stamp(SECOND));
    let closed = |at| format!(r#""closing":{{{},"on":"2026-03-01"}},"#, stamp(at));
    let open = |at| format!(r#""closing":{{{}}},"#, stamp(at));
    let body = |closing: &str, note: &str, signs: &str| {
        format!(r#"{{{closing}"note":"{note}","signs":{{{signs}}}}}"#)
    };
    // Each with the closing that comes back. The note does too, and the later sign stays.
    let cases = [
        (String::new(), closed(SECOND), open(NOW)),
        (closed(FIRST), open(SECOND), open(SECOND)),
    ];
    for (old, now, back) in cases {
        let (old, now) = (body(&old, "old", ""), body(&now, "new", &sign));
        let back = version("pain_issue", NOW, Some(&body(&back, "old", &sign)));
        assert_eq!(undo("pain_issue", Some(&old), Some(&now)), Ok(back));
    }
}

#[test]
fn refuses_what_could_take_a_limit_away() {
    let refused = |kind: &str, old: Option<&str>, now: Option<&str>| {
        let result = undo(kind, old, now);
        assert_eq!(
            result,
            Err(NotPutBack::FewerLimits),
            "{kind}: {old:?} for {now:?}"
        );
    };
    // Everything that a sore spot says about itself feeds a limit, except the note.
    let schema = parse(include_str!("../../../../schemas/kinds/pain_issue.1.json")).unwrap();
    let mut count = 0;
    for (field, _) in schema.get("properties").unwrap().fields() {
        if ["note", "signs", "closing"].contains(&field) {
            continue;
        }
        count += 1;
        let body = |value: &str| format!(r#"{{"signs":{{}},"{field}":{value}}}"#);
        refused("pain_issue", Some(&body("1")), Some(&body("2")));
        refused("pain_issue", Some(&body("2")), Some(&body("1")));
        refused("pain_issue", Some(r#"{"signs":{}}"#), Some(&body("1")));
    }
    assert!(count > 10);

    // A deletion, whatever it was.
    refused("workout", None, Some(r#"{"km":5}"#));
    refused("pain_issue", None, Some(r#"{"signs":{}}"#));
    refused("availability", None, Some(r#"{"minutes":30}"#));

    // An answer that was more careful.
    let answer =
        |name: &str, value: &str, at| format!(r#"{{"{name}":{{{},"value":{value}}}}}"#, stamp(at));
    let pain = |value, at| answer("during", value, at);
    refused(
        "pain_check",
        Some(&pain("2", FIRST)),
        Some(&pain("6", SECOND)),
    );
    // Nor one with more pain: if it hurt more at first, a sore spot that got no better looks better.
    let morning = |value, at| answer("this_morning", value, at);
    for (old, now) in [
        (pain("6", FIRST), pain("2", SECOND)),
        (morning("4", FIRST), morning("3", SECOND)),
        (morning("3", FIRST), morning("4", SECOND)),
    ] {
        refused("pain_check", Some(&old), Some(&now));
    }
    let feel = |value, at| answer("feel", value, at);
    let (fine, tired) = (feel(r#""fine""#, FIRST), feel(r#""tired""#, SECOND));
    refused("day_feel", Some(&fine), Some(&tired));

    refused("workout", Some(r#"{"km":5}"#), Some(r#"{"km":8}"#));
    refused(
        "exercise",
        Some(r#"{"rules":{}}"#),
        Some(r#"{"rules":{"a":1}}"#),
    );
    refused(
        "profile",
        Some(r#"{"hr_ceiling":160}"#),
        Some(r#"{"hr_ceiling":140}"#),
    );
    refused("profile", Some("{}"), Some(r#"{"hr_ceiling":140}"#));
    refused(
        "goal",
        Some(r#"{"km":21,"risk":{"at":1}}"#),
        Some(r#"{"km":21}"#),
    );
}

#[test]
fn says_when_there_is_nothing_to_put_back() {
    let unchanged = |kind: &str, old: Option<&str>, now: Option<&str>| {
        assert_eq!(undo(kind, old, now), Err(NotPutBack::NoChange), "{kind}");
    };
    unchanged("availability", None, None);
    unchanged(
        "availability",
        Some(r#"{"minutes":30}"#),
        Some(r#"{"minutes":30}"#),
    );
    // The same number at another time isn't another answer. The later one stays.
    let pain = |at| format!(r#"{{"during":{{{},"value":4}}}}"#, stamp(at));
    unchanged("pain_check", Some(&pain(FIRST)), Some(&pain(SECOND)));
    // The current version only has a sign more, and that stays.
    let sign = format!(r#"{{"signs":{{"numb":[{{{}}}]}}}}"#, stamp(SECOND));
    unchanged("pain_check", Some(r#"{"signs":{}}"#), Some(&sign));

    let visit = undo(
        "visit",
        Some(r#"{"result":"ok"}"#),
        Some(r#"{"result":"no"}"#),
    );
    assert_eq!(visit, Err(NotPutBack::OnlyAdded));
}
