//! How the user feels, being ill, and emergency signs.
use alloc::collections::{BTreeMap, BTreeSet};
use alloc::string::String;
use alloc::vec::Vec;

use crate::report::merged;
use crate::{Cleared, Clearing, Day, DayLog, Moment, PainConfig, Report};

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
    /// The watch has one button for all but the back.
    ChestFaintOrBreath,
    /// Back pain with numb, weak or tingling legs, numbness around the genitals, or new bladder or
    /// bowel trouble.
    BackNerves,
    /// Pain in an arm, the jaw, the neck or the upper back that comes with effort.
    PainWithEffort,
    AlmostFainted,
    /// A racing heart with dizziness.
    RacingHeart,
}

/// Being sick for this many days takes `EASY_DAYS_AFTER_LONG` easy days and a first run of
/// `FIRST_RUN_MINUTES` at most. After fewer, one easy day.
pub(crate) const LONG_ILL_DAYS: i64 = 3;
const EASY_DAYS_AFTER_LONG: i64 = 3;
pub(crate) const FIRST_RUN_MINUTES: f64 = 20.0;
/// Before that, nobody can count the easy days since.
const DAYS_KEPT: i64 = 90;
/// Without a run for that long, a break has limits of its own.
const USUAL_WEEK_DAYS: i64 = 28;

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
pub struct Wellbeing {
    /// No training while this isn't empty.
    pub emergencies: Vec<EmergencySign>,
    /// A doctor said it's OK, but the sign was today.
    pub is_cleared: bool,
    /// After an emergency sign a doctor allowed easy training and nothing more. It lasts until they
    /// allow everything.
    pub is_easy_only: bool,
    pub is_ill: bool,
    /// How many easy days still come first, after being ill or after an emergency sign.
    pub easy_days_left: i64,
    /// How long they have been ill, today included, or were before the easy days that are left. 0
    /// after a short time.
    pub days_ill: i64,
    /// Nobody has run since being ill for days, so the first run is a short one.
    pub is_first_run_short: bool,
    /// The day after being ill, until there was an easy one.
    pub is_first_day_back: bool,
    /// The easy day is because of an emergency sign, whether or not the user has been ill since.
    pub was_emergency: bool,
    /// Today's answer. `None` when nobody asked yet. Yesterday's is never used.
    pub feel: Option<Feel>,
}

