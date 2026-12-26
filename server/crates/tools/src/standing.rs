//! Whether a pick still stands: was it made knowing everything that the person said since?
//!
//! `pickToOffer` in packages/Store answers that on a device, for what that device knows. Here nobody can ask a
//! device, so this goes by who said something last and when, and by what each device picked itself. Whatever isn't
//! sure doesn't stand. Only yes or no gets out of this file, because it looks at limits that may not be shared.
//!
//! What it rests on, in `Writer.raiseInputCounter`: when a device learns something from the person, its counter goes
//! to its clock in milliseconds, or to 1 more than any it has seen. A pick keeps the counter it was made with. So:
//!
//! - **What was said on the device of the pick** was known if the counter isn't below the time it was said.
//! - **What was said on the other device** can't be told from the counter. That goes up for anything, also while a stop
//!   sign is still on its way. So the other device's own last pick has to have known it, and this one can't allow more.
use crate::{
    day::{Day, Moment},
    open::{
        Key, Named,
        Open::{self, Cases, Fields, List, Word},
        Seen, Shared,
    },
    picks::Pick,
    read::Edit,
};
use records::json::{self, Value};
use std::collections::BTreeMap;

/// Everything that raises the counter: `Kind.isUserInput` in packages/Store.
pub(crate) const SAID: &[&str] = &[
    "answer",
    "day_feel",
    "goal",
    "hand_move",
    "pain_check",
    "pain_issue",
    "user_override",
    "visit",
];

/// How many days back the other device's words and picks are looked at. What it said before that has arrived.
pub(crate) const DAYS: i64 = 7;

/// When something was last said on each device. `None` is a time that can't be read, so no pick knew it.
pub(crate) struct Said {
    since: Option<Moment>,
    last: BTreeMap<Key, Option<Moment>>,
}

impl Said {
    pub fn since(since: Option<Moment>) -> Said {
        let last = BTreeMap::new();
        Said { since, last }
    }

    /// A record that both devices edited has the time and device of the later edit. What the other one said is
    /// inside, each answer and report with its own. Taking something back has no device there, but that only takes a
    /// limit away.
    pub fn hear(&mut self, edit: &Edit<'_>) {
        self.at(edit.device_id, Moment::parse(edit.edited_at));
        match edit.body.map(json::parse) {
            Some(Ok(body)) => self.inside(&body),
            Some(Err(_)) => self.at(edit.device_id, None),
            None => {}
        }
    }

    fn inside(&mut self, value: &Value) {
        match value {
            Value::Object(fields) => {
                if let Some(device) = value.get("device_id") {
                    let at = value.get("at").and_then(Value::as_text);
                    let device = device.as_text().unwrap_or_default();
                    self.at(device, at.and_then(Moment::parse));
                }
                fields.iter().for_each(|(_, inside)| self.inside(inside));
            }
            Value::List(items) => items.iter().for_each(|item| self.inside(item)),
            // Something may be in there.
            Value::TooDeep => self.at("", None),
            _ => {}
        }
    }

    fn at(&mut self, device: &str, at: Option<Moment>) {
        if at.is_some() && at < self.since {
            return;
        }
        let last = self.last.entry(Key::Text(device.into())).or_insert(at);
        *last = at.and_then(|at| last.map(|last| last.max(at)));
    }
}

/// The limits that a pick was made with.
#[derive(Default)]
pub(crate) struct Held {
    /// How bad each sore spot is, from 1. One that got better isn't here.
    spots: BTreeMap<Key, usize>,
    /// Ill or a warning sign: 2 while it is on, 1 on the easy day after. `UNSURE` if that can't be read.
    sick: usize,
    has_new_spot: bool,
}

/// More than any limit, so that nothing covers it.
const UNSURE: usize = 4;

