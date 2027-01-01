//! Which starts are one lift, and which logs are one set. The same as `LiftFacts` and `CountedLogs` in packages/Store, and
//! it keeps to their words.
use crate::{
    day::Moment,
    open::{Key, Seen},
    read::Reader,
};
use std::{
    cmp::Reverse,
    collections::{BTreeMap, BTreeSet},
};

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
#[derive(Default)]
pub(crate) struct CountedLogs<'a> {
    /// By log, the set that it counts as.
    pub homes: BTreeMap<Key, Key>,
    /// Those that are no set that is there, by time. They still need a place.
    pub others: Vec<Vec<Log<'a>>>,
}

impl<'a> CountedLogs<'a> {
    /// `rows` has the sets in their order, each time those that come after each other in one exercise.
    pub fn new(
        all: impl Iterator<Item = Log<'a>>,
        answers: &[(BTreeSet<Key>, bool)],
        rows: &[Vec<Key>],
    ) -> CountedLogs<'a> {
        let is_one: BTreeMap<_, _> = answers
            .iter()
            .map(|(logs, is_one)| (logs, *is_one))
            .collect();
        let all: Vec<Log<'a>> = all.collect();
        let mut groups: Vec<Vec<Log<'a>>> = all.iter().map(|log| vec![log.clone()]).collect();
        for (logs, _) in answers.iter().rev() {
            if is_one.get(logs) == Some(&true) {
                put_together(&mut groups, logs);
            }
        }

        // Logged for two sets, it is the first: the other device had heard of it, and was tapped as well once it showed the
        // next. But if the first has another log, this is the later one, and the other device still showed the one before.
        // What that device logged for the later one afterwards is then the next.
        let sets = rows.iter().flatten().enumerate();
        let place: BTreeMap<_, _> = sets.map(|(index, set)| (set, index)).collect();
        let place = |set: &Key| place.get(set).copied().unwrap_or_default();
        let next: BTreeMap<_, _> = rows
            .iter()
            .flat_map(|row| row.iter().zip(row.iter().skip(1)))
            .collect();
        let set_of = |group: &[Log<'a>]| -> Option<Key> {
            let mut sets: Vec<_> = group.iter().map(|log| &log.set).collect();
            sets.sort_by_key(|set| place(set));
            let is_free = |set: &Key| {
                let mut logs = all.iter().filter(|log| log.set == *set);
                logs.all(|log| group.iter().any(|here| here.id == log.id))
            };
            let free = sets.iter().find(|set| is_free(set));
            free.or(sets.last()).map(|set| (*set).clone())
        };
        for group in &mut groups {
            group.sort_by_key(|log| (log.at, log.id));
        }
        groups.sort_by_cached_key(|group| {
            let sets: BTreeSet<_> = group.iter().map(|log| &log.set).collect();
            let place = set_of(group).map(|set| place(&set));
            (place, Reverse(sets.len()), first(group))
        });

        let mut counted = CountedLogs::default();
        let mut taken: BTreeMap<Key, Vec<Log<'a>>> = BTreeMap::new();
        for group in groups {
            let here = set_of(&group);
            let mut set = here.as_ref();
            // Two sets that one device logged are always two.
            while let Some(one) = set.and_then(|set| taken.get(set))
                && share(one, &group, |a, b| a.device == b.device && a.set != b.set)
            {
                set = set.and_then(|set| next.get(set).copied());
            }
            let one = set.and_then(|set| taken.get(set));
            let are_two = one.is_some_and(|one| {
                share(one, &group, |a, b| {
                    let logs = BTreeSet::from([a.id.clone(), b.id.clone()]);
                    is_one.get(&logs) == Some(&false)
                })
            });
            match set.filter(|_| !are_two).cloned() {
                Some(set) => {
                    let homes = group.iter().map(|log| (log.id.clone(), set.clone()));
                    counted.homes.extend(homes);
                    taken.entry(set).or_default().extend(group);
                }
                None => counted.others.push(group),
            }
        }
        counted.others.sort_by(|a, b| first(a).cmp(&first(b)));
        counted
    }
}

fn first<'a>(group: &[Log<'a>]) -> Option<(Moment, &'a Key)> {
    group.first().map(|log| (log.at, log.id))
}

fn share(a: &[Log<'_>], b: &[Log<'_>], is_same: impl Fn(&Log<'_>, &Log<'_>) -> bool) -> bool {
    a.iter().any(|a| b.iter().any(|b| is_same(a, b)))
}

/// The two logs are one set, so all that are one with either of them are.
fn put_together(groups: &mut Vec<Vec<Log<'_>>>, logs: &BTreeSet<Key>) {
    let has = |group: &Vec<Log<'_>>| group.iter().any(|log| logs.contains(log.id));
    let (Some(a), Some(b)) = (groups.iter().position(has), groups.iter().rposition(has)) else {
        return;
    };
    let are_apart = match (groups.get(a), groups.get(b)) {
        (Some(one), Some(other)) => !share(one, other, |a, b| a.device == b.device),
        _ => false,
    };
    if a != b && are_apart {
        let more = groups.remove(b);
        if let Some(group) = groups.get_mut(a) {
            group.extend(more);
        }
    }
}
