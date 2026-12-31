use core::fmt;

/// A date. The same days as `rules::Day`, which this crate doesn't use so that it depends on nothing: `2026-03-02`
/// takes one to the other. This one can also be made from a month and a day, as people write them.
#[derive(Clone, Copy, PartialEq, Eq, PartialOrd, Ord, Hash)]
pub struct Day(i32);

const FIRST: Day = Day(number(1, 1, 1));
const LAST: Day = Day(number(9999, 12, 31));

/// Days since 0000-03-01. Years begin in March, so that a leap day comes last.
const fn number(year: i32, month: i32, day: i32) -> i32 {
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
                    .then(|| value * 10 + u32::from(digit - b'0'))
            })
        };
        Day::new(number(&[a, b, c, d])?, number(&[e, f])?, number(&[g, h])?)
    }

    pub(crate) fn new(year: u32, month: u32, day: u32) -> Option<Day> {
        let is_leap =
            year.is_multiple_of(4) && (!year.is_multiple_of(100) || year.is_multiple_of(400));
        let days = match month {
            2 if is_leap => 29,
            2 => 28,
            4 | 6 | 9 | 11 => 30,
            1..=12 => 31,
            _ => return None,
        };
        if !(1..=9999).contains(&year) || !(1..=days).contains(&day) {
            return None;
        }
        let part = |value: u32| i32::try_from(value).ok();
        Some(Day(number(part(year)?, part(month)?, part(day)?)))
    }

    /// Without a year: the one nearest to today. `None` if no year near has that day.
    pub(crate) fn nearest(month: u32, day: u32, today: Day) -> Option<Day> {
        // The last leap day can be 8 years back, but then it isn't what somebody plans for.
        let (year, ..) = today.parts();
        (year.saturating_sub(1)..=year + 1)
            .filter_map(|year| Day::new(year, month, day))
            .min_by_key(|it| it.0.abs_diff(today.0))
    }

    /// From 1 for Monday to 7 for Sunday.
    pub fn weekday(self) -> u8 {
        u8::try_from((self.0 + 2) % 7 + 1).unwrap_or(1)
    }

    pub fn week_start(self) -> Day {
        self.plus(1 - i32::from(self.weekday()))
    }

    /// Stops at the first and last date there is.
    pub fn plus(self, days: i32) -> Day {
        Day(self.0.saturating_add(days)).clamp(FIRST, LAST)
    }

    /// The year, the month and the day of the month.
    pub(crate) fn parts(self) -> (u32, u32, u32) {
        // 146_097 is the days in 400 years.
        let (era, day) = (self.0 / 146_097, self.0 % 146_097);
        let year = (day - day / 1_460 + day / 36_524 - day / 146_096) / 365;
        let day = day - (365 * year + year / 4 - year / 100);
        let month = (5 * day + 2) / 153;
        let day = day - (153 * month + 2) / 5 + 1;
        let year = era * 400 + year + i32::from(month >= 10);
        (
            year.unsigned_abs(),
            ((month + 2) % 12 + 1).unsigned_abs(),
            day.unsigned_abs(),
        )
    }
}

impl fmt::Display for Day {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        let (year, month, day) = self.parts();
        write!(f, "{year:04}-{month:02}-{day:02}")
    }
}

impl fmt::Debug for Day {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        fmt::Display::fmt(self, f)
    }
}
