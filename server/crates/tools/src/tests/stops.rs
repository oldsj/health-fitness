//! A pick that was made before the last thing the person said isn't what stands. Above all, a run isn't.
use super::world::{ALL, DEVICE, WATCH, World, clock, output};
use crate::{LIMIT, NOT_KNOWN, SINCE, Shared, standing::SAID};
use serde_json::{Value, json};

const TODAY: &str = "2026-03-04";
const OPEN: Shared = ALL;
const CLOSED: Shared = Shared {
    sleep_and_heart: true,
    pain_and_illness: false,
    weight_and_food: false,
};

/// An easy run, made at 07:00 on the phone, and started.
fn started_run() -> World {
    let mut world = World::default();
    world.pick(2, output("2"), 420, DEVICE);
    world.add_saved("second_pick_started");
    world
}

/// What the app picks for the same day once it knows of a stop: a lift, and no run all week.
fn stopped() -> Value {
    let mut output = output("5");
    output["day"] = TODAY.into();
    output["pain"][0]["state"] = "stop".into();
    output["rulesFired"][0]["reasons"][0]["soreSpot"]["state"] = "stop".into();
    for day in output["week"]["days"].as_array_mut().unwrap() {
        if day["main"]["run"].is_object() {
            day["main"] = json!({"kind": "rest"});
        }
    }
    output
}

fn ask(world: &World, shared: Shared) -> (Value, Value) {
    let ask = |tool| world.ask_as(shared, tool, TODAY, json!({})).unwrap();
    (ask("today"), ask("week"))
}

/// Neither answer has a run for today or a day ahead.
fn has_no_run((today, week): &(Value, Value)) -> bool {
    let rows = week["days"].as_array().unwrap().iter();
    let ahead = rows.filter(|row| row["day"].as_str() >= Some(TODAY));
    let mut planned = ahead.map(|row| row["planned"].to_string());
    let is_run = |text: &str| text.contains("run") || text.contains("race");
    let moves = [today, week].map(|answer| answer["moved"].as_array().cloned().unwrap_or_default());
    let mut moves = moves.iter().flatten();
    !planned.any(|planned| is_run(&planned))
        && !is_run(&week["left"].to_string())
        && !is_run(&today["picked"].to_string())
        && !moves.any(|moved| moved["to"].as_str() >= Some(TODAY))
}

#[test]
fn a_stop_after_a_started_run() {
    let mut world = started_run();
    assert_eq!(ask(&world, OPEN).0["picked"]["kind"], "easy run");
    assert_eq!(ask(&world, CLOSED).0["picked"]["kind"], "easy run");

    world.say("pain_check", TODAY, 450, DEVICE);
    world.pick(9, stopped(), 451, DEVICE);
    let open = ask(&world, OPEN);
    assert!(has_no_run(&open), "{open:?}");
    assert_eq!(open.0["picked"]["kind"], "lift");
    assert_eq!(open.0["because"][0]["state"], "stop");
    let closed = ask(&world, CLOSED);
    assert!(has_no_run(&closed), "{closed:?}");
    assert_eq!(
        (&closed.0["picked"]["kind"], &closed.0["limit"]),
        (&json!("lift"), &json!(LIMIT))
    );
    assert!(!closed.0.to_string().contains("sore"));
}

/// The stop is there and the new pick isn't. What was done stays.
#[test]
fn a_stop_without_a_newer_pick() {
    let mut world = started_run();
    world.run(5, TODAY, 3.0, 20.0);
    world.say("pain_check", TODAY, 450, DEVICE);
    for (shared, field, says) in [(OPEN, "reported_since", SINCE), (CLOSED, "limit", LIMIT)] {
        let (today, week) = ask(&world, shared);
        assert_eq!(today["picked"], NOT_KNOWN);
        assert_eq!(today[field], says);
        assert_eq!(today["done"][0]["distance_km"], 3);
        assert_eq!(
            (&week["left"], &week[field]),
            (&json!(NOT_KNOWN), &json!(says))
        );
        assert!(has_no_run(&(today, week)));
    }
    // Without that group it sounds the same whatever was said, also if it was nothing about pain.
    let with = |kind| {
        let mut world = started_run();
        world.say(kind, TODAY, 450, DEVICE);
        ask(&world, CLOSED)
    };
    for kind in SAID {
        assert_eq!(with(kind), with("pain_check"), "{kind}");
    }
}

