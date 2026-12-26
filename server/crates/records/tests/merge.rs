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
fn keeps_what_was_added_like_the_app() {
    let cases = items(include_str!("../../../../vectors/records.json"), "added");
    assert!(cases.len() > 15);
    for case in cases {
        let title = case.get("title").unwrap().as_text().unwrap();
        let [saved, other] = ["saved", "other"].map(|name| record(case.get(name).unwrap()));
        let stays = case.get("stays").unwrap().as_text() == Some("saved");
        assert_eq!(
            verdict(&other, &saved) != Verdict::Replace,
            stays,
            "{title}"
        );
        // One that claims to be earlier is refused for good. For any other the phone gets the saved one.
        let time = |record: &Record| (record.edited_at.clone(), record.device_id.clone());
        let refused = verdict(&other, &saved) == Verdict::Refuse;
        assert_eq!(refused, stays && time(&other) < time(&saved), "{title}");
    }
}
