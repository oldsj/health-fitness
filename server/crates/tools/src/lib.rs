//! What Claude can look up in one person's records: how a run went, what is left this week, why today is a day of
//! rest. Claude inside the app and an MCP server can ask by the same table. What each tool says, and what never goes
//! out, is in docs/questions.md.
//!
//! **Rules decide, tools report.** The picks are made on the phone and the watch. A tool says what was picked and
//! why, from what was saved. It never works out a pick, a limit or the state of a sore spot, and it can't write. What
//! Claude would like to change is a proposal, in `propose`.
mod answer;
mod day;
mod exercises;
mod input;
mod lifting;
mod listed;
mod one_lift;
mod open;
mod picks;
pub mod propose;
mod read;
mod rest;
mod routine;
mod standing;
#[cfg(test)]
mod tests;
mod tool;
mod training;

pub use answer::MAX_BYTES;
pub use day::Day;
pub use input::Wrong;
pub use open::{Group, Shared};
pub use read::{Edit, Records, Row};

use answer::{Answer, Part};
use input::{Field, Input};
use open::Group::{PainAndIllness, SleepAndHeart};
use read::Reader;
use serde_json::Value;

/// One thing to look up.
pub struct Tool {
    pub name: &'static str,
    /// For Claude: what it answers, and how to read the answer.
    pub about: &'static str,
    /// The kinds of records that it reads, if all groups are open.
    kinds: &'static [&'static str],
    /// The groups it has something of. It says so if they are closed.
    groups: &'static [Group],
    /// Without this one it has nothing to say.
    needs: Option<Group>,
    takes: &'static [Field],
    tell: fn(&Asked<'_>) -> Result<Answer, Wrong>,
}

/// Every tool there is.
pub const TOOLS: &[Tool] = &[
    tool::today::TOOL,
    tool::week::TOOL,
    tool::runs::TOOL,
    tool::lifts::TOOL,
    tool::lift_workouts::TOOL,
    tool::nights::TOOL,
    tool::before::TOOL,
    tool::sore_spots::TOOL,
    tool::goal::TOOL,
];

/// Which list of what can go out this is. **Raise it whenever something more can,** and change the page that asks in
/// the app with it: a yes counts only for the list that the person saw. Nothing notices yet if you forget.
pub const LIST: u32 = 1;

/// One question.
pub(crate) struct Asked<'a> {
    reader: Reader<'a>,
    today: Day,
    input: Input,
}

impl Tool {
    /// What it takes, as the JSON schema of an object.
    pub fn takes(&self) -> Value {
        input::schema(self.takes)
    }

    /// The only kinds of records it needs, so the caller has to open no others.
    pub fn kinds(&self, shared: Shared) -> Vec<&'static str> {
        let kinds = self.kinds.iter().copied();
        kinds
            .filter(|kind| read::open(kind, shared).is_some())
            .collect()
    }

    /// Answers a question from one person's records.
    ///
    /// - `today` is the person's own date. The records hold their own days, so no time zone is needed.
    /// - `shared` says which groups may be used. By default none is.
    /// - `sent` is what Claude sent, unchecked.
    pub fn answer(
        &self,
        records: &dyn Records,
        today: Day,
        shared: Shared,
        sent: &Value,
    ) -> Result<Value, Wrong> {
        let input = input::read(self.takes, sent)?;
        let reader = Reader::new(records, shared, self.kinds);
        let asked = Asked {
            reader,
            today,
            input,
        };
        let mut answer = if self.needs.is_some_and(|group| !shared.has(group)) {
            Answer::new(Part::new())
        } else {
            (self.tell)(&asked)?
        };
        let closed = self.groups.iter().filter(|group| !shared.has(**group));
        let closed: Vec<_> = closed.map(|group| group.name()).collect();
        if !closed.is_empty() {
            answer.head.set("not_shared", closed);
        }
        let unreadable = asked.reader.unreadable();
        answer.head.count("records_not_readable", unreadable);
        Ok(answer.fit())
    }
}

/// Said in place of a reason that isn't shared, or that nobody has listed yet, and of a pick that may not stand
/// anymore. It doesn't say which, so it has to be true for all of them.
const LIMIT: &str = "A limit that isn't shared here is on, or may be. The app has the reason.";

/// The same for a pick that may not stand, if sore spots and illness are shared.
const SINCE: &str = "Something was reported or changed after the app's last pick, so what it picked may not stand. \
    The app decides: look there.";

const NOT_KNOWN: &str = "not known here";

impl Asked<'_> {
    fn shares_sleep(&self) -> bool {
        self.reader.shared.has(SleepAndHeart)
    }

    /// Sore spots and illness, and how the person feels.
    fn shares_feelings(&self) -> bool {
        self.reader.shared.has(PainAndIllness)
    }

    /// Says that what the app picked may not stand. Without the group that a stop belongs to it says no more than that
    /// there may be a limit, whatever was reported.
    fn may_not_stand(&self, head: &mut Part) {
        if self.shares_feelings() {
            head.set("reported_since", SINCE);
        } else {
            head.set("limit", LIMIT);
        }
    }
}
