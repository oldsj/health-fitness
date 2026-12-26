//! A week day by day: what was planned, what moved, and what was done.
use crate::{
    Asked, Tool, Wrong,
    answer::{Answer, Part, Units},
    day::Day,
    input::{Field, Period, Takes},
    lifting,
    open::Seen,
    picks::{self, Pick, Picks},
    training::{Done, Workouts},
};

pub(crate) const TOOL: Tool = Tool {
    name: "week",
    about: "One week, Monday to Sunday: what the app planned for each day, what moved, and what was done. Use it for \
        \"what's left this week?\" (`left`). A day with `not_known` has no data yet, which isn't a day off.",
    kinds: &[
        "answer",
        "hand_move",
        "lift_event",
        "pick",
        "pick_start",
        "profile",
        "run_session",
        "workout",
    ],
    groups: &[],
    needs: None,
    takes: &[Field {
        name: "day",
        about: "Any day of the week, such as 2026-03-04. This week if left out. Later weeks aren't planned yet.",
        takes: Takes::Day,
        is_needed: false,
    }],
    tell,
};

/// The most moves in an answer.
const MOVED: usize = 12;

fn tell(asked: &Asked<'_>) -> Result<Answer, Wrong> {
    let (reader, today) = (&asked.reader, asked.today);
    let start = asked.input.day("day").unwrap_or(today).monday();
    if start > today {
        return Err(Wrong(
            "This week or an earlier one. Later weeks aren't planned yet.",
        ));
    }
    let units = Units::read(reader);
    let days: Vec<_> = (0..7).map(|number| start.plus(number)).collect();
    let end = start.plus(6);
    let picks = Picks::read(
        reader,
        Period {
            from: start,
            to: end,
        },
    );
    let lifts = lifting::lifts(reader);
    let all = Workouts::read(reader).all(reader, &lifts);
    // A day counts as known if there is something of that day or a later one, up to today.
    let last = picks.latest(today).map(|pick| pick.day);
    let last = last.max(all.iter().map(|done| done.day).max());
    let first = all.iter().map(|done| done.day).chain(last).min();
    let of_day = |day| all.iter().filter(move |done: &&Done| done.day == day);

    let mut rows = Vec::new();
    let mut left = Vec::new();
    for &day in &days {
        let mut row = Part::new();
        row.set("day", day).set("weekday", day.weekday());
        let planned = planned(&picks, start, day, today);
        if let Some(planned) = &planned {
            let workouts = planned
                .iter()
                .filter(|seen| seen.word("kind") != Some("rest"));
            let workouts: Vec<_> = workouts.collect();
            for workout in &workouts {
                let Some(kind) = workout.word("kind") else {
                    continue;
                };
                let is_done = of_day(day).any(|done| done.what == picks::activity(kind));
                if day >= today && !is_done {
                    let mut part = Part::new();
                    part.set("kind", picks::name(kind)).set("day", day);
                    left.push(part);
                }
            }
            if workouts.is_empty() {
                row.set("planned", "rest");
            } else {
                let workouts = workouts.iter().map(|seen| picks::workout(seen, units));
                row.set("planned", workouts.collect::<Vec<_>>());
            }
        }
        let done: Vec<_> = of_day(day)
            .map(|done| super::today::said(done, units))
            .collect();
        let is_known = first.is_some_and(|first| first <= day) && Some(day) <= last;
        if done.is_empty() && day <= today && !is_known {
            row.set("not_known", true);
        }
        row.some("done", done);
        rows.push(row);
    }

    let mut head = Part::new();
    head.set("from", start).set("to", end).set("today", today);
    head.set("done_so_far", total(&all, start, end, units));
    // Without a pick this week nobody knows what is left. That isn't "nothing".
    let latest = picks.latest(today).filter(|pick| pick.day >= start);
    let knows = latest.and_then(|pick| pick.at("week")).is_some();
    if end >= today {
        if knows {
            head.set("left", left);
        } else {
            head.set("left", "not known: the app has saved no pick this week");
        }
    }
    let mut moved = moved(asked, &picks, start, today);
    let more = moved.len().saturating_sub(MOVED);
    moved.truncate(MOVED);
    head.some("moved", moved).count("moved_left_out", more);
    Ok(Answer::new(head).list("days", rows, 7))
}

/// What the app had for a day. Up to today that is the day's own pick, or else what an earlier pick of that week had
/// for it. For the days ahead it is what the latest pick has. `None` if nothing says.
fn planned(picks: &Picks, start: Day, day: Day, today: Day) -> Option<Vec<&Seen>> {
    if day <= today
        && let Some(pick) = picks.before_done(day)
    {
        return Some(pick.today()).filter(|today| !today.is_empty());
    }
    let earlier = |pick: &&Pick| pick.day >= start;
    let pick = picks.latest(day.plus(-1).min(today)).filter(earlier)?;
    pick.planned(day)
}

fn moved(asked: &Asked<'_>, picks: &Picks, start: Day, today: Day) -> Vec<Part> {
    let days = (0..7)
        .map(|number| start.plus(number))
        .filter(|day| *day <= today);
    let mut moved: Vec<_> = days
        .filter_map(|day| picks.before_done(day))
        .flat_map(picks::changes)
        .collect();
    // The next days' picks say it again.
    moved.dedup();
    let mut by_hand = asked.reader.all("hand_move");
    by_hand.sort_by(|a, b| a.made.cmp(&b.made));
    for found in by_hand {
        let body = &found.body;
        let (Some(kind), Some(week)) = (body.word("kind"), body.day("week_start")) else {
            continue;
        };
        if week == start {
            let mut part = Part::new();
            part.set("kind", picks::name(kind));
            part.maybe("from", body.day("from_date"))
                .maybe("to", body.day("to_date"));
            part.set("by_hand", true);
            moved.push(part);
        }
    }
    moved
}

fn total(all: &[Done], start: Day, end: Day, units: Units) -> Part {
    let mut total = Part::new();
    let of_week = || all.iter().filter(|done| (start..=end).contains(&done.day));
    let count = |what| of_week().filter(|done| done.what == what).count();
    let runs = || of_week().filter(|done| done.what == "run");
    total.set("runs", count("run"));
    let km: f64 = runs().filter_map(|run| run.km).sum();
    units.put(&mut total, Some(km).filter(|km| *km > 0.0));
    total.count(
        "runs_without_a_distance",
        runs().filter(|run| run.km.is_none()).count(),
    );
    total
        .set("lifts", count("lift"))
        .count("rides", count("ride"))
        .count("walks", count("walk"));
    total
}
