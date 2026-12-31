//! Which starts are one lift, and which logs are one set. The same as `LiftFacts` and `CountedLogs` in packages/Store, and
//! it keeps to their words.
use crate::{
    day::Moment,
    open::{Key, Seen},
    read::Reader,
};
use std::collections::{BTreeMap, BTreeSet};

/// What the devices said about lifts that is no event of them.
pub(crate) struct Facts {
    same: Vec<BTreeSet<Key>>,
    /// The lift, the two logs, and whether they are one set. The one that counts most is the last.
    sets: Vec<(Key, BTreeSet<Key>, bool)>,
}

impl Facts {
    pub fn read(reader: &Reader<'_>) -> Facts {
        let mut answers = reader.all("answer");
        answers.sort_by(|a, b| a.made.cmp(&b.made));
        let bodies = || answers.iter().map(|found| &found.body);
        let keys = |list: &[Seen]| -> BTreeSet<Key> {
            list.iter().filter_map(Seen::as_key).cloned().collect()
        };
        let same = bodies().filter_map(|body| Some(keys(body.at("same_lift")?.list("value"))));
        let sets = bodies().filter_map(|body| {
            let value = body.at("same_set")?.at("value")?;
            let logs = keys(value.list("logs"));
            let is_by_clock = value.flag("by_clock") == Some(true);
            let is_one = value.flag("is_one").filter(|_| logs.len() == 2)?;
            Some((is_by_clock, (value.key("lift")?.clone(), logs, is_one)))
        });
        // What the person says counts more than what was worked out from the times.
        let (clocks, person): (Vec<_>, Vec<_>) = sets.partition(|(is_by_clock, _)| *is_by_clock);
        let sets = clocks.into_iter().chain(person);
        Facts {
            same: same.collect(),
            sets: sets.map(|(_, said)| said).collect(),
        }
    }

    /// Every start of the lift that has this one.
    pub fn starts(&self, lift: &Key) -> BTreeSet<Key> {
        let mut starts = BTreeSet::from([lift.clone()]);
        let mut count = 0;
        while count < starts.len() {
            count = starts.len();
            for lifts in &self.same {
                if !lifts.is_disjoint(&starts) {
                    starts.extend(lifts.iter().cloned());
                }
            }
        }
        starts
    }

    /// What was said about the logs of a lift.
    pub fn sets(&self, starts: &BTreeSet<Key>) -> Vec<(BTreeSet<Key>, bool)> {
        let sets = self.sets.iter().filter(|(lift, ..)| starts.contains(lift));
        sets.map(|(_, logs, is_one)| (logs.clone(), *is_one))
            .collect()
    }
}

/// A tap that logged a set.
#[derive(Clone)]
pub(crate) struct Log<'a> {
    pub id: &'a Key,
    pub device: &'a Key,
    pub at: Moment,
    /// The one that it was logged for.
    pub set: Key,
}

/// The logs of a lift that nobody took back.
pub(crate) struct CountedLogs<'a> {
    /// By log, the set that it counts as.
    pub homes: BTreeMap<Key, Key>,
    /// Those that are another set than the one they were logged for, by time. They still need a place.
    pub others: Vec<Vec<Log<'a>>>,
}

impl<'a> CountedLogs<'a> {
    pub fn new<'b>(
        all: impl Iterator<Item = &'b Log<'a>>,
        answers: &[(BTreeSet<Key>, bool)],
        place: impl Fn(&Key) -> Option<usize>,
    ) -> CountedLogs<'a>
    where
        'a: 'b,
    {
        let is_one: BTreeMap<_, _> = answers
            .iter()
            .map(|(logs, is_one)| (logs, *is_one))
            .collect();
        // Nobody logs one set twice on one device.
        let mut groups: Vec<Vec<Log<'a>>> = all.map(|log| vec![log.clone()]).collect();
        for (logs, _) in answers.iter().rev() {
            if is_one.get(logs) == Some(&true) {
                put_together(&mut groups, logs);
            }
        }

        // Logged for two sets, it is the one that no other log is for.
        let sets = |group: &[Log<'a>]| {
            let sets: BTreeSet<_> = group.iter().map(|log| log.set.clone()).collect();
            let mut sets: Vec<_> = sets.into_iter().collect();
            sets.sort_by_key(|set| place(set).unwrap_or(usize::MAX));
            sets
        };
        let mut taken: BTreeMap<Key, Vec<Vec<Log<'a>>>> = BTreeMap::new();
        let (sure, open): (Vec<_>, Vec<_>) =
            groups.into_iter().partition(|group| sets(group).len() == 1);
        for mut group in sure.into_iter().chain(open) {
            group.sort_by(|a, b| (a.at, a.id).cmp(&(b.at, b.id)));
            let sets = sets(&group);
            let free = sets.iter().find(|set| !taken.contains_key(set));
            if let Some(set) = free.or(sets.first()) {
                taken.entry(set.clone()).or_default().push(group);
            }
        }

        let first = |group: &Vec<Log<'a>>| group.first().map(|log| (log.at, log.id));
        let mut counted = CountedLogs {
            homes: BTreeMap::new(),
            others: Vec::new(),
        };
        for (set, mut groups) in taken {
            groups.sort_by(|a, b| first(a).cmp(&first(b)));
            let mut one: Vec<Log<'a>> = Vec::new();
            for group in groups {
                let are_two = one.iter().any(|a| {
                    let mut group = group.iter();
                    group.any(|b| {
                        let logs = BTreeSet::from([a.id.clone(), b.id.clone()]);
                        is_one.get(&logs) == Some(&false)
                    })
                });
                if are_two {
                    counted.others.push(group);
                } else {
                    one.extend(group);
                }
            }
            let homes = one.iter().map(|log| (log.id.clone(), set.clone()));
            counted.homes.extend(homes);
        }
        counted.others.sort_by(|a, b| first(a).cmp(&first(b)));
        counted
    }
}

/// The two logs are one set, so all that are one with either of them are.
fn put_together(groups: &mut Vec<Vec<Log<'_>>>, logs: &BTreeSet<Key>) {
    let has = |group: &Vec<Log<'_>>| group.iter().any(|log| logs.contains(log.id));
    let (Some(first), Some(last)) = (groups.iter().position(has), groups.iter().rposition(has))
    else {
        return;
    };
    let devices = |index: usize| -> BTreeSet<Key> {
        let logs = groups.get(index).into_iter().flatten();
        logs.map(|log| log.device.clone()).collect()
    };
    if first == last || !devices(first).is_disjoint(&devices(last)) {
        return;
    }
    let more = groups.remove(last);
    if let Some(group) = groups.get_mut(first) {
        group.extend(more);
    }
}
