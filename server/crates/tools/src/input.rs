//! What a tool takes. The schema that Claude reads and the check of what it sends come from the same list.
use crate::day::Day;
use serde_json::{Map, Value, json};

/// What was sent isn't what the tool takes. The text is ours, to do better the next time, and quotes nothing.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Wrong(pub &'static str);

pub(crate) struct Field {
    pub name: &'static str,
    /// What it means, for Claude. Also what it is told when the value is wrong.
    pub about: &'static str,
    pub takes: Takes,
    pub is_needed: bool,
}

pub(crate) enum Takes {
    Day,
    Word(&'static [&'static str]),
    /// From and to.
    Whole(i64, i64),
    /// More than 0, and at most this.
    Number(f64),
    /// At most this many characters.
    Text(usize),
    Flag,
}

enum Given {
    Day(Day),
    Word(&'static str),
    Whole(i64),
    Number(f64),
    Text(String),
    Flag(bool),
}

pub(crate) struct Input(Vec<(&'static str, Given)>);

pub(crate) fn schema(fields: &[Field]) -> Value {
    let mut properties = Map::new();
    for field in fields {
        let mut takes = match field.takes {
            Takes::Day => {
                json!({"type": "string", "format": "date", "pattern": "^\\d{4}-\\d{2}-\\d{2}$"})
            }
            Takes::Word(words) => json!({"type": "string", "enum": words}),
            Takes::Whole(from, to) => json!({"type": "integer", "minimum": from, "maximum": to}),
            Takes::Number(most) => {
                json!({"type": "number", "exclusiveMinimum": 0, "maximum": most})
            }
            Takes::Text(most) => json!({"type": "string", "minLength": 1, "maxLength": most}),
            Takes::Flag => json!({"type": "boolean"}),
        };
        if let Value::Object(takes) = &mut takes {
            takes.insert("description".into(), field.about.into());
        }
        properties.insert(field.name.into(), takes);
    }
    let needed = fields.iter().filter(|field| field.is_needed);
    json!({
        "type": "object",
        "properties": properties,
        "required": needed.map(|field| field.name).collect::<Vec<_>>(),
        "additionalProperties": false,
    })
}

pub(crate) fn read(fields: &'static [Field], sent: &Value) -> Result<Input, Wrong> {
    let sent = sent.as_object().ok_or(Wrong("Send an object."))?;
    if !sent
        .keys()
        .all(|name| fields.iter().any(|field| field.name == name))
    {
        return Err(Wrong("There is a field that this doesn't take."));
    }
    let mut given = Vec::new();
    for field in fields {
        match sent.get(field.name) {
            Some(value) => {
                let value = field.takes.read(value).ok_or(Wrong(field.about))?;
                given.push((field.name, value));
            }
            None if field.is_needed => return Err(Wrong(field.about)),
            None => {}
        }
    }
    Ok(Input(given))
}

impl Takes {
    fn read(&self, value: &Value) -> Option<Given> {
        Some(match self {
            Takes::Day => Given::Day(Day::parse(value.as_str()?)?),
            Takes::Word(words) => {
                let text = value.as_str()?;
                Given::Word(words.iter().find(|word| **word == text)?)
            }
            Takes::Whole(from, to) => {
                let number = value.as_i64()?;
                Given::Whole((from..=to).contains(&&number).then_some(number)?)
            }
            Takes::Number(most) => {
                let number = value.as_f64()?;
                Given::Number((number > 0.0 && number <= *most).then_some(number)?)
            }
            Takes::Text(most) => {
                let text = value.as_str()?.trim();
                let fits = !text.is_empty() && text.chars().count() <= *most;
                Given::Text(fits.then(|| text.into())?)
            }
            Takes::Flag => Given::Flag(value.as_bool()?),
        })
    }
}

impl Input {
    fn get(&self, name: &str) -> Option<&Given> {
        let mut given = self.0.iter();
        given
            .find(|(field, _)| *field == name)
            .map(|(_, given)| given)
    }

    pub fn day(&self, name: &str) -> Option<Day> {
        match self.get(name)? {
            Given::Day(day) => Some(*day),
            _ => None,
        }
    }

    pub fn word(&self, name: &str) -> Option<&'static str> {
        match self.get(name)? {
            Given::Word(word) => Some(word),
            _ => None,
        }
    }

    pub fn whole(&self, name: &str) -> Option<i64> {
        match self.get(name)? {
            Given::Whole(number) => Some(*number),
            _ => None,
        }
    }

    pub fn number(&self, name: &str) -> Option<f64> {
        match self.get(name)? {
            Given::Number(number) => Some(*number),
            _ => None,
        }
    }

    pub fn text(&self, name: &str) -> Option<&str> {
        match self.get(name)? {
            Given::Text(text) => Some(text),
            _ => None,
        }
    }

    /// Whether it was sent, and is true.
    pub fn is_on(&self, name: &str) -> bool {
        matches!(self.get(name), Some(Given::Flag(true)))
    }

    pub fn has(&self, name: &str) -> bool {
        self.get(name).is_some()
    }
}

/// The days that a question is about, both ends included.
#[derive(Clone, Copy)]
pub(crate) struct Period {
    pub from: Day,
    pub to: Day,
}

pub(crate) const LONGEST_PERIOD: i64 = 366;
pub(crate) const FROM: Field = Field {
    name: "from",
    about: "The first day, such as 2026-03-01. At most a year before `to`.",
    takes: Takes::Day,
    is_needed: false,
};
pub(crate) const TO: Field = Field {
    name: "to",
    about: "The last day, such as 2026-03-28. Today if left out, and never later.",
    takes: Takes::Day,
    is_needed: false,
};

impl Period {
    /// `usual` is how many days it has when nobody says.
    pub fn read(input: &Input, today: Day, usual: i64) -> Result<Period, Wrong> {
        let to = input.day("to").unwrap_or(today);
        let from = input.day("from").unwrap_or(to.plus(1 - usual));
        if to > today {
            return Err(Wrong(TO.about));
        }
        if from > to || to.since(from) >= LONGEST_PERIOD {
            return Err(Wrong(FROM.about));
        }
        Ok(Period { from, to })
    }

    pub fn has(self, day: Day) -> bool {
        (self.from..=self.to).contains(&day)
    }

    pub fn days(self) -> impl Iterator<Item = Day> {
        (0..=self.to.since(self.from)).map(move |days| self.from.plus(days))
    }
}
