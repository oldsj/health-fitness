//! A table of a chat. It is read only with a day at the beginning of each row and columns that are about one workout.
//! Weeks, sports or plans side by side stay open, and so do the days of a table that has them across.
use alloc::format;
use alloc::string::String;
use alloc::vec::Vec;

use crate::text::MOST_CHARACTERS;

/// Puts each cell below its day.
pub(crate) fn add_cells(columns: &mut [String], cells: &[String]) {
    for (column, cell) in columns.iter_mut().zip(cells) {
        if !column.is_empty() && !cell.is_empty() && column.len() < 4 * MOST_CHARACTERS {
            column.push_str(", ");
            column.push_str(cell);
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
