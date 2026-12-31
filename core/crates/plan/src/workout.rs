//! What a day holds, out of its words. Every word has to be known and has to fit: one that doesn't leaves the whole
//! day open, because it could change what the others mean.
use alloc::string::String;
use alloc::vec::Vec;

use crate::token::{Token, tokens};

/// One workout as the text has it. What the text doesn't say is `None` or empty, and never made up.
#[derive(Clone, PartialEq, Eq, Debug)]
pub struct Workout {
    pub kind: Kind,
    /// How long all of it takes, if the text says so.
    pub seconds: Option<u32>,
    /// How far all of it goes, if the text says so.
    pub distance: Option<Length>,
    /// The parts of a run, in order. Empty if the text has none.
    pub steps: Vec<Block>,
}

#[derive(Clone, Copy, PartialEq, Eq, Debug)]
pub enum Kind {
    Rest,
    EasyRun,
    LongRun,
    /// `None` for one that is hard and that the text doesn't name.
    HardRun(Option<Session>),
    /// Not the goal: that stays what the person set in the app.
    Race,
    Ride,
    Walk,
    Lift {
        /// Which of `Setup::lifts`, counted from 0.
        workout: Option<usize>,
        is_short: bool,
    },
}

/// The hard sessions that the app knows, as in docs/running.md.
#[derive(Clone, Copy, PartialEq, Eq, Debug)]
pub enum Session {
    Quick,
    Steady,
    ShortRepeats,
    Pyramid,
    Threshold,
    LongRepeats,
    RacePace,
}

#[derive(Clone, PartialEq, Eq, Debug)]
pub struct Block {
    pub repeats: u32,
    /// One step, or two that take turns.
    pub steps: Vec<Step>,
}

#[derive(Clone, Copy, PartialEq, Eq, Debug)]
pub struct Step {
    pub effort: Effort,
    pub length: Length,
}

#[derive(Clone, Copy, PartialEq, Eq, Debug)]
pub enum Effort {
    WarmUp,
    Easy,
    Walk,
    /// Between walking breaks.
    Run,
    /// Fast and relaxed.
    Quick,
    Steady,
    Threshold,
    /// The pace of a race over so many meters. `None` for the race that the person trains for.
    RacePace(Option<u32>),
    Hard,
    CoolDown,
}

/// As it was written, so that it can be shown that way.
#[derive(Clone, Copy, PartialEq, Eq, Debug)]
pub enum Length {
    Seconds(u32),
    Meters(u32),
    ThousandthsOfAMile(u32),
}

/// No plan has a part longer than this. It isn't a limit for training: those come later, from the rules.
const MOST_SECONDS: u64 = 24 * 3_600;
const MOST_METERS: u64 = 300_000;
const MOST_REPEATS: u32 = 99;

impl Length {
    /// Rounded down. `None` for a time.
    pub fn meters(self) -> Option<u32> {
        match self {
            Length::Seconds(_) => None,
            Length::Meters(it) => Some(it),
            Length::ThousandthsOfAMile(it) => {
                u32::try_from(u64::from(it) * 1_609_344 / 1_000_000).ok()
            }
        }
    }

    fn time(thousandths: u32, unit_seconds: u32) -> Option<Length> {
        let seconds = u64::from(thousandths) * u64::from(unit_seconds) / 1_000;
        let seconds = Some(seconds).filter(|it| (1..=MOST_SECONDS).contains(it))?;
        Some(Length::Seconds(u32::try_from(seconds).ok()?))
    }

    fn checked(self) -> Option<Length> {
        let meters = u64::from(self.meters()?);
        (1..=MOST_METERS).contains(&meters).then_some(self)
    }
}

/// What a word or a picture beside a workout is about.
#[derive(Clone, Copy, PartialEq, Eq, Debug)]
pub(crate) enum About {
    Run,
    Ride,
    Walk,
    Lift,
    Race,
    Rest,
    Easy,
    Long,
    /// Any hard run. A named session is only that one.
    Hard,
    Session(Session),
}

impl About {
    /// Whether it says nothing that isn't in the workout.
    pub(crate) fn agrees(self, workout: &Workout) -> bool {
        let kind = &workout.kind;
        match self {
            About::Run => {
                matches!(
                    kind,
                    Kind::EasyRun | Kind::LongRun | Kind::HardRun(_) | Kind::Race
                )
            }
            About::Ride => *kind == Kind::Ride,
            About::Walk => *kind == Kind::Walk,
            About::Lift => matches!(kind, Kind::Lift { .. }),
            About::Race => *kind == Kind::Race,
            About::Rest => *kind == Kind::Rest,
            About::Easy => matches!(
                kind,
                Kind::EasyRun | Kind::LongRun | Kind::Ride | Kind::Walk
            ),
            About::Long => *kind == Kind::LongRun,
            About::Hard => matches!(kind, Kind::HardRun(_)),
            About::Session(it) => *kind == Kind::HardRun(Some(it)),
        }
    }
}

pub(crate) fn pictures(all: &[Token]) -> impl Iterator<Item = About> {
    all.iter().filter_map(|it| match it {
        Token::Picture(about) => Some(*about),
        _ => None,
    })
}

/// Whether a unit such as "km" stands here.
pub(crate) fn unit_at(all: &[Token], index: usize) -> bool {
    all.get(index).is_some_and(|it| it.word().is_some()) && unit(all, index).is_some()
}

#[derive(Clone, Copy, PartialEq, Eq, Debug)]
enum Term {
    Rest,
    Run,
    Easy,
    Long,
    Hard,
    Session(Session),
    RaceOver(u32),
    Race,
    Ride,
    Walk,
    WarmUp,
    CoolDown,
    Recovery,
    /// Changes nothing.
    Filler,
    /// Can mean two things.
    Unclear,
}

