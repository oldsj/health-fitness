//! Reads what the app saves, in the words that Swift writes it.
use std::collections::{BTreeMap, BTreeSet};

use rules::pain::{
    AlreadyHad, BodySide, CheckInMoment, PainCause, PainCheckIn, PainIssue, PainLevel, PainRecord,
    PainSession, PainSign, PainStatus, RunningBefore, SeenBy, SessionKind, Suggestion,
    TissueAnswer, Trend, Visit, VisitLimits, VisitResult,
};
use rules::{
    AfterRace, AreaLimit, BestResult, Block, Break, Caution, CautionConfig, CautionSign, Cleared,
    Clearing, DailyRules, DayLog, DistanceUnit, EarlierPlan, Effort, EmergencySign, Feel,
    FiredRule, FreeDay, HardResult, HardRun, LegWork, Length, Lift, LiftLimit, Limits,
    MissingInput, Moment, OtherWorkout, Paces, PainConfig, PlanConfig, PlannedLift, PlannedRun,
    RaceRecovery, Recovery, RecoveryBand, RecoveryCaution, RecoveryScore, RecoveryStatus, Report,
    Ride, RuleId, RuleReason, Run, RunBreak, RunKind, RunKinds, Sessions, Step, StepEffort,
    TrainingConfig, TrainingDay, TrainingLevel, UnnamedRun, Walk, Week, WeekRule, Wellbeing,
    WellbeingDay, Workout, WorkoutKind,
};
use serde_json::Value;

use super::{
    Object, area, by_name, day, int, list, number, ride, sign, state, text, tissue, word, yes,
};

// What goes in

pub fn moment(value: &Value) -> Moment {
    Moment::new(number(value)).unwrap()
}

fn report(value: &Value) -> Report {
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
        easy_only_since: it.maybe("easyOnlySince", day),
    }
}

fn reports(value: &Value) -> BTreeMap<PainSign, Vec<Report>> {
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
    it.skip(&["easyRuns", "longestRideMinutes"]);
    let unnamed = |value: &Value| {
        let it = Object::new(value);
        // For planning a week too.
        it.skip(&["isShort"]);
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
        is_only_walk: is("isOnlyWalk"),
        has_hard_run: is("hasHardRun"),
        is_hard_guess: is("isHardGuess"),
        has_heavy_legs: is("hasHeavyLegs"),
        quality_runs: it.get("kinds", |it| it.get("run_quality").map_or(0, int)),
        unnamed: it.get("unnamed", list(unnamed)),
        steady_km: it.get("steadyKm", number),
        steady_minutes: it.get("steadyMinutes", number),
        load: it.maybe("load", number),
        least_load: it.maybe("leastLoad", number),
        sessions: it.get("sessions", list(text)).into_iter().collect(),
    }
}

pub fn sessions(value: &Value) -> Sessions {
    let it = Object::new(value);
    it.skip(&["today"]);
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
        effort: it.maybe("effort", effort),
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
        emergency_undo_minutes: it.get("emergencyUndoMinutes", number),
    }
}

pub fn training(value: &Value) -> TrainingConfig {
    let it = Object::new(value);
    // Only for a question.
    it.skip(&["longestRunAsksAgainKm"]);
    TrainingConfig {
        run_step: it.get("runStep", number),
        run_step_risk_accepted: it.get("runStepRiskAccepted", number),
        run_cap_floor_km: it.get("runCapFloorKm", number),
        race_asks_above: it.get("raceAsksAbove", number),
        race_asks_from_km: it.get("raceAsksFromKm", number),
        min_usual_week_km: it.get("minUsualWeekKm", number),
        join_runs_within_minutes: it.get("joinRunsWithinMinutes", number),
        acwr_high: it.get("acwrHigh", number),
        acwr_min_usual_km: it.get("acwrMinUsualKm", number),
        load_min_usual: it.get("loadMinUsual", number),
        max_days_in_row: it.get("maxDaysInRow", int),
        rest_ride_max_minutes: it.get("restRideMaxMinutes", number),
        long_walk_minutes: it.get("longWalkMinutes", number),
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
        races: it.get(
            "races",
            list(|value| {
                let it = Object::new(value);
                RaceRecovery {
                    km: it.get("km", number),
                    rest_days: it.get("restDays", int),
                    easy_until_day: it.get("easyUntilDay", int),
                }
            }),
        ),
    }
}

