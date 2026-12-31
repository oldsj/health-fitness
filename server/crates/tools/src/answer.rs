//! An answer: small, with its units in the names, and with what is missing said out loud.
use crate::{day::Day, input::Period, read::Reader};
use serde_json::{Map, Value};

/// The most bytes of an answer.
pub const MAX_BYTES: usize = 6 * 1024;

/// A part of an answer. Its values are numbers, days, and words that our own code holds.
#[derive(Clone, Default, PartialEq)]
pub(crate) struct Part(Map<String, Value>);

impl Part {
    pub fn new() -> Part {
        Part::default()
    }

    pub fn set(&mut self, name: &'static str, value: impl Into<Said>) -> &mut Part {
        self.0.insert(name.into(), value.into().0);
        self
    }

    /// Leaves out what isn't known.
    pub fn maybe(&mut self, name: &'static str, value: Option<impl Into<Said>>) -> &mut Part {
        if let Some(value) = value {
            self.set(name, value);
        }
        self
    }

    /// Leaves out a list without anything in it.
    pub fn some(&mut self, name: &'static str, list: Vec<Part>) -> &mut Part {
        self.maybe(name, (!list.is_empty()).then_some(list))
    }

    /// Leaves out a count of none.
    pub fn count(&mut self, name: &'static str, count: usize) -> &mut Part {
        self.maybe(name, (count > 0).then_some(count))
    }

    pub fn period(&mut self, period: Period) -> &mut Part {
        self.set("from", period.from).set("to", period.to)
    }

    /// A list of which only as much is said as fits into this many bytes, and how many had to go.
    pub fn some_of(
        &mut self,
        name: &'static str,
        left_out: &'static str,
        mut list: Vec<Part>,
        bytes: usize,
    ) -> &mut Part {
        let all = list.len();
        let mut size = 0;
        list.retain(|part| {
            size += Value::Object(part.0.clone()).to_string().len();
            size <= bytes
        });
        let more = all - list.len();
        self.some(name, list).count(left_out, more)
    }

    pub fn is_empty(&self) -> bool {
        self.0.is_empty()
    }
}

/// A value of an answer. There is no way to make one from a text that isn't ours.
pub(crate) struct Said(Value);

impl From<&'static str> for Said {
    fn from(word: &'static str) -> Said {
        Said(word.into())
    }
}
impl From<Day> for Said {
    fn from(day: Day) -> Said {
        Said(day.text().into())
    }
}
impl From<bool> for Said {
    fn from(flag: bool) -> Said {
        Said(flag.into())
    }
}
impl From<usize> for Said {
    fn from(count: usize) -> Said {
        Said(count.into())
    }
}
impl From<i64> for Said {
    fn from(count: i64) -> Said {
        Said(count.into())
    }
}
impl Said {
    /// `own exercise 2`
    pub fn numbered(name: &'static str, number: usize) -> Said {
        Said(format!("{name} {number}").into())
    }

    /// `3f9a2c41`, which says only whether two things are the same.
    pub fn mark(mark: u32) -> Said {
        Said(format!("{mark:08x}").into())
    }
}
impl From<Part> for Said {
    fn from(part: Part) -> Said {
        Said(Value::Object(part.0))
    }
}
impl<T: Into<Said>> From<Vec<T>> for Said {
    fn from(list: Vec<T>) -> Said {
        Said(Value::Array(
            list.into_iter().map(|item| item.into().0).collect(),
        ))
    }
}

/// With at most two decimals, and none that say nothing.
impl From<f64> for Said {
    fn from(number: f64) -> Said {
        let number = (number * 100.0).round() / 100.0;
        if number.fract() == 0.0 && number.abs() < 1e15 {
            Said((number as i64).into())
        } else {
            Said(number.into())
        }
    }
}

/// `42:05`, or `1:42:05`.
pub(crate) struct Time {
    pub seconds: f64,
}
impl From<Time> for Said {
    fn from(time: Time) -> Said {
        let all = time.seconds.round() as i64;
        let (hours, minutes, seconds) = (all / 3600, all / 60 % 60, all % 60);
        Said(if hours > 0 {
            format!("{hours}:{minutes:02}:{seconds:02}").into()
        } else {
            format!("{minutes}:{seconds:02}").into()
        })
    }
}

