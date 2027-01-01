//! What Claude can propose, and what it can't.
use super::world::{ALL, DEVICE, World, exported, output};
use crate::{MAX_BYTES, Shared, propose};
use serde_json::{Value, json};

/// A Wednesday. The app has an easy run today, a quality run on Thursday, a lift on Friday, nothing on Saturday and
/// a long run on Sunday.
const TODAY: &str = "2026-03-04";
const SQUAT: &str = "0c0c0c0c-0000-4000-8001-000000000001";
const FRONT_SQUAT: &str = "11f7ca7a-0000-4000-8000-000000000002";
const LIFT_A: &str = "0c0c0c0c-0000-4000-8001-000000000021";

fn world() -> World {
    let mut world = exported();
    let has_plan = ["exercise", "routine_version"];
    world
        .0
        .retain(|record| has_plan.contains(&record.kind.as_str()));
    world.pick(2, output("2"), 420, DEVICE);
    world
}

fn version(world: &World, today: &str) -> Value {
    world.ask("week", today, json!({}))["version"].clone()
}

fn change(world: &mut World, changes: Value) -> Result<(Value, Value), String> {
    let sent = json!({ "week_version": version(world, TODAY), "changes": changes });
    let made = world.propose("propose_changes", TODAY, &sent);
    let made = made.map_err(|refusal| refusal.text().to_string())?;
    Ok((made.body, made.answer))
}

/// The days of a proposal, by their dates.
fn days(body: &Value) -> Vec<(String, Value)> {
    let weeks = body["weeks"].as_array().unwrap().iter();
    let days = weeks.flat_map(|week| week["days"].as_array().unwrap());
    days.map(|day| (day["day"].as_str().unwrap().into(), day["workouts"].clone()))
        .collect()
}

#[test]
fn a_lift_moves_and_gets_another_exercise() {
    let mut world = world();
    let move_it = json!([{ "change": "move", "day": "2026-03-06", "to_day": "2026-03-07" }]);
    let (body, answer) = change(&mut world, move_it).unwrap();
    let lift = json!({ "kind": "lift", "seconds": 2400, "from_day": "2026-03-06" });
    let off = json!([{ "kind": "rest" }]);
    let expected = [
        ("2026-03-06".to_string(), off.clone()),
        ("2026-03-07".to_string(), json!([lift])),
    ];
    assert_eq!(days(&body), expected);
    assert_eq!(body["weeks"][0]["start"], "2026-03-02");
    assert!(
        answer["status"]
            .as_str()
            .unwrap()
            .contains("Nothing has changed yet")
    );

    // Later in the talk: it is added, and the lift is found by either day.
    for day in ["2026-03-06", "2026-03-07"] {
        let swap = json!([{ "change": "swap_exercise", "day": day, "exercise": "squats", "new_exercise": "Front squat" }]);
        let (body, answer) = change(&mut world, swap).unwrap();
        let other = json!([{ "exercise_id": SQUAT, "new_exercise_id": FRONT_SQUAT }]);
        assert_eq!(days(&body)[1].1[0]["exercises"], other, "{day}");
        assert_eq!(days(&body)[1].1[0]["from_day"], "2026-03-06");
        let said = &answer["days"][1]["workouts"][0]["exercises"][0];
        assert_eq!(
            *said,
            json!({ "exercise": "Squat", "swapped_for": "Front squat" })
        );
    }
    let week = world.ask("week", TODAY, json!({}));
    assert_eq!(week["proposal"]["days"], change(&mut world, json!([
        { "change": "set_count", "day": "2026-03-07", "exercise": "Front squat", "sets": 2 },
        { "change": "set_count", "day": "2026-03-07", "exercise": "Front squat", "sets": 3 },
        { "change": "leave_out_exercise", "day": "2026-03-07", "exercise": "Front squat" },
        { "change": "swap_exercise", "day": "2026-03-07", "exercise": "squat", "new_exercise": "front squat" },
    ])).unwrap().1["days"]);
    // The week itself is what it was.
    assert_eq!(
        week["left"][2],
        json!({ "kind": "lift", "day": "2026-03-06" })
    );

    // Back where it was, there is nothing left to propose but the exercise.
    let back = json!([{ "change": "move", "day": "2026-03-07", "to_day": "2026-03-06" }]);
    let (body, _) = change(&mut world, back).unwrap();
    assert_eq!(days(&body).len(), 1);
    let sent = json!({ "week_version": version(&world, TODAY), "start_over": true, "changes":
        [{ "change": "take_off", "day": TODAY }] });
    let made = world.propose("propose_changes", TODAY, &sent).unwrap();
    assert_eq!(days(&made.body), [(TODAY.to_string(), off)]);
}

