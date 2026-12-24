//! Days and times as text, always UTC. As strict as `Day` and `Moment` in packages/Store, because the
//! app refuses a whole file over one date it can't read.

pub const DAY_MS: i64 = 24 * 60 * 60_000;

/// `2026-03-01`, on a day that exists, from the year 1.
pub fn is_day(text: &str) -> bool {
    has_shape(text, "0000-00-00") && day(text).is_some_and(|(year, ..)| year > 0)
}

/// `2026-03-01T06:30:00.123Z`, on a day that exists, from 1970. No leap seconds.
pub fn is_moment(text: &str) -> bool {
    has_shape(text, "0000-00-00T00:00:00.000Z")
        && day(text).is_some_and(|(year, ..)| year >= 1970)
        && number(text, 11, 13).is_some_and(|hour| hour < 24)
        && number(text, 14, 16).is_some_and(|minute| minute < 60)
        && number(text, 17, 19).is_some_and(|second| second < 60)
}

/// Milliseconds since 1970 as a moment. Text order is time order.
pub fn text(ms: i64) -> String {
    let (days, ms) = (ms.div_euclid(DAY_MS), ms.rem_euclid(DAY_MS));
    // Counts from March 1 of the year 0, so that a leap day is the last day of its year. An era is
    // the 400 years after which the calendar repeats. (Howard Hinnant, "chrono-compatible low-level
    // date algorithms".)
    let days = days + 719_468;
    let (era, day) = (days.div_euclid(146_097), days.rem_euclid(146_097));
    let year = (day - day / 1460 + day / 36_524 - day / 146_096) / 365;
    let day = day - (365 * year + year / 4 - year / 100);
    let month = (5 * day + 2) / 153;
    let day = day - (153 * month + 2) / 5 + 1;
    let month = if month < 10 { month + 3 } else { month - 9 };
    let year = year + era * 400 + i64::from(month <= 2);
    let (hour, minute) = (ms / 3_600_000, ms / 60_000 % 60);
    let (second, ms) = (ms / 1000 % 60, ms % 1000);
    format!("{year:04}-{month:02}-{day:02}T{hour:02}:{minute:02}:{second:02}.{ms:03}Z")
}

/// Whether there is a digit for each 0, and the rest is the same.
fn has_shape(text: &str, shape: &str) -> bool {
    text.len() == shape.len()
        && text
            .bytes()
            .zip(shape.bytes())
            .all(|(byte, wanted)| match wanted {
                b'0' => byte.is_ascii_digit(),
                _ => byte == wanted,
            })
}

fn number(text: &str, from: usize, to: usize) -> Option<u32> {
    text.get(from..to)?.parse().ok()
}

/// The date at the start of the text, if it exists.
fn day(text: &str) -> Option<(u32, u32, u32)> {
    let (year, month, day) = (
        number(text, 0, 4)?,
        number(text, 5, 7)?,
        number(text, 8, 10)?,
    );
    let is_leap = year % 4 == 0 && (year % 100 != 0 || year % 400 == 0);
    let days = match month {
        1 | 3 | 5 | 7 | 8 | 10 | 12 => 31,
        4 | 6 | 9 | 11 => 30,
        2 if is_leap => 29,
        2 => 28,
        _ => 0,
    };
    (1..=days).contains(&day).then_some((year, month, day))
}
