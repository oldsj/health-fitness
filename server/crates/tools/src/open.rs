//! What a tool gets to see of a record. The list itself is in `listed.rs`.
//!
//! A tool never holds a record. It holds what is left of it here, and that has no text of the record in it: a
//! word is one of ours, and an ID or a typed name can only be compared. So a tool can't pass on what nobody listed.
use crate::day::{Day, Moment};
use records::json::Value;
use std::cmp::Ordering;

/// What the person can share or keep to themselves, each with a switch of its own.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Group {
    /// Nights, heart rates and the recovery score.
    SleepAndHeart,
    /// Sore spots, check-ins, visits, being ill and warning signs.
    PainAndIllness,
    /// Weight, food and the daily log. No such record exists yet. The switch is ready for them.
    WeightAndFood,
}

impl Group {
    pub const ALL: [Group; 3] = [
        Group::SleepAndHeart,
        Group::PainAndIllness,
        Group::WeightAndFood,
    ];

    /// The ones that the page has a switch for. Weight and food comes with its data and a new list.
    pub const ON_THE_PAGE: [Group; 2] = [Group::SleepAndHeart, Group::PainAndIllness];

    pub fn name(self) -> &'static str {
        match self {
            Group::SleepAndHeart => "sleep_and_heart",
            Group::PainAndIllness => "pain_and_illness",
            Group::WeightAndFood => "weight_and_food",
        }
    }
}

/// Which groups are open. None, unless somebody says so.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub struct Shared {
    pub sleep_and_heart: bool,
    pub pain_and_illness: bool,
    pub weight_and_food: bool,
}

impl Shared {
    /// From the names of the groups. One that nobody knows opens nothing.
    pub fn of<'a>(names: impl IntoIterator<Item = &'a str>) -> Shared {
        let mut shared = Shared::default();
        for name in names {
            shared.sleep_and_heart |= name == Group::SleepAndHeart.name();
            shared.pain_and_illness |= name == Group::PainAndIllness.name();
            shared.weight_and_food |= name == Group::WeightAndFood.name();
        }
        shared
    }

    pub fn has(self, group: Group) -> bool {
        match group {
            Group::SleepAndHeart => self.sleep_and_heart,
            Group::PainAndIllness => self.pain_and_illness,
            Group::WeightAndFood => self.weight_and_food,
        }
    }
}

