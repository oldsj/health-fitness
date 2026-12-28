use alloc::collections::BTreeMap;
use alloc::vec::Vec;

use super::{
    PainCause, PainIssue, PainSign, PainState, Tissue, Trend, Visit, VisitLimits, VisitResult,
};
use crate::{Day, DayLog, Moment, PainConfig, RideLimit, TrainingConfig};

mod check_ins;

pub(super) use check_ins::SeenCheckIn;
use check_ins::{Session, signs_on};

/// What the fold needs to know beside the check-ins.
pub(super) struct Context<'a> {
    pub issue: &'a PainIssue,
    /// Without the ones that were corrected, oldest first.
    pub visits: Vec<Visit>,
    pub log: &'a DayLog,
    pub config: &'a PainConfig,
    pub training: &'a TrainingConfig,
}

/// One issue, worked out day by day from the day it was opened.
pub(super) struct PainFold {
    pub day: Day,
    pub state: PainState,
    /// The day `state` began.
    pub since: Day,
    pub cause: PainCause,
    pub tissue: Tissue,
    /// Opened, or cleared by a visit. Time limits count from here.
    pub start: Day,

    // Why it is `stop`. It ends when nothing is left.
    /// With the last time each was reported.
    pub stop_signs: BTreeMap<PainSign, Moment>,
    stopped_by_time: Option<PainCause>,
    is_told_not_to_run: bool,
    is_riding_ok: bool,
    no_run_until: Option<Day>,

    /// From the latest visit that named any, with the day of that visit.
    visit_limits: Option<(VisitLimits, Day)>,
    pub today: Facts,
    /// The 13 days before today, since `start`, one entry a day.
    before: Vec<Facts>,
    /// The last few sessions that load the area.
    sessions: Vec<Session>,
    next_session: u64,
    settled_mornings: i64,
    /// `watch` or `worse` without a break, for the 21-day rule.
    unsettled_spell: Option<Spell>,
    worse_spell: Option<Spell>,

    /// Runs in a row within limits and settled by the next morning.
    pub good_runs: i64,
    pub pain_free_runs: i64,
    pub good_run_days: Vec<Day>,
    /// Runs before the issue was opened that hurt.
    pub bad_run_days: Vec<Day>,
    /// Bone edge: runs over the limit that still hold the distance down.
    pub over_limit_run_days: Vec<Day>,
    pub opened_as_managed: bool,
    /// Opened as `managed`, and the first 7 days haven't been passed yet.
    pub is_held: bool,
    pub has_been_worse: bool,
    /// Cleared by a visit, or told not to run for a time that has passed.
    has_started_over: bool,
    /// Back after a stop of a week or more, and not `worse` since.
    pub is_back_from_time_off: bool,
    /// The day `worse` or `stop` ended. The first run after it is a short one.
    pub limits_first_run_from: Option<Day>,
    /// The latest answer about walking was "no pain". A healing bone needs it before any run.
    pub walks_pain_free: bool,
    /// The last lift that loads the area stayed low, and is known to have settled by morning.
    pub last_lift_went_well: bool,
    // From the last answer about it. No answer today doesn't mean it's over.
    pub walking_hurts: bool,
    /// Limping when running, since it got `worse`. Only a run could show that it's over, so this
    /// holds until `worse` ends.
    pub limps_running: bool,
    is_swollen: bool,
    last_ride_was_over: bool,
}

#[derive(Clone, Debug)]
pub(super) struct Facts {
    pub day: Day,
    during: Option<i64>,
    morning: Option<i64>,
    /// Over the limit, not settled, or with a sign.
    pub is_bad: bool,
    /// One check-in within limits and settled this morning. The evening after a session and the
    /// morning after it are one check-in, not two.
    counts: bool,
    /// This morning's number and signs are in.
    pub is_answered: bool,
    /// Any sign that walking hurts, quiet or not.
    hurts_walking: bool,
    is_swollen: bool,
}

