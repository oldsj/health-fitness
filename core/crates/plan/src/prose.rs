//! Words around the workouts. They never become a field, but they can say that a line isn't meant the way it reads:
//! "Do it on the bike." So they can open a day, and never anything else.
use alloc::vec::Vec;

use crate::lines::weekday_named;
use crate::token::Token;
use crate::workout::{About, Length, Workout, lengths, pictures, unit_at};

/// The words that a remark beside a workout may have, on top of the kind and the effort that the workout has itself.
/// Nothing that changes, repeats, cancels or makes conditional is in here, and no number, unit or day. As in the
/// workout, **one other word is enough** to leave the day open.
const HARMLESS: &[&str] = &[
    "a",
    "able",
    "about",
    "after",
    "aim",
    "all",
    "am",
    "an",
    "and",
    "are",
    "as",
    "at",
    "back",
    "base",
    "be",
    "because",
    "been",
    "before",
    "best",
    "better",
    "big",
    "body",
    "breath",
    "breathe",
    "breathing",
    "build",
    "builds",
    "calf",
    "calm",
    "calves",
    "can",
    "chat",
    "comfortable",
    "comfortably",
    "consistent",
    "control",
    "controlled",
    "conversation",
    "conversational",
    "day",
    "drink",
    "effort",
    "during",
    "eat",
    "endurance",
    "enjoy",
    "enough",
    "even",
    "feel",
    "feeling",
    "feels",
    "feet",
    "felt",
    "fine",
    "fitness",
    "food",
    "for",
    "form",
    "fresh",
    "from",
    "fuel",
    "full",
    "fully",
    "fun",
    "gentle",
    "gently",
    "get",
    "gets",
    "gives",
    "good",
    "great",
    "has",
    "have",
    "heart",
    "help",
    "helps",
    "here",
    "hold",
    "how",
    "important",
    "in",
    "is",
    "it",
    "its",
    "it's",
    "just",
    "keep",
    "keeping",
    "keeps",
    "knee",
    "knees",
    "leg",
    "legs",
    "light",
    "lightly",
    "listen",
    "little",
    "luck",
    "lungs",
    "main",
    "makes",
    "mind",
    "muscles",
    "my",
    "need",
    "needs",
    "nice",
    "notes",
    "of",
    "on",
    "one's",
    "our",
    "pace",
    "patient",
    "perfect",
    "plenty",
    "purpose",
    "ready",
    "recover",
    "recovery",
    "relax",
    "relaxed",
    "shake",
    "should",
    "sleep",
    "smooth",
    "smoothly",
    "so",
    "soft",
    "stay",
    "staying",
    "strong",
    "stronger",
    "take",
    "talk",
    "talking",
    "that",
    "that's",
    "the",
    "them",
    "there",
    "they",
    "this",
    "time",
    "to",
    "trust",
    "very",
    "was",
    "water",
    "way",
    "we",
    "week",
    "well",
    "were",
    "what",
    "which",
    "while",
    "why",
    "will",
    "with",
    "you",
    "you'll",
    "you're",
    "you've",
    "your",
    "yourself",
];

/// What a sentence says about the plan around it.
#[derive(Clone, PartialEq, Debug, Default)]
pub(crate) struct Sense {
    pub weekdays: Vec<u8>,
    kinds: Vec<About>,
    /// "on the bike", "on the treadmill"
    places: Vec<About>,
    lengths: Vec<Length>,
    /// "all of these", "every run", "only"
    is_about_all: bool,
    /// "Swap", "double": an order, wherever it stands.
    is_order: bool,
    /// "If", "not", "shorter": these only count after the plan. Before it they say how it was made.
    may_change: bool,
    has_condition: bool,
    /// "in miles"
    names_unit: bool,
    /// How far or how long all of it is.
    is_total: bool,
    /// A title, and not a sentence.
    is_title: bool,
}

const ALL: &[&str] = &[
    "all",
    "always",
    "any",
    "anything",
    "both",
    "daily",
    "each",
    "entire",
    "every",
    "everyday",
    "everything",
    "only",
    "these",
    "those",
    "throughout",
    "whole",
];

const ORDERS: &[&str] = &[
    "cancel",
    "convert",
    "correction",
    "delete",
    "disregard",
    "double",
    "drop",
    "except",
    "exchange",
    "extend",
    "forget",
    "halve",
    "ignore",
    "lengthen",
    "multiply",
    "omit",
    "postpone",
    "reduce",
    "remove",
    "repeat",
    "replace",
    "reverse",
    "scrap",
    "shift",
    "shorten",
    "skip",
    "substitute",
    "swap",
    "switch",
    "treble",
    "triple",
    "twice",
];

