//! Words around the workouts. They never become a field. They can only say that something isn't meant the way it reads.
use alloc::format;
use alloc::string::String;
use alloc::vec::Vec;

use crate::token::Token;
use crate::workout::{About, Session, Workout, pictures};

/// The words that a remark beside a workout may have, on top of the kind and the effort that the workout has itself.
/// Nothing that changes, repeats, cancels, allows or makes conditional is in here, and no number, unit, time or day. As in the
/// workout, **one other word is enough** to leave the day open.
const HARMLESS: &str = "a about am an and are at base because better body breath breathe breathing build builds calf calves \
    consistent control controlled effort endurance enjoy even feel feeling feels feet felt fine fitness for \
    form fresh from fun gives good great heart help helps here how important in is it it's its keep keeping \
    keeps knee knees leg legs let listen luck lungs main makes mind muscles my nice notes of on one's our pace \
    patient purpose recover recovery relax smooth smoothly so start stay staying that that's the them they \
    this to trust very we well which will with you you'll you're you've your yourself";

/// Whole sentences and titles outside the days that change nothing. **Only these, word for word:** anything else is for
/// the person to read.
const KNOWN: &[&str] = &[
    "hi",
    "hello",
    "sure",
    "certainly",
    "of course",
    "thanks",
    "here's a plan",
    "here's a plan for",
    "here's the plan",
    "here's the plan for",
    "here's your plan",
    "here's your plan for",
    "here's your week",
    "here is your plan",
    "here is your week",
    "your plan",
    "your plan for",
    "your week",
    "let me know if you'd like changes",
    "let me know if you'd like any changes",
    "let me know if you'd like to change anything",
    "let me know if you want changes",
    "let me know if you want to change anything",
    "let me know if you have any questions",
    "want me to adjust anything",
    "want me to change anything",
    "would you like any changes",
    "notes",
    "a few notes",
    "how does that look",
    "let me know how it goes",
    "does this look good",
    "does this look good to you",
    "does this work for you",
    "have a good week",
    "have a great week",
    "good luck",
    "enjoy",
    "enjoy your week",
    "you've got this",
    "hope this helps",
    "listen to your body",
    "stay hydrated and listen to your body",
    "remember to stay hydrated and listen to your body",
];

/// "Tell me if Thursday changes and I'll move things around" is an offer. It has to be read, and opens nothing.
const OFFERS: &[&str] = &[
    "let me know",
    "tell me",
    "want me to",
    "would you like",
    "do you want",
    "happy to",
];
const OFFERED: &str = "change if move or swap";

/// An order, a change, a condition or a stop. One of these opens days. What only compares ("more", "less", "but",
/// "when") isn't here, because nearly every reason for a plan has one of those, and the person reads it anyway.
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

/// Crossed out, or a sign that says stop.
const STOPS: &[&str] = &["❌", "✖", "⛔", "🚫", "🛑", "⏭", "~~"];

/// Whether the word is in one of the lists above, which have a space between two words.
fn has(list: &str, word: &str) -> bool {
    list.split(' ').any(|it| it == word)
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
        "easy" | "easier" | "easily" | "slow" | "slower" | "slowly" | "gentle" | "gently"
        | "relaxed" | "calm" | "soft" | "comfortable" | "comfortably" | "conversation"
        | "conversational" | "chat" | "talk" | "talking" => About::Easy,
        "long" => About::Long,
        "full" | "fully" | "strong" | "stronger" | "best" | "big" | "hard" | "harder" | "fast"
        | "faster" | "speed" | "interval" | "intervals" | "repeats" => About::Hard,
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

fn words(all: &[Token]) -> String {
    let words: Vec<&str> = all.iter().filter_map(Token::word).collect();
    words.join(" ")
}

/// Whether it is one of `KNOWN`, from its first word to its last.
pub(crate) fn is_known(all: &[Token]) -> bool {
    let said = words(all);
    all.iter()
        .all(|it| it.word().is_some() || is_plain_mark(it))
        && (said.is_empty() || KNOWN.contains(&said.as_str()))
}

/// Whether it may change the plan.
pub(crate) fn opens(text: &str, all: &[Token]) -> bool {
    let said = words(all);
    let is_offer = OFFERS.iter().any(|it| said.starts_with(it));
    let padded = format!(" {said} ");
    STOPS.iter().any(|it| text.contains(it))
        || OPENS_TOGETHER
            .iter()
            .any(|it| padded.contains(&format!(" {it} ")))
        || said
            .split(' ')
            .any(|it| has(OPENS, it) && !(is_offer && has(OFFERED, it)))
}