/// The phone's counter is higher than the time of what the watch heard, which doesn't mean that the phone knew.
#[test]
fn a_stop_on_the_other_device() {
    let mut world = World::default();
    world.say("day_feel", TODAY, 425, DEVICE);
    world.pick(2, output("2"), 425, DEVICE);
    world.say("pain_check", TODAY, 421, WATCH);
    let stands = |world: &World| {
        let both = [OPEN, CLOSED].map(|shared| ask(world, shared));
        assert!(
            both.iter().all(|answer| answer.0["picked"] != NOT_KNOWN)
                || both.iter().all(has_no_run)
        );
        both.map(|answer| answer.0["picked"] != NOT_KNOWN)
    };
    assert_eq!(stands(&world), [false, false]);
    // The watch's own pick knows of the stop, and the phone's higher one still offers the run.
    let mut stop = world.clone();
    stop.pick(9, stopped(), 422, WATCH);
    assert_eq!(stands(&stop), [false, false]);
    // It was no stop: the watch picked the same run, knowing it.
    let mut fine = world.clone();
    fine.pick(9, output("2"), 422, WATCH);
    assert_eq!(stands(&fine), [true, true]);
    // Both edited one check-in. It has the time of the phone's edit, and the watch's answer is inside.
    let mut both = World::default();
    both.say("pain_check", TODAY, 424, DEVICE);
    let from_watch = json!({"at": clock(TODAY, 421), "device_id": WATCH});
    both.0[0].body = json!({"signs": {"limping": [from_watch]}});
    both.pick(2, output("2"), 425, DEVICE);
    assert_eq!(stands(&both), [false, false]);
    // The day before, the watch knew of a stop that the phone's pick doesn't have.
    let mut before = World::default();
    let mut yesterday = stopped();
    yesterday["day"] = "2026-03-03".into();
    before.say("pain_check", "2026-03-03", 1200, WATCH);
    before.pick(9, yesterday, 1201, WATCH);
    before.pick(2, output("2"), 420, DEVICE);
    assert_eq!(stands(&before), [false, false]);
}

/// The phone knows of a visit that allows 2 km. The watch doesn't yet, so there the person could choose 5.
#[test]
fn a_run_chosen_by_hand_is_no_longer_than_the_other_device_allows() {
    let run = |km: f64, is_by_hand: bool| {
        let mut output = output("2");
        output["pick"]["run"]["km"] = json!(km);
        output["isByHand"] = is_by_hand.into();
        output
    };
    let picked = |watch: f64| {
        let mut world = World::default();
        world.say("visit", TODAY, 420, DEVICE);
        world.pick(2, run(2.0, false), 421, DEVICE);
        world.say("day_feel", TODAY, 424, WATCH);
        world.pick(9, run(watch, true), 425, WATCH);
        [OPEN, CLOSED].map(|shared| ask(&world, shared).0["picked"].clone())
    };
    assert_eq!(picked(5.0), [NOT_KNOWN, NOT_KNOWN]);
    assert_eq!(
        picked(2.0).map(|picked| picked["distance_km"].clone()),
        [2, 2]
    );
}

/// Each of them raises the counter of a device. A new one in the app has to be looked at here too.
#[test]
fn what_the_person_says_is_the_same_as_in_the_app() {
    let swift = concat!(
        env!("CARGO_MANIFEST_DIR"),
        "/../../../packages/Store/Sources/Store/Record.swift"
    );
    let swift = std::fs::read_to_string(swift).unwrap();
    let (_, after) = swift.split_once("var isUserInput: Bool {").unwrap();
    let (cases, _) = after.split_once(": true").unwrap();
    let cases = cases
        .split(['.', ','])
        .skip(1)
        .map(str::trim)
        .filter(|case| !case.is_empty());
    let snake = |case: &str| {
        let letters = case.chars().map(|letter| match letter {
            'A'..='Z' => format!("_{}", letter.to_ascii_lowercase()),
            letter => letter.to_string(),
        });
        letters.collect::<String>()
    };
    let mut cases: Vec<_> = cases.map(snake).collect();
    cases.sort();
    assert_eq!(cases, SAID);
}

/// Yesterday's plan is what is left only if nothing was said and no limit was on.
#[test]
fn a_new_day_with_a_sore_spot_has_no_plan_yet() {
    let left = |output: Value| {
        let mut world = World::default();
        world.pick(2, output, 420, DEVICE);
        world.ask("week", "2026-03-05", json!({}))["left"].clone()
    };
    assert!(left(output("2")).is_array());
    assert_eq!(left(stopped()), NOT_KNOWN);
}