pub fn caution(value: &Value) -> CautionConfig {
    let it = Object::new(value);
    CautionConfig {
        easy: it.get("easy", int),
        rest: it.get("rest", int),
    }
}

fn level(value: &Value) -> TrainingLevel {
    let words = [
        ("relaxed", TrainingLevel::Relaxed),
        ("normal", TrainingLevel::Normal),
        ("aggressive", TrainingLevel::Aggressive),
    ];
    word(value, &words)
}

/// Most of it is for planning a week.
pub fn plan(value: &Value) -> PlanConfig {
    let mix = &value["mix"];
    PlanConfig {
        level: level(&value["level"]),
        runs: ["long", "quality", "easy"].map(|kind| int(&mix[kind])),
        is_mix_guessed: yes(&value["isMixGuessed"]),
        long_share_max: number(&value["longShareMax"]),
        run_walk_weeks: value["runWalkWeeks"].as_array().unwrap().len() as i64,
        pace_minutes: number(&value["paceMinutes"]),
        derived_max_days: int(&value["derivedMaxDays"]),
    }
}

/// What the check of a week needs of it.
pub fn week(value: &Value) -> Week {
    let free = |value: &Value| {
        let it = Object::new(value);
        let free = FreeDay {
            minutes: it.maybe("minutes", int),
            allows_two: it.get("allowsTwo", yes),
        };
        (it.get("weekday", int), free)
    };
    Week {
        free_days: list(free)(&value["freeDays"]).into_iter().collect(),
        days_off: BTreeSet::new(),
        max_train_days: int(&value["maxTrainDays"]),
        race_km: None,
        paces: Paces::default(),
    }
}

pub fn week_rule(value: &Value) -> Option<WeekRule> {
    let words = [
        ("W1", Some(WeekRule::HardRunsApart)),
        ("W2", Some(WeekRule::FreshLegs)),
        ("W3", Some(WeekRule::LiftsApart)),
        ("W4", Some(WeekRule::NoLiftOnLongRun)),
        ("W5", Some(WeekRule::RestDays)),
        ("W6", Some(WeekRule::BeforeRace)),
        ("W7", Some(WeekRule::FreeDays)),
        // Too many runs, or too close together.
        ("daily", None),
    ];
    word(value, &words)
}

/// A hard session as a run with steps, the person's paces, and how far Swift says it goes.
pub struct SavedSession {
    pub paces: Paces,
    pub usual_pace: Option<f64>,
    pub blocks: Vec<Block>,
    pub km: f64,
}

pub fn session(value: &Value) -> SavedSession {
    let it = Object::new(value);
    let best = |value: &Value| {
        let it = Object::new(value);
        BestResult {
            day: it.get("day", day),
            km: it.get("km", number),
            seconds: it.get("seconds", number),
        }
    };
    let hard_run = |value: &Value| {
        let results = [
            ("on_target", HardResult::OnTarget),
            ("too_hard", HardResult::TooHard),
            ("between", HardResult::Between),
        ];
        HardRun {
            day: day(&value["day"]),
            result: value.get("result").map(|it| word(it, &results)),
        }
    };
    let effort = if it.get("isThreshold", yes) {
        StepEffort::Threshold
    } else {
        StepEffort::Hard
    };
    let easy = |seconds| Step {
        effort: StepEffort::Easy,
        length: Length::Seconds(seconds),
    };
    let set = |value: &Value| {
        let it = Object::new(value);
        let length = it.get("hard", |value| match case(value) {
            ("seconds", it) => Length::Seconds(number(&it["_0"])),
            ("km", it) => Length::Km(number(&it["_0"])),
            _ => panic!("unknown length: {value}"),
        });
        let mut steps = vec![Step { effort, length }];
        let between = it.get("easySeconds", number);
        steps.extend((between > 0.0).then(|| easy(between)));
        Block {
            repeats: it.get("count", int),
            steps,
        }
    };
    let around = Block {
        repeats: 1,
        steps: vec![easy(600.0)],
    };
    let mut blocks = vec![around.clone()];
    blocks.extend(it.get("sets", list(set)));
    blocks.push(around);
    SavedSession {
        paces: Paces {
            best: it.maybe("best", best),
            hard_runs: it.get("hardRuns", list(hard_run)),
        },
        usual_pace: it.maybe("usualPace", number),
        blocks,
        km: it.get("km", number),
    }
}

