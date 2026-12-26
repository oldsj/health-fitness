//! JSON as JavaScript reads and writes it, because the app and the export file go by that.
//!
//! serde_json can't stand in for it: it refuses a whole request over one record with a number like
//! 1e999, half of a surrogate pair, or too many levels. Here such a value is kept as what it is, so
//! only its own record is refused.
use icu_normalizer::ComposingNormalizerBorrowed;
use std::collections::{BTreeMap, BTreeSet};

/// `None` if it holds half of a surrogate pair, which is no text.
pub type Text = Option<String>;

#[derive(Clone, Debug, PartialEq)]
pub enum Value {
    Null,
    Bool(bool),
    Number(f64),
    Text(Text),
    List(Vec<Value>),
    /// In the order they came in, each key once.
    Object(Vec<(Text, Value)>),
    /// A list or object with more levels around it than any record may have.
    TooDeep,
}

impl Value {
    /// A field of an object.
    pub fn get(&self, name: &str) -> Option<&Value> {
        let Value::Object(fields) = self else {
            return None;
        };
        let found = fields.iter().find(|(key, _)| key.as_deref() == Some(name));
        found.map(|(_, value)| value)
    }

    pub fn as_text(&self) -> Option<&str> {
        match self {
            Value::Text(text) => text.as_deref(),
            _ => None,
        }
    }

    /// The items of a list. None for anything else.
    pub fn items(&self) -> &[Value] {
        match self {
            Value::List(items) => items,
            _ => &[],
        }
    }

    /// The fields of an object. None for anything else.
    pub fn fields(&self) -> impl Iterator<Item = (&str, &Value)> {
        let fields: &[_] = match self {
            Value::Object(fields) => fields,
            _ => &[],
        };
        fields
            .iter()
            .filter_map(|(name, value)| Some((name.as_deref()?, value)))
    }

    /// A whole number from 0 that JavaScript holds exactly.
    pub fn as_count(&self) -> Option<i64> {
        match self {
            Value::Number(n) if n.fract() == 0.0 && (0.0..=MAX_WHOLE).contains(n) => {
                Some(*n as i64)
            }
            _ => None,
        }
    }
}

/// The largest whole number that JavaScript holds exactly, 2^53 - 1.
const MAX_WHOLE: f64 = 9_007_199_254_740_991.0;

// MARK: Reading

/// More than `MAX_DEPTH` and the levels of a sync around a body.
const MAX_LEVELS: usize = 128;

#[derive(Debug)]
pub struct NotJson;

pub fn parse(text: &str) -> Result<Value, NotJson> {
    let mut reader = Reader { rest: text };
    let value = reader.value(0)?;
    reader.space();
    if reader.rest.is_empty() {
        Ok(value)
    } else {
        Err(NotJson)
    }
}

struct Reader<'a> {
    rest: &'a str,
}

