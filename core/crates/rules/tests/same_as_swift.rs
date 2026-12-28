//! Many invented sore spots, with what the Swift rules said about them. The rules here must say the
//! same, to the last digit. `writeCasesForRust` in packages/Core makes the file, and
//! `make core-rust` runs both.
mod support;

use std::collections::{BTreeMap, BTreeSet};
use std::fs;

use rules::pain::{
    AlreadyHad, BodySide, Change, CheckInMoment, PainCause, PainCheckIn, PainIssue, PainLevel,
    PainRecord, PainSession, PainSign, PainStatus, RunningBefore, SeenBy, SessionKind, Suggestion,
    TissueAnswer, Trend, Visit, VisitLimits, VisitResult,
};
use rules::{
    AreaLimit, Cleared, Clearing, Config, Day, DayLog, Limits, Moment, PainConfig, Report,
    RunKinds, TrainingConfig, TrainingDay, UnnamedRun,
};
use serde_json::Value;
use support::{
    Object, area, by_name, day, int, list, number, ride, sign, state, text, tissue, word, yes,
};

/// How many sore spots Swift writes down. So that a file that was cut short is noticed.
const CASES: usize = 1_500;

#[test]
#[ignore = "needs the file that `make core-rust` makes"]
fn rust_and_swift_say_the_same() {
    let path = std::env::var("PAIN_CASES").expect("PAIN_CASES has the path of the file");
    let file = fs::read_to_string(path).unwrap();
    let mut questions = 0;
    let mut causes = BTreeSet::new();
    let mut wrong = Vec::new();
    for line in file.lines() {
        let value: Value = serde_json::from_str(line).unwrap();
        let case = Object::new(&value);
        let seed = case.get("seed", int);
        let mut record = PainRecord::new(case.get("issue", issue));
        case.get("checkIns", list(check_in))
            .into_iter()
            .for_each(|it| record.add_check_in(it));
        case.get("visits", list(visit))
            .into_iter()
            .for_each(|it| record.add_visit(it));
        let log = case.get("log", log);
        for question in case.get("questions", list(question)) {
            questions += 1;
            let Question {
                day,
                config,
                status,
                changes,
            } = question;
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
            if mine != (status.clone(), changes.clone()) {
                wrong.push(format!(
                    "seed {seed} on {day}:\n{}",
                    differences(&mine, &(status, changes))
                ));
            }
        }
    }
    assert!(
        wrong.is_empty(),
        "{} of {questions} answers differ, such as\n{}",
        wrong.len(),
        wrong
            .iter()
            .take(5)
            .map(String::as_str)
            .collect::<Vec<_>>()
            .join("\n")
    );
    assert_eq!(file.lines().count(), CASES);
    assert_eq!(questions, 3 * CASES);
    // Every rule had its turn.
    assert_eq!(causes.len(), 20, "{causes:?}");
    println!("{questions} answers are the same");
}

/// The lines in which two answers differ.
fn differences(rust: &impl std::fmt::Debug, swift: &impl std::fmt::Debug) -> String {
    let (rust, swift) = (format!("{rust:#?}"), format!("{swift:#?}"));
    let lines = rust
        .lines()
        .zip(swift.lines())
        .filter(|(rust, swift)| rust != swift);
    let shown = lines
        .take(8)
        .map(|(rust, swift)| format!("  Rust {rust}\n  Swift{swift}\n"));
    shown.collect()
}

struct Question {
    day: Day,
    config: Config,
    status: PainStatus,
    changes: Vec<Change>,
}

fn question(value: &Value) -> Question {
    let it = Object::new(value);
    Question {
        day: it.get("day", day),
        config: Config {
            pain: it.get("pain", pain),
            training: it.get("training", training),
        },
        status: it.get("status", status),
        changes: it.get(
            "changes",
            list(|value| {
                let it = Object::new(value);
                Change {
                    day: it.get("day", day),
                    state: it.get("state", state),
                    cause: it.get("cause", cause),
                }
            }),
        ),
    }
}