impl Facts {
    fn new(day: Day) -> Facts {
        Facts {
            day,
            during: None,
            morning: None,
            is_bad: false,
            counts: false,
            is_answered: false,
            hurts_walking: false,
            is_swollen: false,
        }
    }

    fn worst(&self) -> Option<i64> {
        self.during.max(self.morning)
    }

    /// Not bad, and no pain over `most` that anyone knows of.
    fn is_calm(&self, most: i64) -> bool {
        !self.is_bad && self.worst().unwrap_or(0) <= most
    }
}

/// Days in a row in `watch` or `worse`. Only days with enough check-ins around them count, so
/// nobody is stopped for silence.
#[derive(Clone, Debug)]
struct Spell {
    since: Day,
    days: i64,
    first_counted: Option<Day>,
    last_counted: Option<Day>,
    /// The pain in the first week that counts.
    during: Vec<i64>,
    morning: Vec<i64>,
}

impl Spell {
    fn new(since: Day) -> Spell {
        let (during, morning) = (Vec::new(), Vec::new());
        Spell {
            since,
            days: 0,
            first_counted: None,
            last_counted: None,
            during,
            morning,
        }
    }

    /// Counts today and the 6 days before it, each once. `days` holds at least those that are
    /// known.
    fn count<'a>(&mut self, today: Day, days: impl Iterator<Item = &'a Facts> + Clone) {
        for day in (0..=6).rev().map(|ago| today.plus(-ago)) {
            if day < self.since || self.last_counted.is_some_and(|last| day <= last) {
                continue;
            }
            self.days += 1;
            self.last_counted = Some(day);
            if day.since(*self.first_counted.get_or_insert(day)) < 7
                && let Some(facts) = days.clone().find(|it| it.day == day)
            {
                self.during.extend(facts.during);
                self.morning.extend(facts.morning);
            }
        }
    }
}

/// `None` without a number. The numbers are whole and few, so their sum is exact, and dividing is
/// the only step that rounds. Every device rounds that the same way.
fn average(values: &[i64]) -> Option<f64> {
    (!values.is_empty()).then(|| values.iter().sum::<i64>() as f64 / values.len() as f64)
}

impl PainFold {
    // MARK: Opening