impl Reader<'_> {
    fn value(&mut self, level: usize) -> Result<Value, NotJson> {
        self.space();
        let nested = self.rest.starts_with(['[', '{']);
        if nested && level == MAX_LEVELS {
            self.skip_nested()?;
            Ok(Value::TooDeep)
        } else if self.eat("[") {
            let mut items = Vec::new();
            self.space();
            if self.eat("]") {
                return Ok(Value::List(items));
            }
            loop {
                items.push(self.value(level + 1)?);
                self.space();
                if !self.eat(",") {
                    self.need("]")?;
                    return Ok(Value::List(items));
                }
            }
        } else if self.eat("{") {
            let mut fields = Vec::new();
            self.space();
            if self.eat("}") {
                return Ok(Value::Object(fields));
            }
            loop {
                fields.push((self.key()?, self.value(level + 1)?));
                self.space();
                if !self.eat(",") {
                    self.need("}")?;
                    return Ok(Value::Object(each_once(fields)));
                }
            }
        } else {
            self.scalar()
        }
    }

    /// Reads a list or object without keeping it, however many levels it has.
    fn skip_nested(&mut self) -> Result<(), NotJson> {
        let mut closes = Vec::new();
        loop {
            self.space();
            if self.eat("[") {
                self.space();
                if !self.eat("]") {
                    closes.push("]");
                    continue;
                }
            } else if self.eat("{") {
                self.space();
                if !self.eat("}") {
                    closes.push("}");
                    self.key()?;
                    continue;
                }
            } else {
                self.scalar()?;
            }
            // After a value: the next one, or the end of what is around it.
            loop {
                let Some(close) = closes.last() else {
                    return Ok(());
                };
                self.space();
                if self.eat(",") {
                    if *close == "}" {
                        self.key()?;
                    }
                    break;
                }
                self.need(close)?;
                closes.pop();
            }
        }
    }

    fn key(&mut self) -> Result<Text, NotJson> {
        self.space();
        self.need("\"")?;
        let key = self.text()?;
        self.space();
        self.need(":")?;
        Ok(key)
    }

    fn scalar(&mut self) -> Result<Value, NotJson> {
        if self.eat("\"") {
            Ok(Value::Text(self.text()?))
        } else if self.eat("null") {
            Ok(Value::Null)
        } else if self.eat("true") {
            Ok(Value::Bool(true))
        } else if self.eat("false") {
            Ok(Value::Bool(false))
        } else {
            Ok(Value::Number(self.number()?))
        }
    }

    fn number(&mut self) -> Result<f64, NotJson> {
        let start = self.rest;
        self.eat("-");
        if !self.eat("0") {
            self.digits()?;
        }
        if self.eat(".") {
            self.digits()?;
        }
        if self.eat("e") || self.eat("E") {
            let _ = self.eat("+") || self.eat("-");
            self.digits()?;
        }
        // By length. `strip_suffix` would compare all that is left of the body, for each number.
        let (number, _) = start
            .split_at_checked(start.len() - self.rest.len())
            .ok_or(NotJson)?;
        number.parse().map_err(|_| NotJson)
    }

    fn digits(&mut self) -> Result<(), NotJson> {
        let rest = self.rest.trim_start_matches(|c: char| c.is_ascii_digit());
        let any = rest.len() < self.rest.len();
        self.rest = rest;
        if any { Ok(()) } else { Err(NotJson) }
    }

    /// The rest of a text, after its first quote.
    fn text(&mut self) -> Result<Text, NotJson> {
        let mut text = String::new();
        let mut is_whole = true;
        loop {
            // By byte, because most of a large body is plain text. All of these are ASCII.
            let mut bytes = self.rest.bytes();
            let end = bytes.position(is_special).ok_or(NotJson)?;
            let (plain, rest) = self.rest.split_at_checked(end).ok_or(NotJson)?;
            text.push_str(plain);
            self.rest = rest;
            if self.eat("\"") {
                return Ok(is_whole.then_some(text));
            }
            self.need("\\")?;
            let mut rest = self.rest.chars();
            let letter = rest.next().ok_or(NotJson)?;
            self.rest = rest.as_str();
            match letter {
                '"' | '\\' | '/' => text.push(letter),
                'b' => text.push('\u{8}'),
                'f' => text.push('\u{c}'),
                'n' => text.push('\n'),
                'r' => text.push('\r'),
                't' => text.push('\t'),
                'u' => match self.escaped()? {
                    Some(letter) => text.push(letter),
                    None => is_whole = false,
                },
                _ => return Err(NotJson),
            }
        }
    }

    /// The character after `\u`, which may take a second one. `None` if half of a pair is missing.
    fn escaped(&mut self) -> Result<Option<char>, NotJson> {
        let first = self.hex()?;
        if let Some(letter) = char::from_u32(first) {
            return Ok(Some(letter));
        }
        let before = self.rest;
        if first < 0xDC00 && self.eat("\\u") {
            let second = self.hex()?;
            if (0xDC00..0xE000).contains(&second) {
                let both = 0x10000 + ((first - 0xD800) << 10) + (second - 0xDC00);
                return Ok(char::from_u32(both));
            }
            self.rest = before;
        }
        Ok(None)
    }

    fn hex(&mut self) -> Result<u32, NotJson> {
        let (digits, rest) = self.rest.split_at_checked(4).ok_or(NotJson)?;
        if !digits.bytes().all(|byte| byte.is_ascii_hexdigit()) {
            return Err(NotJson);
        }
        self.rest = rest;
        u32::from_str_radix(digits, 16).map_err(|_| NotJson)
    }

    fn space(&mut self) {
        self.rest = self.rest.trim_start_matches([' ', '\t', '\n', '\r']);
    }

    fn eat(&mut self, token: &str) -> bool {
        let rest = self.rest.strip_prefix(token);
        self.rest = rest.unwrap_or(self.rest);
        rest.is_some()
    }

    fn need(&mut self, token: &str) -> Result<(), NotJson> {
        if self.eat(token) {
            Ok(())
        } else {
            Err(NotJson)
        }
    }
}

/// Whether a text can't hold this byte as it is.
fn is_special(byte: u8) -> bool {
    byte == b'"' || byte == b'\\' || byte < b' '
}

