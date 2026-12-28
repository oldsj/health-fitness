//! What the check-ins of one day change.
use alloc::collections::BTreeMap;
use alloc::string::String;
use alloc::vec::Vec;

use super::{Context, PainFold};
use crate::pain::{
    CheckInMoment, PainCause, PainCheckIn, PainLevel, PainSession, PainSign, PainState,
    SessionKind, Tissue,
};
use crate::report::last_on;
use crate::{Day, Moment, Report};

#[derive(Clone, Debug)]
pub(super) struct Session {
    /// To find it again.
    number: u64,
    id: Option<String>,
    day: Day,
    kind: Option<SessionKind>,
    during: Option<i64>,
    is_over: bool,
    has_signs: bool,
    signs_answered: bool,
    /// A morning after it is known.
    is_judged: bool,
    is_counted: bool,
}

impl Session {
    fn may_be_lift(&self) -> bool {
        matches!(self.kind, Some(SessionKind::Lift) | None)
    }
}

impl PainFold {
    pub(super) fn take(
        &mut self,
        check_ins: Vec<SeenCheckIn>,
        triggers: &mut Vec<PainCause>,
        context: &Context,
    ) {
        if check_ins.is_empty() {
            return;
        }
        let Context { issue, config, .. } = *context;
        let limit = self.max_pain(self.day, config);
        let settled = self.settled_max(config);

        // Signs first. They count whatever the numbers say.
        let mut seen: Vec<(SeenCheckIn, bool)> = Vec::new();
        for check_in in check_ins {
            let mut has_signs = false;
            for (sign, at) in &check_in.signs {
                if self.is_covered(*sign, *at, &check_in, context) {
                    continue;
                }
                has_signs = true;
                if sign.leads_to(issue.area) == PainState::Stop {
                    let last = self.stop_signs.entry(*sign).or_insert(*at);
                    *last = (*last).max(*at);
                    if sign.suspects_bone(issue.area) {
                        self.tissue = Tissue::BoneStress;
                    }
                } else {
                    triggers.push(PainCause::Sign(*sign));
                }
            }
            if check_in.signs.keys().any(|it| it.hurts_walking()) {
                self.walks_pain_free = false;
                self.today.hurts_walking = true;
            }
            self.today.is_swollen |= check_in.signs.keys().any(|it| it.is_swelling());
            self.limps_running |= check_in.signs.contains_key(&PainSign::LimpRunning);
            seen.push((check_in, has_signs));
        }
        if !self.stop_signs.is_empty() {
            self.enter_stop();
        }
        self.today.is_bad |= seen.iter().any(|(_, has_signs)| *has_signs);

        // This morning, and the session before it.
        for (check_in, has_signs) in seen.iter().filter(|(it, _)| it.is_morning) {
            if let Some(during) = check_in.during {
                let session = self
                    .find(check_in.session.as_ref())
                    .unwrap_or_else(|| self.begin(check_in.session.as_ref(), self.day.plus(-1)));
                self.note(
                    during.value,
                    limit,
                    session,
                    *has_signs,
                    check_in,
                    triggers,
                    context,
                );
            }
        }
        let mornings = || seen.iter().filter(|(it, _)| it.this_morning.is_some());
        let worst = mornings()
            .filter_map(|(it, _)| it.this_morning)
            .map(|it| it.value)
            .max();
        if let Some(morning) = worst {
            let is_clear = mornings().all(|(it, has_signs)| !has_signs && it.signs_answered);
            self.today.morning = self.today.morning.max(Some(morning)).max(Some(0));
            self.today.is_answered |= mornings().any(|(it, _)| it.signs_answered);
            if morning > limit {
                triggers.push(PainCause::MorningOverLimit);
            }
            if morning > settled {
                self.today.is_bad = true;
            }
            if morning > 0 {
                self.walks_pain_free = false;
            } else if is_clear && !self.today.hurts_walking {
                self.walks_pain_free = true;
            }
            if is_clear && !self.today.is_bad {
                self.today.counts = true;
            }
            self.judge(morning, is_clear, triggers, context);
        }

        // Sessions since then.
        for (check_in, has_signs) in seen.iter().filter(|(it, _)| !it.is_morning) {
            let mut session = self.begin(check_in.session.as_ref(), self.day);
            if *has_signs {
                session.has_signs = true;
                self.forget_good_runs();
                self.put(session.clone());
            }
            if let Some(during) = check_in.during {
                self.note(
                    during.value,
                    limit,
                    session,
                    *has_signs,
                    check_in,
                    triggers,
                    context,
                );
            }
        }

        // What today's answers say stays until the next day with an answer. The opening is one too.
        let is_news = self.today.is_answered && self.day > issue.opened_on;
        self.walking_hurts = self.today.hurts_walking || (self.walking_hurts && !is_news);
        self.is_swollen = self.today.is_swollen || (self.is_swollen && !is_news);
        // A session nobody can name may have been a ride. Two on one day have no known order.
        let rides = self.sessions.iter().filter(|it| {
            let may_be_ride = match it.kind {
                Some(kind) => kind == SessionKind::Ride,
                None => it.is_over,
            };
            it.during.is_some() && may_be_ride
        });
        if let Some(last) = rides.clone().map(|it| it.day).max() {
            self.last_ride_was_over = rides.clone().any(|it| it.day == last && it.is_over);
        }
    }

