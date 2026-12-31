//! What a line begins with: a week, a day or a date.
use alloc::vec::Vec;

use crate::token::Token;
use crate::workout::{length, unit_at};
use crate::{Day, NoDate};

const WEEKDAYS: [&[&str]; 7] = [
    &["mon", "monday"],
    &["tue", "tues", "tuesday"],
    &["wed", "weds", "wednesday"],
    &["thu", "thur", "thurs", "thursday"],
    &["fri", "friday"],
    &["sat", "saturday"],
    &["sun", "sunday"],
];

const MONTHS: [&[&str]; 12] = [
    &["jan", "january"],
    &["feb", "february"],
    &["mar", "march"],
    &["apr", "april"],
    &["may"],
    &["jun", "june"],
    &["jul", "july"],
    &["aug", "august"],
    &["sep", "sept", "september"],
    &["oct", "october"],
    &["nov", "november"],
    &["dec", "december"],
];

/// "Sunday is your long run" is about a day, and isn't its line.
const VERBS: &[&str] = &[
    "is", "was", "are", "has", "had", "will", "can", "should", "looks", "stays", "gives", "keeps",
    "comes", "goes", "and",
];

/// The number of the word in one of the lists above, from 1.
fn place(lists: &[&[&str]], token: Option<&Token>) -> Option<u8> {
    let word = token?.word()?;
    let place = lists.iter().position(|it| it.contains(&word))?;
    u8::try_from(place + 1).ok()
}

pub(crate) fn weekday(token: Option<&Token>) -> Option<u8> {
    place(&WEEKDAYS, token)
}

/// Also "Tuesdays" and "Tuesday's", inside a sentence.
pub(crate) fn weekday_named(word: &str) -> Option<u8> {
    let short = word.strip_suffix("'s").or(word.strip_suffix('s'));
    [Some(word), short].into_iter().flatten().find_map(|word| {
        let place = WEEKDAYS.iter().position(|it| it.contains(&word))?;
        u8::try_from(place + 1).ok()
    })
}

/// Another week may begin here, also if the line doesn't say which: "Race week:", "W2", "Phase 2".
pub(crate) fn names_week(all: &[Token]) -> bool {
    const WORDS: &[&str] = &[
        "week", "weeks", "weekly", "week's", "wk", "wks", "phase", "block", "cycle", "month",
    ];
    let is_short = matches!(all, [Token::Word(it), Token::Number(_), ..] if it == "w");
    is_short
        || all
            .iter()
            .filter_map(Token::word)
            .any(|it| WORDS.contains(&it))
}

/// "Weekly total: 30 km" and "Week 1 total: about 30 km": a label, a length and nothing else.
pub(crate) fn is_total(all: &[Token]) -> bool {
    const LABEL: &[&str] = &[
        "weekly", "overall", "total", "totals", "volume", "mileage", "distance", "about", "around",
    ];
    let all = match all {
        [Token::Word(it), Token::Number(_), rest @ ..] if it == "week" => rest,
        _ => all,
    };
    let is_mark = |it: &Token| matches!(it, Token::Dash | Token::Mark(':' | '.' | '~' | '(' | ')'));
    let is_label = |it: &Token| is_mark(it) || it.word().is_some_and(|it| LABEL.contains(&it));
    let from = all.iter().take_while(|it| is_label(it)).count();
    all.iter().take(from).any(|it| it.word().is_some())
        && length(all, from).is_some_and(|(_, end)| all.iter().skip(end).all(is_mark))
}

/// Whether a date stands anywhere in it.
pub(crate) fn names_date(all: &[Token], today: Day) -> bool {
    (0..all.len()).any(|index| date(all, index, None, today).is_some())
}

type DateRead = Result<Day, NoDate>;

/// The beginning of a day's line.
#[derive(Clone, PartialEq, Debug)]
pub(crate) struct Head {
    /// More than one for "Mon, Wed and Fri: rest". The weekday isn't known for a date that isn't clear.
    pub days: Vec<(Option<u8>, Option<DateRead>)>,
    /// "Sat/Sun": one of them, or both.
    pub is_either: bool,
    /// How many tokens it takes up.
    pub end: usize,
}

