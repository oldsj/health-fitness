//! What today may hold at most: every rule for the day, and the strictest of them. The table is in
//! docs/recommendation.md.
use alloc::string::String;
use alloc::vec;
use alloc::vec::Vec;

use crate::caution::{Caution, CautionSign, Recovery, RecoveryCaution, RecoveryStatus};
use crate::limits::lower;
use crate::pain::{BodyArea, PainCause, PainRecord, PainSign, PainState, PainStatus};
use crate::running::{AfterRace, RunBreak};
use crate::wellbeing::{
    EmergencySign, FIRST_RUN_MINUTES, Feel, LONG_ILL_DAYS, Wellbeing, WellbeingDay,
};
use crate::{Config, Day, DayLog, LiftLimit, Limits, RideLimit, RunKinds, TrainingLevel};

/// The daily rules, in the order of the table.
#[derive(Clone, Copy, PartialEq, Eq, PartialOrd, Ord, Debug)]
pub enum RuleId {
    /// R0
    Emergency,
    /// R1
    Ill,
    /// R2
    Stop,
    /// R3
    AlreadyTrained,
    /// R4
    GettingWorse,
    /// R5
    AfterRace,
    /// R6
    RestDue,
    /// R7
    RunDown,
    /// R8
    TakeItEasy,
    /// R9
    Spacing,
    /// R10
    PainLimits,
    /// R11
    DistanceCap,
    /// R12
    BackFromBreak,
    /// R13
    RaceWeek,
    /// R14
    Time,
    /// Not in the table: what the phone last sent is too old.
    OldData,
}

/// Why a rule fired, with the values that did it.
#[derive(Clone, PartialEq, Debug)]
pub enum RuleReason {
    Emergency {
        signs: Vec<EmergencySign>,
        is_cleared: bool,
    },
    Ill,
    EasyDayAfterIll,
    EasyDayAfterEmergency,
    /// A doctor allowed only easy training after an emergency sign.
    EasyOnly,
    SoreSpot {
        issue_id: String,
        area: BodyArea,
        state: PainState,
        cause: PainCause,
    },
    /// A new sore spot was reported on the watch and hasn't been described on the phone.
    SoreSpotNotDescribed,
    /// This morning's check-in on an open issue is missing.
    NoCheckIn {
        issue_id: String,
    },
    DoneForToday,
    AfterRace(AfterRace),
    DaysInRow(i64),
    Caution {
        points: i64,
        signs: Vec<CautionSign>,
    },
    /// The score alone, because of how much the user chose to train. On Normal it would have done
    /// less.
    RecoveryForLevel(RecoveryCaution, TrainingLevel),
    /// No heart measure from last night, and the user didn't say they feel fine.
    NothingSaysFine,
    HardRunYesterday,
    HeavyLegsYesterday,
    YesterdayUnknown,
    RunCap {
        km: f64,
        longest_km: Option<f64>,
    },
    BackFromBreak(RunBreak),
    /// There are less than 30 days of history, and the user hasn't said how far they ran this month.
    LongestRunNotSaid,
    /// Which of the weeks of the run-walk start this is, from 1.
    RunWalkStart {
        week: i64,
    },
    RaceSoon {
        days: i64,
    },
    ShortOfTime {
        minutes: i64,
        needed: i64,
    },
    OldData {
        days: i64,
    },
}

impl RuleReason {
    fn sore_spot(it: &PainStatus) -> RuleReason {
        RuleReason::SoreSpot {
            issue_id: it.issue_id.clone(),
            area: it.area,
            state: it.state,
            cause: it.cause,
        }
    }
}

#[derive(Clone, PartialEq, Debug)]
pub struct FiredRule {
    pub rule: RuleId,
    pub reasons: Vec<RuleReason>,
    pub limits: Limits,
}

/// Something the rules had to do without. Unknown never counts as zero.
#[derive(Clone, PartialEq, Eq, Debug)]
pub enum MissingInput {
    /// No score, or one from sleep alone.
    RecoveryScore,
    HoursAsleep,
    Feel,
    PainCheckIn {
        issue_id: String,
    },
    /// Training on some of the last 7 days.
    Training,
    /// 30 days of runs, or the user's own answer about the longest one.
    LongestRun,
}

