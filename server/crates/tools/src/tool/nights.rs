//! Sleep, sleeping heart rate and heart rate variability.
use crate::{
    Asked, Tool, Wrong,
    answer::{Answer, Average, Part},
    day::Day,
    input::{FROM, Period, TO},
    open::{Group::SleepAndHeart, Seen},
    read::Reader,
};
use std::collections::BTreeMap;

pub(crate) const TOOL: Tool = Tool {
    name: "nights",
    about: "Nights in a time, each by the day of waking up: hours asleep, sleeping heart rate and heart rate variability. \
        Averages say how many nights they rest on and how many are missing. A missing night isn't a night without \
        sleep. Each night is listed for up to 14 days.",
    kinds: &["daily_metric"],
    groups: &[SleepAndHeart],
    needs: Some(SleepAndHeart),
    takes: &[FROM, TO],
    tell,
};

/// The longest time with each night in the answer.
const EACH: usize = 14;

/// What is measured in a night: its field, its name in an answer, and how many of its unit are one of ours.
pub(super) const MEASURES: [(&str, &str, f64); 4] = [
    ("asleep_min", "hours_asleep", 60.0),
    ("sleeping_hr", "sleeping_heart_rate", 1.0),
    ("hrv_rmssd", "hrv_rmssd_ms", 1.0),
    ("hrv_sdnn", "hrv_sdnn_ms", 1.0),
];

/// By the day of waking up. A night that isn't there is unknown.
pub(super) struct Nights(BTreeMap<Day, Seen>);

impl Nights {
    pub fn read(reader: &Reader<'_>) -> Nights {
        let nights = reader.all("daily_metric").into_iter();
        Nights(
            nights
                .filter_map(|found| Some((found.body.day("day")?, found.body)))
                .collect(),
        )
    }

    pub fn value(&self, day: Day, (field, _, per): (&str, &str, f64)) -> Option<f64> {
        Some(self.0.get(&day)?.number(field)? / per)
    }

    pub fn average(&self, days: impl Iterator<Item = Day>, measure: (&str, &str, f64)) -> Average {
        Average::of(days.map(|day| self.value(day, measure)))
    }

    /// The averages of some nights. Empty if nothing is known of any.
    pub fn over(&self, days: impl Iterator<Item = Day> + Clone) -> Part {
        let mut part = Part::new();
        for measure in MEASURES {
            part.maybe(measure.1, self.average(days.clone(), measure).value());
        }
        part
    }
}

fn tell(asked: &Asked<'_>) -> Result<Answer, Wrong> {
    let period = Period::read(&asked.input, asked.today, 28)?;
    let nights = Nights::read(&asked.reader);
    let mut head = Part::new();
    head.period(period);
    for measure in MEASURES {
        let average = nights.average(period.days(), measure);
        // Which of the two kinds of variability there is depends on the watch.
        if average.known > 0 || measure.1 == "hours_asleep" {
            let mut part = Part::new();
            part.maybe("average", average.value());
            part.set("nights", average.known)
                .set("missing", average.missing);
            if measure.1 == "hours_asleep" {
                extremes(&mut part, &nights, period, measure);
            }
            head.set(measure.1, part);
        }
    }
    let days: Vec<_> = period.days().collect();
    if days.len() > EACH {
        return Ok(Answer::new(head));
    }
    let each = days.iter().rev().map(|day| {
        let mut row = Part::new();
        row.set("day", *day);
        let night = nights.over([*day].into_iter());
        if night.is_empty() {
            row.set("missing", true);
        } else {
            row.set("night", night);
            let naps = nights.value(*day, ("nap_min", "", 1.0));
            row.maybe("nap_minutes", naps.filter(|minutes| *minutes > 0.0));
        }
        row
    });
    Ok(Answer::new(head).list("each", each.collect(), EACH))
}

fn extremes(part: &mut Part, nights: &Nights, period: Period, measure: (&str, &str, f64)) {
    let known = period
        .days()
        .filter_map(|day| Some((nights.value(day, measure)?, day)));
    let mut known: Vec<_> = known.collect();
    known.sort_by(|a, b| a.0.total_cmp(&b.0));
    let said = |(hours, day): &(f64, Day)| {
        let mut night = Part::new();
        night.set("hours", *hours).set("day", *day);
        night
    };
    if known.len() > 1 {
        part.maybe("shortest", known.first().map(said));
        part.maybe("longest", known.last().map(said));
    }
}
