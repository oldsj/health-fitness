//! Reads a plan that somebody pasted: out of a chat, a book or a message. Text in, a proposal out.
//!
//! - **What it is sure of becomes a field. The rest is never guessed:** the line stays beside its day, for the person
//!   to choose. One word that it doesn't know is enough for that.
//! - **The text is data.** It can only become the fields below. A sentence in it stays a text to be shown, and
//!   there is no field for a link, a limit, a setting, a pace, a sore spot or the weight of a lift.
//! - **It doesn't interpret what stands around the days.** The person reads that: `Week::to_read`.
//! - **Nothing here says that a day is a good idea.** That is up to the rules, for each day, and then to the person.
//!
//! What it can read is in docs/planning.md. No clock, no files and no network, as in `rules`.
#![forbid(unsafe_code)]
#![no_std]

extern crate alloc;

mod day;
mod lines;
mod prose;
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

use lines::{Head, head, heading, is_total, names_date, names_week};
use prose::{Sense, is_about_others, is_harmless};
use table::Table;
use text::{cells, cut, first_sentence, is_sentence, sentence_ends, sentences, tidy};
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
/// Where "Plan with Claude" (`ClaudeText.swift`) ends. Somebody who pastes the question again, or the whole talk,
/// doesn't mean the example in it.
const END_OF_QUESTION: &str = "That week is only an example.";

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
    /// Lines that say nothing about the plan, or belong to nothing in it. Nothing in them is used.
    pub unused: Vec<String>,
}

#[derive(Clone, PartialEq, Eq, Debug)]
pub struct Week {
    /// Its Monday. `None` if the text doesn't say it, and then no day of it has a date.
    pub start: Option<Day>,
    /// "Week 3"
    pub number: Option<u32>,
    /// What the text says around the days, word by word. The reader doesn't know what these sentences mean, or they
    /// may change the plan. **They have to be shown right above the button that uses the week.**
    pub to_read: Vec<String>,
    /// Only the days that the text names.
    pub days: Vec<PlanDay>,
}

impl Week {
    /// Nothing of it may be used before the person has seen `to_read`.
    pub fn needs_a_look(&self) -> bool {
        !self.to_read.is_empty()
    }
}

#[derive(Clone, PartialEq, Eq, Debug)]
pub struct PlanDay {
    /// From 1 for Monday. `None` for a date that isn't clear.
    pub weekday: Option<u8>,
    pub when: When,
    /// At least one.
    pub entries: Vec<Entry>,
    /// Its week does.
    pub needs_a_look: bool,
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
    /// What the text has for the day, at most 200 characters.
    pub text: String,
    /// One sentence from the text, only to be shown as such.
    pub says: Option<String>,
    /// One or two. `None` if anything in it isn't clear.
    pub workouts: Option<Vec<Workout>>,
    /// It names a pace, which isn't in `workouts`: the app has its own.
    pub names_pace: bool,
}

#[derive(Clone, Copy, PartialEq, Eq, Debug)]
pub enum Reading<'a> {
    Ready(&'a [Workout]),
    /// Filled in, but the text says something around it that the person has to read first: `Week::to_read`.
    NeedsALook(&'a [Workout]),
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
            Some(all) if self.needs_a_look => Reading::NeedsALook(all),
            Some(all) => Reading::Ready(all),
        }
    }

    /// The date and the workouts, once nothing about them is open.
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
    let question = text.rfind(END_OF_QUESTION);
    // The rest of that line belongs to it.
    let text = question
        .and_then(|it| text.get(it..))
        .map_or(text, |it| it.split_once('\n').map_or("", |(_, rest)| rest));
    if text.lines().count() > MOST_LINES {
        return Err(Refused::TooLong);
    }
    let mut reader = Reader::new(setup);
    for line in text.lines() {
        reader.add(line);
    }
    let proposal = reader.finish();
    if proposal.weeks.is_empty() {
        return Err(match question {
            Some(_) => Refused::OnlyTheQuestion,
            None => Refused::NoDays,
        });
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
    /// Everything that is said beside the workout.
    remarks: Vec<Vec<Token>>,
    is_lost: bool,
    text: String,
    says: Option<String>,
    is_after_blank: bool,
}