#[test]
fn each_change_does_what_it_says() {
    let after = |changes: Value| days(&change(&mut world(), changes).unwrap().0);
    let friday = after(json!([{ "change": "easier", "day": "2026-03-05" }]));
    let easy = json!([{ "kind": "run_easy", "seconds": 1920, "meters": 4600 }]);
    assert_eq!(friday, [("2026-03-05".to_string(), easy)]);
    let short = json!([{ "kind": "lift", "seconds": 2400, "is_short": true }]);
    for change in ["easier", "shorter"] {
        let lift = after(json!([{ "change": change, "day": "2026-03-06" }]));
        assert_eq!(lift[0].1, short);
    }
    let long = after(json!([{ "change": "shorter", "day": "2026-03-08", "km": 9.5 }]));
    assert_eq!(long[0].1, json!([{ "kind": "run_long", "meters": 9500 }]));
    let swapped =
        after(json!([{ "change": "swap_days", "day": "2026-03-05", "to_day": "2026-03-06" }]));
    assert_eq!(swapped[0].1[0]["kind"], "lift");
    assert_eq!(swapped[1].1[0]["session"], "quick");
    let ride =
        after(json!([{ "change": "replace", "day": TODAY, "new_workout": "ride", "minutes": 45 }]));
    assert_eq!(ride[0].1, json!([{ "kind": "ride", "seconds": 2700 }]));
    let other = after(
        json!([{ "change": "replace", "day": "2026-03-05", "new_workout": "quality run", "session":
        "threshold", "steps": [
            { "effort": "warm-up", "minutes": 15 },
            { "times": 3, "effort": "threshold", "minutes": 8, "then": "easy", "then_minutes": 2 },
        ] }]),
    );
    let steps = json!([
        { "repeats": 1, "steps": [{ "effort": "warm_up", "seconds": 900 }] },
        { "repeats": 3, "steps": [{ "effort": "threshold", "seconds": 480 }, { "effort": "easy", "seconds": 120 }] },
    ]);
    assert_eq!(other[0].1[0]["steps"], steps);
    assert_eq!(other[0].1[0]["session"], "threshold");
    // Another kind of run is as long as it was if nobody says how long.
    let kind = after(
        json!([{ "change": "replace", "day": "2026-03-05", "new_workout": "quality run",
        "session": "steady" }]),
    );
    assert_eq!(
        kind[0].1[0],
        json!({ "kind": "run_quality", "session": "steady", "seconds": 1920, "meters": 4600 })
    );
    let which = after(
        json!([{ "change": "other_lift_workout", "day": "2026-03-06", "lift_workout": "lift workout 1" }]),
    );
    assert_eq!(which[0].1[0]["workout_id"], LIFT_A);
    let more = after(
        json!([{ "change": "add", "day": "2026-03-07", "new_workout": "walk", "miles": 1.5 }]),
    );
    assert_eq!(
        more[0].1,
        json!([{ "kind": "walk", "thousandths_of_a_mile": 1500 }])
    );
}