// What goes in

fn moment(value: &Value) -> Moment {
    Moment::new(number(value)).unwrap()
}

fn reports(value: &Value) -> BTreeMap<PainSign, Vec<Report>> {
    let report = |value: &Value| {
        let it = Object::new(value);
        Report {
            at: it.get("at", moment),
            device_id: it.get("deviceID", text),
            cleared: it.maybe("cleared", |value| {
                let it = Object::new(value);
                let reasons = [
                    ("mistake", Cleared::Mistake),
                    ("passed", Cleared::Passed),
                    ("doctor", Cleared::Doctor),
                ];
                Clearing {
                    reason: it.get("reason", |it| word(it, &reasons)),
                    day: it.get("day", day),
                    at: it.get("at", moment),
                }
            }),
        }
    };
    by_name(sign, list(report))(value)
}

fn side(value: &Value) -> BodySide {
    word(
        value,
        &[("left", BodySide::Left), ("right", BodySide::Right)],
    )
}

fn issue(value: &Value) -> PainIssue {
    let it = Object::new(value);
    let answers = [
        ("yes", TissueAnswer::Yes),
        ("no", TissueAnswer::No),
        ("fleshy", TissueAnswer::Fleshy),
        ("not_sure", TissueAnswer::NotSure),
    ];
    PainIssue {
        id: it.get("id", text),
        area: it.get("area", area),
        side: it.maybe("side", side),
        opened_on: it.get("openedOn", day),
        signs: it.get("signs", reports),
        tissue_answer: it.get("tissueAnswer", |it| word(it, &answers)),
        strained_on: it.maybe("strainedOn", day),
        already_had: it.maybe("alreadyHad", |value| {
            let it = Object::new(value);
            let trends = [
                ("better", Trend::Better),
                ("steady", Trend::Steady),
                ("worse", Trend::Worse),
            ];
            AlreadyHad {
                since: it.get("since", day),
                trend: it.get("trend", |it| word(it, &trends)),
                usual_during: it.get("usualDuring", int),
                usual_morning: it.get("usualMorning", int),
            }
        }),
        before: it.get("before", before),
        is_short_strip: it.get("isShortStrip", yes),
        waits_until_pain_free: it.get("waitsUntilPainFree", yes),
    }
}

fn before(value: &Value) -> RunningBefore {
    let it = Object::new(value);
    RunningBefore {
        usual_week_km: it.maybe("usualWeekKm", number),
        known_days_week_km: it.maybe("knownDaysWeekKm", number),
        has_run_in_90_days: it.maybe("hasRunIn90Days", yes),
        two_week_average_km: it.maybe("twoWeekAverageKm", number),
        longest_km: it.maybe("longestKm", number),
        run_days_last_week: it.maybe("runDaysLastWeek", int),
        run_days_week_before: it.maybe("runDaysWeekBefore", int),
        lift_days_last_week: it.maybe("liftDaysLastWeek", int),
        lift_days_week_before: it.maybe("liftDaysWeekBefore", int),
    }
}

fn check_in(value: &Value) -> PainCheckIn {
    let it = Object::new(value);
    let level = |value: &Value| {
        let it = Object::new(value);
        PainLevel {
            at: it.get("at", moment),
            value: it.get("value", int),
        }
    };
    let kinds = [
        ("run", SessionKind::Run),
        ("ride", SessionKind::Ride),
        ("lift", SessionKind::Lift),
    ];
    PainCheckIn {
        issue_id: it.get("issueID", text),
        day: it.get("day", day),
        moment: it.get("moment", |value| {
            let it = Object::new(value);
            let after = it.maybe("afterSession", |it| Object::new(it).get("id", text));
            let morning = it.maybe("morning", |it| drop(Object::new(it)));
            assert!(after.is_some() != morning.is_some());
            after.map_or(CheckInMoment::Morning, |id| CheckInMoment::AfterSession {
                id,
            })
        }),
        session: it.maybe("session", |value| {
            let it = Object::new(value);
            PainSession {
                id: it.maybe("id", text),
                day: it.get("day", day),
                kind: it.get("kind", |it| word(it, &kinds)),
            }
        }),
        during: it.maybe("during", level),
        this_morning: it.maybe("thisMorning", level),
        signs_answered: it.get("signsAnswered", yes),
        signs: it.get("signs", reports),
    }
}

