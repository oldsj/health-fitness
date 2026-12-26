//! Sore spots: what the person said, and how the app last saw them.
use crate::{
    Asked, Tool, Wrong,
    answer::{Answer, Part},
    input::Period,
    open::{Group::PainAndIllness, Key},
    picks::Picks,
    read::Found,
};
use std::collections::{BTreeMap, BTreeSet};

pub(crate) const TOOL: Tool = Tool {
    name: "sore_spots",
    about: "Sore spots: where, since when, the pain in the last check-ins (0 to 10), visits to someone qualified, and the \
        state that the app last gave each one. The state is the app's own. Don't work out another, don't name an \
        injury, and don't say that training on it is fine. A check-in that isn't there wasn't answered, which isn't \
        \"no pain\".",
    kinds: &[
        "answer",
        "pain_check",
        "pain_issue",
        "pick",
        "pick_start",
        "visit",
    ],
    groups: &[PainAndIllness],
    needs: Some(PainAndIllness),
    takes: &[],
    tell,
};

/// How far back a pick still says how a spot is, and a report on the watch is still new.
const DAYS: i64 = 7;
const CHECK_INS: usize = 6;

fn tell(asked: &Asked<'_>) -> Result<Answer, Wrong> {
    let (reader, today) = (&asked.reader, asked.today);
    let picks = Picks::read(
        reader,
        Period {
            from: today.plus(-DAYS),
            to: today,
        },
    );
    let latest = picks.latest(today);
    let mut issues = reader.all("pain_issue");
    issues.sort_by_key(|issue| std::cmp::Reverse(issue.body.day("opened_on")));
    let checks = reader.all("pain_check");
    let visits = Visits::new(reader.all("visit"));

    let mut head = Part::new();
    let answers = reader.all("answer");
    let new = answers
        .iter()
        .filter_map(|answer| answer.body.at("new_sore_spot"));
    let new = new.filter(|answer| answer.flag("value") == Some(true));
    let new = new.filter_map(|answer| answer.day("day"));
    let mut new: Vec<_> = new
        .filter(|day| (0..=DAYS).contains(&today.since(*day)))
        .collect();
    new.sort();
    new.dedup();
    if !new.is_empty() {
        head.set("reported_on_the_watch_on", new);
    }
    let states = latest.map(|pick| (pick.day, pick.list("pain")));

    let rows = issues.iter().map(|issue| {
        let body = &issue.body;
        let mut row = Part::new();
        row.maybe("where", body.word("area").map(place))
            .maybe("side", body.word("side"));
        row.maybe("opened_on", body.day("opened_on"))
            .maybe("had_since", body.day("had_since"));
        let closed_on = body.at("closing").and_then(|closing| closing.day("on"));
        row.maybe("marked_as_a_mistake_on", closed_on);
        if let Some((as_of, states)) = states {
            let mut states = states.iter();
            let state = states.find(|state| state.key("issueID") == Some(&issue.id));
            if let Some(state) = state {
                let mut part = Part::new();
                part.set("as_of", as_of).maybe("state", state.word("state"));
                part.maybe("since", state.day("since"));
                if state.flag("needsCheckIn") == Some(true) {
                    part.set("check_in_missing", true);
                }
                row.set("the_app_said", part);
            }
        }
        row.some("check_ins", check_ins(&checks, &issue.id));
        let (seen, unclear) = visits.of(&issue.id);
        row.some("visits", seen)
            .count("visits_with_two_corrections", unclear);
        row
    });
    let rows = rows.collect();
    Ok(Answer::new(head).list("spots", rows, 12))
}

/// The latest ones, the newest first.
fn check_ins(checks: &[Found], issue: &Key) -> Vec<Part> {
    let of_issue = checks
        .iter()
        .filter(|check| check.body.key("issue_id") == Some(issue));
    let mut of_issue: Vec<_> = of_issue.map(|check| &check.body).collect();
    of_issue.sort_by_key(|check| std::cmp::Reverse((check.day("day"), check.word("moment"))));
    let rows = of_issue.into_iter().filter_map(|check| {
        let pain = |name| check.at(name).and_then(|answer| answer.number("value"));
        let (during, morning) = (pain("during"), pain("this_morning"));
        let mut row = Part::new();
        row.set("day", check.day("day")?);
        row.maybe("pain_during_training", during)
            .maybe("pain_in_the_morning", morning);
        (during.is_some() || morning.is_some()).then_some(row)
    });
    rows.take(CHECK_INS).collect()
}

/// The visits that nobody corrected or took back. A correction can move a visit to another spot.
struct Visits(BTreeMap<Key, Vec<Found>>);

impl Visits {
    fn new(visits: Vec<Found>) -> Visits {
        let of = |visit: &Found| Some((visit.id.clone(), visit.body.key("replaces_id")?.clone()));
        let replaces: BTreeMap<_, _> = visits.iter().filter_map(of).collect();
        let replaced: BTreeSet<_> = replaces.values().cloned().collect();
        let mut last: BTreeMap<Key, Vec<Found>> = BTreeMap::new();
        for visit in visits
            .into_iter()
            .filter(|visit| !replaced.contains(&visit.id))
        {
            let (mut first, mut steps) = (visit.id.clone(), 0);
            while let Some(before) = replaces.get(&first).filter(|_| steps < replaces.len()) {
                (first, steps) = (before.clone(), steps + 1);
            }
            last.entry(first).or_default().push(visit);
        }
        Visits(last)
    }

    /// Those of a spot, the newest first, and how many two devices corrected without knowing of each other. Which
    /// one of those counts is up to the app, so it isn't said here.
    fn of(&self, issue: &Key) -> (Vec<Part>, usize) {
        let mut rows = Vec::new();
        let mut unclear = 0;
        for versions in self.0.values() {
            let is_here = |visit: &Found| visit.body.key("issue_id") == Some(issue);
            match versions.as_slice() {
                [visit] if is_here(visit) => {
                    let body = &visit.body;
                    let Some(result) = body.word("result").filter(|result| *result != "withdrawn")
                    else {
                        continue;
                    };
                    let mut row = Part::new();
                    row.maybe("day", body.day("date"))
                        .maybe("seen_by", body.word("seen_by"));
                    row.set("result", said(result));
                    row.maybe("no_running_until", body.day("no_run_until"));
                    rows.push((body.day("date"), row));
                }
                [_] => {}
                several => unclear += usize::from(several.iter().any(is_here)),
            }
        }
        rows.sort_by_key(|(day, _)| std::cmp::Reverse(*day));
        (
            rows.into_iter().map(|(_, row)| row).take(3).collect(),
            unclear,
        )
    }
}

fn said(result: &'static str) -> &'static str {
    match result {
        "ok_with_limits" => "OK, with limits that the app has",
        "no_running" => "no running",
        _ => "OK",
    }
}

/// `back_of_heel` as people say it.
pub(super) fn place(area: &'static str) -> &'static str {
    match area {
        "back_of_heel" => "back of the heel",
        "front_of_thigh" => "front of the thigh",
        "back_of_thigh" => "back of the thigh",
        "lower_back" => "lower back",
        "upper_back" => "upper back",
        other => other,
    }
}