    /// The session a morning check-in is about, if it is known already.
    fn find(&self, about: Option<&PainSession>) -> Option<Session> {
        let is_it = |known: &&Session| match about {
            None => !known.is_judged,
            Some(about) => match (&about.id, &known.id) {
                (Some(id), Some(known)) => id == known,
                _ => about.day == known.day && known.kind.is_none_or(|kind| kind == about.kind),
            },
        };
        self.sessions.iter().rev().find(is_it).cloned()
    }

    /// Adds a session, on `day` if nobody knows which day it was.
    fn begin(&mut self, about: Option<&PainSession>, day: Day) -> Session {
        self.next_session += 1;
        let session = Session {
            number: self.next_session,
            id: about.and_then(|it| it.id.clone()),
            day: about.map_or(day, |it| it.day).min(self.day),
            kind: about.map(|it| it.kind),
            during: None,
            is_over: false,
            has_signs: false,
            signs_answered: false,
            is_judged: false,
            is_counted: false,
        };
        // Not known until the next morning.
        if session.may_be_lift() {
            self.last_lift_went_well = false;
        }
        self.sessions.drain(..self.sessions.len().saturating_sub(5));
        self.sessions.push(session.clone());
        session
    }

    /// Keeps what changed in a session.
    fn put(&mut self, session: Session) {
        for known in &mut self.sessions {
            if known.number == session.number {
                *known = session;
                return;
            }
        }
    }

    /// Writes down the pain during a session. A second answer can only raise it.
    #[expect(clippy::too_many_arguments, reason = "all of it is about one answer")]
    fn note(
        &mut self,
        during: i64,
        limit: i64,
        mut session: Session,
        has_signs: bool,
        check_in: &SeenCheckIn,
        triggers: &mut Vec<PainCause>,
        context: &Context,
    ) {
        self.today.during = self.today.during.max(Some(during)).max(Some(0));
        session.during = session.during.max(Some(during)).max(Some(0));
        session.has_signs |= has_signs;
        session.signs_answered |= check_in.signs_answered;
        if during > limit {
            self.today.is_bad = true;
            if !session.is_over {
                session.is_over = true;
                session.is_judged = false;
                if self.was_over_before(&session) {
                    triggers.push(PainCause::OverLimitTwice);
                }
                if self.tissue == Tissue::BoneStress {
                    triggers.push(PainCause::PainOnHealingBone);
                }
                if matches!(session.kind, Some(SessionKind::Run) | None) {
                    self.over_limit_run_days.push(session.day);
                }
            }
        }
        if session.is_over || session.has_signs {
            self.forget_good_runs();
            if session.day < context.issue.opened_on {
                self.bad_run_days.push(session.day);
            }
        }
        if session.may_be_lift() && during > context.config.settled_max {
            self.last_lift_went_well = false;
        }
        self.put(session);
    }

    /// The session before was over the limit too. Two on one day have no known order, so they stand
    /// together. A session nobody rated doesn't break the row.
    fn was_over_before(&self, session: &Session) -> bool {
        let others = || {
            let rated = self.sessions.iter().filter(|it| it.during.is_some());
            rated.filter(|it| it.number != session.number)
        };
        let before = others()
            .map(|it| it.day)
            .filter(|day| *day < session.day)
            .max();
        others().any(|it| it.is_over && (it.day == session.day || Some(it.day) == before))
    }