/// What may be seen of a value. Whatever doesn't fit is closed.
pub(crate) enum Open {
    /// Closed, on purpose.
    Never,
    /// To put records together and in order. It can't be said.
    Key,
    /// The same, for a time.
    Moment,
    /// A name that somebody typed. It can only be compared with one that the person asks about.
    Typed,
    Day,
    Number,
    Flag,
    /// One of these words. Any other is closed.
    Word(&'static [&'static str]),
    Fields(Named),
    /// Items that are closed are counted.
    List(&'static Open),
    /// An object with one field, named after what it is. That is how Swift writes a choice.
    Cases(Named),
    /// An object with a field that says what the others mean.
    Tagged(&'static str, Named),
    /// The first of these that fits.
    Either(&'static [Open]),
    /// Only if the person shares the group.
    With(Group, &'static Open),
}

/// By name. A field that isn't here is closed.
pub(crate) type Named = &'static [(&'static str, Open)];

/// What is left of a value.
#[derive(Debug)]
pub(crate) enum Seen {
    Key(Key),
    Moment(Moment),
    Typed(Typed),
    Day(Day),
    Number(f64),
    Flag(bool),
    Word(&'static str),
    Fields(Vec<(&'static str, Seen)>),
    List(List),
    Case(&'static str, Box<Seen>),
}

#[derive(Debug)]
pub(crate) struct List {
    pub items: Vec<Seen>,
    /// How many there were that can't be seen.
    pub closed: usize,
}

impl Open {
    pub fn see(&self, value: &Value, shared: Shared) -> Option<Seen> {
        Some(match self {
            Open::Never => return None,
            Open::Key => Seen::Key(Key::new(value)?),
            Open::Moment => Seen::Moment(Moment::parse(value.as_text()?)?),
            Open::Typed => Seen::Typed(Typed(value.as_text()?.into())),
            Open::Day => Seen::Day(Day::parse(value.as_text()?)?),
            Open::Number => match value {
                Value::Number(number) if number.is_finite() => Seen::Number(*number),
                _ => return None,
            },
            Open::Flag => match value {
                Value::Bool(flag) => Seen::Flag(*flag),
                _ => return None,
            },
            Open::Word(words) => {
                let text = value.as_text()?;
                Seen::Word(words.iter().find(|word| **word == text)?)
            }
            Open::Fields(fields) => match value {
                Value::Object(_) => Seen::Fields(see_fields(fields, value, shared)),
                _ => return None,
            },
            Open::List(open) => {
                let Value::List(all) = value else { return None };
                let items: Vec<_> = all
                    .iter()
                    .filter_map(|item| open.see(item, shared))
                    .collect();
                let closed = all.len() - items.len();
                Seen::List(List { items, closed })
            }
            Open::Cases(cases) => {
                let mut cases = cases.iter();
                cases.find_map(|(name, open)| {
                    let inside = open.see(value.get(name)?, shared)?;
                    Some(Seen::Case(name, Box::new(inside)))
                })?
            }
            Open::Tagged(tag, cases) => {
                let is = value.get(tag)?.as_text()?;
                let (name, open) = cases.iter().find(|(name, _)| *name == is)?;
                Seen::Case(name, Box::new(open.see(value, shared)?))
            }
            Open::Either(all) => return all.iter().find_map(|open| open.see(value, shared)),
            Open::With(group, open) if shared.has(*group) => return open.see(value, shared),
            Open::With(..) => return None,
        })
    }
}

fn see_fields(fields: Named, value: &Value, shared: Shared) -> Vec<(&'static str, Seen)> {
    let seen = fields.iter().filter_map(|(name, open)| {
        let seen = open.see(value.get(name)?, shared)?;
        Some((*name, seen))
    });
    seen.collect()
}

/// Reading a field that isn't there, or that is closed, gives `None`.
impl Seen {
    pub fn at(&self, name: &str) -> Option<&Seen> {
        match self {
            Seen::Fields(fields) => fields
                .iter()
                .find(|(field, _)| *field == name)
                .map(|(_, seen)| seen),
            Seen::Case(case, inside) if *case == name => Some(inside),
            _ => None,
        }
    }

    pub fn take(self, name: &str) -> Option<Seen> {
        match self {
            Seen::Fields(fields) => {
                let mut fields = fields.into_iter();
                fields
                    .find(|(field, _)| *field == name)
                    .map(|(_, seen)| seen)
            }
            _ => None,
        }
    }

    pub fn key(&self, name: &str) -> Option<&Key> {
        match self.at(name)? {
            Seen::Key(key) => Some(key),
            _ => None,
        }
    }

    pub fn moment(&self, name: &str) -> Option<Moment> {
        match self.at(name)? {
            Seen::Moment(moment) => Some(*moment),
            _ => None,
        }
    }

    pub fn typed(&self, name: &str) -> Option<&Typed> {
        match self.at(name)? {
            Seen::Typed(typed) => Some(typed),
            _ => None,
        }
    }

    pub fn day(&self, name: &str) -> Option<Day> {
        match self.at(name)? {
            Seen::Day(day) => Some(*day),
            _ => None,
        }
    }

    pub fn number(&self, name: &str) -> Option<f64> {
        match self.at(name)? {
            Seen::Number(number) => Some(*number),
            _ => None,
        }
    }

    pub fn flag(&self, name: &str) -> Option<bool> {
        match self.at(name)? {
            Seen::Flag(flag) => Some(*flag),
            _ => None,
        }
    }

    pub fn word(&self, name: &str) -> Option<&'static str> {
        match self.at(name)? {
            Seen::Word(word) => Some(word),
            _ => None,
        }
    }

    pub fn list(&self, name: &str) -> &[Seen] {
        match self.at(name) {
            Some(Seen::List(list)) => &list.items,
            _ => &[],
        }
    }

    /// How many items of a list can't be seen.
    pub fn closed_in(&self, name: &str) -> usize {
        match self.at(name) {
            Some(Seen::List(list)) => list.closed,
            _ => 0,
        }
    }

    pub fn as_word(&self) -> Option<&'static str> {
        match self {
            Seen::Word(word) => Some(word),
            _ => None,
        }
    }

    pub fn as_key(&self) -> Option<&Key> {
        match self {
            Seen::Key(key) => Some(key),
            _ => None,
        }
    }

    pub fn case(&self) -> Option<(&'static str, &Seen)> {
        match self {
            Seen::Case(name, inside) => Some((name, inside)),
            _ => None,
        }
    }
}

/// An ID, or something else to compare and sort by.
#[derive(Clone, Debug, PartialEq, Eq, PartialOrd, Ord)]
pub(crate) enum Key {
    Flag(bool),
    Number(Whole),
    Text(String),
}

/// A number that can be sorted by.
#[derive(Clone, Copy, Debug)]
pub(crate) struct Whole(f64);

impl Ord for Whole {
    fn cmp(&self, other: &Whole) -> Ordering {
        self.0.total_cmp(&other.0)
    }
}
impl PartialOrd for Whole {
    fn partial_cmp(&self, other: &Whole) -> Option<Ordering> {
        Some(self.cmp(other))
    }
}
impl PartialEq for Whole {
    fn eq(&self, other: &Whole) -> bool {
        self.cmp(other) == Ordering::Equal
    }
}
impl Eq for Whole {}

impl Key {
    fn new(value: &Value) -> Option<Key> {
        match value {
            Value::Bool(flag) => Some(Key::Flag(*flag)),
            Value::Number(number) => Some(Key::Number(Whole(*number))),
            Value::Text(text) => Some(Key::Text(text.clone()?)),
            _ => None,
        }
    }

    /// A counter of the app, which goes by the clock.
    pub fn as_counter(&self) -> Option<Moment> {
        match self {
            Key::Number(number) => Some(Moment::from_counter(number.0)),
            _ => None,
        }
    }

    pub fn as_moment(&self) -> Option<Moment> {
        match self {
            Key::Text(text) => Moment::parse(text),
            _ => None,
        }
    }

    /// Its text, for a record that stays with the person. It has no way into an answer.
    pub fn to_save(&self) -> Option<&str> {
        match self {
            Key::Text(text) => Some(text),
            _ => None,
        }
    }

    pub fn saved(text: &str) -> Key {
        Key::Text(text.into())
    }

    /// Whether it is this ID, which is one of ours.
    pub fn is(&self, id: &str) -> bool {
        matches!(self, Key::Text(text) if text == id)
    }
}

/// What somebody typed. Its text stays in here.
#[derive(Clone, Debug)]
pub(crate) struct Typed(String);

impl Typed {
    pub fn is(&self, text: &str) -> bool {
        self.0.trim().to_lowercase() == text.trim().to_lowercase()
    }
}