    pub fn open(context: &Context, check_ins: Vec<SeenCheckIn>) -> PainFold {
        let Context { issue, config, .. } = *context;
        let opened = issue.opened_on;
        let mut fold = PainFold {
            day: opened,
            state: PainState::Watch,
            since: opened,
            cause: PainCause::New,
            tissue: issue.area.tissue(issue.tissue_answer),
            start: opened,
            stop_signs: BTreeMap::new(),
            stopped_by_time: None,
            is_told_not_to_run: false,
            is_riding_ok: false,
            no_run_until: None,
            visit_limits: None,
            today: Facts::new(opened),
            before: Vec::new(),
            sessions: Vec::new(),
            next_session: 0,
            settled_mornings: 0,
            unsettled_spell: None,
            worse_spell: None,
            good_runs: 0,
            pain_free_runs: 0,
            good_run_days: Vec::new(),
            bad_run_days: Vec::new(),
            over_limit_run_days: Vec::new(),
            opened_as_managed: false,
            is_held: false,
            has_been_worse: false,
            has_started_over: false,
            is_back_from_time_off: false,
            limits_first_run_from: None,
            walks_pain_free: false,
            last_lift_went_well: false,
            walking_hurts: false,
            limps_running: false,
            is_swollen: false,
            last_ride_was_over: false,
        };

        // A visit from before the issue was opened: the user saw someone and logs it now.
        for visit in context.visits.iter().filter(|it| it.date < opened) {
            fold.tissue = visit.tissue.unwrap_or(fold.tissue);
            fold.take_limits(visit);
            match visit.result {
                VisitResult::NoRunning { until } => fold.tell_not_to_run(visit, until),
                VisitResult::Ok | VisitResult::Withdrawn => fold.is_told_not_to_run = false,
            }
        }

        let had = issue.already_had.as_ref();
        let worst = had.map(|it| it.usual_during.max(it.usual_morning));
        let signs = signs_on(&issue.signs, opened);
        let mut milder: Vec<PainSign> = Vec::new();
        for (sign, at) in &signs {
            if fold.is_quiet(*sign, opened, Moment::DISTANT_PAST, worst, context) {
                continue;
            }
            if sign.leads_to(issue.area) == PainState::Stop {
                fold.stop_signs.insert(*sign, *at);
            } else {
                milder.push(*sign);
            }
            if sign.suspects_bone(issue.area) {
                fold.tissue = Tissue::BoneStress;
            }
        }
        milder.sort_by_key(|sign| sign.opening_order());
        let mut triggers: Vec<PainCause> = milder.into_iter().map(PainCause::Sign).collect();
        if worst.is_some_and(|worst| worst >= config.severe) {
            fold.stop_signs
                .entry(PainSign::SeverePain)
                .or_insert(Moment::DISTANT_PAST);
        }
        fold.walking_hurts = signs.keys().any(|it| it.hurts_walking());
        fold.limps_running = signs.contains_key(&PainSign::LimpRunning);
        fold.is_swollen = signs.keys().any(|it| it.is_swelling());

        if let Some(had) = had {
            let limit = fold.max_pain(opened, config);
            let is_over = had.usual_during > limit;
            let is_settled = had.usual_morning <= fold.settled_max(config);
            if had.trend == Trend::Worse {
                triggers.push(PainCause::GettingWorse);
            }
            if had.usual_morning > limit {
                triggers.push(PainCause::MorningOverLimit);
            }
            if is_over && !is_settled {
                triggers.push(PainCause::OverLimitNotSettled);
            }
            if is_over || !is_settled {
                fold.cause = PainCause::NotWithinLimits;
            } else if opened.since(had.since) >= config.known_min_days
                && has_enough_history(issue, config)
                && fold.tissue != Tissue::BoneStress
            {
                fold.state = PainState::Managed;
                fold.cause = PainCause::AlreadyHad;
                fold.is_held = true;
                fold.opened_as_managed = true;
            } else {
                fold.cause = PainCause::TooLittleToTell;
            }
        }
        if fold.is_stopped() {
            fold.enter_stop();
        }
        fold.live_today(check_ins, triggers, context);
        fold
    }

    // MARK: One day

    /// Moves on to `day`, which is the day after `self.day`.
    pub fn advance(&mut self, day: Day, check_ins: Vec<SeenCheckIn>, context: &Context) {
        self.day = day;
        self.before
            .push(core::mem::replace(&mut self.today, Facts::new(day)));
        self.before.retain(|it| day.since(it.day) < 14);
        self.live_today(check_ins, Vec::new(), context);
    }

    fn live_today(
        &mut self,
        check_ins: Vec<SeenCheckIn>,
        mut triggers: Vec<PainCause>,
        context: &Context,
    ) {
        self.end_no_running(context);
        let today = self.day;
        let mut left = check_ins;
        for visit in context.visits.iter().filter(|it| it.date == today) {
            let (before, after): (Vec<_>, Vec<_>) =
                left.into_iter().partition(|it| it.at() <= visit.at);
            left = after;
            self.take(before, &mut triggers, context);
            let is_bad_day = !triggers.is_empty() || self.today.is_bad;
            if self.apply(visit, is_bad_day, context) {
                triggers.clear();
            }
        }
        self.take(left, &mut triggers, context);
        self.end_no_running(context);
        self.settle(triggers, context);
    }