/// The longest first.
const PHRASES: &[(&str, Term)] = &[
    ("quick and relaxed", Term::Session(Session::Quick)),
    // Fast, or short?
    ("quick run", Term::Unclear),
    ("half marathon pace", Term::RaceOver(21_097)),
    ("marathon pace", Term::RaceOver(42_195)),
    ("race pace", Term::Session(Session::RacePace)),
    ("race effort", Term::Session(Session::RacePace)),
    ("short repeats", Term::Session(Session::ShortRepeats)),
    ("long repeats", Term::Session(Session::LongRepeats)),
    ("recovery run", Term::Easy),
    ("conversational pace", Term::Easy),
    ("nice and easy", Term::Easy),
    ("nice and slow", Term::Easy),
    ("rest day", Term::Rest),
    ("day off", Term::Rest),
    ("warm up", Term::WarmUp),
    ("cool down", Term::CoolDown),
    ("race day", Term::Race),
    ("in between", Term::Filler),
    ("main set", Term::Filler),
    ("rest", Term::Rest),
    ("off", Term::Rest),
    ("run", Term::Run),
    ("running", Term::Run),
    ("easy", Term::Easy),
    ("jog", Term::Easy),
    ("jogging", Term::Easy),
    ("long", Term::Long),
    ("threshold", Term::Session(Session::Threshold)),
    ("steady", Term::Session(Session::Steady)),
    ("pyramid", Term::Session(Session::Pyramid)),
    ("quick", Term::Session(Session::Quick)),
    ("strides", Term::Session(Session::Quick)),
    ("hard", Term::Hard),
    ("fast", Term::Hard),
    ("quality", Term::Hard),
    ("interval", Term::Hard),
    ("intervals", Term::Hard),
    ("repeats", Term::Hard),
    ("reps", Term::Hard),
    ("race", Term::Race),
    ("ride", Term::Ride),
    ("bike", Term::Ride),
    ("cycling", Term::Ride),
    ("walk", Term::Walk),
    ("walking", Term::Walk),
    ("warmup", Term::WarmUp),
    ("wu", Term::WarmUp),
    ("cooldown", Term::CoolDown),
    ("cd", Term::CoolDown),
    ("recovery", Term::Recovery),
    ("recoveries", Term::Recovery),
    ("pace", Term::Filler),
    ("effort", Term::Filler),
    ("session", Term::Filler),
    ("workout", Term::Filler),
    ("a", Term::Filler),
    ("an", Term::Filler),
    ("the", Term::Filler),
    ("at", Term::Filler),
    ("of", Term::Filler),
    ("for", Term::Filler),
    ("in", Term::Filler),
    ("about", Term::Filler),
    ("between", Term::Filler),
    ("each", Term::Filler),
];

const LIFT_WORDS: &[&str] = &["lift", "lifting", "strength", "weights"];

/// Whether it has a time, a distance or repeats anywhere.
pub(crate) fn has_length(all: &[Token]) -> bool {
    (0..all.len()).any(|index| {
        length(all, index).is_some()
            || matches!(all.get(index), Some(Token::Number(_))) && is_times(all.get(index + 1))
    })
}

/// What a line or a day holds.
#[derive(Clone, PartialEq, Debug)]
pub(crate) struct Content {
    pub workouts: Vec<Workout>,
    /// The text names a pace. The app has its own, so it isn't in the fields.
    pub names_pace: bool,
}

/// `None` if a single word isn't clear. Nothing in `tokens` is passed over.
pub(crate) fn content(all: &[Token], lifts: &[String]) -> Option<Content> {
    let (mut all, names_pace) = prepared(all);
    let pictures: Vec<About> = pictures(&all).collect();
    all.retain(|it| !matches!(it, Token::Picture(_)));
    let mut drafts: Vec<Draft> = Vec::new();
    for part in parts(&all)? {
        add(&mut drafts, part, lifts)?;
    }
    // A day of the app has two parts at most, and never the same kind twice.
    if !(1..=2).contains(&drafts.len()) {
        return None;
    }
    if let [first, second] = drafts.as_slice()
        && (first.kind == second.kind || first.kind == Top::Rest || second.kind == Top::Rest)
    {
        return None;
    }
    let workouts = drafts
        .into_iter()
        .map(Draft::finish)
        .collect::<Option<Vec<_>>>()?;
    // "🚴 easy 40 min" is no run.
    if !pictures
        .iter()
        .all(|it| workouts.iter().any(|one| it.agrees(one)))
    {
        return None;
    }
    Some(Content {
        workouts,
        names_pace,
    })
}

/// Whether each part of the line could belong to a workout, such as "10 min easy" below its day.
pub(crate) fn is_part(all: &[Token], lifts: &[String]) -> bool {
    let (mut all, _) = prepared(all);
    all.retain(|it| !matches!(it, Token::Picture(_)));
    let Some(parts) = parts(&all) else {
        return false;
    };
    !parts.is_empty() && parts.into_iter().all(|it| read(it.tokens, lifts).is_some())
}

