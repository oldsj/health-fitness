//! Reads a plan that somebody pasted: out of a chat, a book or a message. Text in, a proposal out.
//!
//! - **What it is sure of becomes a field. The rest is never guessed:** the line stays beside its day, for the person
//!   to choose. One word that it doesn't know is enough for that.
//! - **The text is data.** It can only become the fields below. A sentence in it is a text of at most 200 characters,
//!   and there is no field for a link, a limit, a setting, a pace, a sore spot or the weight of a lift.
//! - **Nothing here says that a day is a good idea.** That is up to the rules, for each day, and then to the person.
//!
//! What it can read is in docs/planning.md. No clock, no files and no network, as in `rules`.
#![forbid(unsafe_code)]
#![no_std]

extern crate alloc;

mod day;
mod lines;
mod text;
mod token;
mod workout;

use alloc::collections::BTreeMap;
use alloc::string::String;
use alloc::vec::Vec;

pub use day::Day;
pub use workout::{Block, Effort, Kind, Length, Session, Step, Workout};

use lines::{Head, head, heading};
use text::{cut, first_sentence, is_sentence, sentence_ends, tidy};
use token::{Token, tokens};
use workout::{content, has_length, is_part};

/// Far more than 16 weeks take. A longer text isn't a plan, and isn't read at all.
pub const MOST_BYTES: usize = 64 * 1_024;
pub const MOST_LINES: usize = 1_000;
/// From today on. Weeks that are over don't count.
pub const MOST_WEEKS: usize = 16;

/// A line of a day that is longer than this isn't one workout.
const MOST_LINE_BYTES: usize = 600;
/// The lines below one day.
const MOST_PARTS: usize = 30;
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
    /// Lines that belong to no day, in the order of the text. Nothing in them is used.
    pub unused: Vec<String>,
}

#[derive(Clone, PartialEq, Eq, Debug)]
pub struct Week {
    /// Its Monday. `None` if the text doesn't say it, and then no day of it has a date.
    pub start: Option<Day>,
    /// "Week 3"
    pub number: Option<u32>,
    /// One sentence from the text, only to be shown as such.
    pub says: Option<String>,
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
    /// `3/2` can be in February or in March.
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
        first.map_or(Reading::NotClear, Reading::Ready)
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
    says: Option<String>,
}

/// The day whose lines are being read.
struct Open {
    section: usize,
    /// The weekday, the date, and whether only the date of the week is missing.
    days: Vec<(Option<u8>, Result<Day, NoDate>, bool)>,
    parts: Vec<Vec<Token>>,
    is_lost: bool,
    text: String,
    says: Option<String>,
    is_after_blank: bool,
}

struct Found {
    section: usize,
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
    /// Before the first week and the first day.
    preface: Option<String>,
    unused: Vec<String>,
}

/// A line that is a workout, and then words about it.
struct Split {
    tokens: Vec<Token>,
    says: Option<String>,
    unused: Option<String>,
}

/// Only the first sentence is kept as one.
fn with_sentence(tokens: Vec<Token>, words: &str) -> Split {
    let (first, more) = first_sentence(words);
    Split {
        tokens,
        says: Some(cut(first)),
        unused: (!more.is_empty()).then(|| cut(more)),
    }
}

