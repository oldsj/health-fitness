//! A week that is given, against weeks worked out by hand from docs/recommendation.md. That the rules agree
//! with Swift, and that nothing that fits is over a limit, is in `same_as_swift.rs`.
use std::collections::BTreeSet;

use rules::pain::{BodyArea, PainIssue, PainRecord, PainSign, TissueAnswer};
use rules::{
    AskedDay, AskedKind, AskedWorkout, BestResult, Block, Config, DailyInput, DailyRules, Day,
    DayLog, FreeDay, Length, Moment, Outside, Paces, Report, RuleId, Run, RunKind, Sessions, Step,
    StepEffort, Week, WeekCheck, WeekRule, Why, Word,
};

fn minutes(minutes: f64) -> Length {
    Length::Seconds(minutes * 60.0)
}

fn one(kind: AskedKind, length: impl Into<Option<Length>>) -> AskedWorkout {
    AskedWorkout {
        kind,
        length: length.into(),
        steps: vec![],
    }
}

fn run(kind: RunKind, length: Length) -> AskedWorkout {
    one(AskedKind::Run(kind), length)
}

fn easy(km: f64) -> AskedWorkout {
    run(RunKind::Easy, Length::Km(km))
}

fn lift() -> AskedWorkout {
    one(AskedKind::Lift, None)
}

/// 10 easy minutes, 3 × 8 at threshold with 2 easy ones after each, and 10 easy minutes.
fn threshold() -> AskedWorkout {
    let step = |effort, long| Step {
        effort,
        length: minutes(long),
    };
    let block = |repeats, steps| Block { repeats, steps };
    AskedWorkout {
        steps: vec![
            block(1, vec![step(StepEffort::Easy, 10.0)]),
            block(
                3,
                vec![
                    step(StepEffort::Threshold, 8.0),
                    step(StepEffort::Easy, 2.0),
                ],
            ),
            block(1, vec![step(StepEffort::Easy, 10.0)]),
        ],
        ..one(AskedKind::Run(RunKind::Quality), None)
    }
}

fn at(day: Day) -> Moment {
    Moment::new(86_400.0 * day.since(monday()) as f64).unwrap()
}

/// A Monday.
fn monday() -> Day {
    Day::parse("2026-03-02").unwrap()
}

/// Somebody who ran 6 km at 6 minutes a km on Tuesdays and Thursdays and 10 km on Saturdays, for 8 weeks up
/// to Sunday. The usual week is 22 km, and the longest run 10 km. So a run may go 11 km, and all
/// days are free.
struct Person {
    input: DailyInput,
    config: Config,
    week: Week,
}

impl Person {
    fn new() -> Person {
        let config = Config::default();
        let today = monday();
        let mut sessions = Sessions::default();
        for week in 1..=8 {
            for (day, km, kind) in [
                (1, 6.0, RunKind::Easy),
                (3, 6.0, RunKind::Easy),
                (5, 10.0, RunKind::Long),
            ] {
                let day = today.plus(day - 7 * week);
                sessions.runs.push(Run {
                    id: format!("{day}"),
                    day,
                    km,
                    minutes: km * 6.0,
                    kind: Some(kind),
                    effort: None,
                    start: at(day),
                    may_be_race: None,
                });
            }
        }
        let from = Some(today.plus(-60));
        Person {
            input: DailyInput {
                day: today,
                log: DayLog::new(&sessions, from, today, None, &config.training),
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
                minutes_available: None,
                minutes_needed: None,
                days_since_derived: 0,
            },
            config,
            week: Week {
                free_days: (1..=7).map(|day| (day, FreeDay::default())).collect(),
                days_off: BTreeSet::new(),
                max_train_days: 5,
                race_km: None,
                paces: Paces::default(),
            },
        }
    }

    /// The words from Monday on. `None` in the plan is a day that nobody can read.
    fn words(&self, plan: Vec<Option<Vec<AskedWorkout>>>) -> Vec<Option<Word>> {
        let rules = DailyRules::new(&self.input, &self.config);
        let days: Vec<AskedDay> = (0..)
            .zip(plan)
            .map(|(day, workouts)| AskedDay {
                day: monday().plus(day),
                workouts,
            })
            .collect();
        let check = WeekCheck::new(&rules, &self.input, &self.config, &self.week);
        let words = check.words(&days);
        assert!(words.iter().map(|it| it.0).eq(days.iter().map(|it| it.day)));
        words.into_iter().map(|it| it.1).collect()
    }
}

fn week_rules(rules: &[WeekRule]) -> Option<Word> {
    Some(Word::FitsBut(
        rules.iter().copied().map(Why::Week).collect(),
    ))
}

