use core::fmt;

/// A date of the user's own, with no time and no time zone. Whoever calls the rules says what day
/// it is.
#[derive(Clone, Copy, PartialEq, Eq, PartialOrd, Ord, Hash)]
pub struct Day(i64);

/// The first and last date there is: years 1 and 9999.
const FIRST: Day = Day(number(1, 1, 1));
const LAST: Day = Day(number(9999, 12, 31));

/// Days since 0000-03-01. Years begin in March, so that a leap day comes last.
const fn number(year: i64, month: i64, day: i64) -> i64 {
    let year = if month <= 2 { year - 1 } else { year };
    let month = (month + 9) % 12;
    year * 365 + year / 4 - year / 100 + year / 400 + (month * 153 + 2) / 5 + day - 1
}

impl Day {
    /// Exactly `2026-03-01`, on a day that exists.
    pub fn parse(text: &str) -> Option<Day> {
        let &[a, b, c, d, b'-', e, f, b'-', g, h] = text.as_bytes() else {
            return None;
        };
        let number = |digits: &[u8]| {
            digits.iter().try_fold(0, |value, digit| {
                digit
                    .is_ascii_digit()
                    .then(|| value * 10 + i64::from(digit - b'0'))
            })
        };
        Day::new(number(&[a, b, c, d])?, number(&[e, f])?, number(&[g, h])?)
    }

    fn new(year: i64, month: i64, day: i64) -> Option<Day> {
        let is_leap = year % 4 == 0 && (year % 100 != 0 || year % 400 == 0);
        let days = match month {
            2 if is_leap => 29,
            2 => 28,
            4 | 6 | 9 | 11 => 30,
            1..=12 => 31,
            _ => return None,
        };
        ((1..=9999).contains(&year) && (1..=days).contains(&day))
            .then(|| Day(number(year, month, day)))
    }

    /// The date this many days later, or earlier if negative. Stops at the first and last date
    /// there is.
    pub fn plus(self, days: i64) -> Day {
        Day(self.0.saturating_add(days)).clamp(FIRST, LAST)
    }

    /// How many days after `other` this is. Negative if it is before.
    pub fn since(self, other: Day) -> i64 {
        self.0 - other.0
    }

    /// 1 is Monday, 7 is Sunday.
    pub(crate) fn weekday(self) -> i64 {
        self.since(self.week_start()) + 1
    }

    /// The Monday of this date's week.
    pub(crate) fn week_start(self) -> Day {
        self.plus(-((self.0 + 2) % 7))
    }
}

impl fmt::Display for Day {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        // 146_097 is the days in 400 years.
        let (era, day) = (self.0 / 146_097, self.0 % 146_097);
        let year = (day - day / 1_460 + day / 36_524 - day / 146_096) / 365;
        let day = day - (365 * year + year / 4 - year / 100);
        let month = (5 * day + 2) / 153;
        let day = day - (153 * month + 2) / 5 + 1;
        let year = era * 400 + year + i64::from(month >= 10);
        write!(f, "{year:04}-{:02}-{day:02}", (month + 2) % 12 + 1)
    }
}

impl fmt::Debug for Day {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        fmt::Display::fmt(self, f)
    }
}
