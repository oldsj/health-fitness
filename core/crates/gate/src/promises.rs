//! What the owner was promised, proved from what the gate does. Nothing here runs.
use vstd::prelude::*;

#[cfg(verus_keep_ghost)]
use crate::missed::{Planned, is_free, may_stand_for};
#[cfg(verus_keep_ghost)]
use crate::today::{Kind, Load, Run, Seen, Today, cap, knows_week, left, limit, longest};
#[cfg(verus_keep_ghost)]
use crate::week::{self, Done, Week, counted, room, share, total};

verus! {

// Distance

/// No run but a race is longer than what the rules allow today, nor more than one step past the longest of the
/// last 30 days, or the smallest limit if that is more.
proof fn no_run_is_too_long(run: Run, today: Today)
    requires
        !(run.kind is Race),
    ensures
        today.limit.is_none() ==> left(run, today) == 0,
        today.limit.is_some() ==> left(run, today) <= today.limit.unwrap(),
        ({
            let most = longest(today.seen@, 0, 29);
            let cap = most + most * today.step_percent / 100;
            left(run, today) <= if cap > today.floor { cap } else { today.floor as int }
        }),
{
    longest_of_two(today.seen@, 0, 7, 29);
    let before = longest(today.seen@, 7, 29);
    let most = longest(today.seen@, 0, 29);
    step_grows(before, most, today.step_percent as int);
    step_grows(0, most, today.step_percent as int);
}

/// What was run this week and what is planned for the rest of it stay within the week's limit together. If more was
/// run already, nothing is planned.
proof fn the_week_stays_within_its_limit(runs: Seq<Run>, week: Week)
    requires
        total(runs) <= room(week),
    ensures
        counted(week.done@, share(week)) + total(runs) <= week::limit(week) || total(runs) <= 0,
{
}

/// That limit is one step past the usual week, or what someone without a usual week starts with.
proof fn a_week_grows_by_one_step(week: Week)
    ensures
        week.limit.is_some() ==> week::limit(week) <= week.limit.unwrap(),
        week.usual.is_none() ==> week::limit(week) <= week.start,
        week.usual.is_some() ==> {
            let usual = week.usual.unwrap();
            ||| week::limit(week) <= week.start
            ||| week::limit(week) <= usual + usual * week.step_percent / 100
            ||| week::limit(week) <= usual + week.step_meters
        },
{
}

/// So the gate for one day may come after the gate for the week.
proof fn shorter_runs_make_a_shorter_week(before: Seq<Run>, after: Seq<Run>)
    requires
        before.len() == after.len(),
        forall|i: int|
            0 <= i < before.len() ==> (#[trigger] after[i]).kind == before[i].kind && after[i].meters
                <= before[i].meters,
    ensures
        total(after) <= total(before),
    decreases before.len(),
{
    if before.len() > 0 {
        let (short, long) = (after.drop_last(), before.drop_last());
        assert forall|i: int| 0 <= i < long.len() implies (#[trigger] short[i]).kind == long[i].kind
            && short[i].meters <= long[i].meters by {
            assert(short[i] == after[i]);
        }
        shorter_runs_make_a_shorter_week(long, short);
        assert(after[after.len() - 1].kind == before[before.len() - 1].kind);
    }
}

// Load

/// Knowing the load never leaves more of a run than not knowing it, and more load never leaves more than less.
proof fn load_never_adds(run: Run, today: Today, load: Load, more: Load)
    requires
        more.week >= load.week,
        more.usual == load.usual,
        more.high_percent == load.high_percent,
    ensures
        left(run, Today { load: Some(load), ..today }) <= left(run, Today { load: None, ..today }),
        left(run, Today { load: Some(more), ..today }) <= left(run, Today { load: Some(load), ..today }),
{
    a_sign_never_adds(run, today, None, Some(load));
    a_sign_never_adds(run, today, Some(load), Some(more));
}

proof fn a_sign_never_adds(run: Run, today: Today, less: Option<Load>, more: Option<Load>)
    requires
        crate::today::signs(Today { load: less, ..today }) <= crate::today::signs(Today { load: more, ..today }),
    ensures
        left(run, Today { load: more, ..today }) <= left(run, Today { load: less, ..today }),
{
    limit_is_not_negative(today);
    assert(limit(Today { load: more, ..today }) == limit(today));
    assert(limit(Today { load: less, ..today }) == limit(today));
}

// Missing data

/// Every known run of `less` is in `more` too, on the same day and at least as long.
pub open spec fn covers(more: Seq<Seen>, less: Seq<Seen>) -> bool {
    forall|i: int|
        0 <= i < less.len() && (#[trigger] less[i]).meters.is_some() ==> exists|j: int|
            0 <= j < more.len() && (#[trigger] more[j]).days_ago == less[i].days_ago && more[j].meters.is_some()
                && more[j].meters.unwrap() >= less[i].meters.unwrap()
}

/// Runs that are missing, or saved without a distance, never leave more of today's run than if they were known. For
/// the last 7 days that needs the gate to be told that something is missing there.
proof fn missing_runs_never_add(run: Run, today: Today, less: Today)
    requires
        less == (Today { seen: less.seen, knows_last_week: less.knows_last_week, ..today }),
        covers(today.seen@, less.seen@),
        knows_week(less) ==> knows_week(today) && longest(less.seen@, 0, 6) == longest(today.seen@, 0, 6),
    ensures
        limit(less) <= limit(today),
        left(run, less) <= left(run, today),
{
    longest_grows(today.seen@, less.seen@, 0, 6);
    longest_grows(today.seen@, less.seen@, 7, 29);
    let (before, most) = (longest(less.seen@, 7, 29), longest(today.seen@, 7, 29));
    step_grows(before, most, today.step_percent as int);
    step_grows(0, most, today.step_percent as int);
    limit_is_not_negative(less);
}

/// Without a known run in the last 30 days, the smallest limit holds.
proof fn without_known_runs_the_smallest_limit_holds(today: Today)
    requires
        forall|i: int|
            0 <= i < today.seen.len() && (#[trigger] today.seen[i]).days_ago <= 29 ==> today.seen[i].meters.is_none(),
    ensures
        limit(today) <= today.floor,
{
    nothing_known(today.seen@, 0, 6);
    nothing_known(today.seen@, 7, 29);
    assert(0 * today.step_percent / 100 == 0) by (nonlinear_arith);
}

/// Without an answer from the rules there is no run but a race.
proof fn without_a_limit_there_is_no_run(run: Run, today: Today)
    ensures
        left(run, Today { limit: None, ..today }) <= left(run, today),
        !(run.kind is Race) ==> left(run, Today { limit: None, ..today }) == 0,
{
    limit_is_not_negative(today);
}

/// If nobody knows whether yesterday was hard, today is as if it had been.
proof fn an_unknown_day_may_have_been_hard(run: Run, today: Today)
    ensures
        left(run, Today { was_hard_yesterday: None, ..today }) == left(
            run,
            Today { was_hard_yesterday: Some(true), ..today },
        ),
        left(run, Today { was_hard_yesterday: None, ..today }) <= left(run, today),
{
    limit_is_not_negative(today);
    let unknown = Today { was_hard_yesterday: None, ..today };
    let hard = Today { was_hard_yesterday: Some(true), ..today };
    assert(limit(unknown) == limit(today));
    assert(limit(hard) == limit(today));
}

/// A day of this week that nobody knows all of takes at least a seventh of it, so it never leaves more for the rest
/// than one with only what was seen.
proof fn an_unknown_day_is_not_zero(week: Week, known: Week, at: int)
    requires
        0 <= at < week.done.len(),
        !week.done[at].knows_all,
        known == (Week { done: known.done, ..week }),
        known.done@ == week.done@.update(at, Done { meters: week.done[at].meters, knows_all: true }),
    ensures
        room(week) <= room(known),
        7 * share(week) >= week::limit(week),
        room(week) == 0 || room(week) <= week::limit(week) - share(week),
{
    assert(week::limit(week) == week::limit(known));
    counts_a_share(week.done@, at, share(week));
    knowing_counts_no_more(week.done@, at, share(week));
}

// Missed days

/// What is still to be run of a plan.
pub open spec fn to_run(plan: Seq<Planned>) -> int
    decreases plan.len(),
{
    if plan.len() == 0 {
        0
    } else {
        to_run(plan.drop_last()) + if plan.last().is_done { 0 } else { plan.last().meters as int }
    }
}

/// All of a new plan, or only what is on one day of it.
pub open spec fn kept_on(kept: Seq<Option<Planned>>, day: Option<u32>) -> int
    decreases kept.len(),
{
    if kept.len() == 0 {
        0
    } else {
        kept_on(kept.drop_last(), day) + match kept.last() {
            Some(run) if day.is_none() || day == Some(run.day) => run.meters as int,
            _ => 0,
        }
    }
}

pub open spec fn planned_on(plan: Seq<Planned>, day: u32) -> int
    decreases plan.len(),
{
    if plan.len() == 0 {
        0
    } else {
        planned_on(plan.drop_last(), day) + if plan.last().day == day { plan.last().meters as int } else { 0 }
    }
}

/// What `missed::pass` makes sure of.
pub open spec fn stands_for(plan: Seq<Planned>, kept: Seq<Option<Planned>>) -> bool {
    &&& kept.len() == plan.len()
    &&& forall|i: int|
        0 <= i < kept.len() && (#[trigger] kept[i]).is_some() ==> may_stand_for(plan, i, kept[i].unwrap())
}

/// The rest of the week never holds more than was still planned for it.
proof fn a_missed_day_adds_nothing_to_the_week(plan: Seq<Planned>, kept: Seq<Option<Planned>>)
    requires
        stands_for(plan, kept),
    ensures
        kept_on(kept, None) <= to_run(plan),
{
    adds_nothing(plan, kept);
}

/// On a day that had a run, nothing gets longer or harder: only its own runs are there.
proof fn no_other_day_gets_longer_or_harder(plan: Seq<Planned>, kept: Seq<Option<Planned>>, day: u32)
    requires
        stands_for(plan, kept),
        !is_free(plan, day),
    ensures
        kept_on(kept, Some(day)) <= planned_on(plan, day),
        forall|i: int|
            0 <= i < kept.len() && (#[trigger] kept[i]).is_some() && kept[i].unwrap().day == day ==> {
                &&& plan[i].day == day
                &&& kept[i].unwrap().meters <= plan[i].meters
                &&& kept[i].unwrap().effort <= plan[i].effort
            },
{
    adds_nothing_on(plan, kept, day);
}

// Steps of the proofs

proof fn step_grows(a: int, b: int, percent: int)
    requires
        0 <= a <= b,
        0 <= percent,
    ensures
        0 <= a * percent / 100 <= b * percent / 100,
{
    assert(0 <= a * percent <= b * percent) by (nonlinear_arith)
        requires
            0 <= a <= b,
            0 <= percent,
    ;
}

proof fn longest_is_not_negative(seen: Seq<Seen>, first: int, last: int)
    ensures
        longest(seen, first, last) >= 0,
    decreases seen.len(),
{
    if seen.len() > 0 {
        longest_is_not_negative(seen.drop_last(), first, last);
    }
}

proof fn limit_is_not_negative(today: Today)
    ensures
        limit(today) >= 0,
{
    longest_is_not_negative(today.seen@, 0, 6);
    longest_is_not_negative(today.seen@, 7, 29);
}

/// The longest up to `middle` days ago or from there on is the longest of all.
proof fn longest_of_two(seen: Seq<Seen>, first: int, middle: int, last: int)
    requires
        first <= middle <= last,
    ensures
        0 <= longest(seen, first, middle - 1) <= longest(seen, first, last),
        0 <= longest(seen, middle, last) <= longest(seen, first, last),
    decreases seen.len(),
{
    if seen.len() > 0 {
        longest_of_two(seen.drop_last(), first, middle, last);
    }
}

proof fn is_at_most_the_longest(seen: Seq<Seen>, at: int, first: int, last: int)
    requires
        0 <= at < seen.len(),
        seen[at].meters.is_some(),
        first <= seen[at].days_ago <= last,
    ensures
        seen[at].meters.unwrap() <= longest(seen, first, last),
    decreases seen.len(),
{
    if at < seen.len() - 1 {
        is_at_most_the_longest(seen.drop_last(), at, first, last);
    }
}

proof fn longest_grows(more: Seq<Seen>, less: Seq<Seen>, first: int, last: int)
    requires
        covers(more, less),
    ensures
        0 <= longest(less, first, last) <= longest(more, first, last),
    decreases less.len(),
{
    longest_is_not_negative(more, first, last);
    if less.len() > 0 {
        let rest = less.drop_last();
        assert forall|i: int| 0 <= i < rest.len() && (#[trigger] rest[i]).meters.is_some() implies exists|j: int|
            0 <= j < more.len() && (#[trigger] more[j]).days_ago == rest[i].days_ago && more[j].meters.is_some()
                && more[j].meters.unwrap() >= rest[i].meters.unwrap() by {
            assert(rest[i] == less[i]);
        }
        longest_grows(more, rest, first, last);
        let it = less[less.len() - 1];
        if it.meters.is_some() && first <= it.days_ago <= last {
            let j = choose|j: int|
                0 <= j < more.len() && (#[trigger] more[j]).days_ago == it.days_ago && more[j].meters.is_some()
                    && more[j].meters.unwrap() >= it.meters.unwrap();
            is_at_most_the_longest(more, j, first, last);
        }
    }
}

proof fn nothing_known(seen: Seq<Seen>, first: int, last: int)
    requires
        forall|i: int|
            0 <= i < seen.len() && first <= (#[trigger] seen[i]).days_ago <= last ==> seen[i].meters.is_none(),
    ensures
        longest(seen, first, last) == 0,
    decreases seen.len(),
{
    if seen.len() > 0 {
        let rest = seen.drop_last();
        assert forall|i: int| 0 <= i < rest.len() && first <= (#[trigger] rest[i]).days_ago <= last implies rest[i].meters.is_none() by {
            assert(rest[i] == seen[i]);
        }
        nothing_known(rest, first, last);
        assert(seen[seen.len() - 1] == seen.last());
    }
}

proof fn counts_a_share(done: Seq<Done>, at: int, share: int)
    requires
        share >= 0,
    ensures
        counted(done, share) >= 0,
        0 <= at < done.len() && !done[at].knows_all ==> counted(done, share) >= share,
    decreases done.len(),
{
    if done.len() > 0 {
        counts_a_share(done.drop_last(), at, share);
    }
}

proof fn knowing_counts_no_more(done: Seq<Done>, at: int, share: int)
    requires
        0 <= at < done.len(),
    ensures
        counted(done.update(at, Done { meters: done[at].meters, knows_all: true }), share) <= counted(done, share),
    decreases done.len(),
{
    let known = Done { meters: done[at].meters, knows_all: true };
    let other = done.update(at, known);
    if at < done.len() - 1 {
        assert(other.drop_last() =~= done.drop_last().update(at, known));
        knowing_counts_no_more(done.drop_last(), at, share);
    } else {
        assert(other.drop_last() =~= done.drop_last());
    }
}

proof fn adds_nothing(plan: Seq<Planned>, kept: Seq<Option<Planned>>)
    requires
        kept.len() == plan.len(),
        forall|i: int|
            0 <= i < kept.len() && (#[trigger] kept[i]).is_some() ==> !plan[i].is_done && kept[i].unwrap().meters
                <= plan[i].meters,
    ensures
        kept_on(kept, None) <= to_run(plan),
    decreases plan.len(),
{
    if plan.len() > 0 {
        let (rest, old) = (kept.drop_last(), plan.drop_last());
        assert forall|i: int| 0 <= i < rest.len() && (#[trigger] rest[i]).is_some() implies !old[i].is_done
            && rest[i].unwrap().meters <= old[i].meters by {
            assert(rest[i] == kept[i]);
        }
        adds_nothing(old, rest);
        assert(kept[kept.len() - 1] == kept.last());
    }
}

proof fn adds_nothing_on(plan: Seq<Planned>, kept: Seq<Option<Planned>>, day: u32)
    requires
        kept.len() == plan.len(),
        forall|i: int|
            0 <= i < kept.len() && (#[trigger] kept[i]).is_some() && kept[i].unwrap().day == day ==> plan[i].day == day
                && kept[i].unwrap().meters <= plan[i].meters,
    ensures
        kept_on(kept, Some(day)) <= planned_on(plan, day),
    decreases plan.len(),
{
    if plan.len() > 0 {
        let (rest, old) = (kept.drop_last(), plan.drop_last());
        assert forall|i: int|
            0 <= i < rest.len() && (#[trigger] rest[i]).is_some() && rest[i].unwrap().day == day implies old[i].day
            == day && rest[i].unwrap().meters <= old[i].meters by {
            assert(rest[i] == kept[i]);
        }
        adds_nothing_on(old, rest, day);
        assert(kept[kept.len() - 1] == kept.last());
    }
}

} // verus!