pub(crate) fn head(all: &[Token], today: Day) -> Option<Head> {
    let mut head = if weekday(all.first()).is_some() {
        weekdays(all, today)?
    } else {
        let (read, mut end) = date(all, 0, None, today)?;
        // `3/2 marathon` may not be a date at all.
        let is_marked = matches!(
            all.get(end),
            None | Some(Token::Mark(':' | ',' | '(') | Token::Dash)
        );
        if matches!(all.first(), Some(Token::Slashed(..)))
            && !is_marked
            && weekday(all.get(end)).is_none()
        {
            return None;
        }
        // "March 2 (Mon): rest"
        let is_in_marks = matches!(all.get(end), Some(Token::Mark('(' | ',')));
        let mut read = read;
        let named = weekday(all.get(if is_in_marks { end + 1 } else { end }));
        if let Some(named) = named {
            end += if is_in_marks { 2 } else { 1 };
            if all.get(end) == Some(&Token::Mark(')')) {
                end += 1;
            }
            read = date(all, 0, Some(named), today)?.0;
        }
        let weekday = named.or(read.ok().map(Day::weekday));
        Head {
            days: Vec::from([(weekday, Some(read))]),
            is_either: false,
            end,
        }
    };
    while matches!(
        all.get(head.end),
        Some(Token::Mark(':' | ',' | '.') | Token::Dash)
    ) {
        head.end += 1;
    }
    Some(head)
}

fn weekdays(all: &[Token], today: Day) -> Option<Head> {
    let mut days = Vec::from([weekday(all.first())?]);
    let mut is_either = false;
    let mut end = 1;
    loop {
        let (is_range, mut next) = match all.get(end) {
            Some(Token::Hyphen | Token::Dash) => (true, end + 1),
            Some(Token::Mark(',' | '&' | '+' | '/')) => (false, end + 1),
            Some(Token::Word(it)) if it == "and" => (false, end + 1),
            _ => break,
        };
        // "Mon, Wed, and Fri"
        if !is_range && all.get(next).and_then(Token::word) == Some("and") {
            next += 1;
        }
        let Some(day) = weekday(all.get(next)) else {
            break;
        };
        if is_range {
            match days.as_slice() {
                [first] if *first < day => days = (*first..=day).collect(),
                _ => break,
            }
        } else if !days.contains(&day) {
            is_either |= all.get(end) == Some(&Token::Mark('/'));
            days.push(day);
        }
        end = next + 1;
    }
    if all
        .get(end)
        .and_then(Token::word)
        .is_some_and(|it| VERBS.contains(&it))
    {
        return None;
    }

    // "Mon 2026-03-02", "Monday, March 2" and "Mon (3/2)"
    let named = match days.as_slice() {
        [day] => Some(*day),
        _ => None,
    };
    let mut from = end;
    while matches!(all.get(from), Some(Token::Mark(',' | '.' | '('))) {
        from += 1;
    }
    let mut read = None;
    if let Some((found, next)) = date(all, from, named, today) {
        let is_closed = all.get(next) == Some(&Token::Mark(')'));
        end = if is_closed { next + 1 } else { next };
        read = Some(if named.is_some() {
            found
        } else {
            Err(NoDate::DoesNotAgree)
        });
    }
    Some(Head {
        days: days.into_iter().map(|it| (Some(it), read)).collect(),
        is_either,
        end,
    })
}