impl Reader<'_> {
    fn new(setup: &Setup) -> Reader<'_> {
        let section = Section {
            number: None,
            start: Err(NoDate::NotSaid),
            monday: None,
            says: None,
        };
        Reader {
            setup,
            sections: Vec::from([section]),
            open: None,
            found: Vec::new(),
            preface: None,
            unused: Vec::new(),
        }
    }

    fn add(&mut self, line: &str) {
        let line = if line.trim_start().starts_with("```") {
            String::new()
        } else {
            tidy(line)
        };
        if !line.chars().any(char::is_alphanumeric) {
            if let Some(open) = &mut self.open {
                open.is_after_blank = true;
            }
            return;
        }
        let all = tokens(&line);
        let first = all.first().and_then(Token::word);
        // "Week 2 starts easy again." is a sentence.
        let heading = heading(&all, self.setup.today)
            .filter(|it| it.start.is_ok() || !it.has_more || !is_sentence(&line));
        if first == Some("weekly") || heading.as_ref().is_some_and(|it| self.is_same_week(it)) {
            // "Week 1 total: 30 km" below week 1.
            self.unused.push(cut(&line));
        } else if let Some(it) = heading {
            self.close();
            if it.has_more {
                self.unused.push(cut(&line));
            }
            self.sections.push(Section {
                number: it.number,
                start: it.start,
                monday: None,
                says: None,
            });
        } else if let Some(it) = head(&all, self.setup.today) {
            self.close();
            self.open_day(&line, &all, it);
        } else if self.open.is_some() {
            self.add_below(&line, all);
        } else {
            self.add_text(&line);
        }
    }

    fn is_same_week(&self, heading: &lines::Heading) -> bool {
        heading.start == Err(NoDate::NotSaid)
            && heading.number.is_some()
            && self
                .sections
                .last()
                .is_some_and(|it| it.number == heading.number)
    }

    fn open_day(&mut self, line: &str, all: &[Token], head: Head) {
        let section = self.sections.len() - 1;
        let days = head
            .days
            .iter()
            .map(|(weekday, own)| {
                let date = self.date(*weekday, *own);
                (*weekday, date, own.is_none() && date.is_err())
            })
            .collect();
        let rest = all.get(head.end..).unwrap_or_default().to_vec();
        let today = self.setup.today;
        let split = self.split(line, rest, |core| {
            let core_head = lines::head(core, today)?;
            (core_head == head).then_some(core_head.end)
        });
        self.open = Some(Open {
            section,
            days,
            parts: Vec::new(),
            is_lost: head.is_either || line.len() > MOST_LINE_BYTES,
            text: line.into(),
            says: None,
            is_after_blank: false,
        });
        self.push(split);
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
        let lifts = &self.setup.lifts;
        let whole = |tokens| Split {
            tokens,
            says: None,
            unused: None,
        };
        let is_clear = |all: &[Token]| content(all, lifts).is_some() || is_part(all, lifts);
        if all.is_empty() || line.len() > MOST_LINE_BYTES || is_clear(&all) {
            return whole(all);
        }
        for end in sentence_ends(line) {
            let Some((core, rest)) = line.split_at_checked(end) else {
                continue;
            };
            let core = tokens(core);
            let Some(core) = skip(&core).and_then(|it| core.get(it..)) else {
                continue;
            };
            if !core.is_empty() && is_clear(core) && is_only_words(rest.trim()) {
                return with_sentence(core.to_vec(), rest.trim());
            }
        }
        whole(all)
    }

    fn push(&mut self, split: Split) {
        let Some(open) = &mut self.open else { return };
        if !split.tokens.is_empty() {
            open.parts.push(split.tokens);
        }
        if open.says.is_none() {
            open.says = split.says;
        } else {
            self.unused.extend(split.says);
        }
        self.unused.extend(split.unused);
    }

    /// A line below a day: a part of its workout, or a sentence about it.
    fn add_below(&mut self, line: &str, all: Vec<Token>) {
        let has_length = has_length(&all);
        let split = self.split(line, all, |_| Some(0));
        let lifts = &self.setup.lifts;
        let is_clear = content(&split.tokens, lifts).is_some() || is_part(&split.tokens, lifts);
        let Some(open) = &mut self.open else { return };
        if !open.parts.is_empty() && !is_clear {
            // With a length it may still be a part of the day.
            if open.is_after_blank && !has_length {
                self.unused.push(cut(line));
                return;
            }
            if is_only_words(line) {
                self.push(with_sentence(Vec::new(), line));
                return;
            }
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

    /// Between the days. The last sentence before the plan is why it was chosen, and so is the first one below the
    /// heading of a week.
    fn add_text(&mut self, line: &str) {
        let last = self.sections.len() - 1;
        let is_preface = last == 0 && self.found.is_empty();
        let is_new = self.found.last().is_none_or(|it| it.section != last);
        let Some(section) = self.sections.last_mut().filter(|_| is_new) else {
            self.unused.push(cut(line));
            return;
        };
        if !is_sentence(line) || section.says.is_some() && !is_preface {
            self.unused.push(cut(line));
            return;
        }
        let (first, more) = first_sentence(line);
        let says = if is_preface {
            &mut self.preface
        } else {
            &mut section.says
        };
        self.unused.extend(says.replace(cut(first)));
        if !more.is_empty() {
            self.unused.push(cut(more));
        }
    }

    fn close(&mut self) {
        let Some(open) = self.open.take() else { return };
        let mut all: Vec<Token> = Vec::new();
        for (index, part) in open.parts.into_iter().enumerate() {
            match index {
                0 => {}
                // The first line is what the ones below it are about.
                1 => all.push(Token::Mark(':')),
                _ => all.push(Token::Mark(',')),
            }
            all.extend(part);
        }
        let content = if open.is_lost {
            None
        } else {
            content(&all, &self.setup.lifts)
        };
        let entry = Entry {
            text: cut(&open.text),
            says: open.says,
            names_pace: content.as_ref().is_some_and(|it| it.names_pace),
            workouts: content.map(|it| it.workouts),
        };
        for (weekday, date, needs_week) in open.days {
            self.found.push(Found {
                section: open.section,
                weekday,
                date,
                needs_week,
                entry: entry.clone(),
            });
        }
    }

    fn finish(mut self) -> Proposal {
        self.close();
        self.use_first_week();
        if let Some(first) = self.found.first()
            && let Some(section) = self.sections.get_mut(first.section)
            && section.says.is_none()
        {
            section.says = self.preface.take();
        }
        self.unused.extend(self.preface);

        let mut weeks: BTreeMap<Place, (Week, DaysOfWeek)> = BTreeMap::new();
        for (index, found) in self.found.into_iter().enumerate() {
            let start = found.date.ok().map(Day::week_start);
            let place = start.map_or(Place::Open(found.section), Place::On);
            let section = self.sections.get_mut(found.section);
            let (week, days) = weeks.entry(place).or_insert_with(|| {
                let week = Week {
                    start,
                    number: section.as_ref().and_then(|it| it.number),
                    says: None,
                    days: Vec::new(),
                };
                (week, BTreeMap::new())
            });
            if week.says.is_none() {
                week.says = section.and_then(|it| it.says.take());
            }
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
            unused: self.unused,
        }
    }

    /// Gives a date to the weeks that have none, from the one that the person picked.
    fn use_first_week(&mut self) {
        let Some(first) = self.setup.first_week.map(Day::week_start) else {
            return;
        };
        let is_dated = |section: usize| {
            let mut all = self.found.iter().filter(|it| it.section == section);
            all.any(|it| it.date.is_ok())
        };
        // With the number of each: "Week 3" comes two weeks after "Week 1", also if the text leaves one out.
        let open: Vec<(usize, Option<u32>)> = (0..self.sections.len())
            .filter(|it| {
                self.found
                    .iter()
                    .any(|day| day.section == *it && day.needs_week)
            })
            .filter(|it| !is_dated(*it))
            .map(|it| (it, self.sections.get(it).and_then(|it| it.number)))
            .collect();
        let least = open.iter().map(|(_, number)| *number).min().flatten();
        for (index, (section, number)) in open.iter().enumerate() {
            let weeks = number
                .zip(least)
                .and_then(|(number, least)| i32::try_from(number - least).ok())
                .or(i32::try_from(index).ok())
                .unwrap_or(0);
            let days = self.found.iter_mut().filter(|it| it.section == *section);
            for day in days.filter(|it| it.needs_week) {
                if let Some(weekday) = day.weekday {
                    day.date = Ok(first.plus(weeks.saturating_mul(7) + i32::from(weekday) - 1));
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

/// A sentence that is no part of a workout. "Finish with 6 x 20 s." is one, and so may be anything with a length.
fn is_only_words(text: &str) -> bool {
    let all = tokens(text);
    is_sentence(text) && !may_change_it(&all) && !has_length(&all)
}

/// "Or rest if you're tired." and "Finish with a short lift." may change the workout.
fn may_change_it(all: &[Token]) -> bool {
    const FIRST_WORDS: &[&str] = &[
        "or",
        "finish",
        "end",
        "start",
        "begin",
        "include",
        "replace",
        "swap",
        "skip",
        "make",
        "no",
        "not",
        "alternatively",
        "instead",
        "otherwise",
        "optional",
        "optionally",
        "then",
        "plus",
        "and",
        "also",
        "add",
        "followed",
        "follow",
    ];
    all.first()
        .and_then(Token::word)
        .is_some_and(|it| FIRST_WORDS.contains(&it))
}
