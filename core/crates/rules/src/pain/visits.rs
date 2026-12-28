use alloc::collections::{BTreeMap, BTreeSet};
use alloc::vec::Vec;
use core::cmp::Reverse;

use super::{Visit, VisitResult};

/// The visits that count, out of all there are for every issue. This is the only place that decides
/// it.
///
/// A visit and its corrections count as one: the correction that nobody corrected again. It counts
/// for the issue it names, so the issue that the visit was moved away from loses it.
///
/// Two devices can correct the same visit without knowing of each other. Then the strictest counts:
/// "no running" before a withdrawal, and that before an OK.
pub(super) fn counted(visits: &[Visit]) -> Vec<Visit> {
    let mut unique: Vec<Visit> = Vec::new();
    for visit in visits.iter().map(without_impossible_ends) {
        if !unique.contains(&visit) {
            unique.push(visit);
        }
    }

    // By the ID of a correction, the ID of what it corrects.
    let mut replaced: BTreeMap<&str, &str> = BTreeMap::new();
    for visit in &unique {
        if let Some(before) = visit.replaces.as_deref() {
            let known = replaced.entry(&visit.id).or_insert(before);
            *known = before.min(known);
        }
    }
    let corrected: BTreeSet<&str> = replaced.values().copied().collect();

    // Every visit with its corrections, under the ID of the first one.
    let mut chains: BTreeMap<&str, Vec<&Visit>> = BTreeMap::new();
    for visit in &unique {
        let mut first = visit.id.as_str();
        let mut seen = BTreeSet::from([first]);
        while let Some(before) = replaced.get(first).copied()
            && seen.insert(before)
        {
            first = before;
        }
        chains.entry(first).or_default().push(visit);
    }
    let counted = chains.into_values().filter_map(|versions| {
        let last: Vec<&Visit> = versions
            .iter()
            .copied()
            .filter(|it| !corrected.contains(it.id.as_str()))
            .collect();
        // Rows that correct each other in a circle are broken. They still count.
        strictest(if last.is_empty() { versions } else { last })
    });
    counted.collect()
}

/// An end date on or before the visit is a typing mistake. It counts as no end date, because ending
/// what a doctor said at once would be the loosest way to read it.
fn without_impossible_ends(visit: &Visit) -> Visit {
    let mut visit = visit.clone();
    if let VisitResult::NoRunning { until } = &mut visit.result {
        *until = until.filter(|day| *day > visit.date);
    }
    if let Some(limits) = &mut visit.limits {
        limits.until = limits.until.filter(|day| *day > visit.date);
    }
    visit
}

fn strictest(mut versions: Vec<&Visit>) -> Option<Visit> {
    // The latest first.
    versions.sort_by_key(|it| Reverse((it.at, it.id.as_str())));
    let told = versions.iter().filter_map(|it| match it.result {
        VisitResult::NoRunning { until } => Some((until, *it)),
        VisitResult::Ok | VisitResult::Withdrawn => None,
    });
    // Without an end date first, then the one that ends last. Of the same, the latest.
    let strictest = told
        .rev()
        .max_by_key(|(until, _)| (until.is_none(), *until));
    if let Some((_, visit)) = strictest {
        return Some(visit.clone());
    }
    if versions
        .iter()
        .any(|it| it.result == VisitResult::Withdrawn)
    {
        return None;
    }
    let mut latest = (*versions.first()?).clone();
    // Limits that one of them names aren't lost to the other.
    if latest.limits.as_ref().is_none_or(|it| it.is_empty()) {
        let mut limits = versions.iter().filter_map(|it| it.limits.as_ref());
        latest.limits = limits.find(|it| !it.is_empty()).cloned();
    }
    Some(latest)
}
