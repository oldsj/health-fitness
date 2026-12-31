//! A sentence from outside. It is shown as text beside "Claude says", and nothing reads it.

/// The most characters of it.
pub(super) const MOST: usize = 200;

pub(super) struct Says {
    pub text: String,
    pub was_cut: bool,
}

/// One line, without anything that can't be seen or that turns the text around.
pub(super) fn tidy(sent: &str) -> Says {
    let is_hidden = |c: char| {
        matches!(c, '\u{ad}' | '\u{61c}' | '\u{180e}' | '\u{200b}'..='\u{200f}' | '\u{2028}'..='\u{202e}'
            | '\u{2060}'..='\u{206f}' | '\u{feff}' | '\u{fff9}'..='\u{fffb}' | '\u{e0000}'..='\u{e0fff}')
    };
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
