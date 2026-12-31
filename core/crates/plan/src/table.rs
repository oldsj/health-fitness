//! A table of a chat. It is read only with a day at the beginning of each row and columns that are about one workout.
//! Weeks, sports or plans side by side stay open, and so do the days of a table that has them across.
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
    for cell in cells.iter().filter(|it| !it.is_empty()) {
        if !line.is_empty() {
            line.push_str(if is_clear(cell) { ", " } else { ". " });
        }
        line.push_str(cell);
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