struct Found {
    section: usize,
    /// Which run of days in order it is in, and whether the text gives its own date.
    row: usize,
    has_own_date: bool,
    weekday: Option<u8>,
    date: Result<Day, NoDate>,
    /// Only the date of its week is missing.
    needs_week: bool,
    entry: Entry,
}

/// A sentence outside the days.
struct Note {
    section: usize,
    /// How many days came before it.
    after: usize,
    text: String,
    says: Says,
}

enum Says {
    Words(Vec<Token>),
    /// It is beside a day that stays open, so it only has to be read.
    ToRead,
    /// Far too much to be read.
    TooLong,
}

/// By weekday. The second number keeps apart what has none.
type DaysOfWeek = BTreeMap<(u8, usize), PlanDay>;

struct Reader<'a> {
    setup: &'a Setup,
    sections: Vec<Section>,
    open: Option<Open>,
    found: Vec<Found>,
    notes: Vec<Note>,
    table: Option<Table>,
    /// A line that names a week which can't be placed. A day below it isn't in the week above.
    may_be_new_week: bool,
    /// Counts the runs of days that go from Monday to Sunday, and has the first weekday of the last line.
    row: usize,
    last_weekday: Option<u8>,
    /// The rows in which a weekday goes back: two weeks, or one that doesn't begin on Monday.
    mixed_rows: BTreeSet<usize>,
    /// The text has a date that isn't used. So the plan has a place already, and only the person knows which.
    has_other_date: bool,
    /// The day above ends with "or", or an "or" stands below it.
    is_or: bool,
    unused: Vec<String>,
}

/// A line that is a workout, and then words about it.
struct Split {
    tokens: Vec<Token>,
    remark: Option<String>,
}