fn too_far(rule: RuleId, most_km: f64) -> Option<Word> {
    let outside = Outside::TooFar { most_km };
    Some(Word::NotPossible(vec![Why::Day(rule, outside)]))
}

#[test]
fn a_good_week_fits() {
    let long = run(RunKind::Long, Length::Km(10.0));
    let words = Person::new().words(vec![
        Some(vec![]),
        // 26 easy minutes are 4.3 km, and 24 at threshold as far as 30 easy ones: 5 km.
        Some(vec![threshold()]),
        Some(vec![lift()]),
        Some(vec![run(RunKind::Easy, minutes(36.0))]),
        Some(vec![]),
        Some(vec![long]),
        Some(vec![one(AskedKind::Walk, minutes(30.0))]),
    ]);
    assert_eq!(words, vec![Some(Word::Fits); 7]);
}

#[test]
fn each_day_counts_the_ones_before_it() {
    let words = Person::new().words(vec![
        Some(vec![lift()]),
        Some(vec![threshold()]),
        Some(vec![run(RunKind::Long, Length::Km(10.0))]),
        Some(vec![lift()]),
        Some(vec![lift()]),
        Some(vec![easy(11.1)]),
        Some(vec![easy(5.0)]),
        // A new week for the days of training, but not for the days in a row. Sunday is the 6th.
        Some(vec![easy(5.0)]),
    ]);
    assert_eq!(words[0], Some(Word::Fits));
    assert_eq!(words[1], week_rules(&[WeekRule::FreshLegs]));
    assert_eq!(words[2], week_rules(&[WeekRule::HardRunsApart]));
    assert_eq!(words[3], Some(Word::Fits));
    assert_eq!(words[4], week_rules(&[WeekRule::LiftsApart]));
    // It isn't possible, so it isn't one of the week's training days.
    assert_eq!(words[5], too_far(RuleId::DistanceCap, 10.0 * 1.1));
    assert_eq!(words[6], week_rules(&[WeekRule::RestDays]));
    assert_eq!(words[7], Some(Word::Fits));
}

#[test]
fn a_run_whose_distance_nobody_knows_never_fits() {
    let mut person = Person::new();
    for day in &mut person.input.log.days {
        day.steady_minutes = 0.0;
    }
    let words = person.words(vec![
        Some(vec![run(RunKind::Easy, minutes(1.0))]),
        Some(vec![threshold()]),
        Some(vec![easy(5.0)]),
    ]);
    let is_open = Some(Word::NotPossible(vec![Why::NoDistance]));
    assert_eq!(words, [is_open.clone(), is_open, Some(Word::Fits)]);
}

#[test]
fn a_fast_result_makes_hard_parts_go_further() {
    // 5 km in 20 minutes is 3600 / (5 × 3^(1 / 1.06)) = 255.4 seconds a km for an hour. 24 minutes of it
    // are 5.64 km, which is more than the 5 km from the usual pace.
    let best = BestResult {
        day: monday().plus(-10),
        km: 5.0,
        seconds: 1200.0,
    };
    let paces = Paces {
        best: Some(best),
        hard_runs: vec![],
    };
    let length = paces.run_length(&threshold().steps, Some(6.0), monday());
    assert!(
        (length.km.unwrap() - (26.0 / 6.0 + 5.638)).abs() < 0.001,
        "{length:?}"
    );
    assert_eq!(length.minutes, Some(50.0));
    // It is too old then.
    let length = paces.run_length(&threshold().steps, Some(6.0), monday().plus(74));
    assert!((length.km.unwrap() - 28.0 / 3.0).abs() < 1e-9, "{length:?}");
}

#[test]
fn a_day_that_is_not_clear_gets_no_word_and_makes_the_next_ones_careful() {
    let race = run(RunKind::Race, Length::Km(5.0));
    let hard_minutes = run(RunKind::Quality, minutes(40.0));
    for unclear in [
        None,
        Some(vec![race]),
        Some(vec![hard_minutes]),
        Some(vec![one(AskedKind::Ride, None)]),
        Some(vec![easy(f64::NAN)]),
        Some(vec![lift(), easy(0.0)]),
    ] {
        let words = Person::new().words(vec![
            Some(vec![]),
            unclear,
            Some(vec![easy(5.0)]),
            Some(vec![]),
        ]);
        let careful = Some(Word::FitsBut(vec![Why::NotKnown]));
        assert_eq!(words, [Some(Word::Fits), None, careful, Some(Word::Fits)]);
    }
}