/// Of a key that is there twice, the last value counts, in the first one's place.
fn each_once(fields: Vec<(Text, Value)>) -> Vec<(Text, Value)> {
    let keys: BTreeSet<&Text> = fields.iter().map(|(key, _)| key).collect();
    if keys.len() == fields.len() {
        return fields;
    }
    let mut places = BTreeMap::new();
    let mut result: Vec<(Text, Value)> = Vec::new();
    for (key, value) in fields {
        let place = *places.entry(key.clone()).or_insert(result.len());
        match result.get_mut(place) {
            Some(field) => field.1 = value,
            None => result.push((key, value)),
        }
    }
    result
}

// MARK: Writing

const MAX_DEPTH: usize = 100;

/// Its text with sorted keys, the same as `JSON.text` in packages/Store (RFC 8785). `None` if it
/// holds something the app refuses to read, because one such record would spoil a whole export.
pub fn canonical(value: &Value) -> Option<String> {
    let mut text = String::new();
    write(value, 0, &mut text)?;
    Some(text)
}

fn write(value: &Value, depth: usize, to: &mut String) -> Option<()> {
    if depth > MAX_DEPTH {
        return None;
    }
    match value {
        Value::TooDeep => return None,
        Value::Null => to.push_str("null"),
        Value::Bool(true) => to.push_str("true"),
        Value::Bool(false) => to.push_str("false"),
        Value::Number(number) => write_number(*number, to)?,
        Value::Text(text) => write_text(text.as_deref()?, to),
        Value::List(items) => {
            to.push('[');
            for (i, item) in items.iter().enumerate() {
                if i > 0 {
                    to.push(',');
                }
                write(item, depth + 1, to)?;
            }
            to.push(']');
        }
        Value::Object(fields) => {
            let fields = fields
                .iter()
                .map(|(key, item)| Some((key.as_deref()?, item)));
            let mut fields = fields.collect::<Option<Vec<_>>>()?;
            fields.sort_by(|(a, _), (b, _)| a.encode_utf16().cmp(b.encode_utf16()));
            // Swift takes two spellings of one letter as the same key.
            if !fields.iter().all(|(key, _)| key.is_ascii()) {
                let nfc = ComposingNormalizerBorrowed::new_nfc();
                let keys: BTreeSet<_> = fields.iter().map(|(key, _)| nfc.normalize(key)).collect();
                if keys.len() < fields.len() {
                    return None;
                }
            }
            to.push('{');
            for (i, (key, item)) in fields.into_iter().enumerate() {
                if i > 0 {
                    to.push(',');
                }
                write_text(key, to);
                to.push(':');
                write(item, depth + 1, to)?;
            }
            to.push('}');
        }
    }
    Some(())
}

fn write_text(text: &str, to: &mut String) {
    to.push('"');
    let mut rest = text;
    while let Some((plain, after)) = rest
        .bytes()
        .position(is_special)
        .and_then(|end| rest.split_at_checked(end))
    {
        to.push_str(plain);
        let mut after = after.chars();
        match after.next() {
            Some('"') => to.push_str("\\\""),
            Some('\\') => to.push_str("\\\\"),
            Some('\u{8}') => to.push_str("\\b"),
            Some('\u{c}') => to.push_str("\\f"),
            Some('\n') => to.push_str("\\n"),
            Some('\r') => to.push_str("\\r"),
            Some('\t') => to.push_str("\\t"),
            Some(letter) => to.push_str(&format!("\\u{:04x}", u32::from(letter))),
            None => {}
        }
        rest = after.as_str();
    }
    to.push_str(rest);
    to.push('"');
}

/// `Number::toString` of ECMAScript.
fn write_number(number: f64, to: &mut String) -> Option<()> {
    if !number.is_finite() || (number.fract() == 0.0 && number.abs() > MAX_WHOLE) {
        return None;
    }
    if number < 0.0 {
        to.push('-');
    }
    // Rust gives the same digits, the fewest that lead back to this number, as in `1.25e-7`.
    let shortest = format!("{:e}", number.abs());
    let (digits, exponent) = shortest.split_once('e')?;
    let digits = digits.replace('.', "");
    let (count, point) = (digits.len() as i32, exponent.parse::<i32>().ok()? + 1);
    let zeros = |count: i32| "0".repeat(count.unsigned_abs() as usize);
    match point {
        // A whole number of that size was refused above, so this has at most 16 digits.
        _ if point >= count => *to += &(digits + &zeros(point - count)),
        1.. => {
            let (whole, rest) = digits.split_at_checked(point as usize)?;
            *to += &format!("{whole}.{rest}");
        }
        -5..=0 => *to += &format!("0.{}{digits}", zeros(point)),
        _ => {
            let (first, rest) = digits.split_at_checked(1)?;
            let dot = if rest.is_empty() { "" } else { "." };
            *to += &format!("{first}{dot}{rest}e{}", point - 1);
        }
    }
    Some(())
}