    /// Works out the state at the end of the day.
    fn settle(&mut self, mut triggers: Vec<PainCause>, context: &Context) {
        let config = context.config;
        // Speed waits for new runs within limits.
        if !triggers.is_empty() || self.today.is_bad {
            self.forget_good_runs();
        }
        if !self.is_stopped() {
            if self
                .average_up(config.min_check_ins)
                .is_some_and(|up| up >= config.average_up_to_worse)
            {
                triggers.push(PainCause::AverageUp);
            }
            // The 5 days after a strain don't restart the wait for settled mornings.
            if !triggers.is_empty() {
                self.settled_mornings = 0;
            } else if let Some(morning) = self.today.morning
                && context
                    .issue
                    .strained_on
                    .is_none_or(|strained| self.day > strained)
            {
                if morning > self.settled_max(config) {
                    self.settled_mornings = 0;
                } else if self.today.is_answered {
                    self.settled_mornings += 1;
                }
            }
            if self.is_strained(context) {
                triggers.push(PainCause::SuddenStrain);
            }

            if let Some(trigger) = triggers.first() {
                self.enter(PainState::Worse, *trigger);
            } else if self.state == PainState::Worse {
                if self.settled_mornings >= config.settled_mornings {
                    self.enter(PainState::Watch, PainCause::Settled);
                    self.limits_first_run_from = Some(self.day);
                } else {
                    self.cause = PainCause::NotYetSettled;
                }
            } else {
                let (state, cause) = self.calm_state(context);
                self.enter(state, cause);
                if state <= PainState::Managed
                    && self.day.since(self.start) >= config.known_hold_days
                {
                    self.is_held = false;
                }
            }
            self.count_spells(context);
        }
        if self.is_stopped() {
            self.enter_stop();
        }
        if self.state >= PainState::Worse {
            self.has_been_worse = true;
            self.is_back_from_time_off = false;
        } else {
            self.limps_running = false;
        }
    }

    fn is_stopped(&self) -> bool {
        !self.stop_signs.is_empty() || self.is_told_not_to_run || self.stopped_by_time.is_some()
    }

    /// Whether a ride in this state may be planned, or only offered, or neither.
    pub fn ride(&self) -> RideLimit {
        let is_out = self.walking_hurts || self.is_swollen || self.last_ride_was_over;
        // Someone said "no running, but riding is fine", and that is the only reason to stop.
        let is_only_running_out = self.is_told_not_to_run
            && self.is_riding_ok
            && self.stop_signs.is_empty()
            && self.stopped_by_time.is_none();
        match self.state {
            PainState::Stop if is_only_running_out && !is_out => RideLimit::Planned,
            PainState::Stop => RideLimit::None,
            PainState::Worse if is_out => RideLimit::None,
            PainState::Worse => RideLimit::Optional,
            PainState::Watch | PainState::Managed | PainState::Resolved => RideLimit::Planned,
        }
    }

    fn enter_stop(&mut self) {
        let worst = self
            .stop_signs
            .keys()
            .next()
            .map(|sign| PainCause::Sign(*sign));
        let cause = worst
            .or(self.stopped_by_time)
            .unwrap_or(PainCause::ToldNotToRun);
        self.enter(PainState::Stop, cause);
        self.unsettled_spell = None;
        self.worse_spell = None;
    }

    fn enter(&mut self, state: PainState, cause: PainCause) {
        if state != self.state {
            self.since = self.day;
        }
        self.state = state;
        self.cause = cause;
    }

    fn forget_good_runs(&mut self) {
        self.good_runs = 0;
        self.pain_free_runs = 0;
    }

    /// The last 14 days since `start`, today last.
    pub fn recent(&self) -> impl Iterator<Item = &Facts> + Clone {
        self.before.iter().chain(core::iter::once(&self.today))
    }

    fn week(&self) -> impl Iterator<Item = &Facts> + Clone {
        self.recent().filter(|it| self.day.since(it.day) < 7)
    }

