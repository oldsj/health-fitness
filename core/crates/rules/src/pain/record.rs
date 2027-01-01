use alloc::collections::BTreeMap;
use alloc::vec::Vec;

use super::fold::{Context, PainFold, SeenCheckIn};
use super::visits;
use super::{
    CheckInMoment, PainCause, PainCheckIn, PainIssue, PainLevel, PainSession, PainSign, PainState,
    PainStatus, SessionKind, Visit, VisitResult,
};
use crate::{Config, Day, DayLog, Moment};

/// One sore spot with its check-ins and visits. The state is always worked out from these, so a
/// correction or a check-in that arrives late gives the same result as if it had been there all
/// along.
///
/// The watch gets the whole record of every open issue, adds what it saw since, and asks the same
/// question.
#[derive(Clone, PartialEq, Debug)]
pub struct PainRecord {
    pub(crate) issue: PainIssue,
    /// In any order, with every edit there is.
    check_ins: Vec<PainCheckIn>,
    visits: Vec<Visit>,
}

/// One change of state, for the history of a sore spot.
#[derive(Clone, Copy, PartialEq, Eq, Debug)]
pub struct Change {
    pub day: Day,
    pub state: PainState,
    pub cause: PainCause,
}

impl PainRecord {
    pub fn new(issue: PainIssue) -> PainRecord {
        PainRecord {
            issue,
            check_ins: Vec::new(),
            visits: Vec::new(),
        }
    }

    /// Adds what this record hasn't seen. Adding something twice changes nothing.
    pub fn add_check_in(&mut self, check_in: PainCheckIn) {
        if check_in.issue_id == self.issue.id && !self.check_ins.contains(&check_in) {
            self.check_ins.push(check_in);
        }
    }

    /// The same for a visit. Pass those of every issue, because a correction can move a visit from
    /// one to another.
    pub fn add_visit(&mut self, visit: Visit) {
        // A correction elsewhere can be the reason that a visit here no longer counts.
        let is_about_this = visit.issue_id == self.issue.id || visit.replaces.is_some();
        if is_about_this && !self.visits.contains(&visit) {
            self.visits.push(visit);
        }
    }

    /// The same, as if every morning from `today` to `day` that has no answer yet got the best one:
    /// nothing hurts, and the run of the day before was fine.
    pub(crate) fn if_all_goes_well(&self, today: Day, day: Day, log: &DayLog) -> PainRecord {
        let none = PainLevel {
            at: Moment::DISTANT_FUTURE,
            value: 0,
        };
        let mut record = self.clone();
        for ago in (0..=day.since(today)).rev() {
            let morning = day.plus(-ago);
            let is_it = |it: &PainCheckIn| it.day == morning && it.moment == CheckInMoment::Morning;
            // The day it was opened has its answers.
            if morning <= self.issue.opened_on || self.check_ins.iter().any(is_it) {
                continue;
            }
            let yesterday = morning.plus(-1);
            let run = log.has_run(yesterday, yesterday).then_some(PainSession {
                id: None,
                day: yesterday,
                kind: SessionKind::Run,
            });
            record.check_ins.push(PainCheckIn {
                issue_id: self.issue.id.clone(),
                day: morning,
                moment: CheckInMoment::Morning,
                during: run.is_some().then_some(none),
                session: run,
                this_morning: Some(none),
                signs_answered: true,
                signs: BTreeMap::new(),
            });
        }
        record
    }

    pub(crate) fn opened_on(&self) -> Day {
        self.issue.opened_on
    }

    /// The days of the sessions that hurt more than this.
    pub(crate) fn days_over(&self, max_pain: i64) -> impl Iterator<Item = Day> {
        self.check_ins
            .iter()
            .filter(move |it| it.during.map_or(0, |it| it.value) > max_pain)
            .map(|it| it.session.as_ref().map_or(it.day, |it| it.day))
    }

    /// What the spot means on `day`. Everything in the record counts as known then, so leave out
    /// what happened later when looking back. `log` is the running around it.
    pub fn status(&self, day: Day, log: &DayLog, config: &Config) -> PainStatus {
        let fold = self.fold(day, log, config, |_| {});
        PainStatus::new(&fold, &self.context(self.counted(), log, config))
    }

    /// Every change through `day`, from what is known now.
    pub fn changes(&self, day: Day, log: &DayLog, config: &Config) -> Vec<Change> {
        let mut changes: Vec<Change> = Vec::new();
        self.fold(day, log, config, |fold| {
            let is_new = changes.last().is_none_or(|last| last.state != fold.state);
            if is_new || fold.since == fold.day {
                changes.push(Change {
                    day: fold.day,
                    state: fold.state,
                    cause: fold.cause,
                });
            }
        });
        changes
    }

