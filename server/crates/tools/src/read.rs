//! The way from the caller's records to what a tool may see of them.
use crate::{
    day::{Day, Moment},
    input::Period,
    listed::LISTED,
    open::{Key, Open, Seen, Shared},
    propose::Last,
    standing::{Held, SAID, Said},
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

/// When and where a record was last edited.
#[derive(Clone, Copy)]
pub struct Edit<'a> {
    pub edited_at: &'a str,
    pub device_id: &'a str,
    /// Its JSON text, or `None` if it was deleted.
    pub body: Option<&'a str>,
}

/// One person's records, to read. There is no way to change one, or to ask for somebody else's.
///
/// If a record can't be opened, remember that and refuse the question. An answer without it would look whole.
pub trait Records {
    /// The records of a kind that were last edited from this moment on, deleted ones too. This is asked for kinds
    /// that aren't shared as well: only when something was said and on which device is read, to see whether a pick
    /// still stands.
    fn edits(&self, kind: &str, since: &str, take: &mut dyn FnMut(Edit<'_>));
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
    /// Of a pick, to see whether it still stands.
    pub held: Held,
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

    /// What the person said on each device, from this day on: only when it was last.
    pub fn said(&self, from: Day) -> Said {
        let since = start(from);
        let mut said = Said::since(Moment::parse(&since));
        for kind in SAID {
            self.records
                .edits(kind, &since, &mut |edit| said.hear(&edit));
        }
        said
    }

    pub fn all(&self, kind: &'static str) -> Vec<Found> {
        self.read(kind, None, |_| true)
    }

    /// Those about a day of this time. Something about a day is never saved before it began, and nowhere does it
    /// begin more than a day before it does in UTC, so what was last edited earlier can stay closed.
    pub fn about(&self, kind: &'static str, days: Period) -> Vec<Found> {
        let since = start(days.from);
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
            held: Held::read(&body),
            body: open.see(&body, self.shared)?,
        })
    }

    /// The last proposal. What Claude said in it stays in there.
    pub fn proposal(&self, today: Day) -> Option<Last> {
        Last::read(self.records, today)
    }

    pub fn unreadable(&self) -> usize {
        self.unreadable.get()
    }
}

/// Before a day began anywhere.
fn start(day: Day) -> String {
    format!("{}T00:00:00.000Z", day.plus(-1).text())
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
