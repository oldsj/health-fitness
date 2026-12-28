//! What the app picked for a day, why, and whether it was done.
use crate::{
    Asked, LIMIT, NOT_KNOWN, Tool, Wrong,
    answer::{Answer, Part, Units},
    day::Day,
    input::{Field, Period, Takes},
    lifting,
    open::{
        Group::{PainAndIllness, SleepAndHeart},
        Seen,
    },
    picks::{self, Pick, Picks},
    training::{Done, Workouts},
};

pub(crate) const TOOL: Tool = Tool {
    name: "today",
    about: "What the app picked for a day and why, and what was done. Use it for \"why am I resting today?\". The app's \
        rules made the pick. Report it, and don't suggest anything harder or longer. If there is a `limit`, say that \
        the app has the reason, and don't guess it. If what was picked is \"not known here\", send them to the app, and \
        don't fill it in from other days.",
    kinds: &[
        "answer",
        "day_feel",
        "lift_event",
        "pick",
        "pick_start",
        "profile",
        "run_session",
        "workout",
    ],
    groups: &[SleepAndHeart, PainAndIllness],
    needs: None,
    takes: &[Field {
        name: "day",
        about: "A day such as 2026-03-01. Today if left out, and never later. For days ahead use `week`.",
        takes: Takes::Day,
        is_needed: false,
    }],
    tell,
};

fn tell(asked: &Asked<'_>) -> Result<Answer, Wrong> {
    let day = asked.input.day("day").unwrap_or(asked.today);
    if day > asked.today {
        return Err(Wrong("No later than today. For days ahead use `week`."));
    }
    let reader = &asked.reader;
    let units = Units::read(reader);
    let only = Period { from: day, to: day };
    let is_today = day == asked.today;
    let picks = if is_today {
        Picks::until_now(reader, day, day)
    } else {
        Picks::read(reader, only)
    };
    let lifts = lifting::lifts(reader);
    let done = Workouts::read(reader).all(reader, &lifts);
    let done: Vec<_> = done.iter().filter(|done| done.day == day).collect();

    let mut head = Part::new();
    head.set("day", day).set("weekday", day.weekday());
    let feel = reader.about("day_feel", only);
    let feel = feel
        .first()
        .and_then(|feel| feel.body.at("feel")?.word("value"));

    let now = if is_today {
        picks.now(reader, day)
    } else {
        None
    };
    let now = now.filter(|now| now.pick.day == day);
    if now.as_ref().is_some_and(|now| !now.stands) {
        head.set("picked", NOT_KNOWN);
        asked.may_not_stand(&mut head);
    } else if let Some(pick) = now.map(|now| now.pick).or(picks.leading(day)) {
        // After the workout the app picks rest. What was picked before says what the day was for.
        let shown = if pick.is_done() || !is_today {
            picks.before_done(day).unwrap_or(pick)
        } else {
            pick
        };
        let is_done = pick.is_done()
            // One more of the same sort isn't done because the first one is.
            || !pick.has("isExtra") && done.iter().any(|done| is_it(done, shown));
        // A move to today or later is over if the pick to go by doesn't have it. For an earlier day nobody looked.
        let still = |kind: &str, to| to < asked.today || is_today && pick.plans(kind, to);
        picked(&mut head, shown, pick.is_done(), units, still);
        if shown.kind != Some("rest") {
            head.set("picked_workout_is_done", is_done);
            head.set("started_from_the_pick", picks.is_started(shown));
        }
    } else {
        head.set("picked", "nothing is saved for this day");
    }
    head.maybe("feels", feel);
    let done = done.iter().map(|done| said(done, units)).collect();
    Ok(Answer::new(head).list("done", done, 6))
}

/// Whether this was the workout of the pick: started from it, or else the same sort.
fn is_it(done: &Done, pick: &Pick) -> bool {
    done.pick.as_ref() == Some(&pick.id) || pick.kind.map(picks::activity) == Some(done.what)
}

/// One workout that was done.
pub(super) fn said(done: &Done, units: Units) -> Part {
    let mut part = Part::new();
    let is_other = done.what == "other";
    part.set("what", if is_other { "another sport" } else { done.what });
    units.put(&mut part, done.km);
    part.maybe("minutes", done.minutes.map(f64::round));
    part.maybe("ended", done.run.as_ref().and_then(|run| run.ended));
    part
}

