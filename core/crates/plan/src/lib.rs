//! Reads a plan that somebody pasted: out of a chat, a book or a message. Text in, a proposal out.
//!
//! - **A day is ready only if the whole text is in our own format** (`format`), with nothing else in it.
//! - **Everything else is a draft.** The days that can be read are filled in, and none is ready: the person looks at the
//!   text and confirms each one. So nothing here has to know what a sentence means.
//! - **The text is data.** It can only become the fields below. There is no field for a link, a limit, a setting, a
//!   pace, a sore spot or the weight of a lift.
//! - **Nothing here says that a day is a good idea.** That is up to the rules, for each day, and then to the person.
//!
//! What it can read is in docs/planning.md. No clock, no files and no network, as in `rules`.
#![forbid(unsafe_code)]
#![no_std]

extern crate alloc;

mod day;
mod format;
mod lines;
mod table;
mod text;
mod token;
mod workout;

use alloc::collections::{BTreeMap, BTreeSet};
use alloc::string::String;
use alloc::vec::Vec;
use core::mem::take;

pub use day::Day;
pub use workout::{Block, Effort, Kind, Length, Session, Step, Workout};

use lines::{Head, head, heading, names_date, names_week};
use text::{cells, cut, is_sentence, sentence_ends, tidy};
use token::{Token, tokens};
use workout::{Content, content, has_length, is_part};

/// Far more than 16 weeks take. A longer text isn't a plan, and isn't read at all.
pub const MOST_BYTES: usize = 64 * 1_024;
pub const MOST_LINES: usize = 1_000;
/// From today on. Weeks that are over don't count.
pub const MOST_WEEKS: usize = 16;

/// A line of a day that is longer than this isn't one workout.
const MOST_LINE_BYTES: usize = 600;
/// The lines below one day.
const MOST_PARTS: usize = 30;
/// Where the workout in a line may end and the words about it begin. No workout has more points in it.
const MOST_TRIES: usize = 4;
/// The last line of "Plan with Claude" (`ClaudeText.swift`), word for word. Somebody who pastes the question again, or
/// the whole talk, doesn't mean the example in it, or what was said before it.
const END_OF_QUESTION: &str = "That week is only an example. \
    The kinds are: rest, run easy, run long, run threshold, ride, lift, walk. \
    One for each day, or two at most, such as a run and a lift, with \" + \" between them. \
    Lengths in min, km or mi, and no other words.";

/// What the text doesn't say itself.
#[derive(Clone, PartialEq, Eq, Debug)]
pub struct Setup {
    pub today: Day,
    /// The names of the person's own lift workouts.
    pub lifts: Vec<String>,
    /// The week that the person picked for a plan without dates. Weeks without one follow it in order.
    pub first_week: Option<Day>,
}

/// Why there is no proposal at all.
#[derive(Clone, Copy, PartialEq, Eq, Debug)]
pub enum Refused {
    TooLong,
    /// The text of "Plan with Claude" itself, without an answer.
    OnlyTheQuestion,
    NoDays,
}

#[derive(Clone, PartialEq, Eq, Debug)]
pub struct Proposal {
    /// The ones with a date first, in order.
    pub weeks: Vec<Week>,
    /// How many weeks more the text has than `MOST_WEEKS`.
    pub weeks_left_out: usize,
    /// The text isn't in our format, or not all of it. **No day is ready then.** The person confirms each one, with the
    /// whole text beside it as it was pasted.
    pub is_draft: bool,
}

#[derive(Clone, PartialEq, Eq, Debug)]
pub struct Week {
    /// Its Monday. `None` if the text doesn't say it, and then no day of it has a date.
    pub start: Option<Day>,
    /// "Week 3"
    pub number: Option<u32>,
    /// Only the days that the text names.
    pub days: Vec<PlanDay>,
}

#[derive(Clone, PartialEq, Eq, Debug)]
pub struct PlanDay {
    /// From 1 for Monday. `None` for a date that isn't clear.
    pub weekday: Option<u8>,
    pub when: When,
    /// At least one.
    pub entries: Vec<Entry>,
    /// The whole plan is.
    pub is_draft: bool,
}

#[derive(Clone, Copy, PartialEq, Eq, Debug)]
pub enum When {
    On(Day),
    /// Before today, so nothing of it can be used.
    Past(Day),
    Unknown(NoDate),
}

