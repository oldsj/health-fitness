//! A week that is given, against weeks worked out by hand from docs/recommendation.md. That nothing fits which
//! its own morning forbids is in `mornings.rs`.
use std::collections::BTreeSet;

use rules::pain::{
    AlreadyHad, BodyArea, CheckInMoment, PainCheckIn, PainIssue, PainLevel, PainRecord, PainSign,
    SeenBy, TissueAnswer, Trend, Visit, VisitLimits, VisitResult,
};
use rules::{
    AskedDay, AskedKind, AskedWorkout, BestResult, Block, Config, DailyInput, Day, DayLog, Feel,
    FreeDay, LegWork, Length, Lift, Moment, Outside, Paces, Report, RuleId, Run, RunKind, Sessions,
    Step, StepEffort, Unknown, Week, WeekCheck, WeekRule, WellbeingDay, Why, Word,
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

/// 10 easy minutes, 3 × 4 at threshold with 2 easy ones after each, and 10 easy minutes: 26 easy minutes are
/// 4.3 km, and 12 at threshold as far as 15 easy ones, 2.5 km.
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
                    step(StepEffort::Threshold, 4.0),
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
/// to Sunday. Tuesday's was a hard one, and on Wednesdays there was a lift. The usual week is 22 km, and the
/// longest run 10 km. So a run may go 11 km, and a week 24.2. All days are free.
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
                (1, 6.0, RunKind::Quality),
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
            let day = today.plus(2 - 7 * week);
            sessions.lifts.push(Lift {
                id: format!("lift {day}"),
                day,
                minutes: Some(30.0),
                sets: Some(5),
                effort: None,
                legs: LegWork::Unknown,
                is_from_other_app: false,
            });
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
                lift_rest_days: 2,
                race_km: None,
                paces: Paces::default(),
            },
        }
    }

    /// The words from Monday on. `None` in the plan is a day that nobody can read.
    fn words(&self, plan: Vec<Option<Vec<AskedWorkout>>>) -> Vec<Option<Word>> {
        let days: Vec<AskedDay> = (0..)
            .zip(plan)
            .map(|(day, workouts)| AskedDay {
                day: monday().plus(day),
                workouts,
            })
            .collect();
        let check = WeekCheck {
            input: &self.input,
            config: &self.config,
            week: &self.week,
        };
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

fn not_possible(rule: RuleId, outside: Outside) -> Option<Word> {
    Some(Word::NotPossible(vec![Why::Day(rule, outside)]))
}

fn too_far(most_km: f64) -> Option<Word> {
    not_possible(RuleId::DistanceCap, Outside::TooFar { most_km })
}

fn but(why: &[Why]) -> Option<Word> {
    Some(Word::FitsBut(why.to_vec()))
}

#[test]
fn a_usual_week_fits() {
    let walk = one(AskedKind::Walk, minutes(30.0));
    let week = [
        Some(vec![walk.clone()]),
        Some(vec![threshold()]),
        Some(vec![lift(), walk]),
        Some(vec![run(RunKind::Easy, minutes(36.0))]),
        Some(vec![]),
        Some(vec![run(RunKind::Long, Length::Km(10.0))]),
        Some(vec![]),
    ];
    let mut person = Person::new();
    // The app makes the lift as short as the day.
    let short = FreeDay {
        minutes: Some(40),
        allows_two: false,
    };
    person.week.free_days.insert(3, short);
    let words = person.words([week.clone(), week.clone(), week].concat());
    assert_eq!(words, vec![Some(Word::Fits); 21]);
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
    let after_hard = Why::Day(RuleId::Spacing, Outside::Kind(RunKind::Long));
    assert_eq!(words[2], but(&[after_hard]));
    assert_eq!(words[3], Some(Word::Fits));
    assert_eq!(words[4], week_rules(&[WeekRule::LiftsApart]));
    // It isn't possible, so it isn't one of the week's training days.
    assert_eq!(words[5], too_far(10.0 * 1.1));
    assert_eq!(words[6], week_rules(&[WeekRule::RestDays]));
    assert_eq!(words[7], Some(Word::Fits));
}

#[test]
fn two_lifts_have_two_days_between_them() {
    let lifts = |days: [bool; 7]| days.map(|it| Some(if it { vec![lift()] } else { vec![] }));
    let words = Person::new().words(
        [
            lifts([true, false, true, false, false, true, false]),
            lifts([true, false, false, true, false, false, false]),
        ]
        .concat(),
    );
    let too_soon = week_rules(&[WeekRule::LiftsApart]);
    assert_eq!(words[0], Some(Word::Fits));
    assert_eq!(words[2], too_soon);
    assert_eq!(words[5], Some(Word::Fits));
    // Sunday is between them, in the other week.
    assert_eq!(words[7], too_soon);
    assert_eq!(words[10], Some(Word::Fits));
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
    // 5 km in 20 minutes is 3600 / (5 × 3^(1 / 1.06)) = 255.4 seconds a km for an hour. 12 minutes of it
    // are 2.82 km, which is more than the 2.5 km from the usual pace.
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
        (length.km.unwrap() - (26.0 / 6.0 + 2.819)).abs() < 0.001,
        "{length:?}"
    );
    assert_eq!(length.minutes, Some(38.0));
    // It is too old then.
    let length = paces.run_length(&threshold().steps, Some(6.0), monday().plus(74));
    assert!((length.km.unwrap() - 41.0 / 6.0).abs() < 1e-9, "{length:?}");
}

