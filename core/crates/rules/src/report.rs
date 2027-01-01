use alloc::string::String;
use alloc::vec::Vec;
use core::cmp::{Ordering, Reverse};

use crate::Day;

/// When something was typed, in seconds. Only the order of two moments and the time between them
/// count, so it makes no difference what the seconds are counted from, as long as it is the same
/// everywhere.
#[derive(Clone, Copy, Debug)]
pub struct Moment(f64);

impl Moment {
    /// Before anything that anyone typed.
    pub(crate) const DISTANT_PAST: Moment = Moment(f64::MIN);

    /// After all of it.
    pub(crate) const DISTANT_FUTURE: Moment = Moment(f64::MAX);

    /// `None` if it isn't a number that can be put in order.
    pub fn new(seconds: f64) -> Option<Moment> {
        // -0 and 0 are the same moment.
        seconds.is_finite().then_some(Moment(seconds + 0.0))
    }

    /// What `new` got.
    pub fn seconds(self) -> f64 {
        self.0
    }

    pub(crate) fn seconds_since(self, other: Moment) -> f64 {
        self.0 - other.0
    }

    pub(crate) fn plus(self, seconds: f64) -> Moment {
        Moment(self.0 + seconds)
    }
}

impl Ord for Moment {
    fn cmp(&self, other: &Moment) -> Ordering {
        self.0.total_cmp(&other.0)
    }
}

impl PartialOrd for Moment {
    fn partial_cmp(&self, other: &Moment) -> Option<Ordering> {
        Some(self.cmp(other))
    }
}

impl PartialEq for Moment {
    fn eq(&self, other: &Moment) -> bool {
        self.cmp(other) == Ordering::Equal
    }
}

impl Eq for Moment {}

/// Why a report no longer counts, weakest first.
#[derive(Clone, Copy, PartialEq, Eq, PartialOrd, Ord, Debug)]
pub enum Cleared {
    /// It was never true, so it counts as never reported.
    Mistake,
    Passed,
    /// The user confirmed that a doctor says it's OK.
    Doctor,
}

#[derive(Clone, Copy, PartialEq, Eq, Debug)]
pub struct Clearing {
    pub reason: Cleared,
    /// The user's own date when they said so.
    pub day: Day,
    pub at: Moment,
}

/// One time the user reported a sign. It stays until it is cleared.
///
/// Two devices can report the same thing without knowing of each other. It is on while any report
/// isn't cleared, and each one is cleared by itself, so a correction never clears a report the user
/// wasn't shown.
#[derive(Clone, PartialEq, Eq, Debug)]
pub struct Report {
    pub at: Moment,
    pub device_id: String,
    pub cleared: Option<Clearing>,
    /// The user's own day when they said that a doctor allows easy training and nothing more. Only an
    /// emergency sign has it, and it stays on.
    pub easy_only_since: Option<Day>,
}

impl Report {
    /// Called a mistake on the day it was reported or the next. Later on, a mis-tap and a sore spot
    /// that feels fine again look the same.
    ///
    /// `day` is the one it was reported for. One that was added to an older day counts from when it
    /// was added.
    fn was_mistap(&self, day: Day) -> bool {
        self.cleared.is_some_and(|it| {
            it.reason == Cleared::Mistake
                && (it.day <= day.plus(1) || it.at.seconds_since(self.at) < 24.0 * 3_600.0)
        })
    }
}

/// One entry for each report, from every copy of it.
///
/// If two devices cleared the same one, a doctor's OK stays before "it has passed", and that before
/// a mistake. Of the same kind, the first.
pub(crate) fn merged(reports: impl IntoIterator<Item = Report>) -> Vec<Report> {
    let mut all: Vec<Report> = Vec::new();
    for report in reports {
        let known = all
            .iter_mut()
            .find(|it| it.at == report.at && it.device_id == report.device_id);
        match known {
            Some(known) => {
                known.cleared = [known.cleared, report.cleared]
                    .into_iter()
                    .flatten()
                    .max_by_key(|it| (it.reason, Reverse(it.at), Reverse(it.day)));
                let since = [known.easy_only_since, report.easy_only_since];
                known.easy_only_since = since.into_iter().flatten().min();
            }
            None => all.push(report),
        }
    }
    all
}

/// When a sign was last reported, if it is still on. Only a mis-tap takes a sign back: it doesn't
/// end because it passed, and a doctor's OK is a visit.
pub(crate) fn last_on(reports: &[Report], day: Day) -> Option<Moment> {
    let reports = merged(reports.iter().cloned());
    reports
        .iter()
        .filter(|it| !it.was_mistap(day))
        .map(|it| it.at)
        .max()
}
