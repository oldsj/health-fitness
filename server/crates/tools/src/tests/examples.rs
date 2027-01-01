//! Small worked examples, done by hand.
use super::world::{ALL, Asked, DEVICE, Record, World, exported, file, id, output, questions};
use crate::{Day, Shared, day::Moment, lifting::lifts, read::Reader, tool::lifts::TOOL as LIFTS};
use crate::{MAX_BYTES, TOOLS, Tool};
use serde_json::{Value, json};

/// Runs of 10 km on the 10th, 12th and 14th, and shorter ones on the 1st and the 8th. No night on the 12th.
fn runs_and_nights() -> World {
    let mut world = World::default();
    world.run(1, "2026-03-01", 5.0, 30.0);
    world.run(2, "2026-03-08", 4.0, 26.0);
    world.run(3, "2026-03-10", 10.0, 50.0);
    world.run(4, "2026-03-12", 10.0, 48.0);
    world.run(5, "2026-03-14", 10.0, 55.0);
    world.night(11, "2026-03-10", Some(480.0));
    world.night(12, "2026-03-11", Some(420.0));
    world.night(13, "2026-03-12", None);
    world.night(14, "2026-03-14", Some(360.0));
    world
}

#[test]
fn before_compares_with_the_usual() {
    let input =
        json!({"of": "runs", "sort": "fastest", "at_least": 8, "count": 2, "from": "2026-03-08"});
    let answer = runs_and_nights().ask("before", "2026-03-14", input);
    assert_eq!(answer["based_on"], "2 runs");
    assert_eq!(answer["few_cases"], true);
    // The fastest two are the 12th, with no night, and the 10th, after 8 hours. The usual is (8 + 7 + 6) / 3.
    let sleep = json!({
        "before": 8, "usual": 7, "nights": 1, "missing": 1, "usual_rests_on": 3, "few_cases": true,
    });
    assert_eq!(answer["hours_asleep"], sleep);
    // Before the 12th 4 + 10 km, before the 10th 4 km. From the 8th to the 14th: 5, 4, 4, 14, 14, 24 and 24 km.
    let distance =
        json!({"before": 9, "usual": 12.71, "days": 2, "usual_rests_on": 7, "few_cases": true});
    assert_eq!(answer["km_in_7_days_before"], distance);
    // Of those seven days, the 9th, 11th and 13th came after a run.
    assert_eq!(answer["percent_that_trained_the_day_before"]["before"], 0);
    assert_eq!(
        answer["percent_that_trained_the_day_before"]["usual"],
        42.86
    );
    let days: Vec<_> = answer["list"]
        .as_array()
        .unwrap()
        .iter()
        .map(|row| &row["day"])
        .collect();
    assert_eq!(days, ["2026-03-12", "2026-03-10"]);
    assert_eq!(answer["list"][0]["nights_before"], "missing");
    assert_eq!(answer["list"][0]["pace_per_km"], "4:48");
}

#[test]
fn a_missing_night_is_not_zero() {
    let world = runs_and_nights();
    let answer = world.ask("nights", "2026-03-14", json!({"from": "2026-03-10"}));
    let sleep = &answer["hours_asleep"];
    assert_eq!(
        (&sleep["average"], &sleep["nights"], &sleep["missing"]),
        (&json!(7), &json!(3), &json!(2))
    );
    let shortest = &sleep["shortest"];
    assert_eq!(
        (&shortest["hours"], &shortest["day"]),
        (&json!(6), &json!("2026-03-14"))
    );
    let night = &answer["each"][2];
    assert_eq!(
        (&night["day"], &night["missing"]),
        (&json!("2026-03-12"), &json!(true))
    );
    // The same for a distance, and for a day after the last one with data.
    let mut world = world;
    world.0[3].body.as_object_mut().unwrap().remove("km");
    let answer = world.ask("runs", "2026-03-15", json!({"from": "2026-03-10"}));
    assert_eq!(
        (&answer["total_km"], &answer["without_a_distance"]),
        (&json!(20), &json!(1))
    );
    let week = world.ask("week", "2026-03-15", json!({}));
    assert_eq!(week["days"][5].get("not_known"), None);
    assert_eq!(week["days"][6]["not_known"], true);
}

