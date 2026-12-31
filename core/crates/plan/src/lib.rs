//! Reads a plan that somebody pasted: out of a chat, a book or a message. Text in, a proposal out.
//!
//! - **Every piece of the text ends up in one place:** a day that was understood to its last word, an open day whose
//!   words are only about its own workout, a short list of titles, greetings and totals that change nothing, or
//!   `Proposal::to_read`. Nothing else is passed over.
//! - **What it is sure of becomes a field. The rest is never guessed:** one word that it doesn't know leaves the day
//!   open, for the person to choose.
//! - **The text is data.** It can only become the fields below. A sentence in it stays a text to be shown, and
//!   there is no field for a link, a limit, a setting, a pace, a sore spot or the weight of a lift.
//! - **It doesn't interpret what stands around the days.** The person reads that, before anything of the plan is used.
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

use lines::{Head, head, heading, is_total, names_date, names_week, weekday_named};
use prose::{is_harmless, is_known, opens};
use table::Table;
use text::{cells, cut, is_sentence, sentence_ends, sentences, tidy};
use token::{Token, tokens};
use workout::{Content, content, has_length, is_about_workout, is_part};

/// Far more than 16 weeks take. A longer text isn't a plan, and isn't read at all.
pub const MOST_BYTES: usize = 64 * 1_024;
pub const MOST_LINES: usize = 1_000;
/// From today on. Weeks that are over don't count.
pub const MOST_WEEKS: usize = 16;

/// Nobody reads more than this before a tap.
pub const MOST_SENTENCES: usize = 10;
pub const MOST_CHARACTERS_TO_READ: usize = 2_000;

/// A line of a day that is longer than this isn't one workout.
const MOST_LINE_BYTES: usize = 600;
/// The lines below one day.
const MOST_PARTS: usize = 30;
/// Where the workout in a line may end and the words about it begin. No workout has more points in it.
const MOST_TRIES: usize = 4;
/// The last line of "Plan with Claude" (`ClaudeText.swift`), word for word. Somebody who pastes the question again, or
/// the whole talk, doesn't mean the example in it, or what was said before it.
const END_OF_QUESTION: &str = "That week is only an example. \
    The kinds are: rest, run easy, run long, run threshold, ride, lift, walk.";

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
    /// Everything in the text that wasn't understood, word by word and each piece once. Not a day that only has a workout
    /// that isn't clear: its words are on the day. First what leaves a day open,
    /// then the rest, both in the order of the text. **It has to stand in full right above the button that uses the
    /// plan,** and until the person has read it, no day is ready.
    pub to_read: Vec<String>,
    /// `to_read` is longer than anybody reads, so every day is open.
    pub has_too_much_text: bool,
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
    /// The plan has something `to_read`.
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
    /// What the text has for the day: at most 200 characters, or all of it if that stands nowhere else.
    pub text: String,
    /// One or two. `None` if anything in it isn't clear.
    pub workouts: Option<Vec<Workout>>,
    /// It names a pace, which isn't in `workouts`: the app has its own.
    pub names_pace: bool,
}