    /// Every day from the opening through `day`. Returns the last, and shows each one to `each`.
    fn fold(
        &self,
        day: Day,
        log: &DayLog,
        config: &Config,
        mut each: impl FnMut(&PainFold),
    ) -> PainFold {
        let opened = self.issue.opened_on;
        let day = day.max(opened);
        let context = self.context(self.visits_known_on(day), log, config);
        let mut by_day: BTreeMap<Day, Vec<SeenCheckIn>> = BTreeMap::new();
        for check_in in self.merged(config.pain.severe) {
            by_day
                .entry(check_in.day.clamp(opened, day))
                .or_default()
                .push(check_in);
        }
        let mut fold = PainFold::open(&context, by_day.remove(&opened).unwrap_or_default());
        each(&fold);
        while fold.day < day {
            let next = fold.day.plus(1);
            fold.advance(next, by_day.remove(&next).unwrap_or_default(), &context);
            each(&fold);
        }
        fold
    }

    fn context<'a>(
        &'a self,
        visits: Vec<Visit>,
        log: &'a DayLog,
        config: &'a Config,
    ) -> Context<'a> {
        Context {
            issue: &self.issue,
            visits,
            log,
            config: &config.pain,
            training: &config.training,
        }
    }

    /// One check-in for each moment, mornings first.
    fn merged(&self, severe: i64) -> Vec<SeenCheckIn> {
        #[derive(PartialEq, Eq, PartialOrd, Ord)]
        enum Key<'a> {
            Morning(Day),
            // A workout has one check-in, even if a time zone change moved it to another day.
            AfterSession(&'a str),
        }
        let mut versions: BTreeMap<Key, Vec<&PainCheckIn>> = BTreeMap::new();
        for check_in in &self.check_ins {
            let key = match &check_in.moment {
                CheckInMoment::Morning => Key::Morning(check_in.day),
                CheckInMoment::AfterSession { id } => Key::AfterSession(id),
            };
            versions.entry(key).or_default().push(check_in);
        }
        let mut merged: Vec<_> = versions
            .into_iter()
            .filter_map(|(key, versions)| {
                let (first, others) = versions.split_first()?;
                let mut merged = (*first).clone();
                others.iter().for_each(|other| merged.merge(other));
                let severe_at = severe_at(&versions, &merged, severe);
                Some(((merged.day, key), SeenCheckIn::new(merged, severe_at)))
            })
            .collect();
        merged.sort_by(|(a, _), (b, _)| a.cmp(b));
        merged.into_iter().map(|(_, check_in)| check_in).collect()
    }

    /// The visits that count for this issue.
    fn counted(&self) -> Vec<Visit> {
        let mut counted = visits::counted(&self.visits);
        counted.retain(|it| it.issue_id == self.issue.id);
        counted
    }

    /// The ones that count, oldest first. A visit dated in the future clears nothing yet, but "no
    /// running" holds from now on.
    fn visits_known_on(&self, day: Day) -> Vec<Visit> {
        let mut visits = self.counted();
        for visit in &mut visits {
            if matches!(visit.result, VisitResult::NoRunning { .. }) && visit.date > day {
                visit.date = day;
                visit.riding_ok = None;
            }
        }
        // At the very same moment, "no running" has the last word.
        visits.sort_by(|a, b| {
            let key = |it: &Visit| (it.date, it.at, it.result != VisitResult::Ok);
            key(a).cmp(&key(b)).then_with(|| a.id.cmp(&b.id))
        });
        visits
    }
}

/// When pain of 7 or more was last reported. A lower answer from the other device wins as a number,
/// but doesn't take this back. Like any sign, that takes a correction of the report.
fn severe_at(versions: &[&PainCheckIn], merged: &PainCheckIn, severe: i64) -> Option<Moment> {
    let times = |check_in: &PainCheckIn| {
        let levels: [Option<PainLevel>; 2] = [check_in.during, check_in.this_morning];
        levels
            .into_iter()
            .flatten()
            .filter(move |it| it.value >= severe)
            .map(|it| it.at)
    };
    // The report stored beside a number has its time, and then speaks for it.
    let reports = merged
        .signs
        .get(&PainSign::SeverePain)
        .map_or(&[][..], |it| it);
    let is_unreported = |at: &Moment| !reports.iter().any(|it| it.at == *at);
    let unreported = versions
        .iter()
        .flat_map(|it| times(it))
        .filter(is_unreported);
    unreported.chain(times(merged)).max()
}