impl Wellbeing {
    /// Everything in `days` counts as known on `day`: today, and every day with "ill" as its answer
    /// or a report that isn't a mistake, until it has had its easy days. Older ones do no harm.
    pub(crate) fn new(
        days: &[WellbeingDay],
        day: Day,
        log: &DayLog,
        config: &PainConfig,
    ) -> Wellbeing {
        let mut signs = BTreeSet::new();
        let (mut is_cleared, mut is_easy_only) = (true, false);
        let (mut is_ill, mut feel) = (false, None);
        // The first day that training is allowed again, and whether it was an emergency. The easy
        // day comes then.
        let mut easy_from: Vec<(Day, bool)> = Vec::new();
        let ill_reports = || days.iter().flat_map(|it| &it.ill);
        let passed: Vec<Clearing> = ill_reports()
            .filter_map(|it| it.cleared)
            .filter(|it| it.reason != Cleared::Mistake)
            .collect();

        let mut by_day: BTreeMap<Day, Vec<&WellbeingDay>> = BTreeMap::new();
        for it in days {
            by_day.entry(it.day).or_default().push(it);
        }
        for (&entry_day, versions) in &by_day {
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
                    let cleared = cleared.map(|it| it.day);
                    // The easy day can be one of those before the doctor allowed everything.
                    let allowed = cleared.into_iter().chain(report.easy_only_since).min();
                    match allowed {
                        Some(allowed) if reported_on < day => {
                            let from = allowed.min(day).max(reported_on.plus(1));
                            easy_from.push((from, true));
                            is_easy_only |= cleared.is_none();
                        }
                        // Cleared the same day is still no more training that day.
                        allowed => {
                            signs.insert(sign);
                            is_cleared &= allowed.is_some();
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
            let Some((at, answer)) = answer(versions) else {
                continue;
            };
            if entry_day == day {
                feel = Some(answer);
            }
            // The answer counts by itself too, also on the days after, unless that was cleared since.
            let own = versions.iter().flat_map(|it| &it.ill);
            let cleared = own.filter_map(|it| it.cleared);
            let mut cleared = passed.iter().copied().chain(cleared);
            let was_cleared = cleared.any(|it| it.at >= at);
            is_ill |= answer == Feel::Ill && !was_cleared;
        }

        // It is over once there was one. A hard run on the way back doesn't count as that.
        let is_due = |from: Day| !log.has_easy_day(from, day);
        let last = easy_from.iter().map(|(from, _)| *from).max();
        let mut easy_days_left = i64::from(last.is_some_and(is_due));

        let illnesses = illnesses(&by_day, &passed, day);
        let latest = illnesses.last();
        let mut days_ill = latest.filter(|it| it.end > day).map_or(0, |it| it.days);
        let mut is_first_run_short = false;
        let kept = day.plus(1 - DAYS_KEPT);
        for it in &illnesses {
            if it.end < kept || it.end > day || it.days < LONG_ILL_DAYS {
                continue;
            }
            let left = EASY_DAYS_AFTER_LONG - log.easy_days(it.end, day);
            easy_days_left = easy_days_left.max(left);
            if left > 0 {
                days_ill = days_ill.max(it.days);
            }
            is_first_run_short |= day.since(it.end) < USUAL_WEEK_DAYS && !log.has_run(it.end, day);
        }
        Wellbeing {
            emergencies: signs.into_iter().collect(),
            is_cleared,
            is_easy_only,
            is_ill,
            easy_days_left,
            days_ill,
            is_first_run_short,
            is_first_day_back: !is_ill && latest.is_some_and(|it| is_due(it.end)),
            // Being ill since then doesn't stand in for it.
            was_emergency: easy_from.iter().any(|(from, is)| *is && is_due(*from)),
            feel,
        }
    }

    pub(crate) fn needs_easy_day(&self) -> bool {
        self.easy_days_left > 0
    }
}

/// The same answers, as if being ill had passed the day after `today`. Only for someone who is ill.
pub(crate) fn passed_after(days: &[WellbeingDay], today: Day) -> Vec<WellbeingDay> {
    let passed = Some(Clearing {
        reason: Cleared::Passed,
        day: today.plus(1),
        at: Moment::DISTANT_FUTURE,
    });
    let mut days = days.to_vec();
    for report in days.iter_mut().flat_map(|it| &mut it.ill) {
        report.cleared = report.cleared.or(passed);
    }
    // An answer counts by itself too, and only a report can say that it has passed.
    days.push(WellbeingDay {
        day: today,
        feel: None,
        ill: Vec::from([Report {
            at: Moment::DISTANT_FUTURE,
            device_id: String::new(),
            cleared: passed,
            easy_only_since: None,
        }]),
        emergencies: BTreeMap::new(),
    });
    days
}

/// How many easy days come after that many days of being sick.
pub(crate) fn easy_days_after(days_ill: i64) -> i64 {
    if days_ill >= LONG_ILL_DAYS {
        EASY_DAYS_AFTER_LONG
    } else {
        1
    }
}

/// The latest answer, and at the same moment the more careful one.
fn answer(versions: &[&WellbeingDay]) -> Option<(Moment, Feel)> {
    versions.iter().filter_map(|it| it.feel).max()
}

/// One time that they were sick.
struct Illness {
    /// The first day that training was allowed again. After today while it lasts.
    end: Day,
    days: i64,
}

/// Each time that they were sick, oldest first.
///
/// It goes from the first word of it to the day that it had passed, which was a day without it. A day
/// in between that nobody knows counts as sick, and only "Fine" doesn't: tired can still be part of
/// it.
fn illnesses(
    by_day: &BTreeMap<Day, Vec<&WellbeingDay>>,
    passed: &[Clearing],
    day: Day,
) -> Vec<Illness> {
    let mut times: Vec<(Day, Day)> = Vec::new();
    let mut said = BTreeSet::new();
    for (&date, versions) in by_day.range(..=day) {
        let mut add = |cleared: Option<Clearing>| {
            said.insert(date);
            let end = cleared.map(|it| it.day.min(day).max(date));
            times.push((date, end.unwrap_or(day.plus(1))));
        };
        let reports = || versions.iter().flat_map(|it| &it.ill);
        let is_mistake = |it: &Clearing| it.reason == Cleared::Mistake;
        for report in merged(reports().cloned()) {
            if !report.cleared.as_ref().is_some_and(is_mistake) {
                add(report.cleared);
            }
        }
        // An answer counts by itself too, unless it was a mistake.
        if let Some((at, Feel::Ill)) = answer(versions) {
            let mut cleared = reports().filter_map(|it| it.cleared);
            if !cleared.any(|it| is_mistake(&it) && it.at >= at) {
                let since = passed.iter().filter(|it| it.at >= at);
                add(since.min_by_key(|it| it.at).copied());
            }
        }
    }
    times.sort();
    let mut joined: Vec<(Day, Day)> = Vec::new();
    for (first, end) in times {
        match joined.last_mut() {
            Some((_, last)) if first <= *last => *last = end.max(*last),
            _ => joined.push((first, end)),
        }
    }
    let days = |(first, end): (Day, Day)| {
        // Days that nobody knows after a fine one only count if they were sick again.
        let (mut days, mut open, mut is_fine) = (0, 0, false);
        for date in (0..=end.since(first)).map(|offset| first.plus(offset)) {
            let was_said = said.contains(&date);
            // Sick in the morning and fine by noon is a day too.
            if date >= end && !was_said {
                break;
            }
            let answer = by_day.get(&date).and_then(|it| answer(it));
            if was_said {
                days += open + 1;
                (open, is_fine) = (0, false);
            } else if answer.is_some_and(|(_, feel)| feel == Feel::Fine) {
                is_fine = true;
            } else if is_fine {
                open += 1;
            } else {
                days += 1;
            }
        }
        Illness { end, days }
    };
    joined.into_iter().map(days).collect()
}

fn was_taken_back(report: &Report, within_minutes: f64) -> bool {
    report.cleared.is_some_and(|it| {
        let seconds = it.at.seconds_since(report.at);
        it.reason == Cleared::Mistake && (0.0..=within_minutes * 60.0).contains(&seconds)
    })
}