/// Lifts that were logged or came from a file, and nothing from Health. What else was done is unknown, and not zero.
#[test]
fn a_logged_lift_says_nothing_about_the_other_days() {
    let mut world = World::default();
    let mut lift = |number: usize, day: &str| {
        let set = id(number + 1);
        let exercises = json!([{"id": id(number + 2), "exercise_id": id(number + 3),
            "sets": [{"id": set, "role": "work"}]}]);
        let events = [
            ("started", json!({"day": day, "exercises": exercises})),
            ("set_logged", json!({"set_id": set, "reps": 5})),
            (
                "finished",
                json!({"ended_at": format!("{day}T07:00:00.000Z")}),
            ),
        ];
        for (counter, (kind, payload)) in events.into_iter().enumerate() {
            let body = json!({"session_id": id(number), "counter": counter, "kind": kind, "payload": payload});
            world.add("lift_event", id(number + 10 + counter), body);
        }
    };
    lift(100, "2026-03-02");
    lift(200, "2026-03-09");
    lift(300, "2026-03-12");
    let before = |world: &World| world.ask("before", "2026-03-13", json!({"of": "lifts"}));
    let answer = before(&world);
    assert_eq!(answer["based_on"], "3 lifts");
    for row in answer["list"].as_array().unwrap() {
        let fields = [
            row.get("km_in_7_days_before"),
            row.get("trained_the_day_before"),
        ];
        assert_eq!(fields, [None, None], "{row}");
    }
    let trained = &answer["percent_that_trained_the_day_before"];
    assert_eq!(
        (trained.get("usual"), &trained["usual_rests_on"]),
        (None, &json!(0))
    );
    let unknown = |world: &World| {
        let week = world.ask("week", "2026-03-13", json!({}));
        let days = week["days"].as_array().unwrap().clone().into_iter();
        let days = days.filter(|day| day["not_known"] == true);
        days.map(|day| day["weekday"].as_str().unwrap()[..3].to_string())
            .collect::<Vec<_>>()
    };
    assert_eq!(unknown(&world), ["Tue", "Wed", "Fri"]);

    // Between two runs that Health has, a day without anything was a day off.
    world.run(1, "2026-03-01", 5.0, 30.0);
    world.run(2, "2026-03-11", 4.0, 26.0);
    let answer = before(&world);
    assert_eq!(answer["list"][0]["km_in_7_days_before"], 4);
    assert_eq!(answer["list"][1]["trained_the_day_before"], false);
    assert_eq!(unknown(&world), ["Fri"]);

    // A swim there is training, but no run.
    world.run(3, "2026-03-08", 1.0, 30.0);
    world.0.last_mut().unwrap().body["type"] = json!("other");
    let answer = before(&world);
    assert_eq!(answer["list"][1]["trained_the_day_before"], true);
    assert_eq!(answer["list"][0]["km_in_7_days_before"], 4);
}

/// Both devices started these lifts, and some sets were logged on both. The app reads the same file.
#[test]
fn a_lift_with_two_starts_is_what_the_app_reads() {
    let all = file("vectors/two-starts.json");
    let all = all["lifts"].as_array().unwrap();
    assert!(all.len() >= 3);
    for saved in all {
        let records = saved["records"].as_array().unwrap().iter().map(|record| {
            let text = |name: &str| record[name].as_str().unwrap().to_string();
            Record {
                kind: text("kind"),
                id: text("id"),
                edited_at: text("edited_at"),
                device: text("device_id"),
                body: record["body"].clone(),
            }
        });
        let world = World(records.collect());
        let shared = Shared::default();
        let records = Asked {
            world: &world,
            tool: &LIFTS,
            shared,
        };
        let lifts = lifts(&Reader::new(&records, shared, LIFTS.kinds));
        let [lift] = lifts.as_slice() else {
            panic!("{} lifts", lifts.len());
        };
        let said = &saved["lift"];
        let text = |name: &str| said[name].as_str().unwrap();
        assert!(lift.id.is(text("id")));
        assert_eq!(Some(lift.day), Day::parse(text("day")));
        assert_eq!(Some(lift.start), Moment::parse(text("start")));
        assert_eq!(Some(lift.end), Moment::parse(text("end")), "{}", text("id"));
        let exercises = said["exercises"].as_array().unwrap();
        assert_eq!(lift.exercises.len(), exercises.len(), "{}", text("id"));
        for (read, said) in lift.exercises.iter().zip(exercises) {
            assert!(read.exercise.is(said["exercise"].as_str().unwrap()));
            let sets = read.sets.iter().map(|set| {
                json!({"reps": set.reps.unwrap() as i64, "milli": set.weight.map(|weight| weight.milli as i64)})
            });
            let sets: Vec<_> = sets.collect();
            assert_eq!(said["sets"], json!(sets), "{}", text("id"));
        }
    }
}

/// The lift in the phone's test: 82.5 kg for 5, then 7 without a weight, and a set of 70 kg for 8 that took the place
/// of another. The other lift there isn't finished.
#[test]
fn a_lift_is_what_its_events_say() {
    let answer = exported().ask("lifts", "2026-03-04", json!({"exercise": "squat"}));
    assert_eq!(
        (&answer["exercise"], &answer["days"]),
        (&json!("Squat"), &json!(1))
    );
    let set = |kg: f64, reps: u32| json!({"weight_kg": kg, "reps": reps});
    let sets = &answer["latest_days"][0]["sets"];
    assert_eq!(
        sets,
        &json!([set(82.5, 5), {"reps": 7}, {"weight_kg": 70, "reps": 8}])
    );
    let heaviest = &answer["heaviest"];
    assert_eq!(
        (&heaviest["weight_kg"], &heaviest["reps"]),
        (&json!(82.5), &json!(5))
    );
    // 82.5 × (1 + 5 / 30)
    assert_eq!(answer["estimated_max"]["kg"], 96.25);
    let all = exported().ask("lifts", "2026-03-04", json!({}));
    assert_eq!(
        (&all["lifts"], all["exercises"].as_array().unwrap().len()),
        (&json!(1), 1)
    );
}