const LIMITS: Open = Fields(&[(
    "output",
    Fields(&[
        (
            "pain",
            List(&Fields(&[("issueID", Open::Key), ("state", Word(STATES))])),
        ),
        (
            "rulesFired",
            List(&Fields(&[("reasons", List(&Cases(SICK)))])),
        ),
    ]),
)]);
/// From the mildest to the worst, as `PainState` in packages/Core has them.
const STATES: &[&str] = &["resolved", "managed", "watch", "worse", "stop"];
const SICK: Named = &[
    ("ill", Fields(&[])),
    ("emergency", Fields(&[])),
    ("easyDayAfterIll", Fields(&[])),
    ("easyDayAfterEmergency", Fields(&[])),
    ("soreSpotNotDescribed", Fields(&[])),
];

impl Held {
    /// From the body of a pick, whatever the person shares.
    pub fn read(body: &Value) -> Held {
        let everything = Shared {
            sleep_and_heart: true,
            pain_and_illness: true,
            weight_and_food: false,
        };
        let mut held = Held::default();
        let seen = LIMITS.see(body, everything);
        let Some(output) = seen.as_ref().and_then(|seen| seen.at("output")) else {
            held.sick = UNSURE;
            return held;
        };
        for spot in output.list("pain") {
            let state = spot.word("state");
            let state = STATES.iter().position(|name| Some(*name) == state);
            // A state that isn't known here counts as the worst.
            let state = state.unwrap_or(STATES.len());
            match spot.key("issueID") {
                _ if state == 0 => {}
                Some(issue) => drop(held.spots.insert(issue.clone(), state)),
                None => held.sick = UNSURE,
            }
        }
        let rules = output.list("rulesFired").iter();
        let reasons = rules.flat_map(|rule| rule.list("reasons"));
        for (reason, _) in reasons.filter_map(Seen::case) {
            match reason {
                "ill" | "emergency" => held.sick = held.sick.max(2),
                "soreSpotNotDescribed" => held.has_new_spot = true,
                _ => held.sick = held.sick.max(1),
            }
        }
        held
    }

    fn is_empty(&self) -> bool {
        self.spots.is_empty() && self.sick == 0 && !self.has_new_spot
    }

    /// Whether all limits of the other are here too, as strict or stricter. A day later, being ill can be over,
    /// and a new sore spot is described or gone.
    fn covers(&self, other: &Held, is_same_day: bool) -> bool {
        let mut spots = other.spots.iter();
        let spots = spots.all(|(issue, state)| self.spots.get(issue) >= Some(state));
        let later = if is_same_day { 0 } else { 1 };
        other.sick < UNSURE
            && spots
            && self.sick >= other.sick.saturating_sub(later)
            && (!is_same_day || self.has_new_spot || !other.has_new_spot)
    }
}

/// Whether a pick was made knowing all that was said, up to `today`.
pub(crate) fn stands(pick: &Pick, all: &[Pick], said: &Said, today: Day) -> bool {
    // With a limit on, a new day has rules of its own, such as for a check-in that is missing.
    if pick.day != today && !pick.held.is_empty() {
        return false;
    }
    said.last.iter().all(|(device, at)| {
        let Some(at) = *at else { return false };
        if *device == pick.device {
            return pick.knew(at);
        }
        let own = all.iter().filter(|own| own.device == *device);
        let own = own
            .filter(|own| own.day <= today)
            .max_by(|a, b| a.made.cmp(&b.made));
        own.is_some_and(|own| {
            let is_same_day = own.day == pick.day;
            own.knew(at)
                && pick.held.covers(&own.held, is_same_day)
                && (!is_same_day || allows_no_more(pick, own))
        })
    })
}

/// Whether each workout of a pick is in the other one too, as long or longer. What the person chose by hand is
/// theirs, and the limits were compared already.
fn allows_no_more(pick: &Pick, other: &Pick) -> bool {
    let others = other.today();
    pick.has("isByHand")
        || pick.today().iter().all(|workout| {
            let kind = workout.word("kind");
            let km = |workout: &Seen| workout.at("run").and_then(|run| run.number("km"));
            let is_light = |workout: &Seen| workout.flag("isLight") == Some(true);
            matches!(kind, Some("rest" | "walk"))
                || others.iter().any(|other| {
                    let is_longer = km(workout) > km(other).map(|km| km + 0.05);
                    other.word("kind") == kind
                        && !is_longer
                        && (is_light(workout) || !is_light(other))
                })
        })
}
