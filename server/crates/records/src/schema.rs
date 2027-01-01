//! Checks a value against the schemas in `schemas/`. It knows the keywords that they use, and refuses
//! to load one that has any other, so a new keyword can't go unnoticed.
use crate::{
    json::{self, Value},
    moment,
};

/// A keyword or value in a schema that this can't check.
#[derive(Debug)]
pub struct Unknown(pub String);

/// Schemas that can point to each other.
#[derive(Default)]
pub struct Library {
    /// Of all files: `common.json#/$defs/id`.
    names: Vec<String>,
    shared: Vec<Option<Schema>>,
}

pub enum Schema {
    /// `true` allows everything, and `false` nothing.
    All(bool),
    Rules(Box<Rules>),
}

#[derive(Default)]
pub struct Rules {
    /// Its place in the library.
    reference: Option<usize>,
    kind: Option<Kind>,
    choices: Option<Vec<Value>>,
    one_of: Vec<Schema>,
    required: Vec<String>,
    names: Option<Schema>,
    required_with: Vec<(String, Vec<String>)>,
    fields: Vec<(String, Schema)>,
    other_fields: Option<Schema>,
    min_items: usize,
    items: Option<Schema>,
    minimum: Option<f64>,
    maximum: Option<f64>,
    above: Option<f64>,
    text: Vec<fn(&str) -> bool>,
}

enum Kind {
    Text,
    Number,
    Whole,
    Bool,
    List,
    Object,
}

// MARK: Loading

impl Library {
    /// Reads the text of a schema file, with what it shares with others under `$defs`.
    pub fn load(&mut self, file: &str, text: &str) -> Result<Schema, Unknown> {
        let schema = json::parse(text).map_err(|_| Unknown(file.into()))?;
        if let Some(shared) = schema.get("$defs") {
            for (name, schema) in fields(shared)? {
                let place = self.place(format!("{file}#/$defs/{name}"));
                let schema = self.schema(file, schema)?;
                if let Some(empty) = self.shared.get_mut(place) {
                    *empty = Some(schema);
                }
            }
        }
        self.schema(file, &schema)
    }

    /// Where a shared schema is, or will be once its file is loaded.
    fn place(&mut self, name: String) -> usize {
        let known = self.names.iter().position(|known| *known == name);
        known.unwrap_or_else(|| {
            self.names.push(name);
            self.shared.push(None);
            self.shared.len() - 1
        })
    }

    /// Whether every reference leads somewhere. Ask it after the last file.
    pub fn is_complete(&self) -> bool {
        self.shared.iter().all(Option::is_some)
    }

    fn schema(&mut self, file: &str, schema: &Value) -> Result<Schema, Unknown> {
        if let Value::Bool(all) = schema {
            return Ok(Schema::All(*all));
        }
        let mut rules = Rules::default();
        for (keyword, value) in fields(schema)? {
            let unknown = || Unknown(format!("{file}: {keyword}"));
            let number = || match value {
                Value::Number(number) => Ok(Some(*number)),
                _ => Err(unknown()),
            };
            match keyword {
                "$schema" | "$id" | "$defs" | "description" => {}
                "$ref" => {
                    let name = value.as_text().ok_or_else(unknown)?;
                    let name = match name.strip_prefix('#') {
                        Some(name) => format!("{file}#{name}"),
                        None => name.trim_start_matches("../").into(),
                    };
                    rules.reference = Some(self.place(name));
                }
                "type" => rules.kind = Some(kind(value).ok_or_else(unknown)?),
                "const" if is_simple(value) => rules.choices = Some(vec![value.clone()]),
                "enum" => match value {
                    Value::List(choices) if choices.iter().all(is_simple) => {
                        rules.choices = Some(choices.clone());
                    }
                    _ => return Err(unknown()),
                },
                "oneOf" => match value {
                    Value::List(options) => {
                        let options = options.iter().map(|option| self.schema(file, option));
                        rules.one_of = options.collect::<Result<_, _>>()?;
                    }
                    _ => return Err(unknown()),
                },
                "required" => rules.required = texts(value).ok_or_else(unknown)?,
                "propertyNames" => rules.names = Some(self.schema(file, value)?),
                "dependentRequired" => {
                    for (name, others) in fields(value)? {
                        let others = texts(others).ok_or_else(unknown)?;
                        rules.required_with.push((name.into(), others));
                    }
                }
                "properties" => {
                    for (name, schema) in fields(value)? {
                        rules.fields.push((name.into(), self.schema(file, schema)?));
                    }
                }
                "additionalProperties" => rules.other_fields = Some(self.schema(file, value)?),
                "minItems" => rules.min_items = value.as_count().ok_or_else(unknown)? as usize,
                "items" => rules.items = Some(self.schema(file, value)?),
                "minimum" => rules.minimum = number()?,
                "maximum" => rules.maximum = number()?,
                "exclusiveMinimum" => rules.above = number()?,
                "pattern" | "format" => rules
                    .text
                    .push(value.as_text().and_then(text_rule).ok_or_else(unknown)?),
                _ => return Err(unknown()),
            }
        }
        Ok(Schema::Rules(Box::new(rules)))
    }
}

