//! Many invented cases, with what the Swift rules said about them. The rules here must say the same,
//! to the last digit. The tests `writePainCasesForRust` and `writeLimitCasesForRust` in packages/Core
//! make the files, and `make core-rust` runs both.
mod support;

use std::collections::BTreeSet;
use std::fmt::{Debug, Display};
use std::fs;

use rules::pain::{Change, PainCause};
use rules::{Config, DayLog};
use serde_json::Value;
use support::saved::{before, cause, log, pain, record, run_break, sessions, status, training};
use support::{Object, day, int, list, number, state};

/// Every line of a file that `make core-rust` makes.
fn lines(name: &str) -> Vec<Value> {
    let folder = std::env::var("RUST_CASES").expect("RUST_CASES has the folder of the files");
    let file = fs::read_to_string(format!("{folder}/{name}.jsonl")).unwrap();
    file.lines()
        .map(|line| serde_json::from_str(line).unwrap())
        .collect()
}

/// The answers so far, and the ones that differ.
#[derive(Default)]
struct Answers {
    count: usize,
    wrong: Vec<String>,
}

impl Answers {
    fn compare<T: PartialEq + Debug>(&mut self, place: impl Display, rust: &T, swift: &T) {
        self.count += 1;
        if rust == swift {
            return;
        }
        let (rust, swift) = (format!("{rust:#?}"), format!("{swift:#?}"));
        let lines = rust.lines().zip(swift.lines());
        let shown = lines
            .filter(|(rust, swift)| rust != swift)
            .take(8)
            .map(|(rust, swift)| format!("  Rust {rust}\n  Swift{swift}\n"));
        self.wrong
            .push(format!("{place}:\n{}", shown.collect::<String>()));
    }

    /// The number is there so that a file that was cut short is noticed.
    fn are_the_same(self, count: usize) {
        let Answers {
            count: found,
            wrong,
        } = self;
        assert!(
            wrong.is_empty(),
            "{} of {found} answers differ, such as\n{}",
            wrong.len(),
            wrong[..wrong.len().min(5)].join("\n")
        );
        assert_eq!(found, count);
        println!("{count} answers are the same");
    }
}

#[test]
#[ignore = "needs the file that `make core-rust` makes"]
fn sore_spots() {
    let mut answers = Answers::default();
    let mut causes = BTreeSet::new();
    for line in lines("pain") {
        let case = Object::new(&line);
        let seed = case.get("seed", int);
        let record = case.get("record", record);
        let log = case.get("log", log);
        case.get(
            "questions",
            list(|value| {
                let it = Object::new(value);
                let day = it.get("day", day);
                let config = Config {
                    pain: it.get("pain", pain),
                    training: it.get("training", training),
                };
                let status = it.get("status", status);
                let change = |value: &Value| {
                    let it = Object::new(value);
                    Change {
                        day: it.get("day", support::day),
                        state: it.get("state", state),
                        cause: it.get("cause", cause),
                    }
                };
                (day, config, status, it.get("changes", list(change)))
            }),
        )
        .into_iter()
        .for_each(|(day, config, status, changes)| {
            for cause in changes.iter().map(|it| it.cause).chain([status.cause]) {
                causes.insert(match cause {
                    PainCause::Sign(_) => "Sign".into(),
                    cause => format!("{cause:?}"),
                });
            }
            let mine = (
                record.status(day, &log, &config),
                record.changes(day, &log, &config),
            );
            answers.compare(format!("seed {seed} on {day}"), &mine, &(status, changes));
        });
    }
    answers.are_the_same(4_500);
    // Every rule had its turn.
    assert_eq!(causes.len(), 20, "{causes:?}");
}

#[test]
#[ignore = "needs the file that `make core-rust` makes"]
fn training_logs() {
    let mut answers = Answers::default();
    for line in lines("logs") {
        let case = Object::new(&line);
        let seed = case.get("seed", int);
        let config = case.get("training", training);
        let mut mine = DayLog::new(
            &case.get("sessions", sessions),
            case.maybe("from", day),
            case.get("through", day),
            case.maybe("statedLongestKm", number),
            &config,
        );
        answers.compare(format!("seed {seed}"), &mine, &case.get("first", log));
        // What came in later, some of it for the second time.
        mine.add(&case.get("more", sessions), &config);
        let swift = case.get("log", log);
        answers.compare(format!("seed {seed} with more"), &mine, &swift);
        let running = case.get(
            "running",
            list(|value| {
                let it = Object::new(value);
                let away = it.maybe("break", run_break);
                (it.get("day", day), (it.get("before", before), away))
            }),
        );
        for (day, running) in running {
            let mine = (
                swift.running_before(day, &config),
                swift.run_break(day, &config),
            );
            answers.compare(format!("seed {seed} on {day}"), &mine, &running);
        }
    }
    answers.are_the_same(6 * 1_500);
}