#[derive(Clone, Copy, PartialEq, Eq, Debug)]
pub enum NoDate {
    /// Neither the day nor its week has one.
    NotSaid,
    /// February 30
    NoSuchDay,
    /// "Week of" a day that isn't a Monday.
    NotMonday,
    /// `3/2` can be in February or in March, and "race week" can be any week.
    NotClear,
    /// "Mon" beside a Tuesday, or a date outside its week.
    DoesNotAgree,
}

/// One time that the text speaks of this day.
#[derive(Clone, PartialEq, Eq, Debug)]
pub struct Entry {
    /// What the text has for the day: at most 200 characters.
    pub text: String,
    /// One or two. `None` if the workout isn't clear. In a draft, words beside it weren't looked at.
    pub workouts: Option<Vec<Workout>>,
    /// It names a pace, which isn't in `workouts`: the app has its own.
    pub names_pace: bool,
}

#[derive(Clone, Copy, PartialEq, Eq, Debug)]
pub enum Reading<'a> {
    Ready(&'a [Workout]),
    /// Filled in, for the person to confirm.
    Draft(&'a [Workout]),
    /// The person picks.
    NotClear,
    /// The text has this day more than once, and not with the same. The person picks one of `entries`.
    Twice,
}

impl PlanDay {
    pub fn reading(&self) -> Reading<'_> {
        let mut all = self.entries.iter().map(|it| it.workouts.as_deref());
        let first = all.next().flatten();
        if all.any(|it| it != first || it.is_none()) {
            return Reading::Twice;
        }
        match first {
            None => Reading::NotClear,
            Some(all) if self.is_draft => Reading::Draft(all),
            Some(all) => Reading::Ready(all),
        }
    }

    /// The date and the workouts, if nothing about them needs the person.
    pub fn ready(&self) -> Option<(Day, &[Workout])> {
        match (self.when, self.reading()) {
            (When::On(day), Reading::Ready(workouts)) => Some((day, workouts)),
            _ => None,
        }
    }
}

/// Reads all of the text, or says why not.
pub fn read(text: &str, setup: &Setup) -> Result<Proposal, Refused> {
    if text.len() > MOST_BYTES {
        return Err(Refused::TooLong);
    }
    let pasted = text;
    let answer = text.rsplit_once(END_OF_QUESTION).map(|(_, it)| it);
    let text = answer.unwrap_or(text);
    if text.lines().count() > MOST_LINES {
        return Err(Refused::TooLong);
    }
    let mut reader = Reader::new(setup);
    for line in text.lines() {
        reader.add(line);
    }
    let mut proposal = reader.finish();
    if proposal.weeks.is_empty() {
        return Err(match answer {
            Some(_) => Refused::OnlyTheQuestion,
            None => Refused::NoDays,
        });
    }
    if proposal.weeks_left_out == 0 && format::is_ours(pasted, &proposal.weeks) {
        proposal.is_draft = false;
        for day in proposal.weeks.iter_mut().flat_map(|it| &mut it.days) {
            day.is_draft = false;
        }
    }
    Ok(proposal)
}

/// The days below one heading.
struct Section {
    number: Option<u32>,
    start: Result<Day, NoDate>,
    /// Of a Monday with a date of its own, for the days below it.
    monday: Option<Day>,
}

impl Section {
    fn new(number: Option<u32>, start: Result<Day, NoDate>) -> Section {
        Section {
            number,
            start,
            monday: None,
        }
    }
}

#[derive(Clone, Copy)]
struct DateOfDay {
    weekday: Option<u8>,
    date: Result<Day, NoDate>,
    /// The text gives a date for this very day.
    has_own: bool,
    /// Only the date of its week is missing.
    needs_week: bool,
}

/// The day whose lines are being read.
struct Open {
    days: Vec<DateOfDay>,
    parts: Vec<Vec<Token>>,
    /// How many parts came before an empty line. What is below it can say how the workout goes, and isn't another one.
    before_blank: Option<usize>,
    is_lost: bool,
    text: String,
    is_after_blank: bool,
}

struct Found {
    section: usize,
    /// Which run of days in order it is in.
    row: usize,
    /// The first day of its line.
    is_first: bool,
    /// The text gives its own date.
    has_own_date: bool,
    weekday: Option<u8>,
    date: Result<Day, NoDate>,
    /// Only the date of its week is missing.
    needs_week: bool,
    entry: Entry,
}

/// By weekday. The second number keeps apart what has none.
type DaysOfWeek = BTreeMap<(u8, usize), PlanDay>;