fn feel(value: &Value) -> Feel {
    let feels = [
        ("fine", Feel::Fine),
        ("tired", Feel::Tired),
        ("ill", Feel::Ill),
    ];
    word(value, &feels)
}

pub fn wellbeing(value: &Value) -> WellbeingDay {
    let it = Object::new(value);
    WellbeingDay {
        day: it.get("day", day),
        feel: it.maybe("feel", |value| {
            let it = Object::new(value);
            (it.get("at", moment), it.get("feel", feel))
        }),
        ill: it.get("ill", list(report)),
        emergencies: it.get("emergencies", by_name(emergency, list(report))),
    }
}

fn emergency(value: &Value) -> EmergencySign {
    let words = [
        ("chest_pain", EmergencySign::ChestPain),
        ("fainted", EmergencySign::Fainted),
        ("short_of_breath", EmergencySign::ShortOfBreath),
        ("chest_faint_or_breath", EmergencySign::ChestFaintOrBreath),
        ("back_nerves", EmergencySign::BackNerves),
        ("pain_with_effort", EmergencySign::PainWithEffort),
        ("almost_fainted", EmergencySign::AlmostFainted),
        ("racing_heart", EmergencySign::RacingHeart),
    ];
    word(value, &words)
}

pub fn recovery(value: &Value) -> Recovery {
    let it = Object::new(value);
    // What the cautions come from.
    it.skip(&["missedSleep", "trend"]);
    Recovery {
        day: it.get("day", day),
        status: it.get("status", |value| match case(value) {
            ("scored", it) => RecoveryStatus::Scored(score(&it["_0"])),
            ("waiting", _) => RecoveryStatus::Waiting,
            ("calibrating" | "noNight" | "noReadings", _) => RecoveryStatus::Unknown,
            _ => panic!("unknown status: {value}"),
        }),
        knows_sleep: it.maybe("hoursAsleep", number).is_some(),
        cautions: it.get("cautions", list(recovery_caution)),
    }
}

fn score(value: &Value) -> RecoveryScore {
    let bands = [
        ("ready", RecoveryBand::Ready),
        ("low", RecoveryBand::Low),
        ("veryLow", RecoveryBand::VeryLow),
    ];
    let has = |name: &str| value.get(name).is_some_and(|it| !it.is_null());
    RecoveryScore {
        band: word(&value["band"], &bands),
        has_heart: has("heartBand"),
        is_full: has("hrv") && has("heartRate") && !yes(&value["isProvisional"]),
    }
}

fn recovery_caution(value: &Value) -> RecoveryCaution {
    let words = [
        ("recoveryLow", RecoveryCaution::Low),
        ("recoveryVeryLow", RecoveryCaution::VeryLow),
        ("veryLowTwoMornings", RecoveryCaution::VeryLowTwoMornings),
        ("sleptShort", RecoveryCaution::SleptShort),
        ("hrvTrendLow", RecoveryCaution::HrvTrendLow),
    ];
    word(value, &words)
}

pub fn workout(value: &Value) -> Workout {
    let value = Object::new(value);
    let runs = [
        ("run_easy", RunKind::Easy),
        ("run_long", RunKind::Long),
        ("run_quality", RunKind::Quality),
        ("race", RunKind::Race),
    ];
    let run = value.maybe("run", |value| {
        let it = Object::new(value);
        PlannedRun {
            km: it.get("km", number),
            effort: it.get("effort", int),
            no_hills: it.get("noHills", yes),
            is_run_walk: it.get("isRunWalk", yes),
        }
    });
    let lift = value.maybe("lift", |value| {
        let it = Object::new(value);
        PlannedLift {
            is_light: it.get("isLight", yes),
            avoid: it.get("avoid", list(area)).into_iter().collect(),
            go_easy: it.get("goEasy", list(area)).into_iter().collect(),
            has_light_legs: it.get("hasLightLegs", yes),
            most_sets: it.maybe("mostSets", int),
        }
    });
    Workout {
        kind: match value.get("kind", text).as_str() {
            "lift" => WorkoutKind::Lift(lift),
            "ride" => WorkoutKind::Ride,
            "walk" => WorkoutKind::Walk,
            "rest" => WorkoutKind::Rest,
            kind => WorkoutKind::Run(word(&kind.into(), &runs), run),
        },
        minutes: value.maybe("minutes", int),
        is_light: value.get("isLight", yes),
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
    let lifts = [
        ("normal", LiftLimit::Normal),
        ("light", LiftLimit::Light),
        ("none", LiftLimit::None),
    ];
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
        lift: it.get("lift", |it| word(it, &lifts)),
        forbids_lifts: it.get("forbidsLifts", yes),
        areas: it.get("areas", by_name(area, area_limit)),
        max_minutes: it.maybe("maxMinutes", int),
        avoid_exercises: it.get("avoidExercises", list(text)).into_iter().collect(),
    }
}

