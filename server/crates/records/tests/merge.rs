//! How two versions of a record meet. The app's tests read the same cases, so both sides agree.
use records::json::{Value, canonical, parse};
use records::{Record, Verdict, merged, put_back, read_line, verdict};

fn items(file: &str, name: &str) -> Vec<Value> {
    parse(file).unwrap().get(name).unwrap().items().to_vec()
}

fn record(value: &Value) -> Record {
    read_line(&canonical(value).unwrap()).unwrap()
}

#[test]
fn merges_like_the_app() {
    let cases = items(include_str!("../../../../vectors/records.json"), "merged");
    assert!(cases.len() > 10);
    for case in cases {
        let title = case.get("title").unwrap().as_text().unwrap();
        let [a, b, both] = ["a", "b", "merged"].map(|name| record(case.get(name).unwrap()));
        assert_eq!(merged(&a, &b).as_ref(), Some(&both), "{title}");
        assert_eq!(merged(&b, &a).as_ref(), Some(&both), "{title}");
        for old in [&a, &b] {
            // What the phone sends after it merged is taken, so sending again comes to an end.
            assert_eq!(verdict(&both, old), Verdict::Replace, "{title}");
            if *old != both {
                assert_eq!(verdict(old, &both), Verdict::Stale, "{title}");
            }
        }
    }
}

#[test]
fn never_changes_what_was_only_added() {
    let file = include_str!("../../../../vectors/store/export-5.json");
    let mut kinds = Vec::new();
    for old in items(file, "records").iter().map(record) {
        if !["answer", "lift_event", "pick", "visit"].contains(&&*old.kind) {
            continue;
        }
        let version = |edited_at: &str| Record {
            edited_at: edited_at.into(),
            device_id: "0c0c0c0c-0000-4000-8000-00000000000f".into(),
            ..old.clone()
        };
        let kind = &old.kind;
        let [earlier, same, later] = ["2026-01-01", &old.edited_at, "2026-12-01"].map(version);
        assert_eq!(verdict(&earlier, &old), Verdict::Refuse, "{kind}");
        assert_eq!(verdict(&same, &old), Verdict::Stale, "{kind}");
        assert_eq!(verdict(&later, &old), Verdict::Stale, "{kind}");
        assert_eq!(put_back(&earlier, &old, "2026-12-02"), None, "{kind}");
        kinds.push(old.kind);
    }
    kinds.dedup();
    assert_eq!(kinds.len(), 4);
}

#[test]
fn puts_a_version_back_as_a_new_edit() {
    let at = "2026-12-01T00:00:00.000Z";
    let mut count = 0;
    for case in items(include_str!("../../../../vectors/records.json"), "merged") {
        let title = case.get("title").unwrap().as_text().unwrap();
        let [old, current] = ["a", "merged"].map(|name| record(case.get(name).unwrap()));
        let Some(back) = put_back(&old, &current, at) else {
            continue;
        };
        count += 1;
        // The server takes it, and so does every device, whichever version that has.
        for known in [&old, &current] {
            assert_eq!(verdict(&back, known), Verdict::Replace, "{title}");
            assert_eq!(merged(known, &back).as_ref(), Some(&back), "{title}");
        }
        assert_eq!(back.edited_at, at);
    }
    assert!(count > 8);
}

#[test]
fn puts_back_an_answer_but_never_takes_a_sign_away() {
    let version = |edited_at: &str, body: &str| Record {
        kind: "pain_issue".into(),
        id: "0c0c0c0c-0000-4000-8000-000000000001".into(),
        schema: 1,
        edited_at: edited_at.into(),
        device_id: "0c0c0c0c-0000-4000-8000-00000000000a".into(),
        body: Some(body.into()),
    };
    let [first, second, now] = [
        "2026-03-01T00:00:00.000Z",
        "2026-03-02T00:00:00.000Z",
        "2026-03-03T00:00:00.000Z",
    ];
    let stamp =
        |at: &str| format!(r#""at":"{at}","device_id":"0c0c0c0c-0000-4000-8000-00000000000a""#);
    let body = |closing: &str, note: &str, signs: &str| {
        format!(r#"{{{closing}"note":"{note}","signs":{{{signs}}}}}"#)
    };
    let sign = format!(r#""swelling":[{{{}}}]"#, stamp(second));
    let closed = |at| format!(r#""closing":{{{},"on":"2026-03-01"}},"#, stamp(at));
    let open = |at| format!(r#""closing":{{{}}},"#, stamp(at));

    // Closed by a later edit: it opens again. The note comes back, and the sign stays.
    let old = version(first, &body("", "old", ""));
    let current = version(second, &body(&closed(second), "new", &sign));
    let back = put_back(&old, &current, now).unwrap();
    assert_eq!(back, version(now, &body(&open(now), "old", &sign)));

    // Opened again by a later edit: it stays open.
    let old = version(first, &body(&closed(first), "old", ""));
    let current = version(second, &body(&open(second), "new", &sign));
    let back = put_back(&old, &current, now).unwrap();
    assert_eq!(back, version(now, &body(&open(second), "old", &sign)));
}
