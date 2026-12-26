//! How two versions of a record meet. The app's tests read the same cases, so both sides agree.
use records::json::{Value, canonical, parse};
use records::{Record, Verdict, merged, read_line, verdict};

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
        kinds.push(old.kind);
    }
    kinds.dedup();
    assert_eq!(kinds.len(), 4);
}