/// `is_over`: nothing more of it is to be done.
fn picked(
    head: &mut Part,
    pick: &Pick,
    is_over: bool,
    units: Units,
    still: impl Fn(&str, Day) -> bool,
) {
    let today = pick.today();
    let mut workouts = today.iter().map(|seen| picks::workout(seen, units));
    let mut first = workouts.next().unwrap_or_default();
    if first.is_empty() {
        first.maybe("kind", pick.kind.map(picks::name));
    }
    head.set("picked", first);
    if !is_over {
        head.maybe("and_later", workouts.next());
        let optional = pick.at("optional").map(|seen| picks::workout(seen, units));
        head.maybe("only_if_they_like", optional);
    }
    if pick.has("isByHand") {
        head.set("chosen_by_hand", true);
    }
    why(head, pick, units);
    head.some("moved", picks::changes(pick, still));

    if let Some(recovery) = pick.at("facts").and_then(|facts| facts.at("recovery")) {
        head.set("last_night", last_night(recovery));
    }
    if let Some(running) = pick.at("facts").and_then(|facts| facts.at("running")) {
        let mut part = Part::new();
        let mut put = |name, km| {
            part.maybe(name, running.number(km).map(|km| units.distance(km)));
        };
        put(units.name("last_7_days_km", "last_7_days_mi"), "weekKm");
        put(units.name("usual_week_km", "usual_week_mi"), "usualWeekKm");
        put(
            units.name("longest_lately_km", "longest_lately_mi"),
            "longestKm",
        );
        head.set("running_before_it", part);
    }
    let missing = pick.list("missing").iter().filter_map(Seen::case);
    let missing = missing.map(|(name, _)| match name {
        "recoveryScore" => "a recovery score",
        "hoursAsleep" => "the hours asleep",
        "feel" => "how they feel",
        "painCheckIn" => "this morning's check-in on a sore spot",
        "training" => "some of the last days",
        _ => "the longest run lately",
    });
    let missing: Vec<_> = missing.collect();
    if !missing.is_empty() {
        head.set("the_app_did_not_know", missing);
    }
}

fn last_night(recovery: &Seen) -> Part {
    let mut part = Part::new();
    part.maybe("hours_asleep", recovery.number("hoursAsleep"));
    match recovery.at("status").and_then(Seen::case) {
        Some(("scored", inside)) => {
            let score = inside.at("_0");
            let number = |name| score.and_then(|score| score.number(name));
            part.maybe("recovery_score_of_100", number("value"));
            let band = score.and_then(|score| score.word("band"));
            part.maybe(
                "recovery",
                band.map(|band| if band == "veryLow" { "very low" } else { band }),
            );
            part.maybe(
                "short_nights_in_it",
                number("shortNights").filter(|n| *n > 0.0),
            );
        }
        Some(("waiting", _)) => {
            part.set("recovery", "last night wasn't in yet");
        }
        _ => {
            part.set("recovery", "not known");
        }
    }
    part
}

/// What decided the pick, and what else was looked at. A reason that can't be seen turns into `LIMIT`.
fn why(head: &mut Part, pick: &Pick, units: Units) {
    let rules = pick.list("rulesFired");
    let rule = pick
        .at("reason")
        .and_then(|reason| reason.at("rule"))
        .and_then(Seen::case);
    let deciding = match rule {
        Some(("daily", inside)) => inside.key("_0"),
        _ => None,
    };
    let (mut because, mut also) = (Vec::new(), Vec::new());
    let mut is_closed = pick
        .output
        .as_ref()
        .is_some_and(|output| output.closed_in("rulesFired") > 0);
    for fired in rules {
        is_closed |= fired.closed_in("reasons") > 0;
        let decides = deciding.is_some() && fired.key("rule") == deciding;
        for (name, inside) in fired.list("reasons").iter().filter_map(Seen::case) {
            is_closed |=
                inside.closed_in("_1") > 0 || signs(inside).len() < inside.list("_1").len();
            // The longest run is looked at every day. It is a reason only when it decided.
            if name == "runCap" && !decides {
                continue;
            }
            if let Some(reason) = reason(name, inside, units) {
                if decides { &mut because } else { &mut also }.push(reason);
            }
        }
    }
    // A race is on hold only for a reason of the same sort.
    is_closed |= pick
        .at("goal")
        .is_some_and(|goal| goal.word("verdict").is_none());
    is_closed |= pick.at("reason").is_some() && rule.is_none();
    let decided = match rule {
        Some(("plan", _)) => Some("the plan of the week"),
        Some(("start", _)) => Some("something new starts small"),
        Some(_) if !because.is_empty() || !is_closed => Some("a rule"),
        _ => None,
    };
    head.maybe("decided_by", decided);
    head.some("because", because).some("also_looked_at", also);
    if is_closed {
        head.set("limit", LIMIT);
    }
}