#[test]
fn a_day_that_is_not_clear_gets_no_word_and_makes_the_next_ones_careful() {
    let hard_minutes = run(RunKind::Quality, minutes(40.0));
    let mut endless = threshold();
    endless.steps[1].repeats = i64::MAX;
    for unclear in [
        None,
        Some(vec![hard_minutes]),
        Some(vec![one(AskedKind::Ride, None)]),
        Some(vec![easy(f64::NAN)]),
        Some(vec![lift(), easy(0.0)]),
        Some(vec![one(AskedKind::Ride, Length::Seconds(1e300))]),
        Some(vec![easy(1e300)]),
        Some(vec![endless]),
    ] {
        let words = Person::new().words(vec![
            Some(vec![]),
            unclear,
            Some(vec![easy(5.0)]),
            Some(vec![]),
        ]);
        let tuesday = Unknown::Plan(monday().plus(1));
        let careful = but(&[Why::NotKnown(tuesday)]);
        assert_eq!(words, [Some(Word::Fits), None, careful, Some(Word::Fits)]);
    }
}

/// A sore spot that was logged on the morning of `day`.
fn sore(
    person: &mut Person,
    day: Day,
    area: BodyArea,
    sign: Option<PainSign>,
    had: Option<AlreadyHad>,
) {
    let report = report(day);
    let training = &person.config.training;
    person.input.pain = vec![PainRecord::new(PainIssue {
        id: "sore".into(),
        area,
        side: None,
        opened_on: day,
        signs: sign
            .into_iter()
            .map(|it| (it, vec![report.clone()]))
            .collect(),
        tissue_answer: TissueAnswer::NotSure,
        strained_on: None,
        already_had: had,
        before: person.input.log.running_before(day, training),
        is_short_strip: false,
        waits_until_pain_free: false,
    })];
}

fn report(day: Day) -> Report {
    Report {
        at: at(day),
        device_id: "phone".into(),
        cleared: None,
        easy_only_since: None,
    }
}

#[test]
fn a_sore_spot_in_stop_wins_over_the_plan() {
    let mut person = Person::new();
    sore(
        &mut person,
        monday(),
        BodyArea::Shin,
        Some(PainSign::PainAtRest),
        None,
    );
    let words = person.words(vec![
        Some(vec![easy(1.0)]),
        Some(vec![easy(1.0)]),
        Some(vec![lift()]),
    ]);
    let no_run = not_possible(RuleId::Stop, Outside::AnyRun);
    let spares = but(&[Why::Day(RuleId::Stop, Outside::LiftSparesArea)]);
    assert_eq!(words, [no_run.clone(), no_run, spares]);
}