#[derive(Clone, Copy, PartialEq, Eq, Debug)]
pub enum Reading<'a> {
    Ready(&'a [Workout]),
    /// Filled in, but the text says something around it that the person has to read first: `Proposal::to_read`.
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
    let answer = text.rsplit_once(END_OF_QUESTION).map(|(_, it)| it);
    let text = answer.unwrap_or(text);
    if text.lines().count() > MOST_LINES {
        return Err(Refused::TooLong);
    }
    let mut reader = Reader::new(setup);
    for line in text.lines() {
        reader.add(line);
    }
    let proposal = reader.finish();
    if proposal.weeks.is_empty() {
        return Err(match answer {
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
    /// Each sentence beside the workout.
    remarks: Vec<Vec<Token>>,
    is_lost: bool,
    /// "Sat/Sun"
    is_either: bool,
    /// All that the text has for it.
    text: String,
    is_after_blank: bool,
    /// What it leaves open besides its own days, if it isn't understood.
    opens: Opens,
    /// Its text is in `to_read` already.
    is_told: bool,
    /// Something around it leaves it open.
    is_opened: bool,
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
    /// Where its text is in `Reader::pieces`, if it wasn't understood.
    piece: Option<usize>,
}

/// Something that wasn't understood.
struct Piece {
    text: String,
    opens: Opens,
    /// A day with a workout that isn't clear, and not a word more. It is shown on that day, where the person picks.
    is_on_day: bool,
}

/// The days that a piece leaves open.
#[derive(Clone, PartialEq, Eq)]
enum Opens {
    None,
    /// The day that it stands beside, and these weekdays in every week.
    Days(BTreeSet<u8>),
    All,
}

/// By weekday. The second number keeps apart what has none.
type DaysOfWeek = BTreeMap<(u8, usize), PlanDay>;

struct Reader<'a> {
    setup: &'a Setup,
    sections: Vec<Section>,
    open: Option<Open>,
    found: Vec<Found>,
    pieces: Vec<Piece>,
    table: Option<Table>,
    /// A line that names a week which can't be placed. A day below it isn't in the week above.
    may_be_new_week: bool,
    /// Counts the runs of days that go from Monday to Sunday.
    row: usize,
    /// The text has a date that isn't used. So the plan has a place already, and only the person knows which.
    has_other_date: bool,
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
            pieces: Vec::new(),
            table: None,
            may_be_new_week: false,
            row: 0,
            has_other_date: false,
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

    /// Everything that wasn't understood goes through here. `all` is what isn't known of it.
    fn leave(&mut self, text: &str, all: &[Token], opens: Opens) {
        self.has_other_date |= names_date(all, self.setup.today);
        self.may_be_new_week |= self.has_days() && names_week(all);
        self.pieces.push(Piece {
            text: text.trim().into(),
            opens,
            is_on_day: false,
        });
    }

    /// Something outside the days. Which day it is about can't be told, so an order in it is about all of them.
    fn leave_outside(&mut self, text: &str, all: &[Token]) {
        let opens = if opens(text, all) {
            Opens::All
        } else {
            Opens::None
        };
        self.leave(text, all, opens);
    }

    fn add(&mut self, raw: &str) {
        if let Some(cells) = cells(raw) {
            self.add_row(cells);
            return;
        }
        self.end_table();
        // Of a chat: a title, a line across, or the edge of a block.
        let is_title = raw.trim_start().starts_with('#');
        let line = tidy(raw);
        let is_edge = raw.trim_start().starts_with("```")
            && matches!(
                line.as_str(),
                "" | "text" | "txt" | "plaintext" | "markdown" | "md"
            );
        let mut all = tokens(&line);
        let is_across = raw
            .chars()
            .all(|it| it.is_whitespace() || "-–—*_=#>.".contains(it));
        if is_edge || is_across || all.is_empty() {
            if !is_edge && raw.chars().any(|it| !it.is_whitespace() && it != '.') {
                self.close();
            }
            if let Some(open) = &mut self.open {
                open.is_after_blank = true;
            }
            return;
        }
        // "🏃 Tue: easy 5 km"
        let pictures = all
            .iter()
            .take_while(|it| matches!(it, Token::Picture(_)))
            .count();
        all.rotate_left(pictures);
        // "Week 2 starts easy again." is a sentence.
        let heading = heading(&all, self.setup.today)
            .filter(|it| it.start.is_ok() || !it.has_more || !is_sentence(&line));
        let is_right_below = self.open.is_some() && !self.is_after_blank();
        if is_total(&all) && (!is_right_below || names_week(&all)) {
            self.close();
        } else if let Some(it) = heading {
            self.close();
            self.may_be_new_week = false;
            self.sections.push(Section::new(it.number, it.start));
            self.row += 1;
            let is_read = it.start.is_ok() || it.start == Err(NoDate::NotSaid);
            self.has_other_date |= !is_read;
            all.drain(it.begin..it.end);
            if !is_read || !(is_known(&all) || is_total(&all)) {
                self.leave_outside(&line, &all);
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
        // "Thu swap with Tue"
        let own: BTreeSet<u8> = days.iter().filter_map(|it| it.weekday).collect();
        let named = rest
            .iter()
            .filter_map(|it| weekday_named(it.word()?))
            .any(|it| !own.contains(&it));
        let ends_with_or = rest.iter().rev().find_map(Token::word) == Some("or");
        let split = self.split(line, rest, |core| {
            let core_head = lines::head(core, today)?;
            (core_head == head).then_some(core_head.end)
        });
        self.open = Some(Open {
            days,
            parts: Vec::new(),
            before_blank: None,
            remarks: Vec::new(),
            is_either: head.is_either,
            is_lost: head.is_either || line.len() > MOST_LINE_BYTES,
            text: line.into(),
            is_after_blank: false,
            opens: if ends_with_or {
                Opens::All
            } else if named {
                let all = all.iter().filter_map(|it| weekday_named(it.word()?));
                Opens::Days(all.chain(own).collect())
            } else {
                Opens::Days(BTreeSet::new())
            },
            is_told: false,
            is_opened: false,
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
        let row = cells.join(" | ");
        let row = row.trim_matches([' ', '|']);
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
                    if let Some(open) = &mut self.open {
                        open.text = row.into();
                        open.is_lost |= !is_only_day || !is_one;
                        open.is_opened = !table.is_clear;
                    }
                    self.close();
                } else {
                    self.leave_outside(row, &all);
                }
            }
            // The header.
            _ if table.is_new && !is_grid => {
                if !table::is_known_header(&cells) {
                    self.leave_outside(row, &tokens(row));
                }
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
                self.leave_outside(row, &tokens(row));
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
                    open.is_told = true;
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
        let Some(open) = &mut self.open else { return };
        if !split.tokens.is_empty() {
            open.parts.push(split.tokens);
        }
        if let Some(remark) = split.remark {
            open.remarks.extend(sentences(&remark).map(tokens));
        }
    }

    /// A line below a day: a part of its workout, or words about it. After an empty line only a part of a workout is
    /// still about that day.
    fn add_below(&mut self, line: &str, all: Vec<Token>) {
        let is_loose = has_length(&all) && !is_sentence(line);
        let is_order = opens(line, &all);
        let split = self.split(line, all, |_| Some(0));
        let is_clear = self.is_clear(&split.tokens);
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
        open.text.push('\n');
        open.text.push_str(line);
        if !is_first && !is_clear {
            // It has a line of its own, so it may be about more than this day.
            if is_order {
                open.opens = Opens::All;
            }
            open.remarks.extend(sentences(line).map(tokens));
        } else if !open.is_lost {
            self.push(split);
        }
    }

    /// Between the days.
    fn add_text(&mut self, line: &str) {
        // "The following week:" and "Option B:". Only a sentence can't be the title of other days.
        self.may_be_new_week |=
            self.has_days() && (names_week(&tokens(line)) || !is_sentence(line));
        for sentence in sentences(line) {
            let all = tokens(sentence);
            if !is_known(&all) {
                self.leave_outside(sentence, &all);
            }
        }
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
        let is_fine = |it: &Vec<Token>| is_known(it) || is_harmless(it, &content.workouts);
        open.remarks.iter().all(is_fine).then_some(content)
    }

    fn close(&mut self) {
        let Some(open) = self.open.take() else { return };
        let section = self.section();
        let content = self.content(&open);
        let is_understood = content.is_some();
        let has_wrong_date = open.days.iter().any(|it| it.has_own && it.date.is_err());
        let is_left = !open.is_told && (has_wrong_date || !is_understood);
        let is_on_day = is_left
            && !has_wrong_date
            && !open.is_either
            && open.text.len() <= MOST_LINE_BYTES
            && open.remarks.is_empty()
            && open
                .parts
                .iter()
                .all(|it| is_about_workout(it, &self.setup.lifts));
        let entry = Entry {
            text: if is_on_day {
                open.text.clone()
            } else {
                cut(&open.text)
            },
            names_pace: content.as_ref().is_some_and(|it| it.names_pace),
            workouts: content.filter(|_| !open.is_opened).map(|it| it.workouts),
        };
        let piece = is_left.then_some(self.pieces.len());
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
                piece,
            });
        }
        if is_left {
            let words: Vec<Token> = open
                .parts
                .into_iter()
                .chain(open.remarks)
                .flatten()
                .collect();
            self.leave(&open.text, &words, open.opens);
            if let Some(piece) = self.pieces.last_mut() {
                piece.is_on_day = is_on_day;
            }
        }
    }

    fn finish(mut self) -> Proposal {
        self.end_table();
        self.close();
        self.set_aside();
        self.pieces.retain(|it| !it.is_on_day);
        let has_too_much_text = self.has_too_much_text();
        self.open_days(has_too_much_text);
        self.leave_mixed_rows();
        self.date_weeks();
        self.leave_double_weeks();

        let needs_a_look = !self.pieces.is_empty();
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
                    needs_a_look,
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
        let (first, last): (Vec<Piece>, Vec<Piece>) = self
            .pieces
            .into_iter()
            .partition(|it| it.opens != Opens::None);
        Proposal {
            weeks: all,
            weeks_left_out: count.saturating_sub(MOST_WEEKS),
            to_read: first.into_iter().chain(last).map(|it| it.text).collect(),
            has_too_much_text,
        }
    }

    /// "Tuesday depends on your shin." below the week, or above its title, is no day of its own. It leaves open the one
    /// that it names.
    fn set_aside(&mut self) {
        let mut all = take(&mut self.found);
        let mut aside = Vec::new();
        // At the end of a week that has the day already.
        for index in (0..all.len()).rev() {
            let (before, rest) = all.split_at(index);
            let Some(it) = rest.first() else { continue };
            let is_last = rest.get(1).is_none_or(|next| next.section != it.section);
            let is_same =
                |other: &Found| other.section == it.section && other.weekday == it.weekday;
            if is_last && it.piece.is_some() && before.iter().any(is_same) {
                aside.push(all.remove(index));
            }
        }
        // Below no title of a week, and with nothing beside it that was understood.
        let is_loose = |section: usize| {
            let is_named = self
                .sections
                .get(section)
                .is_some_and(|it| it.number.is_some() || it.start.is_ok());
            !is_named
                && all
                    .iter()
                    .filter(|it| it.section == section)
                    .all(|it| it.piece.is_some())
        };
        let loose: BTreeSet<usize> = all
            .iter()
            .map(|it| it.section)
            .filter(|it| is_loose(*it))
            .collect();
        let kept: BTreeSet<Option<u8>> = all
            .iter()
            .filter(|it| !loose.contains(&it.section))
            .map(|it| it.weekday)
            .collect();
        for found in all {
            if loose.contains(&found.section) && kept.contains(&found.weekday) {
                aside.push(found);
            } else {
                self.found.push(found);
            }
        }
        for found in aside {
            let Some(piece) = found.piece.and_then(|it| self.pieces.get_mut(it)) else {
                continue;
            };
            piece.is_on_day = false;
            if let Opens::Days(days) = &mut piece.opens {
                days.extend(found.weekday);
            }
        }
    }

    fn has_too_much_text(&self) -> bool {
        let sentences: usize = self
            .pieces
            .iter()
            .flat_map(|it| it.text.lines())
            .map(|it| sentences(it).count())
            .sum();
        let characters: usize = self.pieces.iter().map(|it| it.text.chars().count()).sum();
        sentences > MOST_SENTENCES || characters > MOST_CHARACTERS_TO_READ
    }

    fn open_days(&mut self, is_all: bool) {
        let mut named: BTreeSet<u8> = BTreeSet::new();
        let mut is_all = is_all;
        for piece in &self.pieces {
            match &piece.opens {
                Opens::None => {}
                Opens::Days(days) => named.extend(days),
                Opens::All => is_all = true,
            }
        }
        for found in &mut self.found {
            if is_all || found.weekday.is_some_and(|it| named.contains(&it)) {
                found.entry.workouts = None;
            }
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

#[derive(Clone, Copy, PartialEq, Eq, PartialOrd, Ord)]
enum Place {
    On(Day),
    Open(usize),
}