fn visit(value: &Value) -> Visit {
    let it = Object::new(value);
    let seen_by = [
        ("doctor", SeenBy::Doctor),
        ("physio", SeenBy::Physio),
        ("other", SeenBy::Other),
    ];
    Visit {
        id: it.get("id", text),
        issue_id: it.get("issueID", text),
        date: it.get("date", day),
        at: it.get("at", moment),
        seen_by: it.get("seenBy", |it| word(it, &seen_by)),
        pain_that_day: it.get("painThatDay", int),
        result: it.get("result", |value| {
            let it = Object::new(value);
            let told = it.maybe("noRunning", |it| Object::new(it).maybe("until", day));
            let other = [
                ("ok", VisitResult::Ok),
                ("withdrawn", VisitResult::Withdrawn),
            ]
            .into_iter()
            .find_map(|(name, result)| it.maybe(name, |_| result));
            assert!(told.is_some() != other.is_some());
            other.unwrap_or(VisitResult::NoRunning {
                until: told.flatten(),
            })
        }),
        riding_ok: it.maybe("ridingOK", yes),
        tissue: it.maybe("tissue", tissue),
        limits: it.maybe("limits", |value| {
            let it = Object::new(value);
            VisitLimits {
                max_pain: it.maybe("maxPain", int),
                longest_run_km: it.maybe("longestRunKm", number),
                runs_per_week: it.maybe("runsPerWeek", int),
                no_speed: it.get("noSpeed", yes),
                no_hills: it.get("noHills", yes),
                avoid_exercises: it.get("avoidExercises", list(text)).into_iter().collect(),
                until: it.maybe("until", day),
            }
        }),
        signs: it.get("signs", list(sign)).into_iter().collect(),
        replaces: it.maybe("replaces", text),
    }
}

fn log(value: &Value) -> DayLog {
    let it = Object::new(value);
    it.skip(&[
        "hardRuns",
        "best",
        "statedLongestKm",
        "usualLiftSets",
        "hasEmptyStart",
    ]);
    DayLog {
        days: it.get("days", list(training_day)),
        from: it.maybe("from", day),
        through: it.get("through", day),
        gap: it.maybe("gap", |it| match list(day)(it)[..] {
            [first, last] => (first, last),
            _ => panic!("not two days: {it}"),
        }),
    }
}

fn training_day(value: &Value) -> TrainingDay {
    let it = Object::new(value);
    it.skip(&[
        "possibleRaceKm",
        "lifts",
        "isTraining",
        "isOnlyOther",
        "hasHardRun",
        "isHardGuess",
    ]);
    it.skip(&[
        "hasHeavyLegs",
        "easyRuns",
        "steadyKm",
        "steadyMinutes",
        "longestRideMinutes",
    ]);
    it.skip(&["load", "leastLoad", "sessions"]);
    let unnamed = |value: &Value| {
        let it = Object::new(value);
        it.skip(&["km"]);
        UnnamedRun {
            is_hard: it.maybe("isHard", yes),
        }
    };
    TrainingDay {
        day: it.get("day", day),
        run_km: it.get("runKm", number),
        longest_run_km: it.get("longestRunKm", number),
        race_km: it.get("raceKm", number),
        runs: it.get("runs", int),
        has_unknown_km: it.maybe("hasUnknownKm", yes) == Some(true),
        quality_runs: it.get("kinds", |it| it.get("run_quality").map_or(0, int)),
        unnamed: it.get("unnamed", list(unnamed)),
    }
}

