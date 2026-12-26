//! Days and moments as numbers, to count with.
use records::moment;

/// A date of the user's own. A record already holds the day it counts for, so no time zone is needed.
#[derive(Clone, Copy, Debug, PartialEq, Eq, PartialOrd, Ord)]
pub struct Day(i64);

const WEEKDAYS: [&str; 7] = [
    "Monday",
    "Tuesday",
    "Wednesday",
    "Thursday",
    "Friday",
    "Saturday",
    "Sunday",
];

impl Day {
    /// `2026-03-01`, on a day that exists.
    pub fn parse(text: &str) -> Option<Day> {
        if !moment::is_day(text) {
            return None;
        }
        let number = |from, to| text.get(from..to)?.parse::<i64>().ok();
        let (year, month, day) = (number(0, 4)?, number(5, 7)?, number(8, 10)?);
        // The way back from `moment::text`: years begin in March, so that a leap day comes last.
        let year = if month <= 2 { year - 1 } else { year };
        let month = (month + 9) % 12;
        let days = 365 * year + year.div_euclid(4) - year.div_euclid(100) + year.div_euclid(400);
        Some(Day(days + (153 * month + 2) / 5 + day - 1 - 719_468))
    }

    pub(crate) fn text(self) -> String {
        let mut text = moment::text(self.0 * moment::DAY_MS);
        text.truncate(10);
        text
    }

    pub(crate) fn plus(self, days: i64) -> Day {
        Day(self.0 + days)
    }

    /// How many days after `other` this is.
    pub(crate) fn since(self, other: Day) -> i64 {
        self.0 - other.0
    }

    pub(crate) fn monday(self) -> Day {
        // Day 0 was a Thursday.
        Day(self.0 - (self.0 + 3).rem_euclid(7))
    }

    pub(crate) fn weekday(self) -> &'static str {
        let number = self.since(self.monday()) as usize;
        WEEKDAYS.get(number).copied().unwrap_or_default()
    }
}

/// When something happened. To put things in order and to see how long they took. It has no way into an answer.
#[derive(Clone, Copy, Debug, PartialEq, Eq, PartialOrd, Ord)]
pub(crate) struct Moment(i64);

impl Moment {
    pub fn parse(text: &str) -> Option<Moment> {
        if !moment::is_moment(text) {
            return None;
        }
        let number = |from, to| text.get(from..to)?.parse::<i64>().ok();
        let day = Day::parse(text.get(..10)?)?;
        let seconds = (number(11, 13)? * 60 + number(14, 16)?) * 60 + number(17, 19)?;
        Some(Moment(
            day.0 * moment::DAY_MS + seconds * 1000 + number(20, 23)?,
        ))
    }

    /// Milliseconds since 1970, as in `input_counter`.
    pub fn from_counter(milliseconds: f64) -> Moment {
        Moment(milliseconds as i64)
    }

    pub fn minutes_since(self, other: Moment) -> f64 {
        (self.0 - other.0) as f64 / 60_000.0
    }
}