#[test]
fn a_sore_joint_makes_only_the_longest_run_too_long() {
    let mut person = Person::new();
    let had = AlreadyHad {
        since: monday().plus(-60),
        trend: Trend::Steady,
        usual_during: 1,
        usual_morning: 0,
    };
    sore(&mut person, monday(), BodyArea::Knee, None, Some(had));
    let words = |runs: [f64; 4]| {
        let run = |km: f64| if km > 0.0 { vec![easy(km)] } else { vec![] };
        let days = runs.iter().flat_map(|km| [Some(run(*km)), Some(vec![])]);
        person.words(days.take(7).collect())
    };
    let too_long = |most_km| not_possible(RuleId::PainLimits, Outside::ShareOfWeek { most_km });
    let fits = Some(Word::Fits);
    // 40% of 22 km. Without the 10 there are two runs, so it is still 40% of the usual week.
    let words_of_22 = words([0.0, 6.0, 6.0, 10.0]);
    assert_eq!(words_of_22[2], fits);
    assert_eq!(words_of_22[4], fits);
    let Some(Word::NotPossible(why)) = &words_of_22[6] else {
        panic!("{words_of_22:?}");
    };
    let share = Outside::ShareOfWeek {
        most_km: 0.4 * 22.0,
    };
    assert!(
        why.contains(&Why::Day(RuleId::PainLimits, share)),
        "{why:?}"
    );
    // The words hold only for the whole plan: without a short run one of the others is too long.
    assert_eq!(words([7.0, 2.0, 7.0, 2.0]), vec![fits.clone(); 7]);
    let without = words([7.0, 0.0, 7.0, 2.0]);
    assert_eq!(without[4], too_long(0.4 * 16.0));
    assert_eq!([&without[0], &without[6]], [&fits, &fits]);
}

#[test]
fn a_spot_that_still_hurts_a_little_needs_its_check_ins() {
    let mut person = Person::new();
    sore(&mut person, monday().plus(-20), BodyArea::Calf, None, None);
    let spot = &mut person.input.pain[0];
    for day in (-19..=0).map(|it| monday().plus(it)) {
        let level = PainLevel {
            at: at(day),
            value: 2,
        };
        spot.add_check_in(PainCheckIn {
            issue_id: "sore".into(),
            day,
            moment: CheckInMoment::Morning,
            session: None,
            during: Some(level),
            this_morning: Some(level),
            signs_answered: true,
            signs: Default::default(),
        });
    }
    let mut plan = vec![Some(vec![]); 9];
    for day in [1, 5, 8] {
        plan[day] = Some(vec![easy(6.0)]);
    }
    let words = person.words(plan);
    // One answer a week keeps it `managed`, and the last one is from Monday.
    assert_eq!([&words[1], &words[5]], [&Some(Word::Fits); 2]);
    assert_eq!(words[8], but(&[Why::CheckIn]));
}

#[test]
fn what_nobody_knows_yet_never_just_fits() {
    let mut person = Person::new();
    let first = monday().plus(-5);
    person.input.wellbeing = vec![WellbeingDay {
        day: first,
        feel: Some((at(first), Feel::Ill)),
        ill: vec![report(first)],
        emergencies: Default::default(),
    }];
    let words = person.words(vec![
        Some(vec![]),
        Some(vec![easy(3.0)]),
        Some(vec![easy(5.0)]),
    ]);
    assert_eq!(words[1], but(&[Why::NotKnown(Unknown::Illness)]));
    // After 6 days the first run is 20 minutes at most. On Wednesday there was one.
    assert_eq!(words[2], but(&[Why::NotKnown(Unknown::Illness)]));
    let words = person.words(vec![Some(vec![]), Some(vec![easy(5.0)])]);
    let most_km = 20.0 / 6.0;
    assert_eq!(
        words[1],
        not_possible(RuleId::Ill, Outside::TooFar { most_km })
    );
}