/// A sore spot that was logged this morning.
fn sore(person: &mut Person, area: BodyArea, sign: Option<PainSign>) {
    let today = monday();
    let report = Report {
        at: at(today),
        device_id: "phone".into(),
        cleared: None,
        easy_only_since: None,
    };
    let training = &person.config.training;
    person.input.pain = vec![PainRecord::new(PainIssue {
        id: "sore".into(),
        area,
        side: None,
        opened_on: today,
        signs: sign
            .into_iter()
            .map(|it| (it, vec![report.clone()]))
            .collect(),
        tissue_answer: TissueAnswer::NotSure,
        strained_on: None,
        already_had: None,
        before: person.input.log.running_before(today, training),
        is_short_strip: false,
        waits_until_pain_free: false,
    })];
}

#[test]
fn a_sore_spot_in_stop_wins_over_the_plan() {
    let mut person = Person::new();
    sore(&mut person, BodyArea::Shin, Some(PainSign::PainAtRest));
    let words = person.words(vec![
        Some(vec![easy(1.0)]),
        Some(vec![easy(1.0)]),
        Some(vec![lift()]),
    ]);
    let no_run = Why::Day(RuleId::Stop, Outside::AnyRun);
    let no_run = Some(Word::NotPossible(vec![no_run]));
    assert_eq!(words, [no_run.clone(), no_run, Some(Word::Fits)]);
}

#[test]
fn a_run_that_is_not_possible_makes_no_room_for_others() {
    let mut person = Person::new();
    sore(&mut person, BodyArea::Knee, None);
    let words = |last: AskedWorkout| {
        person.words(vec![
            Some(vec![]),
            Some(vec![easy(4.5)]),
            Some(vec![]),
            Some(vec![easy(4.5)]),
            Some(vec![]),
            Some(vec![last]),
        ])
    };
    // Two runs a week: 40% of the usual 22 km is 8.8. A shorter run than usual, but than which one?
    let share = Outside::IsShareKept { share: 0.8 };
    let careful = Some(Word::FitsBut(vec![Why::Day(RuleId::PainLimits, share)]));
    assert_eq!(words(lift())[1], careful);
    // 12 km aren't possible. Of the 9 km without them 40% is 3.6.
    let words = words(easy(12.0));
    for word in [&words[1], &words[3]] {
        let Some(Word::NotPossible(why)) = word else {
            panic!("{word:?}");
        };
        let is_share = |it: &Why| {
            let Why::Day(RuleId::PainLimits, Outside::ShareOfWeek { most_km }) = it else {
                return false;
            };
            *most_km <= 3.6 + 1e-9
        };
        assert!(why.iter().any(is_share), "{word:?}");
    }
}

#[test]
fn the_week_does_not_grow_with_a_sore_spot() {
    let mut person = Person::new();
    sore(&mut person, BodyArea::Calf, None);
    let mut plan = vec![Some(vec![]); 6];
    for day in [1, 3, 5] {
        plan[day] = Some(vec![easy(8.0)]);
    }
    // The third one makes it 24 km, and the usual week is 22.
    let grows = Outside::WeekGrows { most_km: 22.0 };
    let grows = Why::Day(RuleId::PainLimits, grows);
    assert_eq!(person.words(plan)[5], Some(Word::NotPossible(vec![grows])));
}

#[test]
fn the_race_counts_though_no_plan_has_it() {
    let mut person = Person::new();
    // On Friday.
    person.input.days_to_race = Some(4);
    person.week.race_km = Some(10.0);
    let words = person.words(vec![
        Some(vec![]),
        Some(vec![]),
        Some(vec![lift()]),
        Some(vec![threshold()]),
        Some(vec![]),
        Some(vec![easy(3.0)]),
        Some(vec![run(RunKind::Long, Length::Km(8.0))]),
    ]);
    let day = |rule, outside| Why::Day(rule, outside);
    let no_lift = day(RuleId::RaceWeek, Outside::Lift);
    assert_eq!(words[2], Some(Word::NotPossible(vec![no_lift])));
    assert_eq!(words[3], week_rules(&[WeekRule::HardRunsApart]));
    // A day of rest after 10 km, and easy ones until the 5th day.
    let rest = day(RuleId::AfterRace, Outside::AnyRun);
    assert_eq!(words[5], Some(Word::FitsBut(vec![rest])));
    let easy = day(RuleId::AfterRace, Outside::Kind(RunKind::Long));
    assert_eq!(words[6], Some(Word::FitsBut(vec![easy])));
}

#[test]
fn a_race_today_takes_no_limit_off_the_rest() {
    let mut person = Person::new();
    person.input.is_race_day = true;
    let words = person.words(vec![Some(vec![easy(11.5)]), Some(vec![easy(3.0)])]);
    assert_eq!(words[0], too_far(RuleId::DistanceCap, 10.0 * 1.1));
    // Nobody said how far it goes, so it counts as a marathon.
    let rest = Why::Day(RuleId::AfterRace, Outside::AnyRun);
    assert_eq!(words[1], Some(Word::FitsBut(vec![rest])));
}