/// What the daily rules look at. Everything that can rule out training has to be passed in, because
/// leaving it out would look like "nothing wrong".
#[derive(Clone, PartialEq, Debug)]
pub struct DailyInput {
    pub day: Day,
    /// Through now, with today's sessions.
    pub log: DayLog,
    pub wellbeing: Vec<WellbeingDay>,
    /// Every open issue.
    pub pain: Vec<PainRecord>,
    /// A new sore spot was reported today on the watch, which can't describe it. No run today.
    pub has_new_sore_spot: bool,
    /// The distance planned for today, for the ratio of this week to the usual week. 0 without a run
    /// in the plan.
    pub planned_km: f64,
    /// The same for the load of all training.
    pub planned_load: f64,
    /// `None` when nothing could be read. One for another day is not used.
    pub recovery: Option<Recovery>,
    /// The user marked today's run as a race. Nothing may shorten it, so these are the rules for the
    /// race alone. Anything else on that day goes by the rules without this.
    pub is_race_day: bool,
    /// Today's planned sessions are all done.
    pub is_done: bool,
    /// The user accepted the risk of a short build-up.
    pub risk_accepted: bool,
    /// Days until the race that the user trains for.
    pub days_to_race: Option<i64>,
    pub minutes_available: Option<i64>,
    pub minutes_needed: Option<i64>,
    /// How old the log is that the phone sent.
    pub days_since_derived: i64,
}

/// What today may hold at most. Laying out the week picks something inside `limits`.
#[derive(Clone, PartialEq, Debug)]
pub struct DailyRules {
    pub day: Day,
    /// In table order. How far one of them lets a run go is what is left of it for one more run today.
    pub fired: Vec<FiredRule>,
    /// The strictest of everything that fired.
    pub limits: Limits,
    /// What the user can't go past by choosing something else, or the lighter part of the day off.
    /// Sore spots, the distance cap, a break and the time still count, with the kinds, the distance
    /// and the walking breaks they allow. Rest days, spacing, caution and being ill don't.
    pub by_hand: Limits,
    /// What the days after today are laid out with, as long as nothing changes.
    pub later: Limits,
    /// The part of `later` that comes from a break or from being new to running.
    pub start: Limits,
    /// Which week of the run-walk start today is in.
    pub start_week: Option<i64>,
    /// The easy day after an emergency sign is still to come. No race before that.
    pub is_back_from_emergency: bool,
    /// Every day is easy, also by hand, until a doctor allows everything.
    pub is_easy_only: bool,
    /// Being ill, the easy days after it, and how the user feels.
    pub wellbeing: Wellbeing,
    /// How far the first run after being ill for days may go, until there was one.
    pub first_run_km: Option<f64>,
    /// R4 leaves one short easy run a day at most, for someone who chooses it, and there was none yet.
    pub is_short_run_left: bool,
    pub caution: Caution,
    pub pain: Vec<PainStatus>,
    /// Before any other limit, for the "today's cap" line.
    pub run_cap_km: f64,
    /// What was run today. `None` if nobody knows how far.
    pub km_today: Option<f64>,
    /// This week's running with today's plan against the usual week. `None` with too little history.
    pub running_ratio: Option<f64>,
    pub missing: Vec<MissingInput>,
}

/// Running and walking in turns, in minutes a kilometer.
const WALK_PACE: f64 = 12.0;

/// The first day after being ill or after an emergency sign, and every day while a doctor allows
/// nothing more. For someone who is or was ill a race is still their choice.
fn easy_day() -> Limits {
    let mut limits = Limits::easy();
    limits.blocked_runs.add(RunKinds::RACE);
    limits
}

impl DailyRules {
    pub fn new(input: &DailyInput, config: &Config) -> DailyRules {
        let mut rules = DailyRules::as_of_now(input, &input.log, config);
        // Nobody runs part of a race, and its warm-up is part of it. Only what someone qualified said
        // is for the whole day then too, and that is in `race_limits`.
        if !input.is_race_day && input.log.has_run(input.day, input.day) {
            let log = input.log.without(input.day);
            rules.hold_to(&DailyRules::as_of_now(input, &log, config));
        }
        rules.settle();
        rules
    }

    /// The one place that works out what is left for one more run today: what this morning's limits
    /// allowed, less what was run since. So a run never lifts a limit for the next one on the same
    /// day.
    fn hold_to(&mut self, morning: &DailyRules) {
        for rule in [
            RuleId::Ill,
            RuleId::GettingWorse,
            RuleId::PainLimits,
            RuleId::DistanceCap,
            RuleId::BackFromBreak,
        ] {
            let now = self.fired.iter().find(|it| it.rule == rule);
            let Some(before) = morning.fired.iter().find(|it| it.rule == rule).or(now) else {
                continue;
            };
            let mut limits = before.limits.clone();
            limits.max_run_km = limits.max_run_km.map(|km| self.left(km));
            if let Some(now) = now {
                limits.tighten(&now.limits);
            }
            let reasons = now.unwrap_or(before).reasons.clone();
            self.fired.retain(|it| it.rule != rule);
            self.fired.push(FiredRule {
                rule,
                reasons,
                limits,
            });
        }
        self.fired.sort_by_key(|it| it.rule);
    }