const MAY_CHANGE: &[&str] = &[
    "actually",
    "add",
    "again",
    "alternate",
    "alternative",
    "alternatively",
    "another",
    "avoid",
    "but",
    "change",
    "cut",
    "decrease",
    "delay",
    "don't",
    "dont",
    "either",
    "else",
    "extra",
    "fewer",
    "half",
    "if",
    "increase",
    "instead",
    "kidding",
    "later",
    "less",
    "longer",
    "lower",
    "make",
    "maybe",
    "mistake",
    "more",
    "move",
    "never",
    "no",
    "none",
    "not",
    "nothing",
    "optional",
    "optionally",
    "or",
    "otherwise",
    "perhaps",
    "raise",
    "rather",
    "shorter",
    "stop",
    "tomorrow",
    "turn",
    "typo",
    "unless",
    "until",
    "when",
    "without",
    "wrong",
];

/// Also before the plan: "Don't do this week if your shin hurts."
const CONDITIONS: &[&str] = &[
    "don't",
    "dont",
    "example",
    "if",
    "maybe",
    "optional",
    "optionally",
    "otherwise",
    "perhaps",
    "unless",
];

const TOTALS: &[&str] = &[
    "altogether",
    "overall",
    "total",
    "totals",
    "volume",
    "weekly",
];

/// "Let me know if you'd like changes!" is an offer and changes nothing.
const OFFERS: &[&[&str]] = &[
    &["let", "me", "know"],
    &["want", "me", "to"],
    &["would", "you", "like"],
    &["do", "you", "want"],
    &["if", "you'd", "like"],
    &["shall", "i"],
    &["should", "i"],
    &["feel", "free"],
];

/// Each word by itself. Of these only the kinds and efforts of its own workout may be in a remark.
fn about(word: &str) -> Option<About> {
    Some(match word {
        "run" | "runs" | "running" | "jog" | "jogs" | "jogging" => About::Run,
        "ride" | "rides" | "riding" | "bike" | "bikes" | "biking" | "bicycle" | "cycle"
        | "cycling" | "spin" | "spinning" => About::Ride,
        "walk" | "walks" | "walking" | "hike" | "hikes" | "hiking" => About::Walk,
        "lift" | "lifts" | "lifting" | "strength" | "weights" | "gym" => About::Lift,
        "race" | "races" | "racing" => About::Race,
        "rest" | "rests" | "resting" | "off" => About::Rest,
        "swim" | "swims" | "swimming" | "pool" | "row" | "rowing" | "rower" | "elliptical"
        | "treadmill" | "yoga" | "pilates" | "trail" | "trails" | "hill" | "hills" | "hilly"
        | "ski" | "skiing" | "cross" | "core" | "climbing" | "stairs" | "track" => About::Other,
        "easy" | "easier" | "easily" | "slow" | "slower" | "slowly" => About::Easy,
        "long" => About::Long,
        "hard" | "harder" | "fast" | "faster" | "speed" | "interval" | "intervals" | "repeats"
        | "sprint" | "sprints" | "tempo" | "fartlek" | "threshold" | "steady" | "quick"
        | "pyramid" | "strides" => About::Hard,
        _ => return None,
    })
}

const NUMBERS: &[&str] = &[
    "one", "two", "three", "four", "five", "six", "seven", "eight", "nine", "ten", "eleven",
    "twelve", "fifteen", "twenty", "thirty", "forty", "fifty", "sixty", "ninety", "hundred",
];

fn has(list: &[&str], word: &str) -> bool {
    list.contains(&word)
}

/// Whether a remark beside these workouts changes nothing about them.
pub(crate) fn is_harmless(all: &[Token], workouts: &[Workout]) -> bool {
    pictures(all).all(|it| it.agrees(workouts))
        && all.iter().all(|token| match token {
            Token::Word(it) => {
                about(it).map_or_else(|| has(HARMLESS, it), |about| about.agrees(workouts))
            }
            Token::Picture(_) | Token::Dash | Token::Hyphen => true,
            Token::Mark(it) => matches!(it, '.' | ',' | '!' | '?' | ':' | ';' | '\'' | '(' | ')'),
            _ => false,
        })
}

impl Sense {
    pub(crate) fn of(all: &[Token], is_title: bool) -> Sense {
        let words: Vec<&str> = all.iter().filter_map(Token::word).collect();
        let is_offer = OFFERS.iter().any(|it| words.starts_with(it));
        let mut sense = Sense {
            lengths: lengths(all),
            is_title,
            ..Sense::default()
        };
        for (index, token) in all.iter().enumerate() {
            let Some(word) = token.word() else { continue };
            let before = |back: usize| index.checked_sub(back).and_then(|it| all.get(it)?.word());
            if let Some(day) = weekday_named(word) {
                sense.weekdays.push(day);
            }
            let after = all.get(index + 1).and_then(Token::word);
            // "And kept the rest easy" is about the other days.
            let is_remainder = word == "rest"
                && (before(1) == Some("the") && !matches!(after, Some("day" | "days"))
                    || after == Some("of"));
            sense.is_about_all |= is_remainder && matches!(after, Some("are" | "is" | "of"));
            if let Some(about) = about(word).filter(|_| !is_remainder) {
                sense.kinds.push(about);
                if before(1) == Some("on") || before(2) == Some("on") || before(1) == Some("by") {
                    sense.places.push(about);
                }
            }
            sense.is_about_all |= has(ALL, word);
            sense.is_order |= !is_offer && has(ORDERS, word);
            sense.may_change |= !is_offer && has(MAY_CHANGE, word);
            sense.has_condition |= !is_offer && has(CONDITIONS, word);
            sense.is_total |= has(TOTALS, word);
            sense.names_unit |= unit_at(all, index)
                && matches!(
                    before(1),
                    Some("in" | "are" | "is" | "as" | "to" | "mean" | "means")
                );
        }
        // "ten kilometers"
        sense.may_change |= words.iter().any(|it| has(NUMBERS, it))
            && (0..all.len()).any(|index| unit_at(all, index));
        sense
    }