/// Whether it names a workout and how much of it, clear or not, and has no other word: "tempo 30 min", "easy 8-10 km".
/// Then only its own day depends on it.
pub(crate) fn is_about_workout(all: &[Token], lifts: &[String]) -> bool {
    // Known, but not to everybody the same, or not to the app.
    const WORDS: &[&str] = &[
        "tempo",
        "fartlek",
        "hill",
        "hills",
        "zone",
        "progression",
        "aerobic",
        "sprint",
        "sprints",
        "speed",
        "swim",
        "swimming",
        "hike",
        "yoga",
        "short",
        "x",
        "times",
        "and",
        "then",
        "plus",
        "with",
        "w",
    ];
    let is_name = |word: &str| {
        lifts
            .iter()
            .flat_map(|it| tokens(it))
            .any(|it| it.word() == Some(word))
    };
    let mut index = 0;
    while let Some(token) = all.get(index) {
        let known = phrase(all, index)
            .map(|it| it.1)
            .or(unit(all, index).map(|it| it.1));
        index = match (known, token) {
            // Of what?
            (_, Token::Word(it)) if it == "each" => return false,
            (Some(end), _) => end,
            (_, Token::Word(it))
                if WORDS.contains(&it.as_str())
                    || LIFT_WORDS.contains(&it.as_str())
                    || is_name(it) =>
            {
                index + 1
            }
            (
                _,
                Token::Number(_) | Token::Clock | Token::Picture(_) | Token::Dash | Token::Hyphen,
            ) => index + 1,
            (_, Token::Mark('.' | ',' | ':' | ';' | '+' | '&' | '/' | '-' | '(' | ')' | '@')) => {
                index + 1
            }
            _ => return false,
        };
    }
    true
}

fn prepared(all: &[Token]) -> (Vec<Token>, bool) {
    let mut all = without_end(all).to_vec();
    let names_pace = take_paces(&mut all);
    (join_labels(&all), names_pace)
}

/// "Warm-up: 15 min easy" is one part, and not the name of what follows.
fn join_labels(all: &[Token]) -> Vec<Token> {
    let mut joined = Vec::with_capacity(all.len());
    let mut index = 0;
    while let Some(token) = all.get(index) {
        let end = match phrase(all, index) {
            Some((Term::WarmUp | Term::CoolDown, end)) => end,
            Some((Term::Filler, end)) if end > index + 1 => end,
            _ => {
                joined.push(token.clone());
                index += 1;
                continue;
            }
        };
        joined.extend(all.get(index..end).unwrap_or_default().iter().cloned());
        let is_label = matches!(all.get(end), Some(Token::Mark(':') | Token::Dash))
            && matches!(all.get(end + 1), Some(Token::Number(_)));
        index = if is_label { end + 1 } else { end };
    }
    joined
}

fn without_end(mut all: &[Token]) -> &[Token] {
    while let [rest @ .., Token::Mark('.' | '!' | ',' | ';')] = all {
        all = rest;
    }
    all
}

/// Takes out `@ 6:30/km`, `6:00-6:30 per mile`, `at 6:30 pace` and `at 9 min pace`.
fn take_paces(all: &mut Vec<Token>) -> bool {
    let mut kept: Vec<Token> = Vec::with_capacity(all.len());
    let mut index = 0;
    let mut has_pace = false;
    while let Some(token) = all.get(index) {
        if let Some(end) = pace(all, index) {
            has_pace = true;
            index = end;
            if kept
                .last()
                .is_some_and(|it| *it == Token::Mark('@') || it.word() == Some("at"))
            {
                kept.pop();
            }
            continue;
        }
        kept.push(token.clone());
        index += 1;
    }
    *all = kept;
    has_pace
}

fn pace(all: &[Token], from: usize) -> Option<usize> {
    let is_clock = |index: usize| all.get(index) == Some(&Token::Clock);
    let is_minutes = matches!(all.get(from), Some(Token::Number(_)))
        && matches!(unit(all, from + 1), Some((Unit::Minute, _)));
    if is_minutes {
        return pace_end(all, unit(all, from + 1)?.1);
    }
    if !is_clock(from) {
        return None;
    }
    let is_range = matches!(all.get(from + 1), Some(Token::Mark('-') | Token::Dash));
    let next = if is_range && is_clock(from + 2) {
        from + 3
    } else {
        from + 1
    };
    pace_end(all, next)
}

/// "pace", "/km" or "per mile"
fn pace_end(all: &[Token], next: usize) -> Option<usize> {
    match all.get(next)? {
        Token::Word(it) if it == "pace" => Some(next + 1),
        it if *it == Token::Mark('/') || it.word() == Some("per") => {
            matches!(all.get(next + 1)?.word()?, "km" | "k" | "mi" | "mile").then_some(next + 2)
        }
        _ => None,
    }
}

/// What stands between two marks such as a comma or a plus.
#[derive(Clone, Copy)]
struct Part<'a> {
    tokens: &'a [Token],
    /// A colon or a dash follows: this is what the others are about.
    is_title: bool,
    /// A plus, "and" or "then" stands before it: this is something of its own.
    is_added: bool,
}

fn is_between_numbers(all: &[Token], index: usize) -> bool {
    let is_number = |it: Option<usize>| {
        it.and_then(|it| all.get(it))
            .is_some_and(|it| matches!(it, Token::Number(_)))
    };
    is_number(index.checked_sub(1)) && is_number(Some(index + 1))
}