    fn left(&self, limit_km: f64) -> f64 {
        self.km_today.map_or(0.0, |km| (limit_km - km).max(0.0))
    }

    /// A share of the week as a distance, `least` at least. The plan knows how long the week is, and
    /// it needs the rules first.
    pub fn set_week(&mut self, km: f64, least: f64) {
        let km_today = self.km_today;
        let left = |limit: f64| km_today.map_or(0.0, |km| (limit - km).max(0.0));
        for limits in self.fired.iter_mut().map(|it| &mut it.limits) {
            if let Some(share) = limits.max_share_of_week {
                limits.at_most_km(left(least.max(share * km)));
            }
        }
        self.settle();
    }

    fn settle(&mut self) {
        self.limits = Limits::strictest(self.fired.iter().map(|it| &it.limits));
        self.by_hand = Limits::default();
        for it in &self.fired {
            match it.rule {
                RuleId::Emergency
                | RuleId::Stop
                | RuleId::PainLimits
                | RuleId::DistanceCap
                | RuleId::BackFromBreak
                | RuleId::Time
                | RuleId::RaceWeek => self.by_hand.tighten(&it.limits),
                RuleId::GettingWorse => {
                    let mut limits = it.limits.clone();
                    if self.is_short_run_left {
                        limits.blocked_runs = RunKinds::HARD;
                        limits.blocked_runs.add(RunKinds::RACE);
                    }
                    self.by_hand.tighten(&limits);
                }
                // The easy day after an emergency sign is the end of that, also for someone who is
                // ill by now, and so is what a doctor said. Being ill is advice, but for how far the
                // first run after it goes.
                RuleId::Ill => {
                    let mut limits = if self.is_back_from_emergency || self.is_easy_only {
                        easy_day()
                    } else {
                        Limits::default()
                    };
                    limits.max_run_km = it.limits.max_run_km;
                    self.by_hand.tighten(&limits);
                }
                RuleId::AlreadyTrained
                | RuleId::AfterRace
                | RuleId::RestDue
                | RuleId::RunDown
                | RuleId::TakeItEasy
                | RuleId::Spacing
                | RuleId::OldData => {}
            }
        }
    }