    /// Whether it can open anything, so that the rest isn't kept.
    pub(crate) fn says_something(&self) -> bool {
        *self
            != Sense {
                is_title: self.is_title,
                is_total: self.is_total,
                ..Sense::default()
            }
    }

    /// Before the plan it says why it is that way: "I kept Tuesday easy, with the long run on Sunday." So a day that it
    /// names stays, if the words agree with it. `named` is what the days that it names hold.
    pub(crate) fn opens_below(
        &self,
        weekday: Option<u8>,
        workouts: &[Workout],
        named: &[&[Workout]],
    ) -> bool {
        if (self.is_order || self.has_condition) && self.weekdays.is_empty() || self.names_unit {
            return true;
        }
        let is_named = weekday.is_some_and(|it| self.weekdays.contains(&it));
        if is_named {
            let is_one = |about: &About| named.iter().any(|it| about.agrees(it));
            let is_length =
                |it: &Length| named.iter().any(|all| all.iter().any(|one| one.has(*it)));
            return self.is_order
                || self.may_change
                || self.has_condition
                || !self.kinds.iter().all(is_one)
                || !self.kinds.is_empty() && !self.kinds.iter().any(|it| it.agrees(workouts))
                || !self.lengths.iter().all(is_length);
        }
        self.is_about_all && !self.is_total && !self.lengths.is_empty() || self.conflicts(workouts)
    }

    /// Below the plan it may correct it. `around` is what all the days that it can mean hold.
    pub(crate) fn opens_above(
        &self,
        weekday: Option<u8>,
        workouts: &[Workout],
        around: &[&[Workout]],
    ) -> bool {
        if weekday.is_some_and(|it| self.weekdays.contains(&it)) {
            return true;
        }
        if !self.weekdays.is_empty() {
            // "Do both on Saturday."
            return self.is_about_all;
        }
        let is_missing = |about: &About| {
            matches!(
                about,
                About::Ride | About::Walk | About::Lift | About::Other
            ) && !around.iter().any(|it| about.agrees(it))
        };
        self.is_order
            || self.may_change
            || self.has_condition
            || self.names_unit
            || !self.is_total && !self.lengths.is_empty()
            || self.kinds.iter().any(is_missing)
            || self.conflicts(workouts)
    }

    /// "Do the long run on Saturday", and the plan has no Saturday. So which day is it instead of?
    pub(crate) fn moves_to(&self, is_there: impl Fn(u8) -> bool) -> bool {
        let is_rest = !self.may_change && !self.is_order && self.kinds == [About::Rest];
        !is_rest && !self.weekdays.iter().all(|it| is_there(*it))
    }

    /// What stands beside one day opens the others only if it names them, or speaks of all of them.
    pub(crate) fn opens_beside(
        &self,
        weekday: Option<u8>,
        workouts: &[Workout],
        around: &[&[Workout]],
    ) -> bool {
        (self.is_about_all || !self.weekdays.is_empty())
            && self.opens_above(weekday, workouts, around)
    }

    /// "All of these are on the bike", above a run.
    fn conflicts(&self, workouts: &[Workout]) -> bool {
        if About::Rest.agrees(workouts) {
            return self.is_about_all && self.kinds.iter().any(|it| it.is_sport());
        }
        if self
            .places
            .iter()
            .any(|it| it.is_sport() && !it.agrees(workouts))
        {
            return true;
        }
        if !self.is_about_all && !self.is_title {
            return false;
        }
        // "Running and lifting" above a plan names what is in it. "All runs on the bike" doesn't.
        let is_known = |it: &Workout| {
            let one = core::slice::from_ref(it);
            let mut sports = self.kinds.iter().filter(|it| it.is_sport());
            sports.any(|about| about.agrees(one))
                || self.kinds.contains(&About::Run) && !self.is_about_all && About::Run.agrees(one)
        };
        let has_sport = self.kinds.iter().any(|it| it.is_sport());
        let is_other_sport = has_sport && !workouts.iter().all(is_known);
        let is_other_rest = self.is_about_all && self.kinds.contains(&About::Rest);
        let is_other_effort = workouts.iter().any(|it| {
            let one = core::slice::from_ref(it);
            let efforts = [About::Easy, About::Long, About::Hard];
            (About::Run.agrees(one) || About::Ride.agrees(one))
                && self
                    .kinds
                    .iter()
                    .any(|about| efforts.contains(about) && !about.agrees(one))
        });
        is_other_sport || is_other_rest || self.is_about_all && is_other_effort
    }
}