fn parts(all: &[Token]) -> Option<Vec<Part<'_>>> {
    let mut parts = Vec::new();
    let mut depth = 0_u32;
    let mut from = 0;
    let mut index = 0;
    let mut is_added = false;
    let mut end = |from: usize, to: usize, is_title: bool, adds: bool| {
        if let Some(tokens) = all.get(from..to).filter(|it| !it.is_empty()) {
            parts.push(Part {
                tokens,
                is_title,
                is_added,
            });
            is_added = false;
        }
        is_added |= adds;
    };
    while let Some(token) = all.get(index) {
        let next = all.get(index + 1).and_then(Token::word);
        // "quick and relaxed" and "nice and slow" are one thing.
        let before = index.checked_sub(1).and_then(|it| all.get(it)?.word());
        let is_and =
            token.word() == Some("and") && next != Some("relaxed") && before != Some("nice");
        let is_followed = token.word() == Some("followed") && next == Some("by");
        match token {
            Token::Mark('(') => depth += 1,
            Token::Mark(')') => depth = depth.saturating_sub(1),
            _ if depth > 0 => {}
            // "1 h 10 - 15 km": a range, or two things?
            Token::Dash if is_between_numbers(all, index) => return None,
            Token::Mark(':') | Token::Dash => {
                end(from, index, true, false);
                from = index + 1;
            }
            Token::Mark(it @ (',' | ';' | '+' | '&')) => {
                end(from, index, false, matches!(it, '+' | '&'));
                from = index + 1;
            }
            it if is_and || is_followed || matches!(it.word(), Some("then" | "plus")) => {
                end(from, index, false, true);
                from = index + if is_followed { 2 } else { 1 };
            }
            _ => {}
        }
        index += 1;
    }
    end(from.min(all.len()), all.len(), false, false);
    Some(parts)
}

#[derive(Clone, PartialEq, Debug)]
enum Body {
    /// `3 x 8 min threshold / 2 min easy`
    Repeats(u32, Side, Option<Side>),
    Plain(Side),
    Lift {
        workout: Option<usize>,
        is_short: bool,
        lengths: Vec<Length>,
    },
    /// "short" on its own, after a lift.
    Short,
}

/// Lengths and words, in any order.
#[derive(Clone, PartialEq, Debug, Default)]
struct Side {
    lengths: Vec<Length>,
    /// Each one once, without the fillers.
    terms: Vec<Term>,
    /// "run" or "jog" is in it.
    says_run: bool,
}

impl Side {
    fn has(&self, term: Term) -> bool {
        self.terms.contains(&term)
    }

    fn add(&mut self, term: Term) {
        if term != Term::Filler && !self.has(term) {
            self.terms.push(term);
        }
    }

    /// All of its words are among these.
    fn is_only(&self, terms: &[Term]) -> bool {
        self.terms.iter().all(|it| terms.contains(it))
    }

    /// How hard the words say it is. `Err` if they don't agree, or say something else.
    fn effort(&self) -> Result<Option<Effort>, ()> {
        let mut terms = self.terms.clone();
        if terms.len() > 1 {
            terms.retain(|it| *it != Term::Run);
        }
        if terms.len() > 1 {
            // "hard at threshold", "easy walk"
            terms.retain(|it| *it != Term::Hard);
        }
        // "15 min easy warm-up"
        if self.has(Term::Walk) || self.has(Term::WarmUp) || self.has(Term::CoolDown) {
            terms.retain(|it| *it != Term::Easy);
        }
        let effort = match terms.as_slice() {
            [] => return Ok(None),
            [Term::Run] => Effort::Run,
            [Term::Easy] => Effort::Easy,
            [Term::Walk] => Effort::Walk,
            [Term::WarmUp] => Effort::WarmUp,
            [Term::CoolDown] => Effort::CoolDown,
            [Term::Hard] => Effort::Hard,
            [Term::RaceOver(meters)] => Effort::RacePace(Some(*meters)),
            [Term::Session(Session::Quick)] => Effort::Quick,
            [Term::Session(Session::Steady)] => Effort::Steady,
            [Term::Session(Session::Threshold)] => Effort::Threshold,
            [Term::Session(Session::RacePace)] => Effort::RacePace(None),
            _ => return Err(()),
        };
        // "easy at threshold"
        if self.has(Term::Hard) && !effort.is_hard() {
            return Err(());
        }
        Ok(Some(effort))
    }

    fn length(&self) -> Option<Length> {
        match self.lengths.as_slice() {
            [length] => Some(*length),
            _ => None,
        }
    }

    /// The only time and the only distance.
    fn total(&self) -> Option<(Option<u32>, Option<Length>)> {
        let (mut seconds, mut distance) = (None, None);
        for length in &self.lengths {
            let is_second = match length {
                Length::Seconds(it) => seconds.replace(*it).is_some(),
                it => distance.replace(*it).is_some(),
            };
            if is_second {
                return None;
            }
        }
        Some((seconds, distance))
    }
}

impl Effort {
    pub fn is_hard(self) -> bool {
        matches!(
            self,
            Effort::Quick | Effort::Steady | Effort::Threshold | Effort::RacePace(_) | Effort::Hard
        )
    }
}

fn read(all: &[Token], lifts: &[String]) -> Option<Body> {
    let has = |words: &[&str]| {
        all.iter()
            .any(|it| it.word().is_some_and(|it| words.contains(&it)))
    };
    if has(LIFT_WORDS) {
        return lift(all, lifts);
    }
    // "Workout A" without the word, if there is one of that name.
    if has(&["workout"])
        && let Some(
            it @ Body::Lift {
                workout: Some(_), ..
            },
        ) = lift(all, lifts)
    {
        return Some(it);
    }
    if let [Token::Word(it)] = all
        && it == "short"
    {
        return Some(Body::Short);
    }
    let mut all = match all {
        [Token::Mark('~'), rest @ ..] => rest,
        _ => all,
    };
    // "main set 3 x 8 min"
    while let Some((Term::Filler, end)) = phrase(all, 0)
        && end < all.len()
    {
        all = all.get(end..)?;
    }
    match all {
        [count, Token::Word(it), rest @ ..] if it == "x" || it == "times" => {
            let count = count.whole().filter(|it| (1..=MOST_REPEATS).contains(it))?;
            repeats(count, rest)
        }
        _ => side(all, true).map(Body::Plain),
    }
}