    /// `log` is the one in `input`, or as it was this morning.
    fn as_of_now(input: &DailyInput, log: &DayLog, config: &Config) -> DailyRules {
        let day = input.day;
        let training = &config.training;
        let recovery = input.recovery.as_ref().filter(|it| it.day == day);
        let score = recovery.and_then(|it| it.score());
        let wellbeing = Wellbeing::new(&input.wellbeing, day, log, &config.pain);
        let pain: Vec<PainStatus> = input
            .pain
            .iter()
            .map(|it| it.status(day, log, config))
            .collect();
        let running_ratio = log.running_ratio(day, input.planned_km, training);
        let caution = Caution::new(
            recovery,
            wellbeing.feel,
            running_ratio,
            log.load_ratio(day, input.planned_load, training),
            &pain,
            config,
        );

        let away = log.run_break(day, training);
        let start_week = log.run_walk_start(day, &input.pain, &pain, config);

        let mut fired: Vec<FiredRule> = Vec::new();
        let mut fire = |rule, reasons, limits| {
            fired.push(FiredRule {
                rule,
                reasons,
                limits,
            });
        };
        let in_state = |states: &[PainState]| -> Vec<&PainStatus> {
            pain.iter()
                .filter(|it| states.contains(&it.state))
                .collect()
        };
        let sore = |spots: &[&PainStatus]| -> Vec<RuleReason> {
            spots.iter().map(|it| RuleReason::sore_spot(it)).collect()
        };
        let all_of = |spots: &[&PainStatus]| Limits::strictest(spots.iter().map(|it| &it.limits));

        // R0
        let nothing = Limits {
            blocked_runs: RunKinds::ALL,
            ride: RideLimit::None,
            allows_walk: false,
            ..Limits::rest()
        };
        // A possible blood clot is one too, until someone has looked at it: the pain rules only stop
        // what loads the calf.
        let clots: Vec<&PainStatus> = pain
            .iter()
            .filter(|it| it.stop_signs.contains(&PainSign::ClotSigns))
            .collect();
        let has_sign = !wellbeing.emergencies.is_empty();
        let emergency = (has_sign || !clots.is_empty()).then(|| Limits {
            forbids_runs: true,
            forbids_lifts: true,
            ..nothing.clone()
        });
        if let Some(limits) = &emergency {
            let signs = has_sign.then(|| RuleReason::Emergency {
                signs: wellbeing.emergencies.clone(),
                is_cleared: wellbeing.is_cleared,
            });
            let reasons = signs.into_iter().chain(sore(&clots)).collect();
            fire(RuleId::Emergency, reasons, limits.clone());
        }
        // R1
        let is_long_ill = wellbeing.is_ill && wellbeing.days_ill >= LONG_ILL_DAYS;
        let first_run_km = (wellbeing.is_first_run_short || is_long_ill).then(|| {
            let is_run_walk = start_week.is_some()
                || away.is_some_and(|it| it.is_run_walk)
                || pain.iter().any(|it| it.limits.is_run_walk);
            let pace = if is_run_walk {
                WALK_PACE
            } else {
                log.pace_minutes(day, &config.plan)
            };
            FIRST_RUN_MINUTES / pace
        });
        let is_easy = wellbeing.needs_easy_day() || wellbeing.is_easy_only;
        if wellbeing.is_ill {
            fire(RuleId::Ill, vec![RuleReason::Ill], nothing);
        } else if is_easy || wellbeing.is_first_run_short {
            let reason = if wellbeing.was_emergency {
                RuleReason::EasyDayAfterEmergency
            } else if wellbeing.is_easy_only {
                RuleReason::EasyOnly
            } else {
                RuleReason::EasyDayAfterIll
            };
            let limits = Limits {
                max_run_km: first_run_km,
                ..if is_easy {
                    easy_day()
                } else {
                    Limits::default()
                }
            };
            fire(RuleId::Ill, vec![reason], limits);
        }
        // R2
        let stopped = in_state(&[PainState::Stop]);
        if !stopped.is_empty() {
            fire(RuleId::Stop, sore(&stopped), all_of(&stopped));
        }
        // R3
        if input.is_done {
            let limits = Limits {
                blocked_runs: RunKinds::ALL,
                ..Limits::rest()
            };
            fire(
                RuleId::AlreadyTrained,
                vec![RuleReason::DoneForToday],
                limits,
            );
        }
        // R4
        let worse = in_state(&[PainState::Worse]);
        if !worse.is_empty() || input.has_new_sore_spot {
            let (mut reasons, mut limits) = (sore(&worse), all_of(&worse));
            if input.has_new_sore_spot {
                reasons.push(RuleReason::SoreSpotNotDescribed);
                limits.tighten(&Limits {
                    blocked_runs: RunKinds::ALL,
                    // It may hurt when walking or riding.
                    ride: RideLimit::None,
                    allows_walk: false,
                    ..Limits::default()
                });
            }
            fire(RuleId::GettingWorse, reasons, limits);
        }

        // How far a run may go. Shown even when nothing may be run.
        let step = if input.risk_accepted {
            training.run_step_risk_accepted
        } else {
            training.run_step
        };
        let step = pain
            .iter()
            .filter_map(|it| it.limits.run_step)
            .fold(step, f64::min);
        let cap = log.run_cap_km(day, step, training);

        // R12, for today and for the days after it.
        let (start, start_reasons) = start_limits(log, day, away, start_week, config);

        // A race is not shortened by anything below, but for a healing bone and what someone qualified
        // said.
        let mild: Vec<&PainStatus> = in_state(&[PainState::Watch, PainState::Managed]);
        if input.is_race_day {
            let held = Limits::strictest(mild.iter().map(|it| &it.race_limits));
            if held != Limits::default() {
                fire(RuleId::PainLimits, sore(&mild), held);
            }
        } else {
            // R5
            if let Some(after) = log.after_race(day, training) {
                let limits = if after.is_rest {
                    Limits::rest()
                } else {
                    Limits::easy()
                };
                fire(
                    RuleId::AfterRace,
                    vec![RuleReason::AfterRace(after)],
                    limits,
                );
            }
            // R6
            let row = log.days_in_row(day, training);
            if row >= training.max_days_in_row {
                fire(
                    RuleId::RestDue,
                    vec![RuleReason::DaysInRow(row)],
                    Limits::rest(),
                );
            }
            // R7 and R8
            let points = caution.points();
            let is_run_down = points >= config.caution.rest;
            let is_cautious = points >= config.caution.easy;
            let signs = || RuleReason::Caution {
                points,
                signs: caution.signs.clone(),
            };
            // A level only adds to what the points do.
            let level = config.plan.level;
            let asks_rest = !is_run_down && level.is_rest(score);
            if is_run_down || asks_rest {
                let reason = if is_run_down {
                    signs()
                } else {
                    RuleReason::RecoveryForLevel(RecoveryCaution::VeryLow, level)
                };
                let limits = Limits {
                    ride: RideLimit::None,
                    ..Limits::rest()
                };
                fire(RuleId::RunDown, vec![reason], limits);
            }
            let asks_easy = !is_cautious && !asks_rest && level.is_easy(score);
            let (mut easy, mut reasons) = (Limits::default(), Vec::new());
            if is_cautious && !is_run_down {
                easy = Limits::easy();
                reasons.push(signs());
            } else if asks_easy {
                easy = Limits::easy();
                reasons.push(RuleReason::RecoveryForLevel(RecoveryCaution::Low, level));
            }
            // Early in the morning the plan stands, and the pick is made again once the night is in.
            let is_waiting = recovery.is_some_and(|it| it.status == RecoveryStatus::Waiting)
                && wellbeing.feel.is_none();
            let has_heart = score.is_some_and(|it| it.has_heart);
            if !has_heart && wellbeing.feel != Some(Feel::Fine) && !is_waiting {
                easy.blocked_runs.add(RunKinds::QUALITY);
                reasons.push(RuleReason::NothingSaysFine);
            }
            if !reasons.is_empty() {
                fire(RuleId::TakeItEasy, reasons, easy);
            }
            // R9
            let spacing = spacing(log, day.plus(-1));
            if !spacing.is_empty() {
                let limits = Limits {
                    blocked_runs: RunKinds::HARD,
                    ..Limits::default()
                };
                fire(RuleId::Spacing, spacing, limits);
            }
            // R10
            if !mild.is_empty() {
                let mut reasons = sore(&mild);
                let unanswered = mild.iter().filter(|it| it.needs_check_in);
                reasons.extend(unanswered.map(|it| RuleReason::NoCheckIn {
                    issue_id: it.issue_id.clone(),
                }));
                fire(RuleId::PainLimits, reasons, all_of(&mild));
            }
            // R11
            let reason = RuleReason::RunCap {
                km: cap,
                longest_km: log.longest_km(day),
            };
            let limits = Limits {
                max_run_km: Some(cap),
                ..Limits::default()
            };
            fire(RuleId::DistanceCap, vec![reason], limits);
            // R12
            if !start_reasons.is_empty() {
                let mut limits = start.clone();
                if let Some(week) = limits.max_week_km {
                    // Before anything is known there is nothing to count.
                    let has_old_week = away.is_some_and(|it| it.max_week_km.is_some());
                    let first = log.from.filter(|_| !has_old_week);
                    let left = log.km_left(day, week, first);
                    limits.max_run_km = Some(left);
                    if left == 0.0 {
                        limits.blocked_runs.add(RunKinds::TRAINING);
                    }
                }
                limits.space_runs(day, log);
                fire(RuleId::BackFromBreak, start_reasons, limits);
            }
            // R13. The week's distances are the taper's. Until the app knows what is in a lift, every
            // one counts as leg lifting.
            if let Some(days) = input.days_to_race.filter(|it| (1..=7).contains(it)) {
                let lift = if days <= 2 {
                    LiftLimit::None
                } else {
                    LiftLimit::Light
                };
                let limits = Limits {
                    lift,
                    ..Limits::default()
                };
                fire(
                    RuleId::RaceWeek,
                    vec![RuleReason::RaceSoon { days }],
                    limits,
                );
            }
            // R14
            if let (Some(minutes), Some(needed)) = (input.minutes_available, input.minutes_needed)
                && minutes < needed
            {
                let limits = Limits {
                    max_minutes: Some(minutes),
                    ..Limits::default()
                };
                fire(
                    RuleId::Time,
                    vec![RuleReason::ShortOfTime { minutes, needed }],
                    limits,
                );
            }
            let days = input.days_since_derived;
            if days > config.plan.derived_max_days {
                fire(
                    RuleId::OldData,
                    vec![RuleReason::OldData { days }],
                    Limits::easy(),
                );
            }
        }

        // If what someone qualified said has room for it.
        let worse: Vec<&PainStatus> = worse
            .into_iter()
            .filter(|it| it.area.affects_running())
            .collect();
        let is_short_run_left = !input.has_new_sore_spot
            && !worse.is_empty()
            && worse.iter().all(|it| it.allows_short_run_by_hand)
            && !all_of(&worse).is_week_full(day, log)
            && !log.has_run(day, day);

        let later = pain.iter().map(|it| &it.later_limits);
        let easy = wellbeing.is_easy_only.then(easy_day);
        let later = Limits::strictest(later.chain([&start]).chain(&emergency).chain(&easy));
        DailyRules {
            day,
            fired,
            limits: Limits::default(),
            by_hand: Limits::default(),
            later,
            start,
            start_week,
            is_back_from_emergency: wellbeing.was_emergency,
            is_easy_only: wellbeing.is_easy_only,
            first_run_km,
            is_short_run_left,
            missing: missing(log, day, recovery, wellbeing.feel, &pain),
            wellbeing,
            caution,
            pain,
            run_cap_km: cap,
            km_today: log.all_km(day),
            running_ratio: running_ratio.filter(|_| log.week_km(day).is_some()),
        }
    }
}