/// The date that begins here, and the token after it. `named` is the weekday it has to be.
fn date(all: &[Token], from: usize, named: Option<u8>, today: Day) -> Option<(DateRead, usize)> {
    let at = |index: usize| all.get(index);
    let whole = |index: usize| at(index).and_then(Token::whole);
    let year = |index: usize| whole(index).filter(|it| (1_900..=9_999).contains(it));
    let after_ordinal = |index: usize| {
        let is_one = matches!(at(index)?.word()?, "st" | "nd" | "rd" | "th");
        is_one.then_some(index + 1)
    };
    let agrees = |day: Day| named.is_none_or(|it| it == day.weekday());
    let checked = |day: Option<Day>| match day {
        None => Err(NoDate::NoSuchDay),
        Some(day) if agrees(day) => Ok(day),
        Some(_) => Err(NoDate::DoesNotAgree),
    };
    let day_in = |month: u32, day: u32, year: Option<u32>| match year {
        Some(year) => Day::new(year, month, day),
        None => Day::nearest(month, day, today),
    };

    match at(from)? {
        Token::Date(day) => Some((checked(*day), from + 1)),
        Token::Slashed(first, second, year) => {
            let mut both = Vec::from([day_in(*first, *second, *year)]);
            if first != second {
                both.push(day_in(*second, *first, *year));
            }
            both.retain(Option::is_some);
            let is_one = !both.is_empty();
            both.retain(|it| it.is_some_and(agrees));
            let read = match both.as_slice() {
                [Some(day)] => Ok(*day),
                [] if is_one => Err(NoDate::DoesNotAgree),
                [] => Err(NoDate::NoSuchDay),
                _ => Err(NoDate::NotClear),
            };
            Some((read, from + 1))
        }
        // "March 2", "Mar 2nd, 2026"
        Token::Word(_) => {
            let month = u32::from(place(&MONTHS, at(from))?);
            let skip = if at(from + 1) == Some(&Token::Mark('.')) {
                2
            } else {
                1
            };
            let day = whole(from + skip).filter(|it| *it < 100)?;
            let end = after_ordinal(from + skip + 1).unwrap_or(from + skip + 1);
            let has_comma = at(end) == Some(&Token::Mark(','));
            let place = if has_comma { end + 1 } else { end };
            let year = year(place);
            let end = if year.is_some() { place + 1 } else { end };
            Some((checked(day_in(month, day, year)), end))
        }
        // "2 March", "2nd of March 2026"
        Token::Number(_) => {
            let day = whole(from).filter(|it| *it < 100)?;
            let mut end = after_ordinal(from + 1).unwrap_or(from + 1);
            if at(end).and_then(Token::word) == Some("of") {
                end += 1;
            }
            let month = u32::from(place(&MONTHS, at(end))?);
            let year = year(end + 1);
            let end = if year.is_some() { end + 2 } else { end + 1 };
            Some((checked(day_in(month, day, year)), end))
        }
        _ => None,
    }
}

/// The line above the days of a week.
#[derive(Clone, PartialEq, Debug)]
pub(crate) struct Heading {
    pub number: Option<u32>,
    pub start: DateRead,
    /// It says more than which week it is, from the token `end` on.
    pub has_more: bool,
    pub end: usize,
    /// Where it begins: "Here's your plan for next week (March 2 – 8)".
    pub begin: usize,
}