/// The started pick counts, then the one that knows most. The week has what is left.
#[test]
fn the_leading_pick_is_the_one_the_app_shows() {
    let mut world = World::default();
    world.pick(3, output("2"), 420, DEVICE);
    world.pick(2, output("12a"), 420, DEVICE);
    let today = |world: &World| world.ask("today", "2026-03-04", json!({}));
    let first = today(&world);
    assert_eq!(
        first["because"][0]["signs"],
        json!(["recovery is very low"])
    );
    assert_eq!(first["picked"]["distance_km"], 6.5);
    assert_eq!(
        first["moved"],
        json!([{"kind": "quality run", "from": "2026-03-04", "to": "2026-03-05"}])
    );
    world.add_saved("second_pick_started");
    let started = today(&world);
    assert_eq!(started["because"], json!([{"reason": "a lift yesterday"}]));
    assert_eq!(started["started_from_the_pick"], true);

    world.run(5, "2026-03-04", 6.0, 40.0);
    let week = world.ask("week", "2026-03-04", json!({}));
    let left: Vec<_> = week["left"]
        .as_array()
        .unwrap()
        .iter()
        .map(|left| &left["day"])
        .collect();
    assert_eq!(left, ["2026-03-05", "2026-03-06", "2026-03-08"]);
    // Without a pick, "left" is unknown and not nothing.
    let week = runs_and_nights().ask("week", "2026-03-14", json!({}));
    assert!(week["left"].is_string());
}

#[test]
fn wrong_input_is_refused() {
    let world = runs_and_nights();
    for (tool, input) in questions("refused") {
        let answer = world.ask_as(ALL, &tool, "2026-03-14", input.clone());
        assert!(answer.is_err(), "{tool} {input}");
    }
    for tool in TOOLS {
        let Tool { name, .. } = tool;
        assert_eq!(tool.takes()["additionalProperties"], false, "{name}");
    }
}

#[test]
fn a_year_of_data_fits() {
    let mut world = World::default();
    let first = crate::Day::parse("2025-04-01").unwrap();
    for exercise in 0..90 {
        world.add(
            "exercise",
            id(9_000_000 + exercise),
            json!({"name": format!("Lift {exercise}")}),
        );
    }
    for number in 0..366 {
        let day = first.plus(number).text();
        let number = number as usize * 10;
        world.run(number, &day, 10.55, 61.3);
        world.night(number + 1, &day, Some(433.0));
        let sets: Vec<_> = (0..20)
            .map(|set| (id(1_000_000 + number * 100 + set), set))
            .collect();
        let plan: Vec<_> = sets
            .iter()
            .map(|(id, _)| json!({"id": id, "role": "work"}))
            .collect();
        let exercises: Vec<_> = (0..20)
            .map(|place| {
                json!({
                    "id": id(5_000_000 + number * 100 + place), "exercise_id": id(9_000_000 + (number + place) % 90),
                    "sets": if place == 0 { json!(plan) } else { json!([plan[place]]) },
                    "rules": {"equipment": "barbell", "main_muscles": ["back", "biceps"]},
                })
            })
            .collect();
        let session = id(8_000_000 + number);
        let mut counter = 0;
        let mut event = |world: &mut World, kind: &str, payload: Value| {
            counter += 1;
            let body = json!({"session_id": session, "counter": counter, "kind": kind, "payload": payload});
            world.add("lift_event", id(10_000_000 + number * 100 + counter), body);
        };
        event(
            &mut world,
            "started",
            json!({"day": day, "exercises": exercises}),
        );
        for (set, reps) in &sets {
            let weight = json!({"milli": 60_000 + number * 5, "unit": "kg"});
            event(
                &mut world,
                "set_logged",
                json!({"set_id": set, "reps": reps + 1, "weight": weight}),
            );
        }
        event(
            &mut world,
            "finished",
            json!({"ended_at": format!("{day}T07:00:00.000Z")}),
        );
    }
    let year = json!({"from": "2025-04-01"});
    let count = |mut input: Value, count: u32| {
        input["count"] = json!(count);
        input
    };
    let mut before = count(year.clone(), 10);
    before["of"] = json!("runs");
    let questions = [
        ("runs", count(year.clone(), 30)),
        ("lifts", year.clone()),
        ("lifts", json!({"exercise": "own exercise 1"})),
        ("nights", year),
        ("before", before),
    ];
    for (tool, input) in questions {
        let answer = world.ask(tool, "2026-04-01", input.clone());
        let size = answer.to_string().len();
        assert!((150..=MAX_BYTES).contains(&size), "{tool} {input}: {size}");
        if tool == "runs" {
            let listed = answer["list"].as_array().unwrap().len();
            assert_eq!(listed as u64 + answer["left_out"].as_u64().unwrap(), 366);
        }
    }
}
