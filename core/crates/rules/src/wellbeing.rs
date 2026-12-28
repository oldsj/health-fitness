//! How the user feels, being ill, and emergency signs.
use alloc::collections::{BTreeMap, BTreeSet};
use alloc::vec::Vec;

use crate::report::merged;
use crate::{Cleared, Day, DayLog, Moment, PainConfig, Report};

/// From good to bad.
#[derive(Clone, Copy, PartialEq, Eq, PartialOrd, Ord, Debug)]
pub enum Feel {
    Fine,
    Tired,
    Ill,
}

/// In the order to name them in.
#[derive(Clone, Copy, PartialEq, Eq, PartialOrd, Ord, Debug)]
pub enum EmergencySign {
    ChestPain,
    Fainted,
    ShortOfBreath,
    /// The watch has one button for the three above.
    ChestFaintOrBreath,
    /// Back pain with numb, weak or tingling legs, numbness around the genitals, or new bladder or
    /// bowel trouble.
    BackNerves,
}

/// What the user said about one day. Pass every version there is, in any order.
#[derive(Clone, PartialEq, Debug)]
pub struct WellbeingDay {
    pub day: Day,
    /// The latest answer counts.
    pub feel: Option<(Moment, Feel)>,
    /// Being ill lasts until it has passed. Feeling fine or tired later doesn't end it, so the app
    /// asks.
    pub ill: Vec<Report>,
    /// No training until a doctor says it's OK. A mistake counts only within a few minutes: after
    /// that, a mis-tap and feeling fine again look the same.
    pub emergencies: BTreeMap<EmergencySign, Vec<Report>>,
}

/// What the user's own words mean for today.
#[derive(Clone, PartialEq, Debug)]
pub(crate) struct Wellbeing {
    /// No training while this isn't empty.
    pub emergencies: Vec<EmergencySign>,
    /// A doctor said it's OK, but the sign was today.
    pub is_cleared: bool,
    pub is_ill: bool,
    /// One easy day comes first, after being ill or after an emergency sign.
    pub needs_easy_day: bool,
    /// The easy day is because of an emergency sign, whether or not the user has been ill since.
    pub was_emergency: bool,
    /// Today's answer. `None` when nobody asked yet. Yesterday's is never used.
    pub feel: Option<Feel>,
}

impl Wellbeing {
    /// Everything in `days` counts as known on `day`: today, and every day with "ill" as its answer
    /// or a report that isn't a mistake, until it has had its easy day. Older ones do no harm.
    pub fn new(days: &[WellbeingDay], day: Day, log: &DayLog, config: &PainConfig) -> Wellbeing {
        let mut signs = BTreeSet::new();
        let (mut is_cleared, mut is_ill, mut feel) = (true, false, None);
        // The first day that training is allowed again, and whether it was an emergency. The easy
        // day comes then.
        let mut easy_from: Vec<(Day, bool)> = Vec::new();
        let ill_reports = || days.iter().flat_map(|it| &it.ill);
        let passed: Vec<Moment> = ill_reports()
            .filter_map(|it| it.cleared)
            .filter(|it| it.reason != Cleared::Mistake)
            .map(|it| it.at)
            .collect();

        let mut by_day: BTreeMap<Day, Vec<&WellbeingDay>> = BTreeMap::new();
        for it in days {
            by_day.entry(it.day).or_default().push(it);
        }
        for (entry_day, versions) in by_day {
            let reported_on = entry_day.min(day);
            let mut emergencies: BTreeMap<EmergencySign, Vec<Report>> = BTreeMap::new();
            for (sign, reports) in versions.iter().flat_map(|it| &it.emergencies) {
                let known = emergencies.entry(*sign).or_default();
                known.extend(reports.iter().cloned());
            }
            for (sign, reports) in emergencies {
                for report in merged(reports) {
                    if was_taken_back(&report, config.emergency_undo_minutes) {
                        continue;
                    }
                    let cleared = report.cleared.filter(|it| it.reason == Cleared::Doctor);
                    match cleared {
                        Some(cleared) if reported_on < day => {
                            let from = cleared.day.min(day).max(reported_on.plus(1));
                            easy_from.push((from, true));
                        }
                        // Cleared the same day is still no more training that day.
                        cleared => {
                            signs.insert(sign);
                            is_cleared &= cleared.is_some();
                        }
                    }
                }
            }
            let ill = versions.iter().flat_map(|it| it.ill.iter().cloned());
            for report in merged(ill) {
                match report.cleared {
                    Some(cleared) if cleared.reason == Cleared::Mistake => {}
                    Some(cleared) => easy_from.push((cleared.day.min(day), false)),
                    None => is_ill = true,
                }
            }
            // At the same moment, the more careful answer.
            let Some((at, answer)) = versions.iter().filter_map(|it| it.feel).max() else {
                continue;
            };
            if entry_day == day {
                feel = Some(answer);
            }
            // The answer counts by itself too, also on the days after, unless that was cleared since.
            let own = versions.iter().flat_map(|it| &it.ill);
            let cleared = own.filter_map(|it| it.cleared).map(|it| it.at);
            let was_cleared = passed.iter().copied().chain(cleared).any(|it| it >= at);
            is_ill |= answer == Feel::Ill && !was_cleared;
        }

        // It is over once there was one. A hard run on the way back doesn't count as that.
        let is_due = |from: Day| !log.has_easy_day(from, day);
        let last = easy_from.iter().map(|(from, _)| *from).max();
        Wellbeing {
            emergencies: signs.into_iter().collect(),
            is_cleared,
            is_ill,
            needs_easy_day: last.is_some_and(is_due),
            // Being ill since then doesn't stand in for it.
            was_emergency: easy_from.iter().any(|(from, is)| *is && is_due(*from)),
            feel,
        }
    }
}

fn was_taken_back(report: &Report, within_minutes: f64) -> bool {
    report.cleared.is_some_and(|it| {
        let seconds = it.at.seconds_since(report.at);
        it.reason == Cleared::Mistake && (0.0..=within_minutes * 60.0).contains(&seconds)
    })
}
