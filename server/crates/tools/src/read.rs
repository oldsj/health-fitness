//! The way from the caller's records to what a tool may see of them.
use crate::{
    input::Period,
    listed::LISTED,
    open::{Key, Open, Seen, Shared},
};
use records::json;
use std::cell::Cell;

/// One record that isn't deleted.
#[derive(Clone, Copy)]
pub struct Row<'a> {
    pub id: &'a str,
    pub edited_at: &'a str,
    pub device_id: &'a str,
    /// Its JSON text.
    pub body: &'a str,
}

/// One person's records, to read. There is no way to change one, or to ask for somebody else's.
///
/// If a record can't be opened, remember that and refuse the question. An answer without it would look whole.
pub trait Records {
    /// Every record of a kind, in any order. `since` is a moment, as text: what was last edited before it isn't
    /// needed, so it can be left out without opening it.
    fn each(&self, kind: &str, since: Option<&str>, take: &mut dyn FnMut(Row<'_>));
    /// One record, if it is there.
    fn one(&self, kind: &str, id: &str, take: &mut dyn FnMut(Row<'_>));
}

/// A record as a tool sees it.
pub(crate) struct Found {
    pub id: Key,
    /// Of two edits, the later one is higher. The same on every device.
    pub made: (Key, Key, Key),
    pub body: Seen,
}

pub(crate) struct Reader<'a> {
    records: &'a dyn Records,
    pub shared: Shared,
    kinds: &'static [&'static str],
    unreadable: Cell<usize>,
}

impl<'a> Reader<'a> {
    pub fn new(records: &'a dyn Records, shared: Shared, kinds: &'static [&'static str]) -> Self {
        Reader {
            records,
            shared,
            kinds,
            unreadable: Cell::new(0),
        }
    }

    pub fn all(&self, kind: &'static str) -> Vec<Found> {
        self.read(kind, None, |_| true)
    }

    /// Those about a day of this time. Something about a day is never saved before it began, and nowhere does it
    /// begin more than a day before it does in UTC, so what was last edited earlier can stay closed.
    pub fn about(&self, kind: &'static str, days: Period) -> Vec<Found> {
        let since = format!("{}T00:00:00.000Z", days.from.plus(-1).text());
        self.read(kind, Some(since), |found| {
            found.body.day("day").is_some_and(|day| days.has(day))
        })
    }

    fn read(
        &self,
        kind: &'static str,
        since: Option<String>,
        keep: impl Fn(&Found) -> bool,
    ) -> Vec<Found> {
        let mut found = Vec::new();
        if let Some(open) = self.open(kind) {
            let take = &mut |row: Row<'_>| found.extend(self.see(open, row).filter(&keep));
            self.records.each(kind, since.as_deref(), take);
        }
        found
    }

    pub fn one(&self, kind: &'static str, id: &Key) -> Option<Found> {
        let mut found = None;
        if let (Some(open), Key::Text(id)) = (self.open(kind), id) {
            let take = &mut |row: Row<'_>| found = self.see(open, row);
            self.records.one(kind, id, take);
        }
        found
    }

    /// `None` for a kind that the tool doesn't name, or that nobody may see.
    fn open(&self, kind: &'static str) -> Option<&'static Open> {
        debug_assert!(self.kinds.contains(&kind), "the tool doesn't name {kind}");
        let is_named = self.kinds.contains(&kind);
        open(kind, self.shared).filter(|_| is_named)
    }

    fn see(&self, open: &Open, row: Row<'_>) -> Option<Found> {
        let Ok(body) = json::parse(row.body) else {
            self.unreadable.set(self.unreadable.get() + 1);
            return None;
        };
        let text = |text: &str| Key::Text(text.into());
        Some(Found {
            id: text(row.id),
            made: (text(row.edited_at), text(row.device_id), text(row.id)),
            body: open.see(&body, self.shared)?,
        })
    }

    pub fn unreadable(&self) -> usize {
        self.unreadable.get()
    }
}

/// How a kind may be seen. `None` if all of it is closed.
pub(crate) fn open(kind: &str, shared: Shared) -> Option<&'static Open> {
    let (_, open) = LISTED.iter().find(|(name, _)| *name == kind)?;
    match open {
        Open::Never => None,
        Open::With(group, _) if !shared.has(*group) => None,
        open => Some(open),
    }
}
