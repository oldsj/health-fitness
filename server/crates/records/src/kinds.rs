//! Every kind the server takes.
use crate::schema::{Library, Schema, Unknown};
use std::sync::LazyLock;

/// How two versions of a record meet, the same as `MergeRule` in packages/Store.
#[derive(Clone, Copy, PartialEq)]
pub enum Merge {
    /// The later edit replaces the earlier. Only these can be deleted, see record.json.
    Latest,
    /// Never changed. If two devices made it, the first one stays.
    AddOnly,
    /// Each part of the body has a rule of its own, see merge.rs.
    ByField,
}
use Merge::{AddOnly, ByField, Latest};

macro_rules! schema {
    ($file:literal) => {
        include_str!(concat!("../../../../schemas/", $file, ".json"))
    };
}

/// Schemas by number, as text. Old numbers stay.
type Files = &'static [(u32, &'static str)];

const KINDS: &[(&str, Merge, Files)] = &[
    ("answer", AddOnly, &[(1, schema!("kinds/answer.1"))]),
    (
        "availability",
        Latest,
        &[(1, schema!("kinds/availability.1"))],
    ),
    ("config", AddOnly, &[(1, schema!("kinds/config.1"))]),
    (
        "daily_metric",
        Latest,
        &[
            (1, schema!("kinds/daily_metric.1")),
            (2, schema!("kinds/daily_metric.2")),
        ],
    ),
    ("day_feel", ByField, &[(1, schema!("kinds/day_feel.1"))]),
    ("exercise", Latest, &[(1, schema!("kinds/exercise.1"))]),
    ("first_plan", AddOnly, &[(1, schema!("kinds/first_plan.1"))]),
    ("goal", Latest, &[(1, schema!("kinds/goal.1"))]),
    ("gym", Latest, &[(1, schema!("kinds/gym.1"))]),
    ("hand_move", Latest, &[(1, schema!("kinds/hand_move.1"))]),
    ("health_day", Latest, &[(1, schema!("kinds/health_day.1"))]),
    (
        "issued_plan",
        Latest,
        &[(1, schema!("kinds/issued_plan.1"))],
    ),
    ("lift_event", AddOnly, &[(1, schema!("kinds/lift_event.1"))]),
    ("notice", AddOnly, &[(1, schema!("kinds/notice.1"))]),
    ("pain_check", ByField, &[(1, schema!("kinds/pain_check.1"))]),
    ("pain_issue", ByField, &[(1, schema!("kinds/pain_issue.1"))]),
    ("pick", AddOnly, &[(1, schema!("kinds/pick.1"))]),
    ("pick_start", AddOnly, &[(1, schema!("kinds/pick_start.1"))]),
    ("plan_week", Latest, &[(1, schema!("kinds/plan_week.1"))]),
    (
        "planned_session",
        Latest,
        &[(1, schema!("kinds/planned_session.1"))],
    ),
    ("profile", Latest, &[(1, schema!("kinds/profile.1"))]),
    ("proposal", Latest, &[(1, schema!("kinds/proposal.1"))]),
    (
        "proposal_answer",
        AddOnly,
        &[(1, schema!("kinds/proposal_answer.1"))],
    ),
    ("result", Latest, &[(1, schema!("kinds/result.1"))]),
    (
        "routine_version",
        AddOnly,
        &[(1, schema!("kinds/routine_version.1"))],
    ),
    ("run_effort", Latest, &[(1, schema!("kinds/run_effort.1"))]),
    (
        "run_session",
        Latest,
        &[(1, schema!("kinds/run_session.1"))],
    ),
    (
        "track_event",
        AddOnly,
        &[(1, schema!("kinds/track_event.1"))],
    ),
    (
        "user_override",
        AddOnly,
        &[(1, schema!("kinds/user_override.1"))],
    ),
    ("visit", AddOnly, &[(1, schema!("kinds/visit.1"))]),
    ("workout", Latest, &[(1, schema!("kinds/workout.1"))]),
];

pub fn merge_rule(kind: &str) -> Option<Merge> {
    KINDS
        .iter()
        .find(|(name, ..)| *name == kind)
        .map(|(_, rule, _)| *rule)
}

/// A day's reading from Apple Health. There are years of them, so whatever else there is goes before them.
pub fn is_reading(kind: &str) -> bool {
    kind == "health_day"
}

/// Whether a version that was replaced or deleted stays for a while. A reading changes many times a day and is never
/// put back, and what the user deletes in Apple Health has to be gone here. A proposal that nobody took has no use
/// later.
pub fn keeps_versions(kind: &str) -> bool {
    !is_reading(kind) && kind != "proposal"
}

pub struct Kinds {
    pub library: Library,
    /// A whole record, whatever its kind.
    pub record: Schema,
    pub bodies: Vec<(&'static str, Vec<(u32, Schema)>)>,
}

/// Read once, when the first record comes in.
pub static LOADED: LazyLock<Result<Kinds, Unknown>> = LazyLock::new(|| {
    let mut library = Library::default();
    library.load("common.json", schema!("common"))?;
    let record = library.load("record.json", schema!("record"))?;
    let mut bodies = Vec::new();
    for (kind, _, files) in KINDS {
        let mut schemas = Vec::new();
        for (number, text) in *files {
            schemas.push((
                *number,
                library.load(&format!("{kind}.{number}.json"), text)?,
            ));
        }
        bodies.push((*kind, schemas));
    }
    if !library.is_complete() {
        return Err(Unknown("a reference that leads nowhere".into()));
    }
    Ok(Kinds {
        library,
        record,
        bodies,
    })
});
