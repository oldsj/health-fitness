//! A table of a chat. It is read only with a day at the beginning of each row and columns that are about one workout.
//! Weeks, sports or plans side by side stay open, and so do the days of a table that has them across.
use alloc::format;
use alloc::string::String;
use alloc::vec::Vec;

use crate::text::MOST_CHARACTERS;
use crate::token::{Token, tokens};

pub(crate) struct Table {
    /// The first of its days in everything that was found.
    pub first: usize,
    /// Nothing of it was read yet.
    pub is_new: bool,
    pub is_clear: bool,
    /// The days that stand across, with what is below them. `None` for a column without a day.
    pub columns: Vec<Option<String>>,
}

impl Table {
    pub(crate) fn new(first: usize, is_clear: bool) -> Table {
        Table {
            first,
            is_new: true,
            is_clear,
            columns: Vec::new(),
        }
    }

    pub(crate) fn add_columns(&mut self, cells: &[String]) {
        self.columns = cells
            .iter()
            .map(|it| Some(it.clone()).filter(|it| !it.is_empty()))
            .collect();
    }

    pub(crate) fn add_cells(&mut self, cells: &[String]) {
        for (column, cell) in self.columns.iter_mut().zip(cells) {
            if let Some(text) = column
                && !cell.is_empty()
                && text.len() < 4 * MOST_CHARACTERS
            {
                text.push_str(", ");
                text.push_str(cell);
            }
        }
    }
}

/// The row as one line. What is no part of a workout is a sentence of its own.
pub(crate) fn joined(cells: &[String], is_clear: impl Fn(&str) -> bool) -> String {
    let mut line = String::new();
    let mut before = "";
    for cell in cells.iter().filter(|it| !it.is_empty()) {
        if !line.is_empty() {
            // "Lift | A"
            let is_name = is_clear(before) && is_clear(&format!("{before} {cell}"));
            let is_part = is_clear(cell);
            line.push_str(if is_part {
                ", "
            } else if is_name {
                " "
            } else {
                ". "
            });
        }
        line.push_str(cell);
        before = cell;
    }
    line
}

/// "Day | Workout | Distance". Not "Day | Bike | Run", and not "Day | Plan | Done".
pub(crate) fn is_known_header(cells: &[String]) -> bool {
    const WORDS: &[&str] = &[
        "day",
        "date",
        "workout",
        "session",
        "type",
        "activity",
        "training",
        "kind",
        "plan",
        "distance",
        "duration",
        "length",
        "time",
        "details",
        "description",
        "notes",
        "effort",
        "intensity",
    ];
    cells.iter().all(|it| {
        tokens(it).iter().all(|it| match it {
            Token::Word(it) => WORDS.contains(&it.as_str()),
            Token::Mark('/') => true,
            _ => false,
        })
    })
}

/// "Mon | Mar 2 | Rest": the day and its date are one cell.
pub(crate) fn with_date(mut cells: Vec<String>, is_only_day: impl Fn(&str) -> bool) -> Vec<String> {
    if let [day, date, ..] = cells.as_slice()
        && is_only_day(day)
        && let both = format!("{day} {date}")
        && is_only_day(date)
        && is_only_day(&both)
    {
        cells.remove(1);
        if let Some(first) = cells.first_mut() {
            *first = both;
        }
    }
    cells
}

/// "Lift | Workout A": the name of the lift is no workout of its own.
pub(crate) fn with_names(cells: Vec<String>, lifts: &[String]) -> Vec<String> {
    let mut all: Vec<String> = Vec::with_capacity(cells.len());
    for cell in cells {
        match all.last_mut() {
            Some(before)
                if !before.is_empty() && lifts.iter().any(|it| it.eq_ignore_ascii_case(&cell)) =>
            {
                before.push(' ');
                before.push_str(&cell);
            }
            _ => all.push(cell),
        }
    }
    all
}