fn pain(value: &Value) -> PainConfig {
    let it = Object::new(value);
    // About an emergency sign, which isn't pain.
    it.skip(&["emergencyUndoMinutes"]);
    PainConfig {
        tendon_max: it.get("tendonMax", int),
        joint_max: it.get("jointMax", int),
        muscle_max: it.get("muscleMax", int),
        bone_edge_max: it.get("boneEdgeMax", int),
        ceiling: it.get("ceiling", int),
        severe: it.get("severe", int),
        settled_max: it.get("settledMax", int),
        worse_days_to_stop: it.get("worseDaysToStop", int),
        watch_days_to_stop: it.get("watchDaysToStop", int),
        better_by: it.get("betterBy", number),
        average_up_to_worse: it.get("averageUpToWorse", number),
        average_up_to_watch: it.get("averageUpToWatch", number),
        settled_mornings: it.get("settledMornings", int),
        muscle_strain_days: it.get("muscleStrainDays", int),
        managed_after_days: it.get("managedAfterDays", int),
        min_check_ins: it.get("minCheckIns", int) as usize,
        resolved_after_days: it.get("resolvedAfterDays", int),
        resolved_max: it.get("resolvedMax", int),
        known_min_days: it.get("knownMinDays", int),
        known_min_runs: it.get("knownMinRuns", int),
        known_min_lifts: it.get("knownMinLifts", int),
        known_hold_days: it.get("knownHoldDays", int),
        review_quiet_days: it.get("reviewQuietDays", int),
        review_extra_pain: it.get("reviewExtraPain", int),
        suggest_visit_days: it.get("suggestVisitDays", int),
        deep_hip_suggest_days: it.get("deepHipSuggestDays", int),
        step: it.get("step", number),
        return_step: it.get("returnStep", number),
        time_off_days: it.get("timeOffDays", int),
        watch_share: it.get("watchShare", number),
        after_worse_share: it.get("afterWorseShare", number),
        runs_before_quality: it.get("runsBeforeQuality", int),
        tendon_quiet_max: it.get("tendonQuietMax", int),
        joint_max_share_of_week: it.get("jointMaxShareOfWeek", number),
        bone_edge_week_share: it.get("boneEdgeWeekShare", number),
        bone_return_step: it.get("boneReturnStep", number),
        bone_edge_quality_after_days: it.get("boneEdgeQualityAfterDays", int),
        bone_edge_after_over_share: it.get("boneEdgeAfterOverShare", number),
        bone_edge_runs_after_over: it.get("boneEdgeRunsAfterOver", int),
        bone_stress_week_share: it.get("boneStressWeekShare", number),
        bone_stress_quality_share: it.get("boneStressQualityShare", number),
    }
}

/// Most of these are for rules that aren't here yet.
fn training(value: &Value) -> TrainingConfig {
    TrainingConfig {
        run_cap_floor_km: number(&value["runCapFloorKm"]),
        min_usual_week_km: number(&value["minUsualWeekKm"]),
        start_runs_per_week: int(&value["startRunsPerWeek"]),
        breaks: list(|it| int(&it["daysOff"]))(&value["breaks"]),
    }
}

// What comes out

fn status(value: &Value) -> PainStatus {
    let it = Object::new(value);
    PainStatus {
        issue_id: it.get("issueID", text),
        area: it.get("area", area),
        side: it.maybe("side", side),
        tissue: it.get("tissue", tissue),
        day: it.get("day", day),
        state: it.get("state", state),
        since: it.get("since", day),
        cause: it.get("cause", cause),
        stop_signs: it.get("stopSigns", list(sign)),
        max_pain: it.get("maxPain", int),
        needs_check_in: it.get("needsCheckIn", yes),
        asks_for_hop: it.get("asksForHop", yes),
        allows_weight_increase: it.get("allowsWeightIncrease", yes),
        suggestions: it.get("suggestions", list(suggestion)),
        limits: it.get("limits", limits),
        later_limits: it.get("laterLimits", limits),
        week_cap_from: it.get("weekCapFrom", day),
        allows_short_run_by_hand: it.get("allowsShortRunByHand", yes),
        race_limits: it.get("raceLimits", limits),
        is_told_no_speed: it.maybe("isToldNoSpeed", yes) == Some(true),
    }
}

