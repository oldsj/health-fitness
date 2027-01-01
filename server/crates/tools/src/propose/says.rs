//! A sentence from outside. It is shown as text beside "Claude says", and nothing reads it.

/// The most characters of it.
pub(super) const MOST: usize = 200;

pub(super) struct Says {
    pub text: String,
    pub was_cut: bool,
}

/// Everything that Unicode says to show nothing for (`Default_Ignorable_Code_Point`), the signs around notes
/// between lines, and two that are drawn empty: the blank of Braille and a note without a head.
fn is_hidden(c: char) -> bool {
    matches!(c, '\u{ad}' | '\u{34f}' | '\u{61c}' | '\u{115f}'..='\u{1160}' | '\u{17b4}'..='\u{17b5}'
        | '\u{180b}'..='\u{180f}' | '\u{200b}'..='\u{200f}' | '\u{2028}'..='\u{202e}'
        | '\u{2060}'..='\u{206f}' | '\u{2800}' | '\u{3164}' | '\u{fe00}'..='\u{fe0f}' | '\u{feff}'
        | '\u{ffa0}' | '\u{fff0}'..='\u{fffb}' | '\u{1bca0}'..='\u{1bca3}' | '\u{1d159}'
        | '\u{1d173}'..='\u{1d17a}' | '\u{e0000}'..='\u{e0fff}')
}

/// One line, without anything that can't be seen or that turns the text around.
pub(super) fn tidy(sent: &str) -> Says {
    // A break of a line is a space, and other signs that only steer a screen are nothing.
    let seen = sent
        .chars()
        .filter(|c| c.is_whitespace() || !(c.is_control() || is_hidden(*c)));
    let seen: String = seen.collect();
    let line = seen.split_whitespace().collect::<Vec<_>>().join(" ");
    let mut text: String = line.chars().take(MOST).collect();
    text.truncate(text.trim_end().len());
    Says {
        was_cut: text.len() < line.len(),
        text,
    }
}
