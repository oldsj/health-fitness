//! Words around the workouts. They never become a field. They can only say that something isn't meant the way it reads.
use alloc::format;
use alloc::vec::Vec;

use crate::lines::{is_total, names_week, weekday_named};
use crate::token::Token;
use crate::workout::{About, Session, Workout, pictures};

/// The words that a remark beside a workout may have, on top of the kind and the effort that the workout has itself.
/// Nothing that changes, repeats, cancels or makes conditional is in here, and no number, unit or day. As in the
/// workout, **one other word is enough** to leave the day open.
const HARMLESS: &str = "a able about aim all am an and are at base be because been best better big body breath breathe breathing \
    build builds calf calm calves can chat comfortable comfortably consistent control controlled conversation \
    conversational day drink during eat effort endurance enjoy even feel feeling feels feet felt fine fitness \
    food for form fresh from fuel full fully fun gentle gently get gets gives good great has have heart help \
    helps here hold how important in is it it's its keep keeping keeps knee knees leg legs let listen little \
    luck lungs main makes mind muscles my need needs nice notes of on one's our pace patient perfect plenty \
    purpose ready recover recovery relax relaxed shake should sleep smooth smoothly so soft start stay staying \
    strong stronger take talk talking that that's the them there they this time to trust very was way we well \
    were what which while why will with you you'll you're you've your yourself";

/// On top of those, in a sentence outside the days.
const GREETINGS: &str = "i week plan here's hi hello sure certainly thanks remember hydrated does look looks sound sounds";

/// "Let me know if you'd like changes!" is an offer and changes nothing.
const OFFERS: &[&str] = &[
    "let me know",
    "tell me",
    "want me to",
    "would you like",
    "do you want",
    "if you'd like",
    "happy to",
    "feel free",
];
/// What an offer may say on top.
const OFFERED: &str = "add adjust after any anything as ask change changes do feel free happy i if i'll know like me move or swap \
    tell things tweak want would you'd";

/// "I kept the runs easy." How the plan was made.
const MADE: &str = "chose kept made planned put";

const TOTALS: &str = "around distance h hours k km mi mile mileage miles min minutes overall roughly total totals volume weekly";

/// An order, a change, a condition or a stop. One of these opens the whole week, wherever it stands. What only
/// compares ("more", "less", "but", "when") isn't here, because nearly every reason for a plan has one of those. Such a
/// sentence is there to be read.
const OPENS: &str = "actually alternate alternative alternatively avoid bike cancel canceled cancelled change choose convert \
    correction cut decrease delay delete disregard don't dont double drop earlier either example except exchange \
    extend forget half halve halved if ignore increase instead kidding later lengthen make maybe mistake move \
    multiply never omit optional optionally or otherwise perhaps pick postpone raise reduce remove repeat \
    replace reverse scrap shift shorten skip stop substitute swap swim switch tomorrow treble triple turn twice \
    typo unless until wait without wrong";
const OPENS_TOGETHER: &[&str] = &[
    "hold off",
    "week off",
    "only one of",
    "one of these",
    "two times",
    "not for you",
    "no run",
    "no runs",
    "no running",
];

/// Whether the word is in one of the lists above, which have a space between two words.
fn has(list: &str, word: &str) -> bool {
    list.split(' ').any(|it| it == word)
}

/// What a sentence outside the days does. The same above, between and below them, and in the title of a week.
#[derive(Clone, Copy, PartialEq, Eq, Debug)]
pub(crate) enum Sense {
    /// Every word in it is known, and none says anything about the workouts.
    Nothing,
    /// The person has to read it. That can be anything, also in another language.
    ToRead,
    /// It may change the plan, so nothing of the week is used.
    Opens,
}