/// Claude is told that it is light, and whatever it does with the lift, the record still says so.
#[test]
fn a_light_lift_stays_light() {
    let light = || {
        let mut world = world();
        let days = &mut world.0.last_mut().unwrap().body["output"]["week"]["days"];
        days[4]["main"]["isLight"] = json!(true);
        world
    };
    let is_light = |body: &Value| {
        let days = days(body);
        let mut all = days.iter().flat_map(|(_, all)| all.as_array().unwrap());
        all.find(|workout| workout["kind"] == "lift").unwrap()["is_light"] == true
    };
    let lift = json!({ "day": "2026-03-06", "kind": "lift" });
    for item in [
        json!({ "change": "move", "day": "2026-03-06", "to_day": "2026-03-07" }),
        json!({ "change": "swap_days", "day": "2026-03-06", "to_day": "2026-03-07" }),
        json!({ "change": "add", "day": "2026-03-06", "new_workout": "walk", "minutes": 20 }),
        json!({ "change": "replace", "day": "2026-03-06", "lift_workout": "lift workout 1" }),
        json!({ "change": "other_lift_workout", "day": "2026-03-06", "lift_workout": "lift workout 1" }),
    ] {
        let mut world = light();
        let (body, answer) = change(&mut world, json!([item])).unwrap();
        assert!(is_light(&body), "{item}: {body}");
        assert!(
            answer.to_string().contains("lighter_than_usual"),
            "{answer}"
        );
        // Also after one more change, which starts from the saved proposal.
        let more = json!([{ "change": "take_off", "day": "2026-03-08" }]);
        assert!(is_light(&change(&mut world, more).unwrap().0), "{item}");
    }
    // In steps, in one call or in two, and also after it moved.
    let add = json!({ "change": "add", "day": "2026-03-06", "new_workout": "lift" });
    let off = json!({ "change": "take_off", "day": "2026-03-06" });
    let moved = json!({ "change": "move", "day": "2026-03-06", "to_day": "2026-03-07" });
    let walk =
        json!({ "change": "replace", "day": "2026-03-06", "new_workout": "walk", "minutes": 20 });
    let back = json!({ "change": "replace", "day": "2026-03-06", "new_workout": "lift" });
    for steps in [
        vec![off, add],
        vec![walk.clone(), back.clone()],
        vec![moved, walk, back],
    ] {
        let (body, _) = change(&mut light(), json!(steps)).unwrap();
        assert!(is_light(&body), "{steps:?}: {body}");
        let mut world = light();
        for step in &steps {
            change(&mut world, json!([step])).unwrap();
        }
        let more = json!([{ "change": "take_off", "day": "2026-03-08" }]);
        let (body, _) = change(&mut world, more).unwrap();
        assert!(is_light(&body), "{steps:?}, one by one: {body}");
    }
    let mut world = light();
    let sent = json!({ "week_version": version(&world, TODAY), "workouts": [lift] });
    let made = world.propose("propose_week", TODAY, &sent).unwrap();
    assert!(is_light(&made.body), "{}", made.body);
    // A walk in its place isn't a light lift, and one that isn't light doesn't become it.
    let walk =
        json!([{ "change": "replace", "day": "2026-03-06", "new_workout": "walk", "minutes": 20 }]);
    let (body, _) = change(&mut light(), walk).unwrap();
    assert!(!body["weeks"].to_string().contains("is_light"), "{body}");
}

/// The schema has no workout of 0 seconds, so one that the plan has is saved without a length.
#[test]
fn a_length_of_nothing_is_none() {
    let mut world = world();
    let days = &mut world.0.last_mut().unwrap().body["output"]["week"]["days"];
    days[4]["main"]["minutes"] = json!(0);
    let move_it = json!([{ "change": "move", "day": "2026-03-06", "to_day": "2026-03-07" }]);
    let (body, _) = change(&mut world, move_it).unwrap();
    let lift = json!([{ "kind": "lift", "from_day": "2026-03-06" }]);
    assert_eq!(super::proposals::days(&body)[1].1, lift);
}