    /// `managed`, `watch` or `resolved`, when nothing points to `worse`.
    fn calm_state(&self, context: &Context) -> (PainState, PainCause) {
        let config = context.config;
        let most = if self.tissue == Tissue::BoneStress {
            0
        } else {
            config.resolved_max
        };
        if self.state == PainState::Resolved
            && !self.is_limited_by_visit(config)
            && self.today.is_calm(most)
        {
            return (PainState::Resolved, PainCause::Calm);
        }
        let days_in = self.day.since(self.start);
        if days_in >= config.resolved_after_days
            && self.recent().all(|it| it.is_calm(most))
            && self.recent().filter(|it| it.counts).count() >= config.min_check_ins
            && self.can_close(context)
        {
            return (PainState::Resolved, PainCause::Calm);
        }

        let is_managed = self.state == PainState::Managed;
        // The first week of an issue opened as managed is judged as a whole.
        let window: Vec<&Facts> = if self.is_held && is_managed {
            self.recent().collect()
        } else {
            self.week().collect()
        };
        if window.iter().any(|it| it.is_bad)
            || self
                .average_up(1)
                .is_some_and(|up| up > config.average_up_to_watch)
        {
            return (PainState::Watch, PainCause::NotWithinLimits);
        }
        if self.is_held && is_managed && days_in < config.known_hold_days {
            return (PainState::Managed, PainCause::AlreadyHad);
        }
        let needed = if is_managed && !self.is_held {
            1
        } else {
            config.min_check_ins
        };
        if days_in >= config.managed_after_days
            && window.iter().filter(|it| it.counts).count() >= needed
        {
            return (PainState::Managed, PainCause::WithinLimits);
        }
        let is_young = self.state == PainState::Watch && days_in < config.managed_after_days;
        (
            PainState::Watch,
            if is_young {
                self.cause
            } else {
                PainCause::TooLittleToTell
            },
        )
    }

    /// Two weeks of calm close an issue, but not before its last limits have run out.
    fn can_close(&self, context: &Context) -> bool {
        let config = context.config;
        if self.is_limited_by_visit(config) {
            return false;
        }
        let is_steady = self.managed_days() >= config.bone_edge_quality_after_days;
        match self.tissue {
            Tissue::BoneEdge => is_steady,
            Tissue::BoneStress => {
                let before = &context.issue.before;
                if context.training.usual_week(before.usual_week_km).is_some() {
                    return self.is_back_to_half(context);
                }
                // No week to come back to, or nobody knows it. Running has to have gone well then,
                // unless there was none for a long time.
                is_steady
                    && (before.has_run_in_90_days == Some(false)
                        || self.good_runs >= config.runs_before_quality)
            }
            Tissue::Tendon | Tissue::Joint | Tissue::Muscle => true,
        }
    }

    /// Someone qualified set limits that still hold. Without an end date they hold until the issue
    /// closes, which takes as long after a visit as after a bad day.
    fn is_limited_by_visit(&self, config: &PainConfig) -> bool {
        self.visit_limits
            .as_ref()
            .is_some_and(|(limits, from)| match limits.until {
                Some(until) => self.day < until,
                None => self.day.since(*from) < config.resolved_after_days,
            })
    }

    /// Days in a row `managed`, up to today.
    pub fn managed_days(&self) -> i64 {
        if self.state == PainState::Managed {
            self.day.since(self.since)
        } else {
            0
        }
    }

    /// A healing bone: this week's running is back to half the old week. A race doesn't count, and
    /// unknown is no.
    pub fn is_back_to_half(&self, context: &Context) -> bool {
        let old = context
            .training
            .usual_week(context.issue.before.usual_week_km);
        match (context.log.week_km_without_races(self.day), old) {
            (Some(week), Some(old)) => week >= old * context.config.bone_stress_quality_share,
            _ => false,
        }
    }

    /// The last 14 days, all at 0, with enough check-ins to know.
    pub fn is_pain_free_fortnight(&self, config: &PainConfig) -> bool {
        self.day.since(self.start) >= config.resolved_after_days
            && self.recent().all(|it| it.is_calm(0))
            && self.recent().filter(|it| it.counts).count() >= config.min_check_ins
    }