pub fn rules(value: &Value) -> DailyRules {
    let it = Object::new(value);
    let fired = |value: &Value| {
        let it = Object::new(value);
        FiredRule {
            rule: it.get("rule", rule),
            reasons: it.get("reasons", list(reason)),
            limits: it.get("limits", limits),
        }
    };
    DailyRules {
        day: it.get("day", day),
        fired: it.get("fired", list(fired)),
        limits: it.get("limits", limits),
        by_hand: it.get("byHand", limits),
        later: it.get("later", limits),
        start: it.get("start", limits),
        start_week: it.maybe("startWeek", int),
        is_back_from_emergency: it.get("isBackFromEmergency", yes),
        is_easy_only: it.get("isEasyOnly", yes),
        wellbeing: it.get("wellbeing", |value| {
            let it = Object::new(value);
            Wellbeing {
                emergencies: it.get("emergencies", list(emergency)),
                is_cleared: it.get("isCleared", yes),
                is_easy_only: it.get("isEasyOnly", yes),
                is_ill: it.get("isIll", yes),
                easy_days_left: it.get("easyDaysLeft", int),
                days_ill: it.get("daysIll", int),
                is_first_run_short: it.get("isFirstRunShort", yes),
                is_first_day_back: it.get("isFirstDayBack", yes),
                was_emergency: it.get("wasEmergency", yes),
                feel: it.maybe("feel", feel),
            }
        }),
        first_run_km: it.maybe("firstRunKm", number),
        is_short_run_left: it.get("isShortRunLeft", yes),
        caution: it.get("caution", |value| {
            let it = Object::new(value);
            Caution {
                signs: it.get("signs", list(caution_sign)),
                has_run_more: it.get("hasRunMore", yes),
                has_trained_more: it.get("hasTrainedMore", yes),
            }
        }),
        pain: it.get("pain", list(status)),
        run_cap_km: it.get("runCapKm", number),
        km_today: it.maybe("kmToday", number),
        running_ratio: it.maybe("acwr", number),
        missing: it.get("missing", list(missing)),
    }
}

fn rule(value: &Value) -> RuleId {
    let words = [
        ("R0", RuleId::Emergency),
        ("R1", RuleId::Ill),
        ("R2", RuleId::Stop),
        ("R3", RuleId::AlreadyTrained),
        ("R4", RuleId::GettingWorse),
        ("R5", RuleId::AfterRace),
        ("R6", RuleId::RestDue),
        ("R7", RuleId::RunDown),
        ("R8", RuleId::TakeItEasy),
        ("R9", RuleId::Spacing),
        ("R10", RuleId::PainLimits),
        ("R11", RuleId::DistanceCap),
        ("R12", RuleId::BackFromBreak),
        ("R13", RuleId::RaceWeek),
        ("R14", RuleId::Time),
        ("old", RuleId::OldData),
    ];
    word(value, &words)
}

