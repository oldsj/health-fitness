//! The exact text of a value. The export and its checksum depend on every byte, and the app writes
//! the same. The expected texts are what `JSON.stringify` gives.
use records::json::{canonical, parse};

fn written(text: &str) -> Option<String> {
    canonical(&parse(text).unwrap())
}

#[test]
fn writes_a_value_like_javascript() {
    let same = [
        "0",
        "-1",
        "9007199254740991",
        "0.1",
        "-12.5",
        "123456.789",
        "0.000001",
        "1e-7",
        "1.25e-7",
        "5e-324",
        "2.2250738585072014e-308",
        "2251799813685249.5",
        r#""é\u001f\n\"\\/""#,
        r#"{"a":[null,true,{}],"b":""}"#,
    ];
    for text in same {
        assert_eq!(written(text).as_deref(), Some(text));
    }
    let changed = [
        ("-0", "0"),
        ("1.0", "1"),
        ("1E3", "1000"),
        ("0.30000000000000004", "0.30000000000000004"),
        ("0.1000000000000000055511151231257827", "0.1"),
        (r#""\u00e9\/\u007f\ud83d\ude00""#, "\"é/\u{7f}😀\""),
        (r#"{ "b" : 1, "a" : 2, "b" : 3 }"#, r#"{"a":2,"b":3}"#),
        // By UTF-16 code unit, where the emoji comes first.
        ("{\"\u{ff21}\":1,\"😀\":2}", "{\"😀\":2,\"\u{ff21}\":1}"),
    ];
    for (text, wanted) in changed {
        assert_eq!(written(text).as_deref(), Some(wanted));
    }
}

#[test]
fn refuses_what_the_app_could_not_read_back() {
    let deep = |levels: usize| format!("{}{}", "[".repeat(levels), "]".repeat(levels));
    assert!(written(&deep(101)).is_some());
    let unreadable = [
        "9007199254740992",
        "-1e300",
        "1e999",
        r#""\ud83d""#,
        r#"{"\ude00":1}"#,
        // Two spellings of one letter.
        r#"{"\u00e9":1,"e\u0301":2}"#,
        &deep(102),
        &deep(1_000_000),
    ];
    for text in unreadable {
        assert_eq!(written(text), None);
    }
    for text in [
        "",
        "01",
        "1.",
        ".5",
        "+1",
        "[1,]",
        "{\"a\"}",
        "\"\n\"",
        "1 2",
        r#""\ud83""#,
        "[[}",
    ] {
        assert!(parse(text).is_err(), "{text}");
    }
    assert!(parse(&"[".repeat(1_000_000)).is_err());
}