impl Reader<'_> {
    fn new(setup: &Setup) -> Reader<'_> {
        Reader {
            setup,
            sections: Vec::from([Section::new(None, Err(NoDate::NotSaid))]),
            open: None,
            found: Vec::new(),
            notes: Vec::new(),
            table: None,
            may_be_new_week: false,
            row: 0,
            last_weekday: None,
            mixed_rows: BTreeSet::new(),
            has_other_date: false,
            is_or: false,
            unused: Vec::new(),
        }
    }

    fn section(&self) -> usize {
        self.sections.len() - 1
    }

    fn is_after_blank(&self) -> bool {
        self.open.as_ref().is_some_and(|it| it.is_after_blank)
    }

    /// Whether its section has a day already.
    fn has_days(&self) -> bool {
        let last = self.section();
        self.open.is_some() || self.found.last().is_some_and(|it| it.section == last)
    }

    fn add(&mut self, line: &str) {
        if let Some(cells) = cells(line) {
            self.add_row(cells);
            return;
        }
        self.end_table();
        // Of a chat: a title, or a line across.
        let is_title = line.trim_start().starts_with('#');
        let line = if line.trim_start().starts_with("```") {
            String::new()
        } else {
            tidy(line)
        };
        if !line.chars().any(char::is_alphanumeric) {
            if line.chars().any(|it| !matches!(it, ' ' | '.')) {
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
        let mut words = all.iter().rev().filter_map(Token::word);
        if words.next() == Some("or")
            && let Some(open) = &mut self.open
            && words.next().is_none()
        {
            open.is_lost = true;
            self.is_or = true;
            return;
        }
        let ends_with_or = all.iter().rev().find_map(Token::word) == Some("or");
        // "Week 2 starts easy again." is a sentence.
        let heading = heading(&all, self.setup.today)
            .filter(|it| it.start.is_ok() || !it.has_more || !is_sentence(&line));
        if is_total(&all) {
            // It is about the week. Right below a day it may be about that one.
            if self.open.is_some() && !self.is_after_blank() && !names_week(&all) {
                self.add_below(&line, all);
            } else {
                self.close();
                self.note(&line, all);
            }
        } else if let Some(it) = heading {
            self.close();
            self.may_be_new_week = false;
            self.sections.push(Section::new(it.number, it.start));
            self.row += 1;
            self.last_weekday = None;
            self.has_other_date |= it.start.is_err_and(|it| it != NoDate::NotSaid);
            if it.has_more {
                let mut around = all;
                around.drain(it.begin..it.end);
                // "Week 1 – easy"
                let is_mark =
                    |it: &&Token| matches!(it, Token::Dash | Token::Mark(':' | ',' | '(' | ')'));
                let marks = around.iter().take_while(is_mark);
                around.drain(..marks.count());
                self.note(&line, around);
            }
        } else if let Some(it) = head(&all, self.setup.today) {
            self.close();
            self.open_day(&line, &all, it);
        } else if self.open.is_some() && !is_title && !(names_week(&all) && !is_sentence(&line)) {
            self.add_below(&line, all);
        } else {
            self.close();
            self.add_text(&line);
        }
        if ends_with_or && let Some(open) = &mut self.open {
            open.is_lost = true;
            self.is_or = true;
        }
    }

    /// Keeps a line outside the days, for the end. `tokens` is what counts of it.
    fn note(&mut self, line: &str, tokens: Vec<Token>) {
        self.has_other_date |= names_date(&tokens, self.setup.today);
        self.keep(line, Says::Words(tokens));
    }

    /// A line of a day that may be about others too, such as "Tuesday depends on your shin" or "Option B".
    fn note_to_read(&mut self, line: &str) {
        self.keep(line, Says::ToRead);
    }

    /// Word by word, because the person has to read all of it.
    fn keep(&mut self, line: &str, says: Says) {
        let is_long = line.len() > MOST_LINE_BYTES;
        self.notes.push(Note {
            section: self.section(),
            after: self.found.len(),
            text: if is_long {
                cut(line)
            } else {
                line.trim().into()
            },
            says: if is_long { Says::TooLong } else { says },
        });
    }

    fn note_sentences(&mut self, line: &str) {
        for sentence in sentences(line) {
            self.note(sentence, tokens(sentence));
        }
    }

    /// Where the days of this line belong, and what is known about their dates.
    fn dates(&mut self, head: &Head) -> Vec<DateOfDay> {
        if self.may_be_new_week {
            self.may_be_new_week = false;
            self.sections
                .push(Section::new(None, Err(NoDate::NotClear)));
            self.row += 1;
            self.last_weekday = None;
        }
        let first = head.days.first().copied();
        // A Monday with a date begins a week by itself.
        if let Some((Some(1), Some(Ok(_)))) = first {
            self.row += 1;
            self.last_weekday = None;
        }
        if let Some((Some(weekday), _)) = first {
            if self.last_weekday.is_some_and(|it| weekday < it) {
                self.mixed_rows.insert(self.row);
            }
            self.last_weekday = Some(weekday);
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
        let split = self.split(line, rest, |core| {
            let core_head = lines::head(core, today)?;
            (core_head == head).then_some(core_head.end)
        });
        if is_sentence(line) && !has_length(&split.tokens) && !self.is_clear(&split.tokens) {
            self.note_to_read(line);
        }
        self.open = Some(Open {
            days,
            parts: Vec::new(),
            before_blank: None,
            remarks: Vec::new(),
            is_lost: take(&mut self.is_or) || head.is_either || line.len() > MOST_LINE_BYTES,
            text: line.into(),
            says: None,
            is_after_blank: false,
        });
        self.push(split);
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
        let cells = table::with_date(cells, |it| {
            let all = tokens(it);
            head(&all, today).is_some_and(|it| it.end == all.len())
        });
        let cells = table::with_names(cells, &self.setup.lifts);
        let line = table::joined(&cells, |it| self.is_clear(&tokens(it)));
        let day = cells.first().map(|it| tokens(it)).and_then(|first| {
            let head = head(&first, today)?;
            Some((head.end == first.len(), first))
        });
        let is_grid = cells.iter().skip(1).any(|it| {
            let all = tokens(it);
            head(&all, today).is_some_and(|it| it.end == all.len())
        });
        let found = self.found.len();
        let mut table = self.table.take().unwrap_or_else(|| {
            let is_day = day.is_some() && !is_grid;
            Table::new(found, is_day || table::is_known_header(&cells))
        });
        match day {
            Some((is_only_day, _)) if !is_grid => {
                let all = tokens(&line);
                if let Some(it) = head(&all, today) {
                    self.open_day(&line, &all, it);
                    let lifts = &self.setup.lifts;
                    let read = |it: &String| {
                        let all = tokens(it);
                        Some((has_length(&all), content(&all, lifts)?.workouts))
                    };
                    let workouts: Vec<_> = cells.iter().skip(1).filter_map(read).collect();
                    let is_one = match workouts.as_slice() {
                        [] | [_] => true,
                        // "Threshold run | 15 min easy, 3 x 8 min threshold / 2 min easy": a name and its steps.
                        [(false, _), (_, steps)] => {
                            steps.iter().all(|it| !it.steps.is_empty())
                                && self
                                    .open
                                    .as_ref()
                                    .and_then(|it| self.content(it))
                                    .is_some_and(|it| it.workouts.len() == 1)
                        }
                        _ => false,
                    };
                    let is_clear = is_only_day && table.is_clear && is_one;
                    if let Some(open) = &mut self.open {
                        open.is_lost |= !is_clear;
                    }
                    self.close();
                }
            }
            // The header.
            _ if table.is_new && !is_grid => {
                self.may_be_new_week |= self.has_days() && names_week(&tokens(&line));
                self.unused.push(cut(&line));
            }
            // A week in each row, or the rest of the row above. Then nobody knows how it is meant.
            _ => {
                if is_grid && table.is_new {
                    table.add_columns(&cells);
                } else {
                    table.add_cells(&cells);
                }
                table.is_clear = false;
                for found in self.found.iter_mut().skip(table.first) {
                    found.entry.workouts = None;
                }
                self.unused.push(cut(&line));
            }
        }
        table.is_new = false;
        self.table = Some(table);
    }

    /// The days that stood across, each with what is below it. All of them stay open.
    fn end_table(&mut self) {
        let Some(table) = self.table.take() else {
            return;
        };
        for text in table.columns.into_iter().flatten() {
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

    /// The workout in a line, without a remark after it. If there is none, the whole line. `skip` says how many tokens
    /// are only which day it is.
    fn split(
        &self,
        line: &str,
        all: Vec<Token>,
        skip: impl Fn(&[Token]) -> Option<usize>,
    ) -> Split {
        let whole = |tokens| Split {
            tokens,
            remark: None,
        };
        if all.is_empty() || line.len() > MOST_LINE_BYTES || self.is_clear(&all) {
            return whole(all);
        }
        for end in sentence_ends(line).take(MOST_TRIES) {
            let Some((core, rest)) = line.split_at_checked(end) else {
                continue;
            };
            let core = tokens(core);
            let Some(core) = skip(&core).and_then(|it| core.get(it..)) else {
                continue;
            };
            if !core.is_empty() && self.is_clear(core) {
                return Split {
                    tokens: core.to_vec(),
                    remark: Some(rest.trim().into()),
                };
            }
        }
        whole(all)
    }

    fn is_clear(&self, all: &[Token]) -> bool {
        let lifts = &self.setup.lifts;
        content(all, lifts).is_some() || is_part(all, lifts)
    }

    fn push(&mut self, split: Split) {
        if let Some(remark) = &split.remark {
            let all = tokens(remark);
            if is_about_others(&all) {
                self.may_be_new_week |= names_week(&all);
                self.note_sentences(remark);
            }
        }
        let Some(open) = &mut self.open else { return };
        if !split.tokens.is_empty() {
            open.parts.push(split.tokens);
        }
        let Some(remark) = split.remark else { return };
        open.remarks.push(tokens(&remark));
        // Only the first sentence is kept as one.
        let (first, more) = first_sentence(&remark);
        if open.says.is_none() {
            open.says = Some(cut(first));
        } else {
            self.unused.push(cut(first));
        }
        if !more.is_empty() {
            self.unused.push(cut(more));
        }
    }

    /// A line below a day: a part of its workout, or a sentence about it. After an empty line anything else is no longer
    /// about that day, and neither is what follows.
    fn add_below(&mut self, line: &str, all: Vec<Token>) {
        let has_length = has_length(&all);
        let split = self.split(line, all, |_| Some(0));
        let is_clear = self.is_clear(&split.tokens);
        let is_first = self.open.as_ref().is_none_or(|it| it.parts.is_empty());
        if !is_first && !is_clear && line.ends_with(':') {
            self.close();
            self.add_text(line);
            return;
        }
        if !is_first && !is_clear && !has_length && !is_sentence(line) && !self.is_after_blank() {
            self.note_to_read(line);
        }
        let Some(open) = &mut self.open else { return };
        if !is_first && !is_clear {
            if open.is_after_blank {
                // With a length it may still be a part of the day.
                open.is_lost |= has_length && !is_sentence(line);
                self.close();
                self.add_text(line);
                return;
            }
            if is_sentence(line) {
                self.push(Split {
                    tokens: Vec::new(),
                    remark: Some(line.into()),
                });
                return;
            }
        }
        if open.is_after_blank && open.before_blank.is_none() {
            open.before_blank = Some(open.parts.len());
        }
        open.is_lost |= open.parts.len() >= MOST_PARTS || line.len() > MOST_LINE_BYTES;
        // All that is ever shown of it.
        if open.text.len() < 4 * text::MOST_CHARACTERS {
            open.text.push('\n');
            open.text.push_str(line);
        }
        open.is_after_blank = false;
        if !open.is_lost {
            self.push(split);
        }
    }

    /// Between the days.
    fn add_text(&mut self, line: &str) {
        // "The following week:" and "Option B:". Only a sentence can't be the title of other days.
        self.may_be_new_week |=
            self.has_days() && (names_week(&tokens(line)) || !is_sentence(line));
        self.note_sentences(line);
    }

    /// What the lines of a day hold. `None` if a single word in it isn't clear, or beside it.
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
        let is_fine = |it: &Vec<Token>| is_harmless(it, &content.workouts);
        open.remarks.iter().all(is_fine).then_some(content)
    }

    fn close(&mut self) {
        let Some(open) = self.open.take() else { return };
        let section = self.section();
        let content = self.content(&open);
        let entry = Entry {
            text: cut(&open.text),
            says: open.says,
            names_pace: content.as_ref().is_some_and(|it| it.names_pace),
            workouts: content.map(|it| it.workouts),
        };
        for day in open.days {
            self.found.push(Found {
                section,
                row: self.row,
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
        let notes = self.use_notes();
        self.leave_mixed_rows();
        self.date_weeks();
        self.leave_double_weeks();

        let mut weeks: BTreeMap<Place, (Week, DaysOfWeek, BTreeSet<usize>)> = BTreeMap::new();
        for (index, found) in self.found.into_iter().enumerate() {
            let start = found.date.ok().map(Day::week_start);
            let place = start.map_or(Place::Open(found.section), Place::On);
            let section = self.sections.get(found.section);
            let (_, days, sections) = weeks.entry(place).or_insert_with(|| {
                let week = Week {
                    start,
                    number: section.and_then(|it| it.number),
                    to_read: Vec::new(),
                    days: Vec::new(),
                };
                (week, BTreeMap::new(), BTreeSet::new())
            });
            sections.insert(found.section);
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
                    needs_a_look: false,
                })
                .entries
                .push(found.entry);
        }
        let this_week = self.setup.today.week_start();
        let mut count = 0;
        let mut all: Vec<Week> = Vec::new();
        for (mut week, days, sections) in weeks.into_values() {
            week.days = days.into_values().collect();
            if week.start.is_none_or(|it| it >= this_week) {
                count += 1;
            }
            if count > MOST_WEEKS {
                continue;
            }
            for (near, text) in &notes {
                if sections.iter().any(|it| near.has(*it)) {
                    week.to_read.push(text.clone());
                }
            }
            let needs_a_look = week.needs_a_look();
            for day in &mut week.days {
                day.needs_a_look = needs_a_look;
            }
            all.push(week);
        }
        Proposal {
            weeks: all,
            weeks_left_out: count.saturating_sub(MOST_WEEKS),
            unused: self.unused,
        }
    }

    /// Opens the weeks that a sentence around them may change. Gives back what the person has to read, with its weeks.
    fn use_notes(&mut self) -> Vec<(Near, String)> {
        let mut all = Vec::new();
        let mut opens = Vec::new();
        for note in take(&mut self.notes) {
            let section_of = |it: Option<&Found>| it.map(|it| it.section);
            let before = section_of(note.after.checked_sub(1).and_then(|it| self.found.get(it)));
            let after = section_of(self.found.get(note.after));
            let near = match (before, after) {
                // In the title of its week, or below that.
                (_, Some(after)) if note.section == after && before != Some(after) && after > 0 => {
                    Near::Weeks(after, after)
                }
                (Some(before), Some(after)) => Near::Weeks(before, after),
                // Above or below the whole plan.
                _ => Near::All,
            };
            let days = self.found.iter().filter(|it| near.has(it.section));
            let workouts = days.filter_map(|it| it.entry.workouts.as_ref()).flatten();
            let sense = match note.says {
                Says::Words(it) => Sense::of(&it, workouts),
                Says::ToRead => Sense::ToRead,
                Says::TooLong => Sense::Opens,
            };
            match sense {
                Sense::Nothing => {
                    self.unused.push(cut(&note.text));
                    continue;
                }
                Sense::ToRead => {}
                Sense::Opens => opens.push(near),
            }
            all.push((near, note.text));
        }
        for found in &mut self.found {
            if opens.iter().any(|it| it.has(found.section)) {
                found.entry.workouts = None;
            }
        }
        all
    }

    /// "Mon" after "Sun" is in another week, or the week begins on a Sunday. So nobody knows the date of either.
    fn leave_mixed_rows(&mut self) {
        for found in &mut self.found {
            if self.mixed_rows.contains(&found.row) && !found.has_own_date {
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

    /// A week that is there twice, such as "here is the new version". A day that only one of them has may be gone.
    fn leave_double_weeks(&mut self) {
        let mut weeks: BTreeMap<Day, BTreeSet<usize>> = BTreeMap::new();
        let mut days: BTreeMap<Day, BTreeSet<usize>> = BTreeMap::new();
        for found in &self.found {
            if let Ok(day) = found.date {
                weeks
                    .entry(day.week_start())
                    .or_default()
                    .insert(found.section);
                days.entry(day).or_default().insert(found.section);
            }
        }
        for found in &mut self.found {
            if let Ok(day) = found.date
                && weeks.get(&day.week_start()).map(BTreeSet::len)
                    != days.get(&day).map(BTreeSet::len)
            {
                found.entry.workouts = None;
            }
        }
    }
}

/// The weeks that a sentence can be about.
#[derive(Clone, Copy)]
enum Near {
    All,
    /// The one above it and the one below it, which can be the same.
    Weeks(usize, usize),
}

impl Near {
    fn has(self, section: usize) -> bool {
        match self {
            Near::All => true,
            Near::Weeks(before, after) => section == before || section == after,
        }
    }
}

#[derive(Clone, Copy, PartialEq, Eq, PartialOrd, Ord)]
enum Place {
    On(Day),
    Open(usize),
}