#[test]
fn a_break_in_the_plan_is_a_break() {
    let mut plan = vec![Some(vec![]); 9];
    plan[7] = Some(vec![threshold()]);
    plan[8] = Some(vec![easy(3.0)]);
    let words = Person::new().words(plan);
    // The last run was on Saturday, so there were 8 days without one.
    let no_speed = Outside::Kind(RunKind::Quality);
    assert_eq!(words[7], not_possible(RuleId::BackFromBreak, no_speed));
    assert_eq!(words[8], Some(Word::Fits));
}

#[test]
fn a_long_run_is_long_whatever_it_is_called() {
    let words = Person::new().words(vec![Some(vec![easy(11.0)]); 3]);
    let apart = Why::Day(RuleId::Spacing, Outside::Kind(RunKind::Long));
    let more = |most_km| Why::MoreThanUsual { most_km };
    assert_eq!(words[0], Some(Word::Fits));
    // Twice the usual 22 km in 7 days.
    assert_eq!(words[1], but(&[apart.clone(), more(None)]));
    let all = [apart, more(Some(22.0 + 22.0 * 0.1)), more(None)];
    assert_eq!(words[2], but(&all));
}

#[test]
fn no_choice_goes_past_the_time_of_today() {
    let mut person = Person::new();
    person.input.minutes_available = Some(30);
    let words = person.words(vec![Some(vec![easy(6.0)]), Some(vec![easy(6.0)])]);
    let too_long = Word::NotPossible(vec![Why::TooLong { minutes: 30 }]);
    assert_eq!(words, [Some(too_long), Some(Word::Fits)]);
    // Nobody knows how long it takes them.
    for day in &mut person.input.log.days {
        day.steady_minutes = 0.0;
    }
    let words = person.words(vec![Some(vec![easy(6.0)])]);
    let time = Unknown::Time { minutes: 30 };
    assert_eq!(words, [but(&[Why::NotKnown(time)])]);
}

#[test]
fn the_week_does_not_grow_with_a_sore_spot() {
    let mut person = Person::new();
    sore(&mut person, monday(), BodyArea::Calf, None, None);
    let mut plan = vec![Some(vec![]); 6];
    for day in [1, 3, 5] {
        plan[day] = Some(vec![easy(7.9)]);
    }
    // The third one makes it 23.7 km, and the usual week is 22.
    let grows = not_possible(RuleId::PainLimits, Outside::WeekGrows { most_km: 22.0 });
    assert_eq!(person.words(plan)[5], grows);
}

#[test]
fn a_race_counts_for_the_days_around_it() {
    let race = run(RunKind::Race, Length::Km(10.0));
    // On Friday: the one that they train for, or one that is only in the plan.
    for is_goal in [true, false] {
        let mut person = Person::new();
        if is_goal {
            person.input.days_to_race = Some(4);
            person.week.race_km = Some(10.0);
        }
        let words = person.words(vec![
            Some(vec![easy(10.0)]),
            Some(vec![easy(3.0)]),
            Some(vec![lift()]),
            Some(vec![threshold()]),
            Some(if is_goal { vec![] } else { vec![race.clone()] }),
            Some(vec![easy(3.0)]),
            Some(vec![run(RunKind::Long, Length::Km(8.0))]),
        ]);
        let no_long = Outside::Kind(RunKind::Long);
        assert_eq!(words[0], not_possible(RuleId::RaceWeek, no_long));
        // How far runs go in the last week, only Swift knows.
        assert_eq!(words[1], but(&[Why::RaceWeek]));
        assert_eq!(words[2], not_possible(RuleId::RaceWeek, Outside::Lift));
        let apart = Why::Week(WeekRule::HardDaysApart);
        assert_eq!(words[3], but(&[apart, Why::RaceWeek]));
        assert_eq!(words[4], None);
        // A day of rest after 10 km, and easy ones until the 5th day.
        let after = |outside| but(&[Why::Day(RuleId::AfterRace, outside)]);
        assert_eq!(words[5], after(Outside::AnyRun));
        assert_eq!(words[6], after(no_long));
    }
}