fn reason(value: &Value) -> RuleReason {
    let (name, inside) = case(value);
    let it = Object::new(inside);
    match name {
        "emergency" => RuleReason::Emergency {
            signs: it.get("_0", list(emergency)),
            is_cleared: it.get("isCleared", yes),
        },
        "ill" => RuleReason::Ill,
        "easyDayAfterIll" => RuleReason::EasyDayAfterIll,
        "easyDayAfterEmergency" => RuleReason::EasyDayAfterEmergency,
        "easyOnly" => RuleReason::EasyOnly,
        "soreSpot" => RuleReason::SoreSpot {
            issue_id: it.get("issueID", text),
            area: it.get("area", area),
            state: it.get("state", state),
            cause: it.get("cause", cause),
        },
        "soreSpotNotDescribed" => RuleReason::SoreSpotNotDescribed,
        "noCheckIn" => RuleReason::NoCheckIn {
            issue_id: it.get("issueID", text),
        },
        "doneForToday" => RuleReason::DoneForToday,
        "afterRace" => RuleReason::AfterRace(it.get("_0", |value| {
            let it = Object::new(value);
            AfterRace {
                days_since: it.get("daysSince", int),
                km: it.get("km", number),
                is_rest: it.get("isRest", yes),
                is_only_possible: it.get("isOnlyPossible", yes),
            }
        })),
        "daysInRow" => RuleReason::DaysInRow(it.get("_0", int)),
        "caution" => RuleReason::Caution {
            points: it.get("points", int),
            signs: it.get("_1", list(caution_sign)),
        },
        "recoveryForLevel" => {
            RuleReason::RecoveryForLevel(it.get("_0", recovery_caution), it.get("_1", level))
        }
        "nothingSaysFine" => RuleReason::NothingSaysFine,
        "hardRunYesterday" => RuleReason::HardRunYesterday,
        "heavyLegsYesterday" => RuleReason::HeavyLegsYesterday,
        "yesterdayUnknown" => RuleReason::YesterdayUnknown,
        "runCap" => RuleReason::RunCap {
            km: it.get("km", number),
            longest_km: it.maybe("longestKm", number),
        },
        "backFromBreak" => RuleReason::BackFromBreak(it.get("_0", run_break)),
        "longestRunNotSaid" => RuleReason::LongestRunNotSaid,
        "runWalkStart" => RuleReason::RunWalkStart {
            week: it.get("week", int),
        },
        "raceSoon" => RuleReason::RaceSoon {
            days: it.get("days", int),
        },
        "shortOfTime" => RuleReason::ShortOfTime {
            minutes: it.get("minutes", int),
            needed: it.get("needed", int),
        },
        "oldData" => RuleReason::OldData {
            days: it.get("days", int),
        },
        _ => panic!("unknown reason: {value}"),
    }
}

fn caution_sign(value: &Value) -> CautionSign {
    match case(value) {
        ("recovery", it) => CautionSign::Recovery(Object::new(it).get("_0", recovery_caution)),
        ("tired", _) => CautionSign::Tired,
        ("highRatio", it) => CautionSign::HighRatio(Object::new(it).get("_0", number)),
        ("soreSpot", _) => CautionSign::SoreSpot,
        _ => panic!("unknown sign: {value}"),
    }
}

fn missing(value: &Value) -> MissingInput {
    match case(value) {
        ("recoveryScore", _) => MissingInput::RecoveryScore,
        ("hoursAsleep", _) => MissingInput::HoursAsleep,
        ("feel", _) => MissingInput::Feel,
        ("painCheckIn", it) => MissingInput::PainCheckIn {
            issue_id: Object::new(it).get("issueID", text),
        },
        ("training", _) => MissingInput::Training,
        ("longestRun", _) => MissingInput::LongestRun,
        _ => panic!("unknown input: {value}"),
    }
}

/// What a workout takes the place of.
pub fn earlier_plan(value: &Value) -> EarlierPlan {
    let it = Object::new(value);
    it.skip(&["day", "kind"]);
    EarlierPlan {
        minutes: it.maybe("minutes", int),
        km: it.maybe("km", number),
        effort: it.maybe("effort", int),
        is_light: it.maybe("isLight", yes),
    }
}

/// A rounded distance, as Rust and as Swift have it.
pub fn distance(value: &Value) -> (f64, f64) {
    let it = Object::new(value);
    let units = [("km", DistanceUnit::Km), ("miles", DistanceUnit::Miles)];
    let unit = it.get("unit", |it| word(it, &units));
    let mine = unit.rounded_down(it.get("km", number), it.get("isGrowing", yes));
    (mine, it.get("rounded", number))
}