/// The name of an enum's case, and what is in it.
fn case(value: &Value) -> (&str, &Value) {
    let fields = value.as_object().unwrap();
    assert_eq!(fields.len(), 1, "{value}");
    let (name, inside) = fields.iter().next().unwrap();
    (name, inside)
}

fn cause(value: &Value) -> PainCause {
    let (name, inside) = case(value);
    let words = [
        ("toldNotToRun", PainCause::ToldNotToRun),
        ("worseTooLong", PainCause::WorseTooLong),
        ("notImproving", PainCause::NotImproving),
        ("gettingWorse", PainCause::GettingWorse),
        ("overLimitNotSettled", PainCause::OverLimitNotSettled),
        ("overLimitTwice", PainCause::OverLimitTwice),
        ("morningOverLimit", PainCause::MorningOverLimit),
        ("averageUp", PainCause::AverageUp),
        ("suddenStrain", PainCause::SuddenStrain),
        ("painOnHealingBone", PainCause::PainOnHealingBone),
        ("notYetSettled", PainCause::NotYetSettled),
        ("new", PainCause::New),
        ("settled", PainCause::Settled),
        ("clearedByVisit", PainCause::ClearedByVisit),
        ("tooLittleToTell", PainCause::TooLittleToTell),
        ("notWithinLimits", PainCause::NotWithinLimits),
        ("alreadyHad", PainCause::AlreadyHad),
        ("withinLimits", PainCause::WithinLimits),
        ("calm", PainCause::Calm),
    ];
    match name {
        "sign" => PainCause::Sign(Object::new(inside).get("_0", sign)),
        name => word(&name.into(), &words),
    }
}

fn suggestion(value: &Value) -> Suggestion {
    match case(value) {
        ("stillThere", it) => Suggestion::StillThere {
            count: Object::new(it).get("count", int),
        },
        ("groinOrDeepHip", _) => Suggestion::GroinOrDeepHip,
        ("suddenStrain", _) => Suggestion::SuddenStrain,
        _ => panic!("unknown suggestion: {value}"),
    }
}

fn limits(value: &Value) -> Limits {
    let it = Object::new(value);
    // No pain rule sets these, so the limits here don't have them.
    assert_eq!(it.get("lift", text), "normal");
    assert!(!it.get("forbidsLifts", yes) && it.maybe("maxMinutes", int).is_none());
    let area_limit = |value: &Value| match int(value) {
        0 => AreaLimit::NoIncrease,
        1 => AreaLimit::GoEasy,
        2 => AreaLimit::Avoid,
        3 => AreaLimit::Stop,
        _ => panic!("unknown limit: {value}"),
    };
    Limits {
        blocked_runs: it.get("blockedRuns", |it| {
            RunKinds::from_bits(u8::try_from(int(it)).unwrap()).unwrap()
        }),
        forbids_runs: it.get("forbidsRuns", yes),
        max_run_km: it.maybe("maxRunKm", number),
        planned_share: it.get("plannedShare", number),
        max_week_km: it.maybe("maxWeekKm", number),
        max_share_of_week: it.maybe("maxShareOfWeek", number),
        is_run_walk: it.get("isRunWalk", yes),
        no_hills: it.get("noHills", yes),
        rest_day_between_runs: it.get("restDayBetweenRuns", yes),
        runs_per_week: it.maybe("runsPerWeek", int),
        quality_per_week: it.maybe("qualityPerWeek", int),
        run_step: it.maybe("runStep", number),
        week_step: it.maybe("weekStep", number),
        ride: it.get("ride", ride),
        allows_walk: it.get("allowsWalk", yes),
        areas: it.get("areas", by_name(area, area_limit)),
        avoid_exercises: it.get("avoidExercises", list(text)).into_iter().collect(),
    }
}