pub(crate) fn heading(all: &[Token], today: Day) -> Option<Heading> {
    if weekday(all.first()).is_some() {
        return None;
    }
    // "March 2 – March 8"
    if let Some((start, next)) = monday(all, 0, today) {
        let (start, end) = range(all, next, start, today)?;
        return Some(Heading {
            number: None,
            start,
            has_more: end < all.len(),
            end,
            begin: 0,
        });
    }
    // Also "Block 2 – Week 5", and further on in a line that ends with a colon.
    let most = if all.last() == Some(&Token::Mark(':')) {
        8
    } else {
        4
    };
    let from = (0..=most).find_map(|index| match all.get(index)?.word()? {
        "week" | "wk" => Some(index + 1),
        "w" if index == 0 && matches!(all.get(1), Some(Token::Number(_))) => Some(1),
        "w" if all.get(index + 1) == Some(&Token::Mark('/'))
            && all.get(index + 2)?.word() == Some("c") =>
        {
            Some(index + 3)
        }
        _ => None,
    })?;
    let is_beginning = from == 1
        || all.get(1) == Some(&Token::Mark('/'))
        || from == 2
            && matches!(
                all.first().and_then(Token::word),
                Some("the" | "this" | "next")
            );
    let word = |back: usize| all.get(from.checked_sub(back)?)?.word();
    let begin = match (word(1), word(2)) {
        _ if is_beginning => 0,
        (Some("week" | "wk"), Some("the" | "this" | "next" | "your")) => from - 2,
        _ => from - 1,
    };
    let mut is_of = from == 3 && all.get(1) == Some(&Token::Mark('/'));
    let mut number = None;
    let mut start = None;
    let mut index = from;
    let mut has_mark = false;
    while let Some(token) = all.get(index) {
        if (is_of || number.is_some())
            && let Some((read, next)) = monday(all, index, today)
        {
            let (read, next) = range(all, next, read, today).unwrap_or((read, next));
            start = Some(read);
            index = next;
            break;
        }
        match token {
            // "Week 1 (Mon Mar 9)". On another day of the week the date isn't read.
            Token::Word(_)
                if weekday(Some(token)) == Some(1)
                    && monday(all, after_comma(all, index + 1), today).is_some() => {}
            Token::Number(_) if number.is_none() && !is_of => {
                number = Some(token.whole().filter(|it| *it < 100)?);
            }
            Token::Word(it) if it == "of" => {
                // "Week 1 of 8"
                let total = all.get(index + 1).and_then(Token::whole);
                if number.is_some() && total.is_some() && monday(all, index + 1, today).is_none() {
                    index += 1;
                } else {
                    is_of = true;
                }
            }
            Token::Word(it)
                if matches!(
                    it.as_str(),
                    "commencing" | "starting" | "beginning" | "from"
                ) =>
            {
                is_of = true;
            }
            Token::Mark(':' | ',' | '(') | Token::Dash => {
                has_mark = true;
                // "Week: 2026-03-02"
                is_of |= number.is_none();
            }
            _ => break,
        }
        index += 1;
    }
    let is_mark =
        |it: &&Token| matches!(it, Token::Mark(':' | ',' | '(' | ')' | '.') | Token::Dash);
    let rest = all.get(index..).unwrap_or_default();
    let has_more = !rest.iter().all(|it| is_mark(&it));
    let ends_well = !has_more || rest.first().as_ref().is_some_and(is_mark);
    let is_about = rest
        .first()
        .and_then(Token::word)
        .is_some_and(|it| VERBS.contains(&it));
    let is_heading = match (&start, number) {
        (Some(_), _) => ends_well,
        (None, Some(_)) => !is_about,
        // "Week of the 2nd": a week, but which one?
        (None, None) if is_of && !has_mark => is_beginning && rest.len() <= 6,
        (None, None) => is_beginning && !has_more,
    };
    let unknown = if is_of && has_more {
        NoDate::NotClear
    } else {
        NoDate::NotSaid
    };
    // A second number or a date in it that wasn't read: which one counts? How far the week goes says nothing of that.
    let has_other = |index: usize| match rest.get(index) {
        Some(Token::Number(_)) => !unit_at(rest, index + 1),
        Some(Token::Date(_) | Token::Slashed(..)) => true,
        _ => false,
    };
    let is_unknown = start.is_none() && (0..rest.len()).any(has_other);
    is_heading.then_some(Heading {
        number: number.filter(|_| !is_unknown),
        start: start.unwrap_or(Err(if is_unknown {
            NoDate::NotClear
        } else {
            unknown
        })),
        has_more: has_more || begin > 0,
        end: index,
        begin,
    })
}

fn after_comma(all: &[Token], index: usize) -> usize {
    index + usize::from(all.get(index) == Some(&Token::Mark(',')))
}

/// The date of a week has to be its Monday. On another day some mean the week around it, and some the 7 days from it.
fn monday(all: &[Token], from: usize, today: Day) -> Option<(DateRead, usize)> {
    let (read, end) = date(all, from, Some(1), today)?;
    Some((
        read.map_err(|it| match it {
            NoDate::DoesNotAgree => NoDate::NotMonday,
            it => it,
        }),
        end,
    ))
}

/// "– March 8" or "to 8". `None` if no range follows.
fn range(all: &[Token], from: usize, start: DateRead, today: Day) -> Option<(DateRead, usize)> {
    let is_range = match all.get(from)? {
        Token::Dash | Token::Mark('-') => true,
        it => matches!(it.word(), Some("to" | "through" | "until")),
    };
    if !is_range {
        return None;
    }
    // "– Sun Mar 15"
    let from = from + usize::from(weekday(all.get(from + 1)).is_some());
    let (last, end) = match date(all, from + 1, None, today) {
        Some((read, end)) => (read.ok().map(|it| it.parts().2), end),
        None => {
            let last = all.get(from + 1)?.whole().filter(|it| *it <= 31)?;
            // "to 8th"
            let end = match all.get(from + 2).and_then(Token::word) {
                Some("st" | "nd" | "rd" | "th") => from + 3,
                _ => from + 2,
            };
            // "March 2 – 8 km easy"
            let is_end = matches!(
                all.get(end),
                None | Some(Token::Mark(':' | ',' | ')' | '.') | Token::Dash)
            );
            (is_end.then_some(Some(last))?, end)
        }
    };
    let read = start.and_then(|start| {
        let sunday = start.plus(6).parts().2;
        if last == Some(sunday) {
            Ok(start)
        } else {
            Err(NoDate::DoesNotAgree)
        }
    });
    Some((read, end))
}
