//! A line, cut into numbers, words and marks. What isn't known stays in it as `Token::Odd`, so that nothing is passed
//! over without a word.
use alloc::string::String;
use alloc::vec::Vec;

use crate::Day;
use crate::workout::About;

#[derive(Clone, PartialEq, Debug)]
pub(crate) enum Token {
    /// In thousandths.
    Number(u32),
    /// In lower case.
    Word(String),
    Mark(char),
    /// Between two parts of a line.
    Dash,
    /// Inside a word: "warm-up".
    Hyphen,
    /// `2026-03-02`. `None` if there is no such day.
    Date(Option<Day>),
    /// `3/2` or `3/2/2026`. Which one is the month depends on who wrote it.
    Slashed(u32, u32, Option<u32>),
    /// `6:30`
    Clock,
    /// 🚴 says something too, so it has to agree with the words.
    Picture(About),
    /// Something this can't read.
    Odd,
}

impl Token {
    pub(crate) fn word(&self) -> Option<&str> {
        match self {
            Token::Word(it) => Some(it),
            _ => None,
        }
    }

    /// A whole number.
    pub(crate) fn whole(&self) -> Option<u32> {
        match self {
            Token::Number(it) if it % 1_000 == 0 => Some(it / 1_000),
            _ => None,
        }
    }
}

/// One way to write each mark.
fn fold(it: char) -> char {
    match it {
        '×' | '✕' => 'x',
        '\u{2010}'..='\u{2015}' | '−' => '-',
        '’' | '‘' | '′' | 'ʼ' => '\'',
        '“' | '”' | '″' => '"',
        '…' => '.',
        // They say nothing. The second line is about the person in a picture.
        '🎉' | '👍' | '😊' | '🙂' | '✨' => ' ',
        '♀' | '♂' | '🏻'..='🏿' => ' ',
        _ if it.is_ascii() || it.is_alphabetic() || picture(it).is_some() => it,
        // Crossed out, an arrow, a dot between two workouts, ½, and every other picture.
        _ => '\0',
    }
}

fn picture(it: char) -> Option<About> {
    Some(match it {
        '🏃' => About::Run,
        '🚴' | '🚲' => About::Ride,
        '🚶' => About::Walk,
        '💪' | '🏋' => About::Lift,
        '😴' | '💤' | '🛌' => About::Rest,
        '🏔' | '⛰' => About::Long,
        _ => return None,
    })
}

pub(crate) fn tokens(text: &str) -> Vec<Token> {
    let text: Vec<char> = text
        .chars()
        .map(fold)
        .flat_map(char::to_lowercase)
        .collect();
    let at = |index: usize| text.get(index).copied().unwrap_or(' ');
    let digits = |from: usize| {
        text.iter()
            .skip(from)
            .take_while(|it| it.is_ascii_digit())
            .count()
    };
    let value = |from: usize, count: usize| {
        text.iter()
            .skip(from)
            .take(count)
            .filter_map(|it| it.to_digit(10))
            .fold(0_u32, |sum, digit| {
                sum.saturating_mul(10).saturating_add(digit)
            })
    };
    // Quotes around words. Then the one after a number may end them, and doesn't mean seconds.
    let has_quotes = (0..text.len())
        .any(|index| at(index) == '"' && !(index > 0 && at(index - 1).is_ascii_digit()));

    let mut all = Vec::new();
    let mut index = 0;
    while index < text.len() {
        let it = at(index);
        let before = if index == 0 { ' ' } else { at(index - 1) };
        let after = at(index + 1);
        let mut length = 1;
        let token = match it {
            ' ' => None,
            '0'..='9' => {
                let (token, read) = number(index, &at, &digits, &value);
                length = read;
                Some(token)
            }
            '-' if before.is_ascii_digit() && after.is_ascii_digit() => Some(Token::Mark('-')),
            // "a 5-mile run"
            '-' if before.is_ascii_digit() && after.is_alphabetic() => None,
            '-' if before.is_alphabetic() && after.is_alphabetic() => Some(Token::Hyphen),
            '-' => Some(Token::Dash),
            '"' if has_quotes => Some(Token::Odd),
            '\0' => Some(Token::Odd),
            _ if picture(it).is_some() => picture(it).map(Token::Picture),
            _ if it.is_alphabetic() => {
                let mut word = String::new();
                loop {
                    let next = at(index + length);
                    if !(next.is_alphabetic()
                        || next == '\'' && at(index + length + 1).is_alphabetic())
                    {
                        break;
                    }
                    length += 1;
                }
                word.extend(text.iter().skip(index).take(length));
                Some(Token::Word(word))
            }
            _ => Some(Token::Mark(it)),
        };
        all.extend(token);
        index += length;
    }
    all
}

/// The number, date or time that begins here, and how many characters it has.
fn number(
    from: usize,
    at: &impl Fn(usize) -> char,
    digits: &impl Fn(usize) -> usize,
    value: &impl Fn(usize, usize) -> u32,
) -> (Token, usize) {
    let count = digits(from);
    let end = from + count;
    if count > 5 {
        return (Token::Odd, count);
    }
    let whole = value(from, count);
    let next = digits(end + 1);
    match at(end) {
        '-' if count == 4 && next == 2 && at(end + 3) == '-' && digits(end + 4) == 2 => {
            let day = Day::new(whole, value(end + 1, 2), value(end + 4, 2));
            return (Token::Date(day), 10);
        }
        '/' if count <= 2 && (1..=2).contains(&next) => {
            let second = value(end + 1, next);
            let last = end + 1 + next;
            let year = digits(last + 1);
            return if at(last) == '/' && (year == 2 || year == 4) {
                let written = value(last + 1, year);
                let full = if year == 2 { 2_000 + written } else { written };
                let token = Token::Slashed(whole, second, Some(full));
                (token, last + 1 + year - from)
            } else {
                (Token::Slashed(whole, second, None), last - from)
            };
        }
        ':' if next == 2 => {
            // Also `1:05:00`.
            let last = end + 3;
            let has_seconds = at(last) == ':' && digits(last + 1) == 2;
            let length = if has_seconds { count + 6 } else { count + 3 };
            return (Token::Clock, length);
        }
        '.' | ',' if next > 0 => {
            let last = end + 1 + next;
            // `02.03.2026`, and `1,000` and `5.000`, which are thousands for some and not for others.
            let is_odd = next > 2 || matches!(at(last), '.' | ',') && at(last + 1).is_ascii_digit();
            let token = if is_odd {
                Token::Odd
            } else {
                let parts = value(end + 1, next) * if next == 1 { 100 } else { 10 };
                Token::Number(whole * 1_000 + parts)
            };
            return (token, count + 1 + next);
        }
        _ => {}
    }
    (Token::Number(whole * 1_000), count)
}