/// What a break leaves, or being new to running, and why.
fn start_limits(
    log: &DayLog,
    day: Day,
    away: Option<RunBreak>,
    start_week: Option<i64>,
    config: &Config,
) -> (Limits, Vec<RuleReason>) {
    let training = &config.training;
    let (mut limits, mut reasons) = (Limits::default(), Vec::new());
    if let Some(away) = away {
        reasons.push(RuleReason::BackFromBreak(away));
        limits.blocked_runs = RunKinds::QUALITY;
        limits.is_run_walk = away.is_run_walk;
        limits.max_week_km = away.max_week_km;
    }
    if let Some(week) = start_week {
        reasons.push(RuleReason::RunWalkStart { week });
        limits.blocked_runs = RunKinds::HARD;
        limits.is_run_walk = true;
    }
    if log.needs_longest_run(day) {
        reasons.push(RuleReason::LongestRunNotSaid);
        limits.blocked_runs.add(RunKinds::HARD);
    }
    if start_week.is_some() || away.is_some_and(|it| it.max_week_km.is_none()) {
        limits.runs_per_week = Some(training.start_runs_per_week);
        limits.rest_day_between_runs = true;
        // Three short runs, or the week that the longest run is the usual share of.
        let longest = log.longest_km(day).unwrap_or(0.0);
        let week = training
            .start_week_km()
            .max(longest / config.plan.long_share_max);
        limits.max_week_km = lower(limits.max_week_km, Some(week));
    }
    (limits, reasons)
}