/// Three runs in 7 days at most, and a race on Sunday. It needs one of them, so of Tuesday's, Thursday's and Saturday's
/// run the last one costs the race. In 7 days up to each of their own mornings there is room for all three.
#[test]
fn a_race_is_one_of_the_runs_that_a_physio_allowed() {
    // The weekdays of the runs that cost it.
    let costly = |most, race: i64, runs: &[i64]| {
        let mut person = Person::new();
        sore(&mut person, monday().plus(-3), BodyArea::Calf, None, None);
        person.input.pain[0].add_visit(Visit {
            id: "visit".into(),
            issue_id: "sore".into(),
            date: monday().plus(-2),
            at: at(monday().plus(-2)),
            seen_by: SeenBy::Physio,
            pain_that_day: 1,
            result: VisitResult::Ok,
            riding_ok: None,
            tissue: None,
            limits: Some(VisitLimits {
                runs_per_week: most,
                ..VisitLimits::default()
            }),
            signs: BTreeSet::new(),
            replaces: None,
        });
        person.input.days_to_race = Some(race);
        person.week.race_km = Some(10.0);
        let run = |day: i64| {
            if runs.contains(&day) {
                vec![easy(3.0)]
            } else {
                vec![]
            }
        };
        let words = person.words((0..7).map(|day| Some(run(day))).collect());
        let costs = |word: &Option<Word>| match word {
            Some(Word::FitsBut(why)) => why.contains(&Why::CostsRace),
            Some(Word::NotPossible(why)) => panic!("{why:?}"),
            _ => false,
        };
        (0..7)
            .zip(&words)
            .filter(|it| costs(it.1))
            .map(|it| it.0)
            .collect::<Vec<_>>()
    };
    let none: [i64; 0] = [];
    assert_eq!(costly(Some(3), 6, &[1, 3, 5]), [5]);
    assert_eq!(costly(Some(4), 6, &[1, 3, 5]), none);
    assert_eq!(costly(None, 6, &[1, 3, 5]), none);
    // One run in 7 days, and it is on Sunday: a race on Saturday has to do without, and one on the Sunday after
    // has 7 days of its own.
    assert_eq!(costly(Some(1), 12, &[6]), [6]);
    assert_eq!(costly(Some(1), 13, &[6]), none);
}

#[test]
fn distances_go_down_in_two_weeks_before_a_half() {
    let mut person = Person::new();
    person.input.days_to_race = Some(15);
    person.week.race_km = Some(21.1);
    let words = person.words(vec![Some(vec![easy(5.0)]); 2]);
    let near = but(&[Why::NotKnown(Unknown::NearRace)]);
    assert_eq!(words, [Some(Word::Fits), near]);
}

#[test]
fn a_race_today_takes_no_limit_off_the_rest() {
    let mut person = Person::new();
    person.input.is_race_day = true;
    let words = person.words(vec![Some(vec![easy(11.5)]), Some(vec![easy(3.0)])]);
    let too_far = Why::Day(RuleId::DistanceCap, Outside::TooFar { most_km: 11.0 });
    assert_eq!(
        words[0],
        Some(Word::NotPossible(vec![too_far, Why::RaceDay]))
    );
    // Nobody said how far it goes, so it counts as a marathon.
    let rest = Why::Day(RuleId::AfterRace, Outside::AnyRun);
    let more = Why::MoreThanUsual { most_km: None };
    assert_eq!(words[1], but(&[rest, more]));
}