struct Reader<'a> {
    setup: &'a Setup,
    sections: Vec<Section>,
    open: Option<Open>,
    found: Vec<Found>,
    /// In a table: the days that stand across, with what is below them. Empty if they stand in the first column.
    columns: Option<Vec<String>>,
    /// A line that names a week which can't be placed. A day below it isn't in the week above.
    may_be_new_week: bool,
    /// Counts the runs of days that go from Monday to Sunday.
    row: usize,
    /// The text has a date that isn't used. So the plan has a place already, and only the person knows which.
    has_other_date: bool,
}

impl Reader<'_> {
    fn new(setup: &Setup) -> Reader<'_> {
        Reader {
            setup,
            sections: Vec::from([Section::new(None, Err(NoDate::NotSaid))]),
            open: None,
            found: Vec::new(),
            columns: None,
            may_be_new_week: false,
            row: 0,
            has_other_date: false,
        }
    }

    fn section(&self) -> usize {
        self.sections.len() - 1
    }

    /// Whether its section has a day already.
    fn has_days(&self) -> bool {
        let last = self.section();
        self.open.is_some() || self.found.last().is_some_and(|it| it.section == last)
    }

    fn add(&mut self, raw: &str) {
        if let Some(cells) = cells(raw) {
            self.add_row(cells);
            return;
        }
        self.end_table();
        // Of a chat: a title, a line across, or the edge of a block.
        let is_title = raw.trim_start().starts_with('#');
        let is_edge = raw.trim_start().starts_with("```");
        let line = tidy(raw);
        if is_edge || !line.chars().any(char::is_alphanumeric) {
            if !is_edge && line.chars().any(|it| !matches!(it, ' ' | '.')) {
                self.close();
            }
            if let Some(open) = &mut self.open {
                open.is_after_blank = true;
            }
            return;
        }
        let mut all = tokens(&line);
        // "🏃 Tue: easy 5 km"
        let pictures = all
            .iter()
            .take_while(|it| matches!(it, Token::Picture(_)))
            .count();
        all.rotate_left(pictures);
        // "Week 2 starts easy again." is a sentence.
        let heading = heading(&all, self.setup.today)
            .filter(|it| it.start.is_ok() || !it.has_more || !is_sentence(&line));
        if let Some(it) = heading {
            self.close();
            self.may_be_new_week = false;
            self.sections.push(Section::new(it.number, it.start));
            self.row += 1;
            all.drain(it.begin..it.end);
            self.has_other_date |= it.start.is_err_and(|it| it != NoDate::NotSaid)
                || names_date(&all, self.setup.today);
        } else if let Some(it) = head(&all, self.setup.today) {
            self.close();
            self.open_day(&line, &all, it);
        } else if self.open.is_some() && !is_title && !(names_week(&all) && !is_sentence(&line)) {
            self.add_below(&line, all);
        } else {
            self.close();
            self.add_text(&line);
        }
    }

    /// Where the days of this line belong, and what is known about their dates.
    fn dates(&mut self, head: &Head) -> Vec<DateOfDay> {
        if take(&mut self.may_be_new_week) {
            self.sections
                .push(Section::new(None, Err(NoDate::NotClear)));
            self.row += 1;
        }
        // A Monday with a date begins a week by itself.
        if let Some((Some(1), Some(Ok(_)))) = head.days.first() {
            self.row += 1;
        }
        head.days
            .iter()
            .map(|(weekday, own)| {
                let date = self.date(*weekday, *own);
                DateOfDay {
                    weekday: *weekday,
                    date,
                    has_own: own.is_some(),
                    needs_week: own.is_none() && date == Err(NoDate::NotSaid),
                }
            })
            .collect()
    }

    fn open_day(&mut self, line: &str, all: &[Token], head: Head) {
        let days = self.dates(&head);
        let rest = all.get(head.end..).unwrap_or_default().to_vec();
        let today = self.setup.today;
        let part = self.workout_in(line, rest, |core| {
            let core_head = lines::head(core, today)?;
            (core_head == head).then_some(core_head.end)
        });
        self.open = Some(Open {
            days,
            parts: Vec::from([part])
                .into_iter()
                .filter(|it| !it.is_empty())
                .collect(),
            before_blank: None,
            is_lost: head.is_either || line.len() > MOST_LINE_BYTES,
            text: line.into(),
            is_after_blank: false,
        });
    }

    /// A row of a table. Only one with a day in the first column and one workout in the others can be read.
    fn add_row(&mut self, cells: Vec<String>) {
        self.close();
        if cells
            .iter()
            .all(|it| it.chars().all(|it| matches!(it, '-' | ':' | ' ')))
        {
            return;
        }
        let today = self.setup.today;
        let is_only_day = |it: &str| {
            let all = tokens(it);
            head(&all, today).is_some_and(|it| it.end == all.len())
        };
        let cells = table::with_date(cells, is_only_day);
        let cells = table::with_names(cells, &self.setup.lifts);
        let line = table::joined(&cells, |it| self.is_clear(&tokens(it)));
        let all = tokens(&line);
        let is_new = self.columns.is_none();
        let columns = self.columns.get_or_insert_default();
        if cells.iter().skip(1).any(|it| is_only_day(it)) {
            if is_new {
                *columns = cells;
            }
        } else if !columns.is_empty() {
            table::add_cells(columns, &cells);
        } else if let Some(it) = head(&all, today) {
            self.open_day(&line, &all, it);
            let is_one = cells.first().is_some_and(|it| is_only_day(it)) && self.is_one(&cells);
            if let Some(open) = &mut self.open {
                open.is_lost |= !is_one;
            }
            self.close();
        } else {
            self.may_be_new_week |= self.has_days() && names_week(&all);
        }
    }

    /// Whether the cells beside the day are about one workout, and not two versions of it.
    fn is_one(&self, cells: &[String]) -> bool {
        let read = |it: &String| {
            let all = tokens(it);
            Some((has_length(&all), content(&all, &self.setup.lifts)?.workouts))
        };
        let workouts: Vec<_> = cells.iter().skip(1).filter_map(read).collect();
        match workouts.as_slice() {
            [] | [_] => true,
            // "Threshold run | 15 min easy, 3 x 8 min threshold / 2 min easy": a name and its steps.
            [(false, _), (_, steps)] => {
                let day = self.open.as_ref().and_then(|it| self.content(it));
                steps.iter().all(|it| !it.steps.is_empty())
                    && day.is_some_and(|it| it.workouts.len() == 1)
            }
            _ => false,
        }
    }

    /// The days that stood across, each with what is below it. All of them stay open.
    fn end_table(&mut self) {
        for text in self.columns.take().into_iter().flatten() {
            let all = tokens(&text);
            if let Some(it) = head(&all, self.setup.today) {
                self.open_day(&text, &all, it);
                if let Some(open) = &mut self.open {
                    open.is_lost = true;
                }
                self.close();
            }
        }
    }

    /// The date of a day, out of its own and that of its week.
    fn date(
        &mut self,
        weekday: Option<u8>,
        own: Option<Result<Day, NoDate>>,
    ) -> Result<Day, NoDate> {
        let Some(section) = self.sections.last_mut() else {
            return Err(NoDate::NotSaid);
        };
        let in_week = |monday: Day| match weekday {
            Some(it) => Ok(monday.plus(i32::from(it) - 1)),
            None => Err(NoDate::NotSaid),
        };
        match (own, section.start, section.monday) {
            (Some(Ok(own)), Ok(start), _) if own.week_start() != start => Err(NoDate::DoesNotAgree),
            (Some(Ok(own)), ..) => {
                if own.weekday() == 1 {
                    section.monday = Some(own);
                }
                Ok(own)
            }
            (Some(Err(it)), ..) => Err(it),
            (None, Ok(monday), _) | (None, Err(_), Some(monday)) => in_week(monday),
            (None, Err(it), None) => Err(it),
        }
    }

    /// The workout in a line, without the words after it. If there is none, the whole line. `skip` says how many tokens
    /// are only which day it is.
    fn workout_in(
        &self,
        line: &str,
        all: Vec<Token>,
        skip: impl Fn(&[Token]) -> Option<usize>,
    ) -> Vec<Token> {
        if all.is_empty() || line.len() > MOST_LINE_BYTES || self.is_clear(&all) {
            return all;
        }
        let core = sentence_ends(line).take(MOST_TRIES).find_map(|end| {
            let core = tokens(line.get(..end)?);
            let core = core.get(skip(&core)?..)?;
            (!core.is_empty() && self.is_clear(core)).then(|| core.to_vec())
        });
        core.unwrap_or(all)
    }

    fn is_clear(&self, all: &[Token]) -> bool {
        let lifts = &self.setup.lifts;
        content(all, lifts).is_some() || is_part(all, lifts)
    }

    /// A line below a day: a part of its workout, or words about it. After an empty line only a part of a workout is
    /// still about that day.
    fn add_below(&mut self, line: &str, all: Vec<Token>) {
        let is_loose = has_length(&all) && !is_sentence(line);
        let part = self.workout_in(line, all, |_| Some(0));
        let is_clear = self.is_clear(&part);
        let Some(open) = &mut self.open else { return };
        let is_first = open.parts.is_empty();
        if !is_first && !is_clear && (open.is_after_blank || line.ends_with(':')) {
            // With a length it may still be a part of the day.
            open.is_lost |= open.is_after_blank && is_loose;
            self.close();
            self.add_text(line);
            return;
        }
        if open.is_after_blank && open.before_blank.is_none() {
            open.before_blank = Some(open.parts.len());
        }
        open.is_lost |= open.parts.len() >= MOST_PARTS || line.len() > MOST_LINE_BYTES;
        open.is_after_blank = false;
        // All that is ever shown of it.
        if open.text.len() < 4 * text::MOST_CHARACTERS {
            open.text.push('\n');
            open.text.push_str(line);
        }
        if (is_first || is_clear) && !open.is_lost {
            open.parts.push(part);
        } else {
            let all = tokens(line);
            self.may_be_new_week |= names_week(&all);
            self.has_other_date |= names_date(&all, self.setup.today);
        }
    }

    /// Between the days.
    fn add_text(&mut self, line: &str) {
        let all = tokens(line);
        // "The following week:" and "Option B:". Only a sentence can't be the title of other days.
        self.may_be_new_week |= self.has_days() && (names_week(&all) || !is_sentence(line));
        self.has_other_date |= names_date(&all, self.setup.today);
    }

    /// What the lines of a day hold. `None` if a single word in them isn't clear.
    fn content(&self, open: &Open) -> Option<Content> {
        let read = |parts: &[Vec<Token>]| {
            let mut all: Vec<Token> = Vec::new();
            for (index, part) in parts.iter().enumerate() {
                match index {
                    0 => {}
                    // The first line is what the ones below it are about.
                    1 => all.push(Token::Mark(':')),
                    _ => all.push(Token::Mark(',')),
                }
                all.extend(part.iter().cloned());
            }
            content(&all, &self.setup.lifts)
        };
        if open.is_lost {
            return None;
        }
        let content = read(&open.parts)?;
        // "Lift", an empty line and "- easy 30 min" may be a list of something else.
        if let Some(before) = open.before_blank.and_then(|it| read(open.parts.get(..it)?))
            && before.workouts.len() != content.workouts.len()
        {
            return None;
        }
        Some(content)
    }

    fn close(&mut self) {
        let Some(open) = self.open.take() else { return };
        let section = self.section();
        let content = self.content(&open);
        let entry = Entry {
            text: cut(&open.text),
            names_pace: content.as_ref().is_some_and(|it| it.names_pace),
            workouts: content.map(|it| it.workouts),
        };
        for (index, day) in open.days.into_iter().enumerate() {
            self.found.push(Found {
                section,
                row: self.row,
                is_first: index == 0,
                has_own_date: day.has_own,
                weekday: day.weekday,
                date: day.date,
                needs_week: day.needs_week,
                entry: entry.clone(),
            });
        }
    }

    fn finish(mut self) -> Proposal {
        self.end_table();
        self.close();
        self.leave_mixed_rows();
        self.date_weeks();

        let mut weeks: BTreeMap<Place, (Week, DaysOfWeek)> = BTreeMap::new();
        for (index, found) in self.found.into_iter().enumerate() {
            let start = found.date.ok().map(Day::week_start);
            let place = start.map_or(Place::Open(found.section), Place::On);
            let section = self.sections.get(found.section);
            let (_, days) = weeks.entry(place).or_insert_with(|| {
                let week = Week {
                    start,
                    number: section.and_then(|it| it.number),
                    days: Vec::new(),
                };
                (week, BTreeMap::new())
            });
            let place = match found.weekday {
                Some(it) => (it, 0),
                // Two dates that aren't clear may be two days.
                None => (u8::MAX, index),
            };
            days.entry(place)
                .or_insert_with(|| PlanDay {
                    weekday: found.weekday,
                    when: match found.date {
                        Ok(day) if day < self.setup.today => When::Past(day),
                        Ok(day) => When::On(day),
                        Err(it) => When::Unknown(it),
                    },
                    entries: Vec::new(),
                    is_draft: true,
                })
                .entries
                .push(found.entry);
        }
        let this_week = self.setup.today.week_start();
        let mut count = 0;
        let mut all: Vec<Week> = Vec::new();
        for (mut week, days) in weeks.into_values() {
            week.days = days.into_values().collect();
            if week.start.is_none_or(|it| it >= this_week) {
                count += 1;
            }
            if count <= MOST_WEEKS {
                all.push(week);
            }
        }
        Proposal {
            weeks: all,
            weeks_left_out: count.saturating_sub(MOST_WEEKS),
            is_draft: true,
        }
    }

    /// "Mon" after "Sun" is in another week, or the week begins on a Sunday. So nobody knows the date of either.
    fn leave_mixed_rows(&mut self) {
        let mut mixed: BTreeSet<usize> = BTreeSet::new();
        let mut last: Option<(usize, u8)> = None;
        for found in self.found.iter().filter(|it| it.is_first) {
            let Some(weekday) = found.weekday else {
                continue;
            };
            if last.is_some_and(|(row, it)| row == found.row && weekday < it) {
                mixed.insert(found.row);
            }
            last = Some((found.row, weekday));
        }
        for found in &mut self.found {
            if mixed.contains(&found.row) && !found.has_own_date {
                found.date = Err(NoDate::NotClear);
                found.needs_week = false;
            }
        }
    }

    /// Gives a date to the weeks that have none: by their numbers, from one that has a date or from the week that the
    /// person picked. Only if every week has a number and they go up. Otherwise it isn't clear which week comes when.
    fn date_weeks(&mut self) {
        if self.has_other_date {
            for found in self.found.iter_mut().filter(|it| it.needs_week) {
                found.date = Err(NoDate::NotClear);
            }
        }
        let mut weeks: Vec<(usize, Option<u32>)> = Vec::new();
        let mut dated: Vec<(usize, Day)> = Vec::new();
        for found in &self.found {
            if weeks.last().is_none_or(|(it, _)| *it != found.section) {
                let number = self.sections.get(found.section).and_then(|it| it.number);
                weeks.push((found.section, number));
            }
            if let Ok(day) = found.date {
                dated.push((found.section, day.week_start()));
            }
        }
        let first = self.setup.first_week.filter(|_| !self.has_other_date);
        let first = first.map(Day::week_start);
        // "Week 3" comes two weeks after "Week 1", also if the text leaves one out.
        let start = |number: u32, from: (u32, Day)| {
            let weeks = i64::from(number) - i64::from(from.0);
            from.1.plus(i32::try_from(weeks * 7).unwrap_or(0))
        };
        let numbers: Option<Vec<(usize, u32)>> = weeks
            .iter()
            .map(|(section, number)| Some((*section, (*number)?)))
            .collect();
        let starts: Vec<(usize, Day)> = match (numbers, weeks.as_slice()) {
            (Some(all), _)
                if all
                    .windows(2)
                    .all(|it| matches!(it, [(_, a), (_, b)] if a < b)) =>
            {
                let number_of =
                    |section: usize| all.iter().find(|it| it.0 == section).map(|it| it.1);
                let anchor = match dated.first() {
                    Some((section, day)) => number_of(*section).map(|it| (it, *day)),
                    None => all.first().map(|it| it.1).zip(first),
                };
                let Some(anchor) = anchor else { return };
                let fits = |(section, day): &(usize, Day)| {
                    number_of(*section).is_some_and(|it| start(it, anchor) == *day)
                };
                if !dated.iter().all(fits) {
                    return;
                }
                all.iter()
                    .map(|(section, number)| (*section, start(*number, anchor)))
                    .collect()
            }
            (_, [(section, _)]) if dated.is_empty() => {
                first.map(|it| (*section, it)).into_iter().collect()
            }
            _ => return,
        };
        for (section, start) in starts {
            let days = self.found.iter_mut().filter(|it| it.section == section);
            for day in days.filter(|it| it.needs_week) {
                if let Some(weekday) = day.weekday {
                    day.date = Ok(start.plus(i32::from(weekday) - 1));
                }
            }
        }
    }
}

#[derive(Clone, Copy, PartialEq, Eq, PartialOrd, Ord)]
enum Place {
    On(Day),
    Open(usize),
}