    /// Not once over `most` in the last 7 days, as far as anyone knows.
    pub fn is_quiet_week(&self, most: i64) -> bool {
        self.week().all(|it| it.worst().unwrap_or(0) <= most)
    }

    // MARK: Visits

    /// Returns whether the issue started fresh.
    fn apply(&mut self, visit: &Visit, is_bad_day: bool, context: &Context) -> bool {
        let is_bone_stress = visit.tissue == Some(Tissue::BoneStress);
        let is_new_bone_injury = is_bone_stress && self.tissue != Tissue::BoneStress;
        self.tissue = visit.tissue.unwrap_or(self.tissue);
        self.take_limits(visit);
        // Not one that was reported after the visit, for an earlier day or at the opening.
        self.stop_signs
            .retain(|sign, at| !visit.signs.contains(sign) || *at > visit.at);
        self.stopped_by_time = None;
        match visit.result {
            VisitResult::NoRunning { until } => {
                self.tell_not_to_run(visit, until);
                false
            }
            VisitResult::Ok | VisitResult::Withdrawn => {
                self.is_told_not_to_run = false;
                self.no_run_until = None;
                let is_going_well =
                    self.state <= PainState::Managed && !is_bad_day && !is_new_bone_injury;
                // A sign they didn't look at still stands. And there may be nothing to clear.
                if !self.stop_signs.is_empty() || is_going_well {
                    return false;
                }
                self.start_over(context.config);
                true
            }
        }
    }

    fn tell_not_to_run(&mut self, visit: &Visit, until: Option<Day>) {
        self.is_told_not_to_run = true;
        self.no_run_until = until;
        self.is_riding_ok = visit.riding_ok == Some(true);
    }

    /// Limits from an earlier visit stay when a later one names none.
    fn take_limits(&mut self, visit: &Visit) {
        if let Some(limits) = visit.limits.as_ref().filter(|it| !it.is_empty()) {
            self.visit_limits = Some((limits.clone(), visit.date));
        }
    }

    fn end_no_running(&mut self, context: &Context) {
        if self.is_told_not_to_run && self.no_run_until.is_some_and(|until| self.day >= until) {
            self.is_told_not_to_run = false;
            self.no_run_until = None;
            if !self.is_stopped() {
                self.start_over(context.config);
            }
        }
    }

    /// Fresh in `watch`, with time limits counted from today. The hold on an issue that was opened
    /// as managed stays until its first good week.
    fn start_over(&mut self, config: &PainConfig) {
        self.is_back_from_time_off =
            self.state == PainState::Stop && self.day.since(self.since) >= config.time_off_days;
        self.enter(PainState::Watch, PainCause::ClearedByVisit);
        self.since = self.day;
        self.start = self.day;
        self.limits_first_run_from = Some(self.day);
        self.has_been_worse = true;
        self.has_started_over = true;
        self.before.clear();
        self.today = Facts {
            is_answered: self.today.is_answered,
            hurts_walking: self.today.hurts_walking,
            ..Facts::new(self.day)
        };
        self.sessions.clear();
        self.settled_mornings = 0;
        self.unsettled_spell = None;
        self.worse_spell = None;
        self.forget_good_runs();
        self.over_limit_run_days.clear();
        self.last_lift_went_well = false;
        self.last_ride_was_over = false;
    }

    // MARK: Numbers

    /// The most pain that is fine during a session.
    pub fn max_pain(&self, day: Day, config: &PainConfig) -> i64 {
        if self.tissue == Tissue::BoneStress {
            return 0;
        }
        if let Some(theirs) = self.limits_on(day).and_then(|it| it.max_pain) {
            return theirs.min(config.ceiling);
        }
        match self.tissue {
            Tissue::Tendon => config.tendon_max,
            Tissue::Joint => config.joint_max,
            Tissue::Muscle => config.muscle_max,
            Tissue::BoneEdge => config.bone_edge_max,
            Tissue::BoneStress => 0,
        }
    }