fn reason(name: &'static str, inside: &Seen, units: Units) -> Option<Part> {
    let mut part = Part::new();
    // It comes first in the answer.
    part.set("reason", "");
    let says = match name {
        "emergency" => "a warning sign was reported, so no training",
        "ill" => "being ill",
        "easyDayAfterIll" => "just back after being ill",
        "easyDayAfterEmergency" => "first day back after a warning sign",
        "easyOnly" => "a doctor said only easy training for now",
        "soreSpot" => {
            part.maybe("where", inside.word("area").map(super::sore_spots::place));
            part.maybe("state", inside.word("state"));
            "a sore spot"
        }
        "soreSpotNotDescribed" => "a new sore spot that isn't described on the phone yet",
        "noCheckIn" => "no check-in on a sore spot this morning",
        "doneForToday" => "already trained today",
        "afterRace" => {
            part.maybe(
                "days_ago",
                inside.at("_0").and_then(|race| race.number("daysSince")),
            );
            "a race"
        }
        "daysInRow" => {
            part.maybe("days", inside.number("_0"));
            "days of training in a row"
        }
        "caution" => {
            let signs = signs(inside);
            if signs.is_empty() {
                return None;
            }
            part.set("signs", signs);
            "signs to take it easy"
        }
        "recoveryForLevel" => {
            part.maybe("chosen_level", inside.word("_1"));
            let is_low = inside.word("_0") == Some("recoveryLow");
            if is_low {
                "recovery is low, which counts for more on the level that they chose"
            } else {
                "recovery is very low, which counts for more on the level that they chose"
            }
        }
        "nothingSaysFine" => "no full recovery score, and nobody said they feel fine",
        "hardRunYesterday" => "a hard run yesterday",
        "heavyLegsYesterday" => "a lift yesterday",
        "yesterdayUnknown" => "yesterday isn't known",
        "runCap" => {
            let longest = inside.number("longestKm").map(|km| units.distance(km));
            part.maybe(
                units.name("longest_lately_km", "longest_lately_mi"),
                longest,
            );
            "runs grow in small steps from the longest one lately"
        }
        "backFromBreak" => {
            part.maybe(
                "days_off",
                inside.at("_0").and_then(|away| away.number("daysOff")),
            );
            "coming back from a break in running"
        }
        "runWalkStart" => {
            part.maybe("week", inside.number("week"));
            "starting to run, with walking breaks"
        }
        "raceSoon" => {
            part.maybe("days", inside.number("days"));
            "a race soon"
        }
        "shortOfTime" => {
            part.maybe("minutes", inside.number("minutes"));
            "little time today"
        }
        "oldData" => {
            part.maybe("days", inside.number("days"));
            "training wasn't updated for days"
        }
        _ => return None,
    };
    part.set("reason", says);
    Some(part)
}

fn signs(caution: &Seen) -> Vec<&'static str> {
    let signs = caution.list("_1").iter().filter_map(Seen::case);
    signs
        .filter_map(|(name, inside)| sign(name, inside))
        .collect()
}

fn sign(name: &'static str, inside: &Seen) -> Option<&'static str> {
    Some(match name {
        "tired" => "feels tired",
        "highRatio" => "ran or trained more than usual this week",
        "soreSpot" => "a sore spot",
        _ => match inside.word("_0")? {
            "recoveryLow" => "recovery is low",
            "recoveryVeryLow" => "recovery is very low",
            "veryLowTwoMornings" => "recovery is very low for the second morning",
            "sleptShort" => "a short night",
            _ => "heart rate variability is low lately",
        },
    })
}