/// How many cases something rests on: `3 runs`.
pub(crate) struct Cases {
    pub count: usize,
    pub one: &'static str,
    pub more: &'static str,
}
impl From<Cases> for Said {
    fn from(cases: Cases) -> Said {
        let name = if cases.count == 1 {
            cases.one
        } else {
            cases.more
        };
        Said(format!("{} {name}", cases.count).into())
    }
}

/// The unit that the person uses for distances.
#[derive(Clone, Copy)]
pub(crate) struct Units {
    is_miles: bool,
}

const KM_IN_A_MILE: f64 = 1.609344;

impl Units {
    pub fn read(reader: &Reader<'_>) -> Units {
        let profile = reader.all("profile");
        let unit = profile
            .iter()
            .find_map(|found| found.body.word("distance_unit"));
        Units {
            is_miles: unit == Some("mi"),
        }
    }

    pub fn distance(self, km: f64) -> f64 {
        if self.is_miles { km / KM_IN_A_MILE } else { km }
    }

    /// Back from the person's unit.
    pub fn km(self, distance: f64) -> f64 {
        if self.is_miles {
            distance * KM_IN_A_MILE
        } else {
            distance
        }
    }

    /// Of two names, the one for this unit.
    pub fn name(self, km: &'static str, mi: &'static str) -> &'static str {
        if self.is_miles { mi } else { km }
    }

    pub fn put(self, part: &mut Part, km: Option<f64>) {
        let distance = km.map(|km| self.distance(km));
        part.maybe(self.name("distance_km", "distance_mi"), distance);
    }

    /// Minutes and seconds for one km or mile.
    pub fn put_pace(self, part: &mut Part, seconds: f64, km: Option<f64>) {
        let pace = km.filter(|km| *km > 0.0).map(|km| Time {
            seconds: seconds / self.distance(km),
        });
        part.maybe(self.name("pace_per_km", "pace_per_mi"), pace);
    }
}

/// An average that says what it rests on.
#[derive(Clone, Copy, Default)]
pub(crate) struct Average {
    sum: f64,
    pub known: usize,
    pub missing: usize,
}

impl Average {
    pub fn of(values: impl IntoIterator<Item = Option<f64>>) -> Average {
        let mut average = Average::default();
        for value in values {
            match value {
                Some(value) => {
                    average.sum += value;
                    average.known += 1;
                }
                None => average.missing += 1,
            }
        }
        average
    }

    /// The same in another unit.
    pub fn map(mut self, to: impl Fn(f64) -> f64) -> Average {
        self.sum = to(self.sum);
        self
    }

    pub fn value(self) -> Option<f64> {
        (self.known > 0).then(|| self.sum / self.known as f64)
    }
}

/// What a tool found.
pub(crate) struct Answer {
    pub head: Part,
    /// The longest list, the most important first, so that the end can go.
    pub list: Option<(&'static str, Vec<Part>)>,
    /// How many were cut from the list already.
    pub left_out: usize,
}

impl Answer {
    pub fn new(head: Part) -> Answer {
        Answer {
            head,
            list: None,
            left_out: 0,
        }
    }

    /// With a list of at most this many.
    pub fn list(mut self, name: &'static str, mut list: Vec<Part>, most: usize) -> Answer {
        self.left_out = list.len().saturating_sub(most);
        list.truncate(most);
        self.list = Some((name, list));
        self
    }

    /// As JSON of at most `MAX_BYTES`. What had to go from the end of the list is counted.
    pub fn fit(self) -> Value {
        let Answer {
            head,
            mut list,
            mut left_out,
        } = self;
        loop {
            let mut whole = head.clone();
            if let Some((name, list)) = &list {
                whole.set(name, list.clone());
                whole.count("left_out", left_out);
            }
            let whole = Value::Object(whole.0);
            if whole.to_string().len() <= MAX_BYTES {
                return whole;
            }
            match &mut list {
                Some((_, list)) if !list.is_empty() => list.truncate(list.len() - 1),
                _ => {
                    let mut short = Part::new();
                    short.set("answer", "too long: ask about less");
                    return Value::Object(short.0);
                }
            }
            left_out += 1;
        }
    }
}
