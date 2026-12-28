//! All runs of one week together.
use alloc::vec::Vec;
use vstd::prelude::*;

use crate::today::{Kind, Run};

verus! {

/// A day of the week that is over, or today so far.
pub struct Done {
    /// What was run, as far as it was seen. A race doesn't count.
    pub meters: u32,
    /// Nothing can be missing from it.
    pub knows_all: bool,
}

/// What is known of the week and the ones before it.
pub struct Week {
    /// What they usually run in one. `None` if nobody knows, or if it is next to nothing.
    pub usual: Option<u32>,
    /// How much a week may grow, in hundredths, or this many meters if that is more.
    pub step_percent: u32,
    pub step_meters: u32,
    /// The smallest limit: for someone without a usual week.
    pub start: u32,
    /// The most that the rules give the week. `None` if nothing does, such as a break or a sore spot.
    pub limit: Option<u32>,
    /// Each day of it so far.
    pub done: Vec<Done>,
}

/// What the week may come to.
pub open spec fn limit(week: Week) -> int {
    let grown = match week.usual {
        Some(usual) => {
            let step = usual * week.step_percent / 100;
            usual + if step > week.step_meters { step } else { week.step_meters as int }
        },
        None => 0,
    };
    let most = if grown > week.start { grown } else { week.start as int };
    match week.limit {
        Some(limit) if limit < most => limit as int,
        _ => most,
    }
}

/// What the days so far count for. One that nobody knows all of counts as `share` at least, never as zero.
pub open spec fn counted(done: Seq<Done>, share: int) -> int
    decreases done.len(),
{
    if done.len() == 0 {
        0
    } else {
        let it = done.last();
        counted(done.drop_last(), share) + if it.knows_all || it.meters > share { it.meters as int } else { share }
    }
}

/// An even share of the week, rounded up.
pub open spec fn share(week: Week) -> int {
    (limit(week) + 6) / 7
}

/// What is left of the limit for the rest of the week.
pub open spec fn room(week: Week) -> int {
    let left = limit(week) - counted(week.done@, share(week));
    if left > 0 { left } else { 0 }
}

/// All of these but the races.
pub open spec fn total(runs: Seq<Run>) -> int
    decreases runs.len(),
{
    if runs.len() == 0 {
        0
    } else {
        total(runs.drop_last()) + if runs.last().kind is Race { 0 } else { runs.last().meters as int }
    }
}

fn find_limit(week: &Week) -> (most: u64)
    ensures
        most == limit(*week),
{
    let mut most = week.start as u64;
    if let Some(usual) = week.usual {
        proof {
            crate::today::product_fits(usual, week.step_percent);
        }
        let mut step = usual as u64 * week.step_percent as u64 / 100;
        if step < week.step_meters as u64 {
            step = week.step_meters as u64;
        }
        if usual as u64 + step > most {
            most = usual as u64 + step;
        }
    }
    match week.limit {
        Some(limit) if (limit as u64) < most => limit as u64,
        _ => most,
    }
}

/// How far they may still run this week, in meters.
pub fn find_room(week: &Week) -> (most: u64)
    ensures
        most == room(*week),
{
    let limit = find_limit(week);
    let share = limit / 7 + if limit.is_multiple_of(7) { 0 } else { 1 };
    assert(share == (limit + 6) / 7);
    let mut left = limit;
    for i in 0..week.done.len()
        invariant
            share == (limit + 6) / 7,
            left == if limit > counted(week.done@.take(i as int), share as int) {
                limit - counted(week.done@.take(i as int), share as int)
            } else {
                0
            },
    {
        assert(week.done@.take(i + 1).drop_last() =~= week.done@.take(i as int));
        let it = &week.done[i];
        let meters = if it.knows_all || it.meters as u64 > share { it.meters as u64 } else { share };
        left = left.saturating_sub(meters);
    }
    assert(week.done@.take(week.done@.len() as int) =~= week.done@);
    left
}

/// The runs planned for the rest of the week, each as far as the week has room for it. 0 is no run. A race stays
/// as it is.
pub fn pass(runs: &[Run], week: &Week) -> (passed: Vec<Run>)
    ensures
        passed.len() == runs.len(),
        forall|i: int|
            0 <= i < runs.len() ==> {
                &&& #[trigger] passed[i].kind == runs[i].kind
                &&& passed[i].meters <= runs[i].meters
                &&& runs[i].kind is Race ==> passed[i].meters == runs[i].meters
            },
        total(passed@) <= room(*week),
{
    let mut left = find_room(week);
    let ghost start = left as int;
    let mut passed: Vec<Run> = Vec::new();
    for i in 0..runs.len()
        invariant
            start == room(*week),
            passed.len() == i,
            forall|j: int|
                0 <= j < i ==> {
                    &&& #[trigger] passed[j].kind == runs[j].kind
                    &&& passed[j].meters <= runs[j].meters
                    &&& runs[j].kind is Race ==> passed[j].meters == runs[j].meters
                },
            total(passed@) + left == start,
    {
        let run = &runs[i];
        let (kind, is_race) = match run.kind {
            Kind::Easy => (Kind::Easy, false),
            Kind::Long => (Kind::Long, false),
            Kind::Quality => (Kind::Quality, false),
            Kind::Race => (Kind::Race, true),
        };
        let meters = if is_race || run.meters as u64 <= left { run.meters } else { left as u32 };
        if !is_race {
            left -= meters as u64;
        }
        let ghost before = passed@;
        passed.push(Run { kind, meters });
        assert(passed@.drop_last() =~= before);
    }
    passed
}

} // verus!
