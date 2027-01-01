//! Many invented cases, with what the Swift rules said about them. The rules here must say the same,
//! to the last digit. The tests `writePainCasesForRust` and `writeLimitCasesForRust` in packages/Core
//! make the files, and `make core-rust` runs both.
mod support;

use std::collections::{BTreeMap, BTreeSet};
use std::fmt::{Debug, Display};
use std::fs;

use rules::pain::{Change, PainCause};
use rules::{
    Config, DailyInput, DailyRules, DayLog, DaysAhead, FiredRule, Limits, RuleId, RuleReason,
    RunKind, WeekCheck, Workout, WorkoutKind,
};
use serde_json::Value;
use support::gate;
use support::saved::{
    before, cause, caution, distance, earlier_plan, limits, log, pain, plan, record, recovery,
    rules, run_break, session, sessions, status, training, week, week_rule, wellbeing, workout,
};
use support::week::Fits;
use support::{Object, day, int, list, number, state, text, yes};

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
    fn are_the_same(self, least: usize) {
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
        assert!(found >= least, "only {found} answers");
        println!("{found} answers are the same");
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
                    ..Config::default()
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
    // Runs that nobody can run.
    let mut too_fast = 0;
    for line in lines("logs") {
        let case = Object::new(&line);
        let seed = case.get("seed", int);
        let config = case.get("training", training);
        let first = case.get("sessions", sessions);
        let is_too_fast = |it: &&rules::Run| it.minutes > 0.0 && it.minutes < it.km * 2.5;
        too_fast += first.runs.iter().filter(is_too_fast).count();
        let mut mine = DayLog::new(
            &first,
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
    assert!(too_fast > 100, "only {too_fast}");
}

/// Two ways to work out the same distance can differ by less than this, for the rules in Swift too.
const NO_KM: f64 = 1e-6;

/// What the proved gate let through, next to what the rules of Swift allow.
#[derive(Default, Debug)]
struct GateAnswers {
    /// Runs with a distance that the rules allow, races and race days left out, and how many of them got
    /// through, some of them shorter.
    asked: usize,
    passed: usize,
    /// Days on which it lets no run go as far as the rules do.
    stricter: usize,
    weeks: usize,
    /// It let something through that the rules don't.
    wrong: Vec<String>,
}

fn with_heavy_legs(mut workout: Workout) -> Workout {
    if let WorkoutKind::Lift(Some(lift)) = &mut workout.kind {
        (lift.has_light_legs, lift.most_sets) = (false, None);
    }
    workout
}

#[test]
#[ignore = "needs the file that `make core-rust` makes"]
fn days() {
    let mut answers = Answers::default();
    let mut gate_answers = GateAnswers::default();
    // How often each rule had its turn.
    let mut fired = BTreeMap::new();
    let mut broken_rules = BTreeMap::new();
    let mut fits = Fits::default();
    let mut questions = 0;
    for line in lines("limits") {
        let case = Object::new(&line);
        let place = case.get("place", text);
        let log = case.get("log", log);
        let pain_records = case.get("pain", list(record));
        let wellbeing = case.get("wellbeing", list(wellbeing));
        for question in case.get("questions", list(Value::clone)) {
            let it = Object::new(&question);
            let config = Config {
                pain: it.get("pain", pain),
                training: it.get("training", training),
                caution: it.get("caution", caution),
                plan: it.get("plan", plan),
            };
            let input = DailyInput {
                day: it.get("day", day),
                log: log.clone(),
                wellbeing: wellbeing.clone(),
                pain: pain_records.clone(),
                has_new_sore_spot: it.get("hasNewSoreSpot", yes),
                planned_km: it.get("plannedKm", number),
                planned_load: it.get("plannedLoad", number),
                recovery: it.maybe("recovery", recovery),
                is_race_day: it.get("isRaceDay", yes),
                is_done: it.get("isDone", yes),
                risk_accepted: it.get("riskAccepted", yes),
                days_to_race: it.maybe("daysToRace", int),
                minutes_available: it.maybe("minutesAvailable", int),
                minutes_needed: it.maybe("minutesNeeded", int),
                days_since_derived: it.get("daysSinceDerived", int),
            };
            let place = format!("{place} on {}", input.day);
            for (rust, swift) in it.get("distances", list(distance)) {
                answers.compare(&place, &rust, &swift);
            }
            let swift = it.get("rules", rules);
            for reason in swift.fired.iter().flat_map(|it| &it.reasons) {
                let name = format!("{reason:?}");
                let name = name.split([' ', '(']).next().unwrap_or_default().to_owned();
                *fired.entry(name).or_insert(0) += 1;
            }
            let is_clot = |it: &FiredRule| {
                it.rule == RuleId::Emergency
                    && it
                        .reasons
                        .iter()
                        .any(|it| matches!(it, RuleReason::SoreSpot { .. }))
            };
            if swift.fired.iter().any(is_clot) {
                *fired.entry("a possible blood clot".into()).or_insert(0) += 1;
            }
            if swift.first_run_km.is_some() {
                *fired.entry("a short first run".into()).or_insert(0) += 1;
            }
            let mut mine = DailyRules::new(&input, &config);
            answers.compare(&place, &mine, &swift);

            mine.set_week(it.get("weekKm", number), it.get("leastKm", number));
            let swift = it.get("rulesInWeek", rules);
            answers.compare(format!("{place} in its week"), &mine, &swift);

            // The days after it, each as if the ones before it had been done as planned.
            let ahead = it.get("ahead", Value::clone);
            let ahead = Object::new(&ahead);
            let mut mine = DaysAhead::new(&swift, &input, &config);
            let week = it.get("plan", week);
            let mut check = WeekCheck::new(&swift, &input, &config, &week);
            // Some cases ask about a day before the last one that has something. Then Swift passes over what
            // is after it, and no app ever asks that.
            let is_now = log.days.last().is_none_or(|it| it.day <= input.day);
            for day_ahead in ahead.get("days", list(Value::clone)) {
                let it = Object::new(&day_ahead);
                let day = it.get("day", day);
                let (rust, swift) = (mine.limits(day), it.get("limits", limits));
                answers.compare(format!("{place}, planning {day}"), &rust, &swift);
                let workouts = it.get("workouts", list(workout));
                for workout in &workouts {
                    mine.add(workout, day);
                }

                // The rules of the week. There Swift takes every lift as heavy on the legs.
                let workouts: Vec<Workout> = workouts.into_iter().map(with_heavy_legs).collect();
                let is_too_soon = |it: &Workout| match it.kind {
                    WorkoutKind::Run(kind, _) => !check.too_soon(&swift, kind, day).is_empty(),
                    _ => false,
                };
                let is_too_soon = workouts.iter().any(is_too_soon);
                let (mut broken, mut is_daily) = (vec![], false);
                for rule in it.get("broken", list(week_rule)) {
                    is_daily |= rule.is_none();
                    broken.extend(rule);
                }
                for rule in &broken {
                    *broken_rules.entry(Some(*rule)).or_insert(0) += 1;
                }
                if is_daily {
                    *broken_rules.entry(None).or_insert(0) += 1;
                }
                // Today has limits of its own.
                let is_daily = if day == input.day {
                    is_too_soon
                } else {
                    is_daily
                };
                let mine = (check.broken_rules(day, &workouts), is_too_soon);
                if is_now {
                    answers.compare(
                        format!("{place}, the week on {day}"),
                        &mine,
                        &(broken, is_daily),
                    );
                }
                check.add(day, &workouts);
            }
            if let Some(swift) = it.maybe("session", session) {
                let usual_pace = input.log.usual_pace(input.day);
                answers.compare(
                    format!("{place}, the usual pace"),
                    &usual_pace,
                    &swift.usual_pace,
                );
                let mine = swift.paces.run_length(&swift.blocks, usual_pace, input.day);
                let wanted = swift.usual_pace.map(|_| swift.km);
                // Swift has the powers of its system, which may differ in the last digits.
                let is_same = match (mine.km, wanted) {
                    (Some(mine), Some(swift)) => (mine - swift).abs() <= 1e-12 * swift,
                    (mine, swift) => mine == swift,
                };
                let shown = if is_same { wanted } else { mine.km };
                answers.compare(format!("{place}, a session"), &shown, &wanted);
            }
            // A third of them, or it takes as long as all the rest.
            if questions % 3 == 0 {
                fits.check(&place, &swift, &input, &config, &week);
            }
            questions += 1;
            let mut with_plan = mine.log().clone();
            // Swift writes down only what the plan changed.
            with_plan.forget_before(input.day);
            let place_of_log = format!("{place}, the log with the plan");
            answers.compare(
                place_of_log,
                &with_plan,
                &ahead.get("log", support::saved::log),
            );

            let today = gate::today(&input, &swift, &config);
            for asked in it.get("workouts", list(Value::clone)) {
                let it = Object::new(&asked);
                let workout = it.get("workout", workout);
                let mine = (
                    swift.limits.allows(&workout, false),
                    swift.by_hand.allows(&workout, true),
                    list(|earlier| workout.is_more_than(&earlier_plan(earlier)))(&asked["earlier"]),
                );
                let is_more = it.get("isMore", list(yes));
                it.skip(&["earlier"]);
                let is_allowed = it.get("isAllowed", yes);
                let answer = (is_allowed, it.get("isAllowedByHand", yes), is_more);
                answers.compare(format!("{place} {workout:?}"), &mine, &answer);

                let has_length = match &workout.kind {
                    WorkoutKind::Run(kind, Some(run)) => *kind != RunKind::Race && run.km >= 0.001,
                    _ => false,
                };
                let is_ordinary = is_allowed && has_length && !input.is_race_day;
                gate_answers.asked += usize::from(is_ordinary);
                if let Some(passed) = gate::passed(&workout, &today) {
                    // Whatever else is wrong with it isn't about its length.
                    let limits = Limits {
                        max_minutes: None,
                        no_hills: false,
                        is_run_walk: false,
                        ..swift.limits.clone()
                    };
                    let is_fine = limits.allows(&passed, false);
                    gate_answers.passed += usize::from(is_ordinary);
                    if !is_fine {
                        gate_answers
                            .wrong
                            .push(format!("{place}: {passed:?} of {workout:?}"));
                    }
                }
            }
            let mut is_no_more = |what, km: f64, swift_km: f64| {
                if km > swift_km + NO_KM {
                    let wrong = format!("{place}: {what} of {km} km, not {swift_km}");
                    gate_answers.wrong.push(wrong);
                }
            };
            if let Some((left, swift_left)) = gate::week_left(&log, &swift) {
                gate_answers.weeks += 1;
                is_no_more("a rest of the week", left, swift_left);
            }
            let misses_some = gate::misses_some(&today);
            let cap = gate::cap_km(today);
            is_no_more("a run", cap, swift.run_cap_km);
            // Up to 3 m less only comes from rounding the longest run and the step on it down.
            if cap < swift.run_cap_km - 0.003 {
                gate_answers.stricter += 1;
                // Only then may the longest run of this week be missing.
                assert!(misses_some, "{place}: {cap} km, not {}", swift.run_cap_km);
            }
        }
    }
    // Every reason had its turn, and two of the limits that have none of their own.
    assert_eq!(fired.len(), 24 + 2, "{fired:?}");
    let wrong = &gate_answers.wrong;
    assert!(
        wrong.is_empty(),
        "{}",
        wrong[..wrong.len().min(9)].join("\n")
    );
    println!("the proved gate: {gate_answers:?}");
    // The seven, and too many runs or too close together.
    assert_eq!(broken_rules.len(), 7 + 1, "{broken_rules:?}");
    println!("the rules of the week {broken_rules:?}");
    fits.is_right();
    // It isn't safe just because it lets nothing through.
    assert!(gate_answers.asked > 300);
    assert_eq!(gate_answers.passed, gate_answers.asked);
    answers.are_the_same(25_000);
}
