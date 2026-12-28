//! Reads what the app saves, in the words that Swift writes it.
use std::collections::BTreeMap;

use rules::pain::{
    AlreadyHad, BodySide, CheckInMoment, PainCause, PainCheckIn, PainIssue, PainLevel, PainRecord,
    PainSession, PainSign, PainStatus, RunningBefore, SeenBy, SessionKind, Suggestion,
    TissueAnswer, Trend, Visit, VisitLimits, VisitResult,
};
use rules::{
    AreaLimit, Break, Cleared, Clearing, DayLog, Effort, LegWork, Lift, Limits, Moment,
    OtherWorkout, PainConfig, Report, Ride, Run, RunBreak, RunKind, RunKinds, Sessions,
    TrainingConfig, TrainingDay, UnnamedRun, Walk,
};
use serde_json::Value;

use super::{
    Object, area, by_name, day, int, list, number, ride, sign, state, text, tissue, word, yes,
};

// What goes in

pub fn moment(value: &Value) -> Moment {
    Moment::new(number(value)).unwrap()
}

pub fn reports(value: &Value) -> BTreeMap<PainSign, Vec<Report>> {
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

pub fn side(value: &Value) -> BodySide {
    word(
        value,
        &[("left", BodySide::Left), ("right", BodySide::Right)],
    )
}

pub fn issue(value: &Value) -> PainIssue {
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

pub fn before(value: &Value) -> RunningBefore {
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

pub fn check_in(value: &Value) -> PainCheckIn {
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

pub fn visit(value: &Value) -> Visit {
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

pub fn record(value: &Value) -> PainRecord {
    let it = Object::new(value);
    let mut record = PainRecord::new(it.get("issue", issue));
    it.get("checkIns", list(check_in))
        .into_iter()
        .for_each(|it| record.add_check_in(it));
    it.get("visits", list(visit))
        .into_iter()
        .for_each(|it| record.add_visit(it));
    record
}

pub fn log(value: &Value) -> DayLog {
    let it = Object::new(value);
    // For hard sessions, which aren't here.
    it.skip(&["hardRuns", "best"]);
    DayLog {
        days: it.get("days", list(training_day)),
        from: it.maybe("from", day),
        through: it.get("through", day),
        stated_longest_km: it.maybe("statedLongestKm", number),
        usual_lift_sets: it.maybe("usualLiftSets", int),
        has_empty_start: it.maybe("hasEmptyStart", yes) == Some(true),
        gap: it.maybe("gap", |it| match list(day)(it)[..] {
            [first, last] => (first, last),
            _ => panic!("not two days: {it}"),
        }),
    }
}

fn training_day(value: &Value) -> TrainingDay {
    let it = Object::new(value);
    // For planning a week.
    it.skip(&[
        "easyRuns",
        "steadyKm",
        "steadyMinutes",
        "longestRideMinutes",
    ]);
    let unnamed = |value: &Value| {
        let it = Object::new(value);
        UnnamedRun {
            km: it.get("km", number),
            is_hard: it.maybe("isHard", yes),
        }
    };
    let is = |name| it.maybe(name, yes) == Some(true);
    TrainingDay {
        day: it.get("day", day),
        run_km: it.get("runKm", number),
        longest_run_km: it.get("longestRunKm", number),
        race_km: it.get("raceKm", number),
        possible_race_km: it.maybe("possibleRaceKm", number),
        runs: it.get("runs", int),
        has_unknown_km: is("hasUnknownKm"),
        lifts: it.get("lifts", int),
        is_training: is("isTraining"),
        is_only_other: is("isOnlyOther"),
        has_hard_run: is("hasHardRun"),
        is_hard_guess: is("isHardGuess"),
        has_heavy_legs: is("hasHeavyLegs"),
        quality_runs: it.get("kinds", |it| it.get("run_quality").map_or(0, int)),
        unnamed: it.get("unnamed", list(unnamed)),
        load: it.maybe("load", number),
        least_load: it.maybe("leastLoad", number),
        sessions: it.get("sessions", list(text)).into_iter().collect(),
    }
}

pub fn sessions(value: &Value) -> Sessions {
    let it = Object::new(value);
    Sessions {
        runs: it.get("runs", list(run)),
        lifts: it.get("lifts", list(lift)),
        rides: it.get("rides", list(ride_done)),
        walks: it.get("walks", list(walk)),
        others: it.get("others", list(other)),
    }
}

fn effort(value: &Value) -> Effort {
    let it = Object::new(value);
    Effort {
        value: it.get("value", number),
        is_own: it.get("source", |it| word(it, &[("user", true), ("apple", false)])),
    }
}

fn run(value: &Value) -> Run {
    let it = Object::new(value);
    let kinds = [
        ("easy", RunKind::Easy),
        ("long", RunKind::Long),
        ("quality", RunKind::Quality),
        ("race", RunKind::Race),
    ];
    Run {
        id: it.get("id", text),
        day: it.get("day", day),
        start: it.get("start", moment),
        minutes: it.get("minutes", number),
        km: it.get("km", number),
        kind: it.maybe("kind", |it| word(it, &kinds)),
        may_be_race: it.maybe("mayBeRace", yes),
        effort: it.maybe("effort", effort),
    }
}

fn lift(value: &Value) -> Lift {
    let it = Object::new(value);
    Lift {
        id: it.get("id", text),
        day: it.get("day", day),
        minutes: it.maybe("minutes", number),
        sets: it.maybe("sets", int),
        effort: it.maybe("effort", effort),
        legs: it.get("legs", |value| match case(value) {
            ("hardSets", it) => LegWork::HardSets(Object::new(it).get("_0", int)),
            (name, _) => {
                let words = [
                    ("unknown", LegWork::Unknown),
                    ("none", LegWork::None),
                    ("trained", LegWork::Trained),
                ];
                word(&name.into(), &words)
            }
        }),
        is_from_other_app: it.get("isFromOtherApp", yes),
    }
}

fn ride_done(value: &Value) -> Ride {
    let it = Object::new(value);
    Ride {
        id: it.get("id", text),
        day: it.get("day", day),
        minutes: it.get("minutes", number),
        effort: it.maybe("effort", effort),
        is_planned: it.get("isPlanned", yes),
    }
}

fn walk(value: &Value) -> Walk {
    let it = Object::new(value);
    Walk {
        id: it.get("id", text),
        day: it.get("day", day),
        minutes: it.get("minutes", number),
        is_planned: it.get("isPlanned", yes),
    }
}

fn other(value: &Value) -> OtherWorkout {
    let it = Object::new(value);
    OtherWorkout {
        id: it.get("id", text),
        day: it.get("day", day),
        minutes: it.get("minutes", number),
        effort: it.maybe("effort", effort),
    }
}

pub fn pain(value: &Value) -> PainConfig {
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

pub fn training(value: &Value) -> TrainingConfig {
    let it = Object::new(value);
    // For questions, and for rules that aren't here yet.
    it.skip(&[
        "longestRunAsksAgainKm",
        "runStep",
        "runStepRiskAccepted",
        "acwrHigh",
        "acwrMinUsualKm",
        "loadMinUsual",
        "maxDaysInRow",
        "races",
    ]);
    TrainingConfig {
        run_cap_floor_km: it.get("runCapFloorKm", number),
        race_asks_above: it.get("raceAsksAbove", number),
        race_asks_from_km: it.get("raceAsksFromKm", number),
        min_usual_week_km: it.get("minUsualWeekKm", number),
        join_runs_within_minutes: it.get("joinRunsWithinMinutes", number),
        rest_ride_max_minutes: it.get("restRideMaxMinutes", number),
        easy_effort: it.get("easyEffort", number),
        long_effort: it.get("longEffort", number),
        quality_effort: it.get("qualityEffort", number),
        lift_effort: it.get("liftEffort", number),
        other_effort: it.get("otherEffort", number),
        hard_effort: it.get("hardEffort", number),
        heavy_leg_sets: it.get("heavyLegSets", int),
        minutes_per_set: it.get("minutesPerSet", number),
        unknown_lift_sets: it.get("unknownLiftSets", int),
        lift_max_minutes: it.get("liftMaxMinutes", number),
        other_app_lift_minutes: it.get("otherAppLiftMinutes", number),
        counts_from_minutes: it.get("countsFromMinutes", number),
        start_runs_per_week: it.get("startRunsPerWeek", int),
        breaks: it.get(
            "breaks",
            list(|value| {
                let it = Object::new(value);
                Break {
                    days_off: it.get("daysOff", int),
                    share: it.get("share", number),
                    is_run_walk: it.get("isRunWalk", yes),
                }
            }),
        ),
    }
}

// What comes out

pub fn status(value: &Value) -> PainStatus {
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

pub fn run_break(value: &Value) -> RunBreak {
    let it = Object::new(value);
    RunBreak {
        days_off: it.maybe("daysOff", int),
        is_run_walk: it.get("isRunWalk", yes),
        max_week_km: it.maybe("maxWeekKm", number),
    }
}

/// The name of an enum's case, and what is in it.
pub fn case(value: &Value) -> (&str, &Value) {
    let fields = value.as_object().unwrap();
    assert_eq!(fields.len(), 1, "{value}");
    let (name, inside) = fields.iter().next().unwrap();
    (name, inside)
}

pub fn cause(value: &Value) -> PainCause {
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

pub fn suggestion(value: &Value) -> Suggestion {
    match case(value) {
        ("stillThere", it) => Suggestion::StillThere {
            count: Object::new(it).get("count", int),
        },
        ("groinOrDeepHip", _) => Suggestion::GroinOrDeepHip,
        ("suddenStrain", _) => Suggestion::SuddenStrain,
        _ => panic!("unknown suggestion: {value}"),
    }
}

pub fn limits(value: &Value) -> Limits {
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
