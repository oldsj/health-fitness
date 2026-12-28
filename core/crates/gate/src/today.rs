//! One run on one day.
use alloc::vec::Vec;
use vstd::prelude::*;

verus! {

/// A run of the last weeks, races left out. How far they said they ran counts as one of a week ago.
pub struct Seen {
    pub days_ago: u32,
    /// `None` when it was saved without a distance.
    pub meters: Option<u32>,
}

/// This week's load of all training against the usual one.
pub struct Load {
    pub week: u32,
    pub usual: u32,
    /// From this many hundredths of the usual one on, it is a sign to take it easy.
    pub high_percent: u32,
}

pub enum Kind {
    Easy,
    Long,
    Quality,
    Race,
}

pub struct Run {
    pub kind: Kind,
    pub meters: u32,
}

/// What is known today.
pub struct Today {
    /// The furthest that the rules let a run go. Without an answer from them there is no run.
    pub limit: Option<u32>,
    /// The furthest a race may go, which only someone qualified says. The largest number if nobody did.
    pub race_limit: u32,
    /// The smallest limit: for someone about whom nothing is known.
    pub floor: u32,
    /// How far past the longest run of the month a run may go, in hundredths.
    pub step_percent: u32,
    pub seen: Vec<Seen>,
    /// Every one of the last 7 days has been read to its end.
    pub knows_last_week: bool,
    /// Whether yesterday was hard, for the legs or in general. `None` if nobody knows.
    pub was_hard_yesterday: Option<bool>,
    /// Signs to take it easy, without the one that the load may add.
    pub signs: u32,
    /// `None` when there is no usual load to compare with.
    pub load: Option<Load>,
    /// From so many signs on, only easy running.
    pub easy_from: u32,
    /// From so many signs on, a day of rest.
    pub rest_from: u32,
    /// The kinds that the rules leave.
    pub allows_easy: bool,
    pub allows_long: bool,
    pub allows_quality: bool,
    pub allows_race: bool,
}

/// The longest known one that was from `first` to `last` days ago. 0 without any.
pub open spec fn longest(seen: Seq<Seen>, first: int, last: int) -> int
    decreases seen.len(),
{
    if seen.len() == 0 {
        0
    } else {
        let before = longest(seen.drop_last(), first, last);
        let it = seen.last();
        match it.meters {
            Some(meters) if first <= it.days_ago <= last && meters > before => meters as int,
            _ => before,
        }
    }
}

/// The last week is known, and each of its runs has a distance.
pub open spec fn knows_week(today: Today) -> bool {
    today.knows_last_week && forall|i: int|
        0 <= i < today.seen.len() && today.seen[i].days_ago <= 6 ==> today.seen[i].meters.is_some()
}

/// How far a run may go by what was run in the last 30 days: one step past the longest, once a week. A day of the
/// last week that nobody knows may have had that step already.
pub open spec fn cap(today: Today) -> int {
    let lately = longest(today.seen@, 0, 6);
    let before = longest(today.seen@, 7, 29);
    let most = if lately > before {
        lately
    } else if knows_week(today) {
        before + before * today.step_percent / 100
    } else {
        before
    };
    if most > today.floor { most } else { today.floor as int }
}

/// Today's limit for any run but a race.
pub open spec fn limit(today: Today) -> int {
    match today.limit {
        Some(limit) if limit < cap(today) => limit as int,
        Some(_) => cap(today),
        None => 0,
    }
}

pub open spec fn is_load_high(load: Load) -> bool {
    load.week * 100 > load.usual * load.high_percent
}

/// All signs to take it easy.
pub open spec fn signs(today: Today) -> int {
    today.signs + match today.load {
        Some(load) if is_load_high(load) => 1int,
        _ => 0int,
    }
}

pub open spec fn is_hard(kind: Kind) -> bool {
    kind is Long || kind is Quality
}

pub open spec fn rules_allow(kind: Kind, today: Today) -> bool {
    match kind {
        Kind::Easy => today.allows_easy,
        Kind::Long => today.allows_long,
        Kind::Quality => today.allows_quality,
        Kind::Race => today.allows_race,
    }
}

/// Whether there may be a run of this kind at all.
pub open spec fn may_run(kind: Kind, today: Today) -> bool {
    &&& rules_allow(kind, today)
    &&& !(kind is Race) ==> signs(today) < today.rest_from
    // A day that nobody knows may have been a hard one.
    &&& is_hard(kind) ==> today.was_hard_yesterday == Some(false) && signs(today) < today.easy_from
}

/// How much of a run is left. 0 is no run.
pub open spec fn left(run: Run, today: Today) -> int {
    if !may_run(run.kind, today) {
        0
    } else if run.kind is Race {
        // Nobody runs part of a race.
        if run.meters <= today.race_limit { run.meters as int } else { 0 }
    } else if run.meters <= limit(today) {
        run.meters as int
    } else {
        limit(today)
    }
}

fn find_longest(seen: &[Seen], first: u32, last: u32) -> (found: u32)
    ensures
        found == longest(seen@, first as int, last as int),
{
    let mut found: u32 = 0;
    for i in 0..seen.len()
        invariant
            found == longest(seen@.take(i as int), first as int, last as int),
    {
        assert(seen@.take(i + 1).drop_last() =~= seen@.take(i as int));
        let it = &seen[i];
        if let Some(meters) = it.meters {
            if first <= it.days_ago && it.days_ago <= last && meters > found {
                found = meters;
            }
        }
    }
    assert(seen@.take(seen@.len() as int) =~= seen@);
    found
}

fn find_week(today: &Today) -> (knows: bool)
    ensures
        knows == knows_week(*today),
{
    let mut knows = today.knows_last_week;
    for i in 0..today.seen.len()
        invariant
            knows == (today.knows_last_week && forall|j: int|
                0 <= j < i && today.seen[j].days_ago <= 6 ==> today.seen[j].meters.is_some()),
    {
        if today.seen[i].days_ago <= 6 && today.seen[i].meters.is_none() {
            knows = false;
        }
    }
    knows
}

/// Today's limit for any run but a race, in meters.
pub fn find_limit(today: &Today) -> (most: u64)
    ensures
        most == limit(*today),
{
    let lately = find_longest(&today.seen, 0, 6);
    let before = find_longest(&today.seen, 7, 29);
    let mut most = before as u64;
    if lately > before {
        most = lately as u64;
    } else if find_week(today) {
        proof {
            product_fits(before, today.step_percent);
        }
        most = before as u64 + before as u64 * today.step_percent as u64 / 100;
    }
    if most < today.floor as u64 {
        most = today.floor as u64;
    }
    match today.limit {
        Some(limit) if (limit as u64) < most => limit as u64,
        Some(_) => most,
        None => 0,
    }
}

pub proof fn product_fits(a: u32, b: u32)
    ensures
        0 <= a * b <= 0xffff_fffe_0000_0001,
{
    assert(0 <= a * b <= 0xffff_ffff * 0xffff_ffff) by (nonlinear_arith)
        requires
            0 <= a <= 0xffff_ffff,
            0 <= b <= 0xffff_ffff,
    ;
}

fn count_signs(today: &Today) -> (count: u64)
    ensures
        count == signs(*today),
{
    let mut count = today.signs as u64;
    if let Some(load) = &today.load {
        proof {
            product_fits(load.usual, load.high_percent);
        }
        if load.week as u64 * 100 > load.usual as u64 * load.high_percent as u64 {
            count += 1;
        }
    }
    count
}

/// The run as far as it may go today, or none.
pub fn pass(run: &Run, today: &Today) -> (passed: Option<Run>)
    ensures
        match passed {
            Some(passed) => {
                &&& passed.kind == run.kind
                &&& 0 < passed.meters <= run.meters
                &&& passed.meters <= if run.kind is Race { today.race_limit as int } else { limit(*today) }
                &&& may_run(run.kind, *today)
                // No shorter than it has to be.
                &&& passed.meters == left(*run, *today)
            },
            None => left(*run, *today) == 0,
        },
{
    let count = count_signs(today);
    let is_easy_day = count >= today.easy_from as u64;
    let is_known_calm = match today.was_hard_yesterday {
        Some(was_hard) => !was_hard,
        None => false,
    };
    let (kind, allows, is_race, is_hard) = match run.kind {
        Kind::Easy => (Kind::Easy, today.allows_easy, false, false),
        Kind::Long => (Kind::Long, today.allows_long, false, true),
        Kind::Quality => (Kind::Quality, today.allows_quality, false, true),
        Kind::Race => (Kind::Race, today.allows_race, true, false),
    };
    if !allows || (!is_race && count >= today.rest_from as u64) || (is_hard && (is_easy_day || !is_known_calm)) {
        return None;
    }
    let most = find_limit(today);
    let meters = if is_race {
        if run.meters <= today.race_limit { run.meters } else { 0 }
    } else if run.meters as u64 <= most {
        run.meters
    } else {
        most as u32
    };
    if meters == 0 { None } else { Some(Run { kind, meters }) }
}

/// Down to a whole number of `part`s, such as half kilometers.
pub fn round_down(meters: u32, part: u32) -> (rounded: u32)
    ensures
        rounded <= meters,
        part > 0 ==> rounded % part == 0 && meters - rounded < part,
        part == 0 ==> rounded == meters,
{
    if part == 0 {
        return meters;
    }
    let over = meters % part;
    proof {
        vstd::arithmetic::div_mod::lemma_fundamental_div_mod(meters as int, part as int);
        vstd::arithmetic::div_mod::lemma_mod_multiples_basic(meters as int / part as int, part as int);
        assert(meters - over == (meters as int / part as int) * part) by (nonlinear_arith)
            requires
                meters == part * (meters as int / part as int) + over,
        ;
    }
    meters - over
}

} // verus!
