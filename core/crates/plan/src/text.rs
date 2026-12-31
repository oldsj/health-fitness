//! The words of the text, as they may be shown: plain, on one line and never long.
use alloc::string::String;
use alloc::vec::Vec;

/// The most of any sentence or line that is kept.
pub(crate) const MOST_CHARACTERS: usize = 200;

/// The line without the marks of a chat (bold, headings, bullets), and without characters that nobody sees
/// but that can turn or hide text.
pub(crate) fn tidy(line: &str) -> String {
    let seen: Vec<char> = line
        .chars()
        .map(|it| if it.is_whitespace() { ' ' } else { it })
        .filter(|it| !it.is_control() && !is_hidden(*it))
        .collect();
    let near = |it: Option<&char>| it.is_some_and(char::is_ascii_digit);
    let first = seen.iter().position(|it| *it != ' ').unwrap_or(0);
    let mut stars = 0_usize;
    let mut text = String::new();
    for (index, &it) in seen.iter().enumerate() {
        match it {
            '`' | '_' => {}
            '*' => {
                let before = seen.iter().take(index).rev().find(|it| **it != ' ');
                let after = seen.iter().skip(index + 1).find(|it| **it != ' ');
                let beside =
                    |it: Option<usize>| it.and_then(|it| seen.get(it)).is_none_or(|it| *it == ' ');
                if near(before) && near(after) {
                    text.push('x');
                } else if beside(index.checked_sub(1)) && beside(Some(index + 1)) {
                    // A bullet, or the mark of a footnote.
                    if index != first {
                        text.push('*');
                    }
                } else {
                    stars += 1;
                }
            }
            _ => text.push(it),
        }
    }
    // Bold needs one at each end. What is left over belongs to a footnote.
    if stars % 2 == 1 {
        text.push('*');
    }
    let mut rest = text.trim_matches([' ', ',']);
    loop {
        let short = rest
            .trim_start_matches(['#', '>', '•', '◦', '▪', '●', '·'])
            .trim_start();
        let short = ["- ", "+ ", "– ", "[ ] ", "[x] "]
            .iter()
            .fold(short, |it, mark| it.strip_prefix(mark).unwrap_or(it))
            .trim_start();
        let short = without_number(short);
        if short.len() == rest.len() {
            break;
        }
        rest = short;
    }
    let mut words = String::new();
    for word in rest.split(' ').filter(|it| !it.is_empty()) {
        if !words.is_empty() && word != "," {
            words.push(' ');
        }
        words.push_str(word);
    }
    words
}

/// "2. Tuesday" and "2) Tuesday", as in a list.
fn without_number(text: &str) -> &str {
    let after = text.trim_start_matches(|it: char| it.is_ascii_digit());
    if after.len() == text.len() || text.len() - after.len() > 2 {
        return text;
    }
    after
        .strip_prefix(". ")
        .or(after.strip_prefix(") "))
        .map_or(text, str::trim_start)
}

/// Marks without a width, and the ones that turn the direction of the text.
fn is_hidden(it: char) -> bool {
    matches!(it,
        '\u{ad}' | '\u{61c}' | '\u{180e}' | '\u{200b}'..='\u{200f}' | '\u{202a}'..='\u{202e}'
        | '\u{2060}'..='\u{206f}' | '\u{fe00}'..='\u{fe0f}' | '\u{feff}' | '\u{fff9}'..='\u{fffb}'
        | '\u{e0000}'..='\u{e0fff}')
}

/// At most `MOST_CHARACTERS`, with a mark where something is missing.
pub(crate) fn cut(text: &str) -> String {
    let text = text.trim();
    if text.chars().count() <= MOST_CHARACTERS {
        return text.into();
    }
    let mut short: String = text.chars().take(MOST_CHARACTERS - 1).collect();
    short.truncate(short.trim_end().len());
    short.push('…');
    short
}

/// Where a sentence ends and another one begins: the bytes after its mark.
pub(crate) fn sentence_ends(text: &str) -> impl Iterator<Item = usize> {
    let mut before = ' ';
    text.char_indices().filter_map(move |(index, it)| {
        let is_end = it == ' ' && matches!(before, '.' | '!' | '?' | '…');
        before = it;
        is_end.then_some(index)
    })
}

/// The first sentence and what comes after it.
pub(crate) fn first_sentence(text: &str) -> (&str, &str) {
    let end = sentence_ends(text)
        // "Sure!" says nothing.
        .find(|end| {
            text.get(..*end)
                .is_some_and(|it| it.split(' ').count() >= 3)
        })
        .unwrap_or(text.len());
    let (first, rest) = text.split_at_checked(end).unwrap_or((text, ""));
    (first.trim(), rest.trim())
}

/// Each sentence, and the rest as one when there are far too many.
pub(crate) fn sentences(text: &str) -> Vec<&str> {
    const MOST: usize = 8;
    let mut all = Vec::new();
    let mut from = 0;
    for end in sentence_ends(text).take(MOST).chain([text.len()]) {
        all.extend(text.get(from..end));
        from = end;
    }
    all
}

/// The cells of a row in a table, with bars or with tabs. `None` for any other line.
pub(crate) fn cells(line: &str) -> Option<Vec<String>> {
    let line = line.trim();
    // "-	Tue" is a list.
    let line = ["-	", "*	", "•	"]
        .iter()
        .fold(line, |it, mark| it.strip_prefix(mark).unwrap_or(it));
    let mark = if line.contains('|') { '|' } else { '\t' };
    if !line.contains(mark) {
        return None;
    }
    let line = line.strip_prefix('|').unwrap_or(line);
    let line = line.strip_suffix('|').unwrap_or(line);
    Some(line.split(mark).map(tidy).collect())
}

/// Whether these are words to read, and not a part of a workout that nobody understood.
pub(crate) fn is_sentence(text: &str) -> bool {
    text.trim_end_matches(['"', '”', ')', '’'])
        .ends_with(['.', '!', '?', '…'])
        && text.split(' ').count() >= 3
}