#[test]
fn a_whole_week_and_one_more() {
    let mut world = world();
    let sent = json!({ "week_version": version(&world, TODAY), "why": "Room\nfor\u{202e} the race\u{0}. ".to_string()
        + &"x".repeat(300), "workouts": [
        { "day": "2026-03-05", "kind": "rest" },
        { "day": "2026-03-07", "kind": "easy run", "km": 5 },
        { "day": "2026-03-07", "kind": "lift", "lift_workout": "A", "short": true },
        { "day": "2026-03-10", "kind": "quality run", "session": "short repeats", "minutes": 40 },
    ] });
    let made = world.propose("propose_week", TODAY, &sent).unwrap();
    assert_eq!(made.body["weeks"].as_array().unwrap().len(), 2);
    let lift = json!({ "kind": "lift", "workout_id": LIFT_A, "is_short": true });
    assert_eq!(
        days(&made.body)[1].1,
        json!([{ "kind": "run_easy", "meters": 5000 }, lift])
    );
    let empty = json!({ "week_version": version(&world, TODAY), "workouts": [{ "day": "2026-03-07", "kind": "rest" }],
        "why": "\u{3164}\u{2800}\u{fe0f}\u{115f}\u{e0041}" });
    let nothing = world
        .clone()
        .propose("propose_week", TODAY, &empty)
        .unwrap();
    assert!(nothing.body.get("says").is_none(), "{}", nothing.body);
    let says = made.body["says"].as_str().unwrap();
    assert!(says.starts_with("Room for the race. xxx") && says.chars().count() == 200);
    // What Claude wrote isn't said again, and a name that somebody typed never is.
    assert!(!made.answer.to_string().contains("race"));
    assert!(made.answer.to_string().contains("lift workout 1"));

    // A change after that counts for the week as it was proposed, also for next week.
    let changes = json!([{ "change": "easier", "day": "2026-03-10" }]);
    let (body, _) = change(&mut world, changes).unwrap();
    assert_eq!(days(&body)[2].1[0]["kind"], "run_easy");
    assert_eq!(days(&body).len(), 3);
    assert_eq!(body["says"], says);
}

/// There is one, it waits a week, and it is never made from a plan that has changed.
#[test]
fn an_old_week_is_noticed() {
    let mut world = world();
    let sent = |world: &World, today: &str| {
        json!({ "week_version": version(world, today), "changes": [
            { "change": "take_off", "day": "2026-03-08" }] })
    };
    let first = sent(&world, TODAY);
    let body = world
        .propose("propose_changes", TODAY, &first)
        .unwrap()
        .body;
    assert_eq!(body["made_from"]["version"], first["week_version"]);
    assert_eq!(body["made_from"]["days"][2]["workouts"][0]["kind"], "lift");

    // Today's run is done now, so the plan isn't the one that Claude saw.
    world.run(5, TODAY, 6.0, 40.0);
    let refused = world
        .propose("propose_changes", TODAY, &first)
        .err()
        .unwrap();
    assert!(refused.text().contains("Call `week`"), "{}", refused.text());
    let done = |changes: Value| change(&mut world.clone(), changes).unwrap_err();
    let on_top =
        done(json!([{ "change": "add", "day": TODAY, "new_workout": "walk", "minutes": 20 }]));
    assert!(on_top.contains("done on that day"), "{on_top}");
    assert!(
        done(json!([{ "change": "move", "day": TODAY, "to_day": "2026-03-07" }]))
            .contains("Nothing like that")
    );
    // Changes for the old plan don't stay in a new one.
    let (body, answer) = change(
        &mut world,
        json!([{ "change": "take_off", "day": "2026-03-06" }]),
    )
    .unwrap();
    assert_eq!(days(&body).len(), 1);
    assert!(
        answer["the_one_before"]
            .as_str()
            .unwrap()
            .contains("took its place")
    );

    // Said yes to, said no to, and forgotten.
    let status =
        |world: &World, today: &str| world.ask("week", today, json!({}))["proposal"].clone();
    assert!(
        status(&world, TODAY)["status"]
            .as_str()
            .unwrap()
            .contains("waits")
    );
    let proposal = body["proposal_id"].as_str().unwrap().to_string();
    let answers = json!([
        { "day": "2026-03-06", "result": "made_smaller", "group": "pain_and_illness" },
        { "day": "2026-03-07", "result": "fits" },
        { "day": "2026-03-08", "result": "made_smaller" },
    ]);
    let used = json!({ "answered_on": TODAY, "answer": "used", "days": answers });
    world.add(propose::ANSWER_KIND, proposal, used);
    let said = status(&world, TODAY);
    assert_eq!(said["days"][0]["because_of"], "a sore spot or illness");
    let closed = world
        .ask_as(
            Shared {
                pain_and_illness: false,
                ..ALL
            },
            "week",
            TODAY,
            json!({}),
        )
        .unwrap();
    // With both open there is nothing that isn't shared, so nothing says so.
    assert!(said["days"][2]["result"].is_string() && said["days"][2].get("because_of").is_none());
    let both = Shared {
        weight_and_food: false,
        ..ALL
    };
    let both = world.ask_as(both, "week", TODAY, json!({})).unwrap();
    assert_eq!(both["proposal"]["days"], said["days"]);
    // A day without a group says the same, so nothing tells that Friday was about a sore spot.
    let closed = &closed["proposal"]["days"];
    let limit = closed[0]["because_of"].as_str().unwrap();
    assert!(limit.contains("isn't shared here"), "{closed}");
    assert_eq!(closed[2]["because_of"], limit);
    assert!(closed[1].get("because_of").is_none(), "{closed}");
    world.0.last_mut().unwrap().body = json!({ "answered_on": TODAY, "answer": "not_now" });
    assert!(
        status(&world, TODAY)["status"]
            .as_str()
            .unwrap()
            .contains("Not now")
    );
    assert_eq!(status(&world, "2026-03-11"), Value::Null);
}