/// Each word by itself.
fn about(word: &str) -> Option<About> {
    Some(match word {
        "run" | "runs" | "running" | "jog" | "jogs" | "jogging" => About::Run,
        "ride" | "rides" | "riding" | "bike" | "bikes" | "biking" | "cycle" | "cycling"
        | "spin" => About::Ride,
        "walk" | "walks" | "walking" => About::Walk,
        "lift" | "lifts" | "lifting" | "strength" | "weights" | "gym" => About::Lift,
        "race" | "races" | "racing" => About::Race,
        "rest" | "rests" | "resting" | "off" => About::Rest,
        "easy" | "easier" | "easily" | "slow" | "slower" | "slowly" => About::Easy,
        "long" => About::Long,
        "hard" | "harder" | "fast" | "faster" | "speed" | "interval" | "intervals" | "repeats" => {
            About::Hard
        }
        "threshold" => About::Session(Session::Threshold),
        "steady" => About::Session(Session::Steady),
        "pyramid" => About::Session(Session::Pyramid),
        "quick" | "strides" | "sprint" | "sprints" => About::Session(Session::Quick),
        _ => return None,
    })
}

fn is_plain_mark(token: &Token) -> bool {
    matches!(
        token,
        Token::Dash
            | Token::Hyphen
            | Token::Mark('.' | ',' | '!' | '?' | ':' | ';' | '\'' | '(' | ')')
    )
}

/// Whether a remark beside these workouts changes nothing about them. A kind in it has to fit each of them: "Just the
/// lift is fine" beside a run and a lift takes one away.
pub(crate) fn is_harmless(all: &[Token], workouts: &[Workout]) -> bool {
    let fits = |about: About| workouts.iter().all(|it| about.agrees(it));
    // "A" may be the name of something.
    let is_name = matches!(all, [Token::Word(it)] if it == "a");
    !is_name
        && pictures(all).all(|about| workouts.iter().any(|it| about.agrees(it)))
        && all.iter().all(|token| match token {
            Token::Word(it) => about(it).map_or_else(|| has(HARMLESS, it), fits),
            Token::Picture(_) => true,
            it => is_plain_mark(it),
        })
}

/// Whether a remark beside one day is about more than that day: "Thursday is the same", "All of them on the bike".
pub(crate) fn is_about_others(all: &[Token]) -> bool {
    const ALL: &str = "all any both each every everything these those whole";
    let mut words = all.iter().filter_map(Token::word);
    names_week(all) || words.any(|it| has(ALL, it) || weekday_named(it).is_some())
}

impl Sense {
    /// `workouts` is what the weeks have that it can mean.
    pub(crate) fn of<'a>(all: &[Token], workouts: impl Iterator<Item = &'a Workout>) -> Sense {
        let words: Vec<&str> = all.iter().filter_map(Token::word).collect();
        let said = format!(" {} ", words.join(" "));
        let says = |it: &&str| said.contains(&format!(" {it} "));
        let is_offer = OFFERS.iter().any(|it| said.trim_start().starts_with(it));
        let is_offered = |it: &&str| is_offer && has(OFFERED, it);
        let opens = |it: &&str| has(OPENS, it) && !is_offered(it);
        if words.iter().any(opens) || OPENS_TOGETHER.iter().any(says) {
            return Sense::Opens;
        }
        let is_total = is_total(all);
        let is_made = matches!(words.as_slice(), ["i", made, ..] if has(MADE, made));
        let kinds: Vec<About> = words.iter().filter_map(|it| about(it)).collect();
        let is_known = |it: &&str| {
            has(HARMLESS, it)
                || has(GREETINGS, it)
                || is_offered(it)
                || is_total && has(TOTALS, it)
                || is_made && has(MADE, it)
        };
        let is_fine = all.iter().all(|token| match token {
            Token::Word(it) => about(it).is_some() || is_known(&it.as_str()),
            Token::Number(_) => is_total,
            it => is_plain_mark(it),
        });
        if is_fine && (kinds.is_empty() || (is_total || is_made) && are_in(&kinds, workouts)) {
            Sense::Nothing
        } else {
            Sense::ToRead
        }
    }
}

/// "I kept the runs easy": one sport, and all that the plan has of it is that way.
fn are_in<'a>(kinds: &[About], workouts: impl Iterator<Item = &'a Workout>) -> bool {
    let mut sports = kinds.iter().filter(|it| it.is_sport());
    let Some(sport) = sports.next() else {
        return false;
    };
    let mut of_it = workouts.filter(|it| sport.agrees(it)).peekable();
    sports.all(|it| it == sport)
        && of_it.peek().is_some()
        && of_it.all(|workout| kinds.iter().all(|it| it.agrees(workout)))
}