fn repeats(count: u32, all: &[Token]) -> Option<Body> {
    // `7 x (1 min run / 2 min walk)`
    let all = match all {
        [Token::Mark('('), inside @ .., Token::Mark(')')] => inside,
        _ => all,
    };
    let all = match all {
        [inside @ .., Token::Mark(')')] => inside,
        _ => all,
    };
    let split = all.iter().position(|it| {
        matches!(it, Token::Mark('/' | '(' | ',')) || matches!(it.word(), Some("with" | "w"))
    });
    let Some(split) = split else {
        return Some(Body::Repeats(count, side(all, false)?, None));
    };
    let mut rest = all.get(split + 1..)?;
    // `w/ 2 min easy`
    if all.get(split)?.word() == Some("w")
        && let [Token::Mark('/'), after @ ..] = rest
    {
        rest = after;
    }
    let first = side(all.get(..split)?, false)?;
    Some(Body::Repeats(count, first, Some(side(rest, false)?)))
}

/// `None` if there is anything in it but lengths, known words and marks without a meaning.
fn side(all: &[Token], with_marks: bool) -> Option<Side> {
    // "Easy 5 km | A": the A isn't an article.
    if matches!(all.last().and_then(Token::word), Some("a" | "an" | "the")) {
        return None;
    }
    let mut side = Side::default();
    let mut has_pace = false;
    let mut index = 0;
    while let Some(token) = all.get(index) {
        if let Some((term, next)) = pace_of_a_race(all, index) {
            side.add(term);
            index = next;
            continue;
        }
        if let Some((length, next)) = length(all, index) {
            side.lengths.push(length);
            index = next;
            continue;
        }
        if let Some((term, next)) = phrase(all, index) {
            if term == Term::Unclear {
                return None;
            }
            side.add(term);
            let words = all.get(index..next).unwrap_or_default();
            let is_run = |it: &str| matches!(it, "run" | "running" | "jog" | "jogging");
            side.says_run |= words.iter().filter_map(Token::word).any(is_run);
            // "a race of a pace"? Only "race pace" is one.
            has_pace |= words
                .iter()
                .filter_map(Token::word)
                .any(|it| matches!(it, "pace" | "effort"));
            index = next;
            continue;
        }
        match token {
            Token::Mark('@') | Token::Hyphen => {}
            // "easy run (5 km, 35 min)"
            Token::Mark('(' | ')' | ',') if with_marks => {}
            _ => return None,
        }
        index += 1;
    }
    if has_pace && side.has(Term::Race) {
        return None;
    }
    (!side.terms.is_empty() || !side.lengths.is_empty()).then_some(side)
}

/// `5k pace`
fn pace_of_a_race(all: &[Token], from: usize) -> Option<(Term, usize)> {
    let meters = all.get(from)?.whole().filter(|it| matches!(it, 5 | 10))? * 1_000;
    if !matches!(all.get(from + 1)?.word()?, "k" | "km") {
        return None;
    }
    let is_race = all.get(from + 2)?.word()? == "race";
    let last = from + if is_race { 3 } else { 2 };
    matches!(all.get(last)?.word()?, "pace" | "effort")
        .then_some((Term::RaceOver(meters), last + 1))
}

/// The words may have a hyphen between them.
fn phrase(all: &[Token], from: usize) -> Option<(Term, usize)> {
    PHRASES.iter().find_map(|(words, term)| {
        let mut index = from;
        for (place, word) in words.split(' ').enumerate() {
            if place > 0 && all.get(index) == Some(&Token::Hyphen) {
                index += 1;
            }
            if all.get(index)?.word()? != word {
                return None;
            }
            index += 1;
        }
        Some((*term, index))
    })
}

pub(crate) fn length(all: &[Token], from: usize) -> Option<(Length, usize)> {
    let &Token::Number(value) = all.get(from)? else {
        return None;
    };
    let number = |index: usize| all.get(index).and_then(Token::whole);
    let (unit, next) = unit(all, from + 1)?;
    let checked = |length: Length| Some((length.checked()?, next));
    match unit {
        Unit::Hour | Unit::Minute => {
            let (seconds, less) = if unit == Unit::Hour {
                (3_600, Unit::Minute)
            } else {
                (60, Unit::Second)
            };
            // "1.30 h" is an hour and a half for many.
            if unit == Unit::Hour && value % 250 != 0 {
                return None;
            }
            let first = Length::time(value, seconds)?;
            // `1 h 30 min`, `1h30` and `5 min 30 s`
            let more = number(next).filter(|it| *it < 60).and_then(|more| {
                let end = match self::unit(all, next + 1) {
                    Some((it, end)) if it == less => end,
                    Some(_) => return None,
                    None if unit == Unit::Hour && ends_time(all.get(next + 1)) => next + 1,
                    None => return None,
                };
                Some((more * seconds / 60, end))
            });
            let (Length::Seconds(first), Some((more, end))) = (first, more) else {
                return Some((first, next));
            };
            Some((Length::time((first + more).checked_mul(1_000)?, 1)?, end))
        }
        Unit::Second => Some((Length::time(value, 1)?, next)),
        Unit::Km => checked(Length::Meters(value)),
        Unit::Mile => checked(Length::ThousandthsOfAMile(value)),
        Unit::Meter => checked(Length::Meters(value / 1_000)),
        // `20 m` may be minutes. `400 m` isn't.
        Unit::M if value >= 200_000 => checked(Length::Meters(value / 1_000)),
        Unit::M => None,
    }
}

