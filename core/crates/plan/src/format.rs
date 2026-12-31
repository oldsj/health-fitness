//! Our own way to write a plan. The text for Claude (`ClaudeText.swift`) asks for exactly this:
//!
//! ```text
//! Week of 2026-03-02
//! Mon 2026-03-02 rest
//! Tue 2026-03-03 run threshold: 15 min easy, 3 x 8 min threshold / 2 min easy, 10 min easy
//! Wed 2026-03-04 run easy 6 km + lift
//! ```
//!
//! It isn't read a second time. What was read is **written again**, and the text has to be the same, letter for letter.
//! So a word that was passed over, a wrong date or a guess can't get through, whatever it says.
use alloc::format;
use alloc::string::String;
use alloc::vec::Vec;

use crate::{Block, Effort, Kind, Length, PlanDay, Session, Week, When, Workout};

const WEEKDAYS: [&str; 7] = ["Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun"];

/// Whether the text is these weeks in our format, and holds nothing else.
pub(crate) fn is_ours(text: &str, weeks: &[Week]) -> bool {
    written(weeks).is_some_and(|it| text.lines().filter_map(plain).eq(it))
}

/// The line without what a chat puts around it: a bullet, and bold from the beginning on. `None` for an empty line and
/// the edges of a block.
fn plain(line: &str) -> Option<String> {
    let line = line.trim();
    if matches!(line, "" | "```" | "```text") {
        return None;
    }
    let line = ["- ", "* ", "• "]
        .iter()
        .find_map(|it| line.strip_prefix(it))
        .unwrap_or(line);
    Some(
        match line.strip_prefix("**").and_then(|it| it.split_once("**")) {
            Some((bold, rest)) if rest.is_empty() || rest.starts_with(' ') => {
                format!("{bold}{rest}")
            }
            _ => line.into(),
        },
    )
}

/// `None` if the format has no words for something in it.
fn written(weeks: &[Week]) -> Option<Vec<String>> {
    let mut lines = Vec::new();
    for week in weeks {
        lines.push(format!("Week of {}", week.start?));
        for day in &week.days {
            lines.push(day_line(day)?);
        }
    }
    Some(lines)
}

fn day_line(day: &PlanDay) -> Option<String> {
    let (When::On(date) | When::Past(date)) = day.when else {
        return None;
    };
    let [entry] = day.entries.as_slice() else {
        return None;
    };
    let workouts = entry.workouts.as_deref()?;
    let is_rest = workouts.iter().any(|it| it.kind == Kind::Rest);
    // `content` has at most two, and never the same kind twice.
    if workouts.is_empty() || workouts.len() > if is_rest { 1 } else { 2 } {
        return None;
    }
    let words: Option<Vec<String>> = workouts.iter().map(workout_words).collect();
    let weekday = WEEKDAYS.get(usize::from(date.weekday()).checked_sub(1)?)?;
    Some(format!("{weekday} {date} {}", words?.join(" + ")))
}

fn workout_words(all: &Workout) -> Option<String> {
    let name = match all.kind {
        Kind::Rest => "rest",
        Kind::EasyRun => "run easy",
        Kind::LongRun => "run long",
        Kind::HardRun(Some(Session::Threshold)) => "run threshold",
        Kind::Ride => "ride",
        Kind::Walk => "walk",
        Kind::Lift {
            workout: None,
            is_short: false,
        } => "lift",
        _ => return None,
    };
    let amount = match (all.seconds, all.distance) {
        (None, None) => None,
        (Some(it), None) => Some(Length::Seconds(it)),
        (None, Some(it)) => Some(it),
        _ => return None,
    };
    match (&all.kind, amount, all.steps.as_slice()) {
        (Kind::Rest | Kind::Lift { .. }, None, []) => Some(name.into()),
        (Kind::HardRun(_), None, [_, ..]) => {
            let steps: Option<Vec<String>> = all.steps.iter().map(step_words).collect();
            Some(format!("{name}: {}", steps?.join(", ")))
        }
        // How far is never left out.
        (Kind::Rest | Kind::HardRun(_), ..) | (_, None, _) | (_, _, [_, ..]) => None,
        (_, Some(it), []) => Some(format!("{name} {}", length_words(it))),
    }
}

/// "15 min easy" and "3 x 8 min threshold / 2 min easy"
fn step_words(block: &Block) -> Option<String> {
    let mut words = Vec::new();
    for step in &block.steps {
        let effort = match step.effort {
            Effort::Easy => "easy",
            Effort::Threshold => "threshold",
            _ => return None,
        };
        words.push(format!("{} {effort}", length_words(step.length)));
    }
    match (block.repeats, words.as_slice()) {
        (1, [only]) => Some(only.clone()),
        (2.., [first, then]) => Some(format!("{} x {first} / {then}", block.repeats)),
        _ => None,
    }
}

/// One way to write each: "90 min" and "90 s", "400 m" and "7.5 km".
fn length_words(length: Length) -> String {
    match length {
        Length::Seconds(it) if it % 60 == 0 => format!("{} min", it / 60),
        Length::Seconds(it) => format!("{it} s"),
        Length::Meters(it) if it < 1_000 => format!("{it} m"),
        Length::Meters(it) => format!("{} km", thousandths(it)),
        Length::ThousandthsOfAMile(it) => format!("{} mi", thousandths(it)),
    }
}

fn thousandths(it: u32) -> String {
    let all = format!("{}.{:03}", it / 1_000, it % 1_000);
    all.trim_end_matches('0').trim_end_matches('.').into()
}
