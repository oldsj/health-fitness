//! The rest of a week after a missed day.
use alloc::vec::Vec;
use vstd::prelude::*;

verus! {

/// One run of a week's plan.
pub struct Planned {
    /// Any number that is the same for the same date.
    pub day: u32,
    pub meters: u32,
    /// From 1 to 10.
    pub effort: u32,
    pub is_done: bool,
}

/// Nothing was planned on that day.
pub open spec fn is_free(plan: Seq<Planned>, day: u32) -> bool {
    forall|i: int| 0 <= i < plan.len() ==> plan[i].day != day
}

/// `run` may take the place of the run at `at` in the plan, which was not done yet: it is no longer and no harder, and
/// it stays on its day or goes to one that was free.
pub open spec fn may_stand_for(plan: Seq<Planned>, at: int, run: Planned) -> bool {
    &&& !plan[at].is_done
    &&& run.meters <= plan[at].meters
    &&& run.effort <= plan[at].effort
    &&& run.day == plan[at].day || is_free(plan, run.day)
}

/// Two runs are never both moved to the same free day.
pub open spec fn has_day_for_itself(plan: Seq<Planned>, next: Seq<Option<Planned>>, at: int) -> bool {
    forall|i: int|
        0 <= i < next.len() && i != at && next[at].is_some() && (#[trigger] next[i]).is_some() ==> {
            next[i].unwrap().day != next[at].unwrap().day || !is_free(plan, next[at].unwrap().day)
        }
}

fn find_free(plan: &[Planned], day: u32) -> (free: bool)
    ensures
        free == is_free(plan@, day),
{
    let mut free = true;
    for i in 0..plan.len()
        invariant
            free == forall|j: int| 0 <= j < i ==> plan[j].day != day,
    {
        if plan[i].day == day {
            free = false;
        }
    }
    free
}

fn is_taken(kept: &[Option<Planned>], day: u32) -> (taken: bool)
    ensures
        taken == exists|i: int| 0 <= i < kept.len() && (#[trigger] kept[i]).is_some() && kept[i].unwrap().day == day,
{
    let mut taken = false;
    for i in 0..kept.len()
        invariant
            taken == exists|j: int|
                0 <= j < i && (#[trigger] kept[j]).is_some() && kept[j].unwrap().day == day,
    {
        if let Some(run) = &kept[i] {
            if run.day == day {
                taken = true;
            }
        }
    }
    taken
}

/// What may become of each run of `plan`, the plan before the missed day: `next` has, in the same place, what the new plan makes of it. So every run
/// of the new plan is one of the old, and none comes on top. One that is done, or that may not stand there, is left
/// out.
pub fn pass(plan: &[Planned], next: &[Option<Planned>]) -> (kept: Vec<Option<Planned>>)
    ensures
        kept.len() == plan.len(),
        forall|i: int|
            0 <= i < kept.len() ==> {
                &&& (#[trigger] kept[i]).is_some() ==> i < next.len() && kept[i] == next[i]
                &&& kept[i].is_some() ==> may_stand_for(plan@, i, kept[i].unwrap())
                &&& has_day_for_itself(plan@, kept@, i)
            },
{
    let mut kept: Vec<Option<Planned>> = Vec::new();
    for i in 0..plan.len()
        invariant
            kept.len() == i,
            forall|j: int|
                0 <= j < i ==> {
                    &&& (#[trigger] kept[j]).is_some() ==> j < next.len() && kept[j] == next[j]
                    &&& kept[j].is_some() ==> may_stand_for(plan@, j, kept[j].unwrap())
                    &&& has_day_for_itself(plan@, kept@, j)
                },
    {
        let mut one: Option<Planned> = None;
        if i < next.len() {
            if let Some(run) = &next[i] {
                let is_less = !plan[i].is_done && run.meters <= plan[i].meters && run.effort <= plan[i].effort;
                let is_own_day = run.day == plan[i].day;
                if is_less && (is_own_day || (find_free(plan, run.day) && !is_taken(&kept, run.day))) {
                    one = Some(Planned { day: run.day, meters: run.meters, effort: run.effort, is_done: run.is_done });
                }
            }
        }
        kept.push(one);
    }
    kept
}

} // verus!