#[test]
fn what_a_proposal_can_never_do() {
    let refused = |item: Value| change(&mut world(), json!([item])).expect_err("it was taken");
    let lift = |more: Value| {
        let mut item = json!({ "change": "swap_exercise", "day": "2026-03-06", "exercise": "Squat",
            "new_exercise": "Front squat" });
        item.as_object_mut()
            .unwrap()
            .extend(more.as_object().unwrap().clone());
        item
    };
    for (item, why) in [
        (lift(json!({ "weight": 100 })), "no weights"),
        (lift(json!({ "kg": 100 })), "no weights"),
        (lift(json!({ "done": true })), "Only the person"),
        (lift(json!({ "accept": true })), "Only the person"),
        (lift(json!({ "override": true })), "can change a limit"),
        (lift(json!({ "sets": 3 })), "doesn't go with"),
        (
            lift(json!({ "new_exercise": "zqx" })),
            "doesn't know that exercise",
        ),
        (lift(json!({ "exercise": "Deadlift" })), "isn't in the lift"),
        (lift(json!({ "day": "2026-03-05" })), "There is no lift"),
        (
            lift(json!({ "new_exercise": "curl" })),
            "several exercises: Leg curl, Biceps curl",
        ),
        (
            lift(json!({ "new_exercise": "row" })),
            "put that exercise away",
        ),
        (json!({ "change": "end_stop", "day": TODAY }), "What to do"),
        (
            json!({ "change": "take_off", "day": "2026-03-02" }),
            "is over",
        ),
        (
            json!({ "change": "move", "day": "2026-03-06", "to_day": "2026-03-03" }),
            "is over",
        ),
        (
            json!({ "change": "move", "day": "2026-03-06", "to_day": "2026-03-10" }),
            "propose_week",
        ),
        (
            json!({ "change": "take_off", "day": "2026-03-07" }),
            "Nothing like that",
        ),
        (
            json!({ "change": "shorter", "day": "2026-03-08", "km": 14 }),
            "isn't shorter",
        ),
        (
            json!({ "change": "shorter", "day": "2026-03-08" }),
            "how long",
        ),
        (
            json!({ "change": "add", "day": "2026-03-07", "new_workout": "easy run", "km": 5, "minutes": 30 }),
            "not with two",
        ),
        (
            json!({ "change": "add", "day": "2026-03-07", "new_workout": "easy run", "km": 900 }),
            "How far",
        ),
        (
            json!({ "change": "replace", "day": "2026-03-05", "new_workout": "easy run", "steps": [
                { "times": 6, "effort": "hard", "minutes": 3, "then": "easy", "then_minutes": 2 }] }),
            "Only a quality run",
        ),
        (
            json!({ "change": "replace", "day": "2026-03-08", "new_workout": "long run", "steps": [
                { "effort": "easy", "minutes": 80 }, { "effort": "steady", "minutes": 10 }] }),
            "Only a quality run",
        ),
        (json!("move it"), "is an object"),
    ] {
        let said = refused(item.clone());
        assert!(
            said.starts_with("changes[0]: ") && said.contains(why),
            "{item}: {said}"
        );
        assert!(!said.contains("zqx"));
    }

    let mut world = world();
    let version = version(&world, TODAY);
    let mut whole = |more: Value| {
        let mut sent = json!({ "week_version": version, "workouts": [{ "day": "2026-03-07", "kind": "rest" }] });
        sent.as_object_mut()
            .unwrap()
            .extend(more.as_object().unwrap().clone());
        world
            .propose("propose_week", TODAY, &sent)
            .map(|_| ())
            .map_err(|it| it.text().to_string())
    };
    whole(json!({})).unwrap();
    let rest = |day: &str| json!({ "day": day, "kind": "rest" });
    for (more, why) in [
        (json!({ "accepted": true }), "Only the person"),
        (json!({ "limits": {} }), "can change a limit"),
        (json!({ "goal": "faster" }), "doesn't take"),
        (json!({ "week_version": "00000000" }), "Call `week`"),
        (json!({ "why": 5 }), "One short sentence"),
        (json!({ "workouts": [] }), "empty"),
        (
            json!({ "workouts": vec![rest("2026-03-07"); 500] }),
            "too long",
        ),
        (json!({ "workouts": [rest("2026-03-03")] }), "is over"),
        (json!({ "workouts": [rest("2029-01-08")] }), "too far ahead"),
        (
            json!({ "workouts": [rest("2026-03-07"), rest("2026-03-07")] }),
            "there twice",
        ),
        (
            json!({ "workouts": [{ "day": "2026-03-07", "kind": "race" }] }),
            "What kind",
        ),
        (
            json!({ "workouts": [{ "day": "2026-03-07", "kind": "easy run", "km": 5, "pace": "5:00" }] }),
            "no paces",
        ),
    ] {
        let said = whole(more.clone()).expect_err("it was taken");
        assert!(said.contains(why), "{more}: {said}");
    }
}

