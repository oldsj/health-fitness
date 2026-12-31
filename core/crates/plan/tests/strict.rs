//! Texts that must never be read as something else than they say, and beside them the few that must still be read.
use plan::{Day, Kind, Length, Proposal, Setup, Workout, read};

fn day(text: &str) -> Day {
    Day::parse(text).unwrap()
}

fn plan(text: &str, first_week: Option<&str>) -> Proposal {
    let setup = Setup {
        today: day("2026-02-25"),
        lifts: vec!["Workout A".into(), "Workout B".into()],
        first_week: first_week.map(day),
    };
    read(text, &setup).unwrap_or_else(|it| panic!("{it:?}: {text}"))
}

fn length(all: &Workout) -> String {
    match (all.distance, all.seconds) {
        (Some(Length::Meters(it)), _) => format!(" {} km", it / 1_000),
        (Some(Length::ThousandthsOfAMile(it)), _) => format!(" {} mi", it / 1_000),
        (_, Some(it)) => format!(" {} min", it / 60),
        _ => String::new(),
    }
}

/// Every day that is ready to be used, in a few words.
fn ready(text: &str, first_week: Option<&str>) -> Vec<String> {
    let plan = plan(text, first_week);
    let days = plan.weeks.iter().flat_map(|it| &it.days);
    days.filter_map(|it| it.ready())
        .map(|(date, all)| {
            let words = all.iter().map(|it| {
                let kind = match it.kind {
                    Kind::Rest => "rest",
                    Kind::EasyRun => "easy",
                    Kind::LongRun => "long",
                    Kind::HardRun(_) => "hard",
                    Kind::Race => "race",
                    Kind::Ride => "ride",
                    Kind::Walk => "walk",
                    Kind::Lift { .. } => "lift",
                };
                format!("{kind}{}", length(it))
            });
            let words: Vec<_> = words.collect();
            format!("{} {}", &date.to_string()[5..], words.join(" + "))
        })
        .collect()
}

#[test]
fn leaves_open_what_could_mean_something_else() {
    let mut count = 0;
    for line in include_str!("left_open.txt").lines() {
        if line.starts_with('#') || line.is_empty() {
            continue;
        }
        let text = format!("Week of 2026-03-02\n{}", line.replace(" ⏎ ", "\n"));
        assert_eq!(ready(&text, None), Vec::<String>::new(), "{line}");
        assert!(!plan(&text, None).weeks.is_empty(), "{line}");
        count += 1;
    }
    assert!(count > 200);
}