fn fields(value: &Value) -> Result<impl Iterator<Item = (&str, &Value)>, Unknown> {
    let Value::Object(fields) = value else {
        return Err(Unknown("not an object".into()));
    };
    Ok(fields
        .iter()
        .map(|(name, value)| (name.as_deref().unwrap_or_default(), value)))
}

fn texts(value: &Value) -> Option<Vec<String>> {
    let Value::List(items) = value else {
        return None;
    };
    items
        .iter()
        .map(|item| item.as_text().map(Into::into))
        .collect()
}

fn is_simple(value: &Value) -> bool {
    matches!(value, Value::Text(_) | Value::Bool(_))
}

fn kind(value: &Value) -> Option<Kind> {
    Some(match value.as_text()? {
        "string" => Kind::Text,
        "number" => Kind::Number,
        "integer" => Kind::Whole,
        "boolean" => Kind::Bool,
        "array" => Kind::List,
        "object" => Kind::Object,
        _ => return None,
    })
}

/// A pattern or a format, by its text in the schema.
fn text_rule(text: &str) -> Option<fn(&str) -> bool> {
    Some(match text {
        "date" | "^[0-9]{4}-[0-9]{2}-[0-9]{2}$" => moment::is_day,
        "date-time" | r"^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}\.[0-9]{3}Z$" => {
            moment::is_moment
        }
        "^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$" => is_id,
        "^[a-z][a-z0-9_]{0,63}$" => |text| {
            text.len() <= 64
                && text.starts_with(|c: char| c.is_ascii_lowercase())
                && text
                    .bytes()
                    .all(|c| matches!(c, b'a'..=b'z' | b'0'..=b'9' | b'_'))
        },
        "^[A-Za-z][A-Za-z0-9]{0,63}$" => |text| {
            text.len() <= 64
                && text.starts_with(|c: char| c.is_ascii_alphabetic())
                && text.bytes().all(|c| c.is_ascii_alphanumeric())
        },
        r"^[^\u0000]*$" => |text| !text.contains('\0'),
        "^[0-9a-f]{64}$" => |text| text.len() == 64 && text.bytes().all(is_hex),
        _ => return None,
    })
}

fn is_hex(byte: u8) -> bool {
    matches!(byte, b'0'..=b'9' | b'a'..=b'f')
}

/// A UUID in lower case.
pub fn is_id(text: &str) -> bool {
    text.len() == 36
        && text.bytes().enumerate().all(|(i, byte)| match i {
            8 | 13 | 18 | 23 => byte == b'-',
            _ => is_hex(byte),
        })
}

// MARK: Checking

