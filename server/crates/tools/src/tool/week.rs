//! A week day by day: what was planned, what moved, and what was done.
use crate::{
    Asked, NOT_KNOWN, Tool, Wrong,
    answer::{Answer, Part, Said, Units},
    day::Day,
    exercises::Exercises,
    input::{Field, Period, Takes},
    lifting,
    open::{Group::PainAndIllness, Seen},
    picks::{self, Pick, Picks},
    rest::{self, Rest},
    routine::Routine,
    training::{Done, Workouts},
};

pub(crate) const TOOL: Tool = Tool {
    name: "week",
    about: "One week, Monday to Sunday: what the app planned for each day, what moved, and what was done. Use it for \
        \"what's left this week?\" (`left`). A day with `not_known` has no data yet, which isn't a day off. If \
        `left` is \"not known here\", send them to the app. A proposal needs the `version` of this week. \
        `proposal` is the last one: whether it still waits for the person, or what became of it.",
    kinds: &[
        "answer",
        "exercise",
        "routine_version",
        "hand_move",
        "lift_event",
        "pick",
        "pick_start",
        "profile",
        "run_session",
        "workout",
    ],
    groups: &[PainAndIllness],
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
    let (picks, now) = if end >= today {
        let picks = Picks::until_now(reader, start, today);
        (picks, true)
    } else {
        let days = Period {
            from: start,
            to: end,
        };
        (Picks::read(reader, days), false)
    };
    let now = if now { picks.now(reader, today) } else { None };
    // A pick has a plan only for its own week.
    let now = now.filter(|now| now.pick.day >= start);
    let stands = now.as_ref().filter(|now| now.stands).map(|now| now.pick);
    let lifts = lifting::lifts(reader);
    let all = Workouts::read(reader).all(reader, &lifts);
    // A day counts as known if something was recorded on that day or a later one, up to today.
    let recorded = || {
        all.iter()
            .filter(|done| done.is_recorded)
            .map(|done| done.day)
    };
    let last = picks.latest(today).map(|pick| pick.day);
    let last = last.max(recorded().max());
    let first = recorded().chain(last).min();
    let of_day = |day| all.iter().filter(move |done: &&Done| done.day == day);

    let rest = (end >= today).then(|| Rest::new(&picks, stands, &all, today));
    let mut rows = Vec::new();
    for &day in &days {
        let mut row = Part::new();
        row.set("day", day).set("weekday", day.weekday());
        let planned = if day < today {
            was_planned(&picks, start, day)
        } else {
            stands.and_then(|pick| rest::planned(&picks, pick, day, today))
        };
        if let Some(planned) = &planned {
            let workouts = planned
                .iter()
                .filter(|seen| seen.word("kind") != Some("rest"));
            let workouts: Vec<_> = workouts.collect();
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
    if let Some(rest) = rest {
        head.set("version", Said::mark(rest.version()));
        // Without a pick this week nobody knows what is left. That isn't "nothing".
        if stands.is_some_and(|pick| pick.at("week").is_some()) {
            head.set("left", left(&rest));
        } else {
            head.set("left", NOT_KNOWN);
        }
        // Yesterday's plan, if the app wasn't opened today.
        let as_of = stands.map(|pick| pick.day);
        head.maybe("left_as_of", as_of.filter(|day| *day != today));
        if now.is_some() && stands.is_none() {
            asked.may_not_stand(&mut head);
        }
        if let Some(last) = reader.proposal(today) {
            let (routine, exercises) = (Routine::read(reader), Exercises::with_known(reader));
            head.set("proposal", last.say(&routine, &exercises, reader.shared));
        }
    }
    let mut moved = moved(asked, &picks, start, stands);
    let more = moved.len().saturating_sub(MOVED);
    moved.truncate(MOVED);
    head.some("moved", moved).count("moved_left_out", more);
    Ok(Answer::new(head).list("days", rows, 7))
}

/// The workouts that are still to be done.
fn left(rest: &Rest) -> Vec<Part> {
    let days = rest.days.iter();
    let all = days.flat_map(|(day, planned)| {
        let planned = planned.iter().flatten().filter(|planned| !planned.is_done);
        planned.map(|planned| {
            let mut part = Part::new();
            part.set("kind", picks::name(planned.kind)).set("day", *day);
            part
        })
    });
    all.collect()
}

/// What the app had for a day that is over: the day's own pick, or else what an earlier pick of that week had for it.
fn was_planned(picks: &Picks, start: Day, day: Day) -> Option<Vec<&Seen>> {
    if let Some(pick) = picks.before_done(day) {
        return Some(pick.today()).filter(|today| !today.is_empty());
    }
    let pick = picks.latest(day.plus(-1))?;
    pick.planned(day).filter(|_| pick.day >= start)
}

/// Moves to today or later are over if the pick that stands doesn't have them.
fn moved(asked: &Asked<'_>, picks: &Picks, start: Day, stands: Option<&Pick>) -> Vec<Part> {
    let today = asked.today;
    let still = |kind: &str, day| day < today || stands.is_some_and(|pick| pick.plans(kind, day));
    let days = (0..7).map(|number| start.plus(number));
    let of_days = days.filter_map(|day| {
        if day < today {
            picks.before_done(day)
        } else {
            stands.filter(|pick| pick.day == day)
        }
    });
    let mut moved: Vec<_> = of_days
        .flat_map(|pick| picks::changes(pick, still))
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
        if week == start && body.day("to_date").is_none_or(|to| still(kind, to)) {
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
        .count("walks", count("walk"))
        .count("other_sports", count("other"));
    total
}