    fn settled_max(&self, config: &PainConfig) -> i64 {
        if self.tissue == Tissue::BoneStress {
            0
        } else {
            config.settled_max
        }
    }

    /// What someone qualified set, while it holds.
    pub fn limits_on(&self, day: Day) -> Option<&VisitLimits> {
        let (limits, _) = self.visit_limits.as_ref()?;
        limits
            .until
            .is_none_or(|until| day < until)
            .then_some(limits)
    }

    /// A visit after the strain replaces the 5 days.
    pub fn is_strained(&self, context: &Context) -> bool {
        !self.has_started_over
            && context
                .issue
                .strained_on
                .is_some_and(|day| self.day.since(day) < context.config.muscle_strain_days)
    }

    /// How much the 7-day average of morning pain is up on the week before. `None` if either week
    /// has fewer mornings than asked for.
    fn average_up(&self, at_least: usize) -> Option<f64> {
        let is_this_week = |it: &&Facts| self.day.since(it.day) < 7;
        let (now, before): (Vec<&Facts>, Vec<&Facts>) = self.recent().partition(is_this_week);
        let average = |days: Vec<&Facts>| {
            let mornings: Vec<i64> = days.iter().filter_map(|it| it.morning).collect();
            average(&mornings).filter(|_| mornings.len() >= at_least)
        };
        Some(average(now)? - average(before)?)
    }

    fn count_spells(&mut self, context: &Context) {
        let config = context.config;
        if self.state != PainState::Watch && self.state != PainState::Worse {
            self.unsettled_spell = None;
            self.worse_spell = None;
            return;
        }
        let is_worse = self.state == PainState::Worse;
        let mut unsettled = self.unsettled_spell.take().unwrap_or(Spell::new(self.day));
        let mut worse = is_worse.then(|| self.worse_spell.take().unwrap_or(Spell::new(self.day)));

        if self.week().filter(|it| it.is_answered).count() >= config.min_check_ins {
            unsettled.count(self.day, self.recent());
            if let Some(worse) = &mut worse {
                worse.count(self.day, self.recent());
            }
            // Today is counted too, so 14 days have passed when the count is 15.
            if worse
                .as_ref()
                .is_some_and(|it| it.days > config.worse_days_to_stop)
            {
                self.stopped_by_time = Some(PainCause::WorseTooLong);
            } else if unsettled.days > config.watch_days_to_stop
                && !self.is_better_than(&unsettled, config.better_by)
            {
                self.stopped_by_time = Some(PainCause::NotImproving);
            }
        }
        self.unsettled_spell = Some(unsettled);
        self.worse_spell = worse;
    }

    /// This week is better than the first one: one of the two averages fell and the other didn't
    /// rise.
    fn is_better_than(&self, first: &Spell, step: f64) -> bool {
        let during: Vec<i64> = self.week().filter_map(|it| it.during).collect();
        let morning: Vec<i64> = self.week().filter_map(|it| it.morning).collect();
        let changes: Vec<f64> = [(during, &first.during), (morning, &first.morning)]
            .into_iter()
            .filter_map(|(now, first)| Some(average(&now)? - average(first)?))
            .collect();
        changes.iter().any(|it| *it <= -step) && !changes.iter().any(|it| *it >= step)
    }
}

/// Enough known days with a run, or a lift for an arm or shoulder, in both of the last two weeks.
fn has_enough_history(issue: &PainIssue, config: &PainConfig) -> bool {
    let before = &issue.before;
    let (weeks, least) = if issue.area.affects_running() {
        (
            [before.run_days_last_week, before.run_days_week_before],
            config.known_min_runs,
        )
    } else {
        (
            [before.lift_days_last_week, before.lift_days_week_before],
            config.known_min_lifts,
        )
    };
    weeks.iter().all(|days| days.unwrap_or(0) >= least)
}