impl Library {
    /// Where the value breaks its schema, as a JSON pointer from here, which is empty for the value
    /// itself. If there are several places, it is the last one that a reader of the schema comes to,
    /// but it stops at the first field and the first item that is wrong. `None` if all is right.
    pub fn wrong(&self, schema: &Schema, value: &Value) -> Option<String> {
        let rules = match schema {
            Schema::All(true) => return None,
            Schema::All(false) => return Some(String::new()),
            Schema::Rules(rules) => rules,
        };
        let mut last = None;
        let here = || Some(String::new());

        if let Some(place) = rules.reference {
            match self.shared.get(place) {
                Some(Some(schema)) => last = self.wrong(schema, value),
                _ => last = here(),
            }
        }
        if rules.kind.as_ref().is_some_and(|kind| !kind.fits(value)) {
            last = here();
        }
        if rules
            .choices
            .as_ref()
            .is_some_and(|choices| !choices.contains(value))
        {
            last = here();
        }
        if !rules.one_of.is_empty() {
            let wrongs = rules.one_of.iter().map(|option| self.wrong(option, value));
            let wrongs: Vec<_> = wrongs.collect();
            if wrongs.iter().filter(|wrong| wrong.is_none()).count() != 1 {
                last = wrongs.into_iter().flatten().next_back().or_else(here);
            }
        }
        match value {
            Value::Object(fields) => self.wrong_field(rules, value, fields).or(last),
            Value::List(items) => {
                if items.len() < rules.min_items {
                    last = here();
                }
                let schema = rules.items.as_ref();
                let wrong = schema.and_then(|schema| {
                    let mut wrongs = items.iter().enumerate();
                    wrongs.find_map(|(i, item)| Some(format!("/{i}{}", self.wrong(schema, item)?)))
                });
                wrong.or(last)
            }
            Value::Number(number) => {
                let is_low = rules.minimum.is_some_and(|minimum| *number < minimum)
                    || rules.above.is_some_and(|above| *number <= above);
                let is_high = rules.maximum.is_some_and(|maximum| *number > maximum);
                if is_low || is_high { here() } else { last }
            }
            Value::Text(text) => {
                let fits = |rule: &fn(&str) -> bool| text.as_deref().is_some_and(rule);
                if rules.text.iter().all(fits) {
                    last
                } else {
                    here()
                }
            }
            _ => last,
        }
    }

    fn wrong_field(
        &self,
        rules: &Rules,
        object: &Value,
        fields: &[(json::Text, Value)],
    ) -> Option<String> {
        let mut last = None;
        let missing = |names: &[String]| names.iter().any(|name| object.get(name).is_none());
        if missing(&rules.required) {
            last = Some(String::new());
        }
        if let Some(schema) = &rules.names {
            for (key, _) in fields {
                if self.wrong(schema, &Value::Text(key.clone())).is_some() {
                    last = Some(step(key));
                }
            }
        }
        for (name, others) in &rules.required_with {
            if object.get(name).is_some() && missing(others) {
                last = Some(String::new());
            }
        }
        for (name, schema) in &rules.fields {
            if let Some(value) = object.get(name)
                && let Some(wrong) = self.wrong(schema, value)
            {
                return Some(format!("/{name}{wrong}"));
            }
        }
        if let Some(schema) = &rules.other_fields {
            for (key, value) in fields {
                let is_known = |(name, _): &(String, Schema)| Some(name) == key.as_ref();
                if !rules.fields.iter().any(is_known)
                    && let Some(wrong) = self.wrong(schema, value)
                {
                    last = Some(step(key) + &wrong);
                }
            }
        }
        last
    }
}

impl Kind {
    fn fits(&self, value: &Value) -> bool {
        match self {
            Kind::Text => matches!(value, Value::Text(_)),
            Kind::Number => matches!(value, Value::Number(_)),
            Kind::Whole => matches!(value, Value::Number(n) if n.is_infinite() || n.fract() == 0.0),
            Kind::Bool => matches!(value, Value::Bool(_)),
            Kind::List => matches!(value, Value::List(_)),
            Kind::Object => matches!(value, Value::Object(_)),
        }
    }
}

/// A key as a step of a pointer: `encodeURI` of JavaScript, with `~`, `/` and `#` written out. A key
/// that is no text can't be named, so the pointer ends before it.
fn step(key: &json::Text) -> String {
    let Some(key) = key else {
        return String::new();
    };
    let mut step = String::from("/");
    for byte in key.replace('~', "~0").replace('/', "~1").bytes() {
        match byte {
            b'A'..=b'Z' | b'a'..=b'z' | b'0'..=b'9' => step.push(byte.into()),
            _ if b";,?:@&=+$-_.!~*'()".contains(&byte) => step.push(byte.into()),
            _ => step += &format!("%{byte:02X}"),
        }
    }
    step
}