/// After "1 h 15". Not in "1 h 10 - 15 km" and "1 h 3 x 8 min".
fn ends_time(token: Option<&Token>) -> bool {
    match token {
        None | Some(Token::Mark('+' | ',' | ';' | ')' | ':' | '.' | '&')) => true,
        Some(Token::Word(_)) => !is_times(token),
        _ => false,
    }
}

fn is_times(token: Option<&Token>) -> bool {
    matches!(token.and_then(Token::word), Some("x" | "times"))
}

#[derive(Clone, Copy, PartialEq, Eq)]
enum Unit {
    Hour,
    Minute,
    Second,
    Km,
    Mile,
    Meter,
    M,
}

fn unit(all: &[Token], from: usize) -> Option<(Unit, usize)> {
    let unit = match all.get(from)? {
        Token::Mark('"') => Unit::Second,
        // `30''`
        Token::Mark('\'') if all.get(from + 1) == Some(&Token::Mark('\'')) => {
            return Some((Unit::Second, from + 2));
        }
        Token::Mark('\'') => Unit::Minute,
        Token::Word(it) => match it.as_str() {
            "h" | "hr" | "hrs" | "hour" | "hours" => Unit::Hour,
            "min" | "mins" | "minute" | "minutes" => Unit::Minute,
            "s" | "sec" | "secs" | "second" | "seconds" => Unit::Second,
            "k" | "km" | "kms" | "kilometer" | "kilometers" | "kilometre" | "kilometres" => {
                Unit::Km
            }
            "mi" | "mile" | "miles" => Unit::Mile,
            "meter" | "meters" | "metre" | "metres" => Unit::Meter,
            "m" => Unit::M,
            _ => return None,
        },
        _ => return None,
    };
    // "40 min."
    let has_point = all.get(from + 1) == Some(&Token::Mark('.'));
    Some((unit, from + if has_point { 2 } else { 1 }))
}

/// Exercises, sets and weights aren't known words here, so a line with them stays open.
fn lift(all: &[Token], lifts: &[String]) -> Option<Body> {
    let mut lengths = Vec::new();
    let mut is_short = false;
    let mut name = Vec::new();
    let mut index = 0;
    while let Some(token) = all.get(index) {
        if let Some((length @ Length::Seconds(_), next)) = length(all, index) {
            lengths.push(length);
            index = next;
            continue;
        }
        if token.word() == Some("short") {
            is_short = true;
        } else if index == 0 && all.len() > 1 && matches!(token.word(), Some("a" | "an" | "the")) {
            // "a strength workout" isn't the one named A.
        } else {
            name.push(token.clone());
        }
        index += 1;
    }
    let name = without_lift_words(name);
    let workout = if name.is_empty() {
        None
    } else {
        let mut same = lifts
            .iter()
            .enumerate()
            .filter(|(_, it)| without_lift_words(tokens(it)) == name);
        let (workout, _) = same.next()?;
        if same.next().is_some() {
            return None;
        }
        Some(workout)
    };
    Some(Body::Lift {
        workout,
        is_short,
        lengths,
    })
}

/// "Workout A", "Lift A" and "A" are the same one.
fn without_lift_words(mut name: Vec<Token>) -> Vec<Token> {
    name.retain(|it| {
        !matches!(it, Token::Hyphen | Token::Mark('(' | ')'))
            && !it.word().is_some_and(|it| {
                LIFT_WORDS.contains(&it) || matches!(it, "workout" | "session" | "training")
            })
    });
    name
}

#[derive(Clone, Copy, PartialEq, Eq, Debug)]
enum Top {
    Rest,
    Run,
    Lift,
    Ride,
    Walk,
    Race,
}

struct Draft {
    kind: Top,
    parts: Vec<Piece>,
}

struct Piece {
    body: Body,
    is_title: bool,
    is_added: bool,
}

fn add(drafts: &mut Vec<Draft>, part: Part<'_>, lifts: &[String]) -> Option<()> {
    let body = read(part.tokens, lifts)?;
    let last = drafts.last().map(|it| it.kind);
    let (kind, is_new) = match &body {
        Body::Lift { .. } => (Top::Lift, last != Some(Top::Lift)),
        Body::Short => (Top::Lift, false),
        // Repeats after a ride may be meant for the bike.
        Body::Repeats(..) => (Top::Run, last.is_none()),
        Body::Plain(side) => {
            let is_run = last == Some(Top::Run);
            let top = |term, kind| side.has(term).then_some((kind, last != Some(kind)));
            if is_run && !side.lengths.is_empty() && side.is_only(&[Term::Rest]) {
                // "90 s rest" after the repeats.
                (Top::Run, false)
            } else if let Some(top) = top(Term::Rest, Top::Rest)
                .or(top(Term::Ride, Top::Ride))
                .or(top(Term::Race, Top::Race))
                .or(top(Term::Walk, Top::Walk).filter(|_| !side.has(Term::Run)))
            {
                top
            } else if side.terms.is_empty()
                // "ride, easy"
                || side.lengths.is_empty()
                    && side.is_only(&[Term::Easy])
                    && matches!(last, Some(Top::Ride | Top::Walk))
            {
                (last?, false)
            } else {
                // After a ride or a lift only a run that says so. "Lift, easy" is about the lift.
                let is_said = side.says_run || matches!(last, None | Some(Top::Run));
                if !is_said {
                    return None;
                }
                (Top::Run, !is_run)
            }
        }
    };
    if is_new {
        drafts.push(Draft {
            kind,
            parts: Vec::new(),
        });
    }
    // "a ride and a ride"
    if !is_new && part.is_added && kind != Top::Run {
        return None;
    }
    let draft = drafts.last_mut().filter(|it| it.kind == kind)?;
    draft.parts.push(Piece {
        body,
        is_title: part.is_title,
        is_added: part.is_added && !is_new,
    });
    Some(())
}