    /// The first known morning after a session says whether it settled.
    fn judge(
        &mut self,
        morning: i64,
        is_clear: bool,
        triggers: &mut Vec<PainCause>,
        context: &Context,
    ) {
        let config = context.config;
        let is_settled = morning <= self.settled_max(config);
        let mut sessions = core::mem::take(&mut self.sessions);
        for session in &mut sessions {
            if session.is_judged || session.day >= self.day {
                continue;
            }
            session.is_judged = true;
            if !is_settled {
                self.forget_good_runs();
                if session.is_over {
                    triggers.push(PainCause::OverLimitNotSettled);
                }
                if session.day < context.issue.opened_on {
                    self.bad_run_days.push(session.day);
                }
            }
            // Only the morning right after can show that it settled by morning.
            let is_known = is_clear && session.signs_answered && self.day.since(session.day) == 1;
            let is_fine = is_settled && !session.is_over && !session.has_signs;
            let good = session.during.filter(|_| is_known && is_fine);
            if session.may_be_lift() {
                self.last_lift_went_well = good.is_some_and(|during| during <= config.settled_max);
            }
            let Some(during) = good else { continue };
            if session.is_counted {
                continue;
            }
            session.is_counted = true;
            if session.kind != Some(SessionKind::Run) {
                continue;
            }
            self.good_runs += 1;
            self.pain_free_runs = if during == 0 {
                self.pain_free_runs + 1
            } else {
                0
            };
            if self.good_runs >= config.bone_edge_runs_after_over {
                self.over_limit_run_days.clear();
            }
            self.good_run_days.push(session.day);
            self.good_run_days
                .drain(..self.good_run_days.len().saturating_sub(5));
        }
        self.sessions = sessions;
    }

    /// Looked at in a visit before it was reported here, or kept quiet by one.
    fn is_covered(
        &self,
        sign: PainSign,
        reported_at: Moment,
        check_in: &SeenCheckIn,
        context: &Context,
    ) -> bool {
        self.is_quiet(sign, check_in.day, reported_at, check_in.worst(), context)
            || context.visits.iter().any(|visit| {
                // The visit has been applied already, and the check-in was edited later.
                visit.signs.contains(&sign)
                    && visit.date == self.day
                    && visit.at < check_in.at()
                    && (check_in.day < visit.date
                        || (check_in.day == visit.date && reported_at <= visit.at))
            })
    }

    /// Reported after a visit that looked at it, not long ago, and it hurts no more than then.
    /// Unknown pain could be higher than at the visit, so then the sign counts.
    pub(super) fn is_quiet(
        &self,
        sign: PainSign,
        day: Day,
        reported_at: Moment,
        pain: Option<i64>,
        context: &Context,
    ) -> bool {
        let Some(pain) = pain.filter(|_| sign.can_be_quiet()) else {
            return false;
        };
        context.visits.iter().any(|visit| {
            visit.signs.contains(&sign)
                && visit.date <= self.day
                && (visit.date < day || (visit.date == day && visit.at < reported_at))
                && day.since(visit.date) < context.config.review_quiet_days
                && pain
                    < visit
                        .pain_that_day
                        .saturating_add(context.config.review_extra_pain)
        })
    }
}

/// The signs that are on, with the latest report of each.
pub(super) fn signs_on(
    signs: &BTreeMap<PainSign, Vec<Report>>,
    day: Day,
) -> BTreeMap<PainSign, Moment> {
    let on = signs
        .iter()
        .filter_map(|(sign, reports)| Some((*sign, last_on(reports, day)?)));
    on.collect()
}

/// A merged check-in, on the day it is folded in.
pub(in crate::pain) struct SeenCheckIn {
    /// The day it is about: after a session, the session's day, also when it was saved after
    /// midnight.
    pub day: Day,
    is_morning: bool,
    session: Option<PainSession>,
    during: Option<PainLevel>,
    this_morning: Option<PainLevel>,
    signs_answered: bool,
    /// The ones that are on, with the last time each was reported.
    signs: BTreeMap<PainSign, Moment>,
}

impl SeenCheckIn {
    pub fn new(check_in: PainCheckIn, severe_at: Option<Moment>) -> SeenCheckIn {
        let mut session = check_in.session;
        let is_morning = check_in.moment == CheckInMoment::Morning;
        if let (CheckInMoment::AfterSession { id }, Some(session)) = (check_in.moment, &mut session)
        {
            session.id.get_or_insert(id);
        }
        let day = match &session {
            Some(session) if !is_morning => check_in.day.min(session.day),
            _ => check_in.day,
        };
        let mut signs = signs_on(&check_in.signs, check_in.day);
        if let Some(at) = severe_at {
            let last = signs.entry(PainSign::SeverePain).or_insert(at);
            *last = (*last).max(at);
        }
        SeenCheckIn {
            day,
            is_morning,
            session,
            during: check_in.during,
            this_morning: check_in.this_morning,
            signs_answered: check_in.signs_answered,
            signs,
        }
    }

    /// The latest answer in it.
    pub(super) fn at(&self) -> Moment {
        let levels = [self.during, self.this_morning]
            .into_iter()
            .flatten()
            .map(|it| it.at);
        levels
            .chain(self.signs.values().copied())
            .max()
            .unwrap_or(Moment::DISTANT_PAST)
    }

    fn worst(&self) -> Option<i64> {
        [self.during, self.this_morning]
            .into_iter()
            .flatten()
            .map(|it| it.value)
            .max()
    }
}
