//! What only the Rust side of the days ahead promises. The rest is compared with Swift, in
//! `same_as_swift.rs`.
use rules::{
    Config, DailyInput, DailyRules, Day, DayLog, DaysAhead, PlannedRun, RunKind, Sessions, Workout,
    WorkoutKind,
};

fn run(kind: RunKind, km: Option<f64>) -> Workout {
    let run = km.map(|km| PlannedRun {
        km,
        effort: 3,
        no_hills: true,
        is_run_walk: true,
    });
    Workout {
        kind: WorkoutKind::Run(kind, run),
        minutes: Some(20),
        is_light: false,
    }
}

/// Somebody who hasn't run for 40 days, asked on `today`. They have half an hour, and the plan an hour.
fn ahead(today: Day) -> (DailyRules, DaysAhead) {
    let config = Config::default();
    let from = Some(today.plus(-40));
    let input = DailyInput {
        day: today,
        log: DayLog::new(&Sessions::default(), from, today, None, &config.training),
        wellbeing: vec![],
        pain: vec![],
        has_new_sore_spot: false,
        planned_km: 0.0,
        planned_load: 0.0,
        recovery: None,
        is_race_day: false,
        is_done: false,
        risk_accepted: false,
        days_to_race: None,
        minutes_available: Some(30),
        minutes_needed: Some(60),
        days_since_derived: 0,
    };
    let rules = DailyRules::new(&input, &config);
    let ahead = DaysAhead::new(&rules, &input, &config);
    (rules, ahead)
}

#[test]
fn a_run_without_a_distance_never_passes() {
    let today = Day::parse("2026-03-04").unwrap();
    let (_, mut ahead) = ahead(today);
    for days in 1..=30 {
        let limits = ahead.limits(today.plus(days));
        assert!(limits.allows(&run(RunKind::Easy, Some(1.0)), false));
        for kind in [
            RunKind::Easy,
            RunKind::Long,
            RunKind::Quality,
            RunKind::Race,
        ] {
            assert!(!limits.allows(&run(kind, None), false), "day {days}");
        }
    }
}

#[test]
fn a_day_that_is_over_stays_as_it_was() {
    let today = Day::parse("2026-03-04").unwrap();
    let (rules, mut ahead) = ahead(today);
    // Today has rules of its own, such as the time there is. The days after it don't.
    assert_eq!(ahead.limits(today), rules.limits);
    assert_ne!(ahead.limits(today.plus(1)), rules.limits);

    // A long run that was planned and never done must not make room for a longer one.
    let before = ahead.limits(today.plus(1));
    ahead.add(&run(RunKind::Long, Some(20.0)), today.plus(-10));
    assert_eq!(ahead.limits(today.plus(1)), before);
    assert!(ahead.log().days.is_empty());
}