impl Draft {
    fn finish(self) -> Option<Workout> {
        let known: &[Term] = match self.kind {
            Top::Run => return run(&self.parts),
            Top::Lift => return self.finish_lift(),
            Top::Rest => &[Term::Rest],
            Top::Ride => &[Term::Ride, Term::Easy],
            Top::Walk => &[Term::Walk, Term::Easy],
            Top::Race => &[Term::Race, Term::Run],
        };
        let mut all = Side::default();
        for Piece { body, .. } in &self.parts {
            let Body::Plain(side) = body else { return None };
            all.lengths.extend(&side.lengths);
            side.terms.iter().for_each(|it| all.add(*it));
        }
        let (seconds, distance) = all.total().filter(|_| all.is_only(known))?;
        let kind = match self.kind {
            Top::Rest if all.lengths.is_empty() => Kind::Rest,
            Top::Ride => Kind::Ride,
            Top::Walk => Kind::Walk,
            Top::Race => Kind::Race,
            _ => return None,
        };
        Some(Workout {
            kind,
            seconds,
            distance,
            steps: Vec::new(),
        })
    }

    fn finish_lift(self) -> Option<Workout> {
        let mut all = Side::default();
        let (mut which, mut is_short_lift) = (None, false);
        for Piece { body, .. } in &self.parts {
            match body {
                Body::Lift {
                    workout,
                    is_short,
                    lengths,
                } => {
                    if which.is_some() && workout.is_some() {
                        return None;
                    }
                    which = which.or(*workout);
                    is_short_lift |= is_short;
                    all.lengths.extend(lengths);
                }
                Body::Short => is_short_lift = true,
                Body::Plain(side) if side.terms.is_empty() => all.lengths.extend(&side.lengths),
                _ => return None,
            }
        }
        let (seconds, None) = all.total()? else {
            return None;
        };
        Some(Workout {
            kind: Kind::Lift {
                workout: which,
                is_short: is_short_lift,
            },
            seconds,
            distance: None,
            steps: Vec::new(),
        })
    }
}

/// "long run, then easy 5 km" are two runs. Next to a plus each part has to say what it is and how long.
fn is_whole(parts: &[Piece]) -> bool {
    let is_step = |it: &Piece| match &it.body {
        Body::Plain(side) => !side.terms.is_empty() && !side.lengths.is_empty(),
        _ => true,
    };
    parts.windows(2).all(|it| match it {
        [before, after] => !after.is_added || is_step(before) && is_step(after),
        _ => true,
    })
}

fn run(parts: &[Piece]) -> Option<Workout> {
    if !is_whole(parts) {
        return None;
    }
    // What the run is called and how long all of it is, apart from its steps.
    let mut title = Side::default();
    let mut steps: Vec<&Body> = Vec::new();
    // "10 min easy - 2 km easy" are two parts, and "easy 5 km, 35 min" is one.
    let mut has_whole = false;
    let mut has_loose = false;
    for (index, Piece { body, is_title, .. }) in parts.iter().enumerate() {
        let is_title = *is_title && parts.len() > 1;
        match body {
            Body::Plain(side)
                if side.terms.is_empty() || side.lengths.is_empty() || index == 0 && is_title =>
            {
                has_whole |= is_title && !side.lengths.is_empty();
                has_loose |= !is_title && !side.lengths.is_empty();
                title.lengths.extend(&side.lengths);
                side.terms.iter().for_each(|it| title.add(*it));
            }
            it => steps.push(it),
        }
    }
    // "run easy 40 min" is no step: it is the whole run.
    if let [Body::Plain(side)] = steps.as_slice() {
        // "long run, easy 5 km": how far is the long one?
        let is_new = |it: &&Term| **it != Term::Run && !title.has(**it);
        let is_named = title.terms.iter().any(|it| *it != Term::Run);
        if has_whole || is_named && side.terms.iter().any(|it| is_new(&it)) {
            return None;
        }
        title.lengths.extend(&side.lengths);
        side.terms.iter().for_each(|it| title.add(*it));
        steps.clear();
    }
    // "15 min easy, 3 x 1 km threshold, 10 min": 10 minutes of what?
    if has_loose && !steps.is_empty() {
        return None;
    }
    let (seconds, distance) = title.total()?;
    title.terms.retain(|it| *it != Term::Run);
    let workout = |kind, steps| {
        Some(Workout {
            kind,
            seconds,
            distance,
            steps,
        })
    };
    if steps.is_empty() {
        let is_whole = title.lengths.is_empty();
        return match title.terms.as_slice() {
            [Term::Easy] => workout(Kind::EasyRun, Vec::new()),
            _ if title.has(Term::Long) && title.is_only(&[Term::Long, Term::Easy]) => {
                workout(Kind::LongRun, Vec::new())
            }
            // "threshold 20 min" may be all of it, or only the hard part.
            _ if is_whole => workout(Kind::HardRun(title.session()?), Vec::new()),
            _ => None,
        };
    }

    let named = match title.terms.as_slice() {
        [] => None,
        _ => Some(title.clone()),
    };
    let blocks = blocks(&steps, named.as_ref())?;
    let mut hard: Vec<Effort> = Vec::new();
    for step in blocks.iter().flat_map(|it| &it.steps) {
        if step.effort.is_hard() && !hard.contains(&step.effort) {
            hard.push(step.effort);
        }
    }
    let of_steps = match hard.as_slice() {
        [Effort::Quick] => Some(Session::Quick),
        [Effort::Steady] => Some(Session::Steady),
        [Effort::Threshold] => Some(Session::Threshold),
        [Effort::RacePace(None)] => Some(Session::RacePace),
        _ => None,
    };
    let kind = match &named {
        None if hard.is_empty() => Kind::EasyRun,
        None => Kind::HardRun(of_steps),
        Some(it) if it.is_only(&[Term::Easy, Term::Walk]) => {
            if !hard.is_empty() {
                return None;
            }
            Kind::EasyRun
        }
        Some(it) if it.has(Term::Long) && it.is_only(&[Term::Long, Term::Easy]) => Kind::LongRun,
        Some(it) => {
            let session = it.session()?;
            // The name and the steps have to agree.
            let agrees = match session {
                None => true,
                Some(Session::ShortRepeats | Session::LongRepeats | Session::Pyramid) => true,
                _ => session == of_steps,
            };
            if hard.is_empty() || !agrees {
                return None;
            }
            Kind::HardRun(session.or(of_steps))
        }
    };
    if !adds_up(&blocks, seconds, distance) {
        return None;
    }
    workout(kind, blocks)
}