/// The text, the week that the person picked, and all that may be used of it.
type Case<'a> = (&'a str, Option<&'a str>, &'a [&'a str]);

fn check(cases: &[Case]) {
    for (text, first_week, expected) in cases {
        assert_eq!(ready(text, *first_week), *expected, "{text}");
    }
}

#[test]
fn a_day_never_moves_to_another_week() {
    let picked = Some("2026-03-02");
    check(&[
        // A title that isn't understood may be another week. Its days have no date.
        (
            "Week of 2026-03-02\nTue easy 5 km\n\nThe following week:\nWed easy 8 km",
            None,
            &["03-03 easy 5 km"],
        ),
        (
            "Week of 2026-03-02\nTue easy 5 km\n\nRace week:\nWed easy 3 km",
            None,
            &["03-03 easy 5 km"],
        ),
        (
            "Week of 2026-03-02\nTue easy 5 km\n\nSecond week\nWed lift",
            None,
            &["03-03 easy 5 km"],
        ),
        (
            "Week of 2026-03-02\nTue easy 5 km\n\nOption B:\nWed lift",
            None,
            &["03-03 easy 5 km"],
        ),
        ("Week 1\nTue easy 5 km\nWeek two\nThu lift", None, &[]),
        // A weekday that goes back.
        (
            "Week of 2026-03-02\nTue easy 5 km\nSun lift\nMon rest\nWed lift",
            None,
            &[],
        ),
        (
            "Week 1\nSun long run 10 km\nMon rest\nTue easy 5 km",
            picked,
            &[],
        ),
        (
            "Mon Mar 2: rest\nTue: easy 5 km\nSun: lift\nMon: rest\nWed: lift",
            None,
            &["03-02 rest"],
        ),
        // Two versions of one week: what isn't the same in both is gone, or new.
        (
            "Week of 2026-03-02\nTue easy 5 km\nWed lift\n\nHere is the new version:\n\nWeek of 2026-03-02\nTue easy 5 km\nThu lift",
            None,
            &["03-03 easy 5 km"],
        ),
        // Numbers that go down, that come twice, or that only some weeks have.
        (
            "Week 3\nSun long run 16 km\nWeek 2\nSun long run 12 km",
            picked,
            &[],
        ),
        (
            "Phase 1\nWeek 1\nTue easy 5 km\nPhase 2\nWeek 1\nThu threshold",
            picked,
            &[],
        ),
        (
            "Week 1-2\nTue easy 5 km\nWeek 3-4\nThu threshold",
            picked,
            &[],
        ),
        (
            "Week of 2026-03-09\nTue easy 5 km\nWeek 2\nTue easy 6 km",
            picked,
            &["03-10 easy 5 km"],
        ),
        // From the one that has a date, and not from the week that was picked.
        (
            "Week 1 (March 9 – 15)\nTue easy 5 km\nWeek 2\nTue easy 6 km",
            picked,
            &["03-10 easy 5 km", "03-17 easy 6 km"],
        ),
        (
            "W1\nTue easy 5 km\n\nW2\nWed lift",
            picked,
            &["03-03 easy 5 km", "03-11 lift"],
        ),
        // No range of dates.
        (
            "2026-03-02 - 8 km easy\nMarch 3 – 8 km easy",
            None,
            &["03-02 easy 8 km", "03-03 easy 8 km"],
        ),
    ]);
}

#[test]
fn a_condition_or_an_order_before_the_plan_opens_it() {
    for before in [
        "Don't do this week if your shin hurts.",
        "This is only an example, not for you.",
        "Do this week twice.",
        "All distances in miles",
        "All of these are on the bike.",
    ] {
        let text = format!("{before}\n\nWeek of 2026-03-02\nTue easy 40 min");
        assert_eq!(ready(&text, None), Vec::<String>::new(), "{text}");
    }
}

#[test]
fn a_table_is_read_only_with_one_workout_in_a_row() {
    check(&[
        (
            "Week of 2026-03-02\n| Tue | Thu | Sun |\n|---|---|---|\n| easy 5 km | easy 6 km | easy 10 km |",
            None,
            &[],
        ),
        (
            "| Day | Week 1 | Week 2 |\n|---|---|---|\n| Tue | Easy 5 km | Easy 6 km |\n| Thu | Lift | |",
            Some("2026-03-02"),
            &[],
        ),
        (
            "| Week | Mon | Tue |\n|---|---|---|\n| 1 | Rest | Easy 5 km |\n| 2 | Rest | Lift |",
            Some("2026-03-02"),
            &[],
        ),
        (
            "Week of 2026-03-02\nDay\tBike\tRun\nTue\tEasy 40 min\t\nThu\t\tEasy 5 km",
            None,
            &[],
        ),
        (
            "Week of 2026-03-02\n| Day | Workout | Distance | Notes |\n|---|---|---|---|\n| Tue | Easy run | 5 km | Keep it relaxed. |\n\
             | Wed | Lift | | optional |\n| Sun | Long run | 12 km | |",
            None,
            &["03-03 easy 5 km", "03-08 long 12 km"],
        ),
    ]);
}

#[test]
fn still_reads_a_plain_list_and_why_it_was_chosen() {
    let days = "Mon rest\nTue run easy 5 km\nWed lift\nSat ride 60 min\nSun run long 8 mi";
    let expected: &[&str] = &[
        "03-02 rest",
        "03-03 easy 5 km",
        "03-04 lift",
        "03-07 ride 60 min",
        "03-08 long 8 mi",
    ];
    for why in [
        "I put the long run on Sunday so your legs can recover from Wednesday's lift, and kept the rest easy.",
        "I kept this week lighter with one lift and two runs, since you slept less, and added no extra distance.",
        "This builds on last week by adding 1 mile to the long run instead of more hard running.",
    ] {
        check(&[(
            &format!("{why}\n\nWeek of 2026-03-02\n{days}"),
            None,
            expected,
        )]);
    }
    check(&[
        (
            "Week of 2026-03-02\n- **Monday**: Rest 😴\n- **Tuesday**: Easy run, 5 km 🏃\n- **Wednesday**: Strength training 💪\n\
             - **Friday**: Easy ride, 45 min 🚴\n- **Sunday**: Long run, 10 km 🏔️\n\n**Weekly total:** 15 km running\n\
             **Note:** Keep all runs easy.\nLet me know if you'd like changes!",
            None,
            &[
                "03-02 rest",
                "03-03 easy 5 km",
                "03-04 lift",
                "03-06 ride 45 min",
                "03-08 long 10 km",
            ],
        ),
        (
            "Week of 2026-03-02\nTue easy 5 km. Keep it relaxed, you should be able to talk.\nThu easy 5 miles at 9 min pace\n\
             Fri a strength workout",
            None,
            &["03-03 easy 5 km", "03-05 easy 5 mi", "03-06 lift"],
        ),
    ]);
}