/// A race is the person's own, and so is a plan that nobody here knows.
#[test]
fn what_stays_as_it_is() {
    let mut world = world();
    let pick = world.0.last_mut().unwrap();
    pick.body["output"]["week"]["days"][6]["main"]["kind"] = json!("race");
    for item in [
        json!({ "change": "take_off", "day": "2026-03-08" }),
        json!({ "change": "add", "day": "2026-03-08", "new_workout": "walk", "minutes": 20 }),
        json!({ "change": "swap_days", "day": "2026-03-07", "to_day": "2026-03-08" }),
    ] {
        assert!(
            change(&mut world, json!([item]))
                .unwrap_err()
                .contains("race")
        );
    }
    world.0.retain(|record| record.kind != "pick");
    let unknown = change(
        &mut world,
        json!([{ "change": "take_off", "day": "2026-03-08" }]),
    );
    assert!(unknown.unwrap_err().contains("isn't known here"));
}

/// The longest one that is taken still gets an answer that fits.
#[test]
fn sixteen_weeks_fit() {
    let mut world = world();
    let first = crate::Day::parse(TODAY).unwrap();
    let kinds = ["easy run", "ride"];
    let workouts = (0..109).flat_map(|number| {
        let day = first.plus(number).text();
        kinds.map(|kind| json!({ "day": day, "kind": kind, "minutes": 40 }))
    });
    let workouts: Vec<_> = workouts.collect();
    let sent = json!({ "week_version": version(&world, TODAY), "workouts": workouts });
    let made = world.propose("propose_week", TODAY, &sent).unwrap();
    assert_eq!(made.body["weeks"].as_array().unwrap().len(), 16);
    assert!(made.answer.to_string().len() <= MAX_BYTES && made.answer["left_out"].is_u64());
    let week = world.ask("week", TODAY, json!({}));
    assert!(week["days"].as_array().unwrap().len() == 7, "{week}");
    assert!(week["proposal"]["days_left_out"].is_u64());
}