impl Side {
    /// Which hard session these words name. `None` if they name something else, or two.
    fn session(&self) -> Option<Option<Session>> {
        let mut terms = self.terms.clone();
        if terms.len() > 1 {
            terms.retain(|it| *it != Term::Hard);
        }
        match terms.as_slice() {
            [Term::Hard] => Some(None),
            [Term::Session(it)] => Some(Some(*it)),
            _ => None,
        }
    }
}

fn blocks(steps: &[&Body], title: Option<&Side>) -> Option<Vec<Block>> {
    let mut blocks: Vec<Block> = Vec::new();
    // The repeats just before, without a word yet about what is between them.
    let mut is_open = false;
    for body in steps {
        match body {
            Body::Repeats(repeats, first, then) => {
                let effort = match first.effort().ok()? {
                    Some(it) => it,
                    // "threshold: 3 x 8 min"
                    None => title?.effort().ok()?.filter(|it| it.is_hard())?,
                };
                let first = Step {
                    effort,
                    length: first.length()?,
                };
                let mut steps = Vec::from([first]);
                if let Some(then) = then {
                    let then = between(then)?;
                    let takes_turns =
                        effort.is_hard() || effort == Effort::Run && then.effort == Effort::Walk;
                    if !takes_turns {
                        return None;
                    }
                    steps.push(then);
                } else if !effort.is_hard() {
                    return None;
                }
                blocks.push(Block {
                    repeats: *repeats,
                    steps,
                });
                is_open = then.is_none();
            }
            Body::Plain(side) => {
                let is_between =
                    side.has(Term::Recovery) || side.has(Term::Rest) && side.terms.len() == 1;
                if is_between {
                    // "3 x 8 min threshold, 2 min recovery"
                    let last = blocks.last_mut().filter(|_| is_open)?;
                    last.steps.push(between(side)?);
                    is_open = false;
                    continue;
                }
                let effort = side.effort().ok()??;
                // "3 x 8 min threshold, 2 min easy": between the repeats, or after them?
                if is_open && !effort.is_hard() && effort != Effort::CoolDown {
                    return None;
                }
                // "threshold 45 min, 15 min easy, ..." may be how long all of it is.
                if blocks.is_empty() && effort.is_hard() && title.is_none() {
                    return None;
                }
                let step = Step {
                    effort,
                    length: side.length()?,
                };
                blocks.push(Block {
                    repeats: 1,
                    steps: Vec::from([step]),
                });
                is_open = false;
            }
            Body::Lift { .. } | Body::Short => return None,
        }
    }
    Some(blocks)
}

/// What comes between two repeats: easy, or walked.
fn between(side: &Side) -> Option<Step> {
    let known = [
        Term::Easy,
        Term::Recovery,
        Term::Rest,
        Term::Walk,
        Term::Run,
    ];
    if side.terms.is_empty() || side.terms == [Term::Run] || !side.is_only(&known) {
        return None;
    }
    let is_walk = side.has(Term::Walk);
    Some(Step {
        effort: if is_walk { Effort::Walk } else { Effort::Easy },
        length: side.length()?,
    })
}

/// Whether the steps come to what the text says about the whole run, with or without the last easy part. If they
/// can't be added up, the text stands as it is.
fn adds_up(blocks: &[Block], seconds: Option<u32>, distance: Option<Length>) -> bool {
    let sum = |value: fn(Length) -> Option<u32>| {
        let mut sum = 0_u64;
        for block in blocks {
            for step in &block.steps {
                sum += u64::from(value(step.length)?) * u64::from(block.repeats);
            }
        }
        let last = blocks.last().and_then(|it| match it.steps.as_slice() {
            [_, last] => value(last.length),
            _ => None,
        });
        Some((sum, sum - u64::from(last.unwrap_or(0))))
    };
    let fits = |said: Option<u32>, sum: Option<(u64, u64)>, slack: u64| {
        said.map(u64::from)
            .zip(sum)
            .is_none_or(|(said, (all, less))| {
                all.abs_diff(said) <= slack || less.abs_diff(said) <= slack
            })
    };
    let time = |it: Length| match it {
        Length::Seconds(it) => Some(it),
        _ => None,
    };
    // Miles were rounded down to a meter, each part on its own.
    fits(seconds, sum(time), 0)
        && fits(
            distance.and_then(Length::meters),
            sum(Length::meters),
            u64::from(MOST_REPEATS) * 2,
        )
}