/// What was hard yesterday. What was seen says more than what may be missing.
fn spacing(log: &DayLog, yesterday: Day) -> Vec<RuleReason> {
    let has_heavy_legs = log.entry(yesterday).is_some_and(|it| it.has_heavy_legs);
    let hard = log
        .has_hard_run(yesterday)
        .then_some(RuleReason::HardRunYesterday);
    let heavy = has_heavy_legs.then_some(RuleReason::HeavyLegsYesterday);
    let mut reasons: Vec<RuleReason> = hard.into_iter().chain(heavy).collect();
    if reasons.is_empty() && (log.is_unknown(yesterday) || log.is_open(yesterday)) {
        reasons.push(RuleReason::YesterdayUnknown);
    }
    reasons
}

fn missing(
    log: &DayLog,
    day: Day,
    recovery: Option<&Recovery>,
    feel: Option<Feel>,
    pain: &[PainStatus],
) -> Vec<MissingInput> {
    let has_heart = recovery
        .and_then(|it| it.score())
        .is_some_and(|it| it.has_heart);
    let knows_sleep = recovery.is_some_and(|it| it.knows_sleep);
    let check_ins = pain.iter().filter(|it| it.needs_check_in);
    let check_ins = check_ins.map(|it| MissingInput::PainCheckIn {
        issue_id: it.issue_id.clone(),
    });
    let one = |is_missing: bool, what| is_missing.then_some(what);
    one(!has_heart, MissingInput::RecoveryScore)
        .into_iter()
        .chain(one(!knows_sleep, MissingInput::HoursAsleep))
        .chain(one(feel.is_none(), MissingInput::Feel))
        .chain(check_ins)
        .chain(one(log.week_km(day).is_none(), MissingInput::Training))
        .chain(one(log.needs_longest_run(day), MissingInput::LongestRun))
        .collect()
}
