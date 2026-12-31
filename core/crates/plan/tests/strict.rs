//! Texts that must never be read as something else than they say, and beside them the few that must still be read.
use plan::{Day, Kind, Length, Proposal, Reading, Setup, When, Workout, read};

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

/// Every day with a date that is filled in, in a few words, and what the person has to read first.
fn filled(plan: &Proposal) -> (Vec<String>, Vec<String>) {
    let mut days = Vec::new();
    let mut to_read: Vec<String> = Vec::new();
    for week in &plan.weeks {
        to_read.extend(week.to_read.iter().cloned());
        for day in &week.days {
            let all = match day.reading() {
                Reading::Ready(all) => all,
                Reading::NeedsALook(all) => all,
                _ => continue,
            };
            // It is ready by itself only if nothing has to be read.
            let is_ready = matches!(day.when, When::On(_)) && !week.needs_a_look();
            assert_eq!(day.ready().is_some(), is_ready);
            let When::On(date) = day.when else { continue };
            let words: Vec<_> = all
                .iter()
                .map(|it| format!("{}{}", name(it), length(it)))
                .collect();
            days.push(format!("{} {}", &date.to_string()[5..], words.join(" + ")));
        }
    }
    to_read.dedup();
    (days, to_read)
}

fn name(all: &Workout) -> &'static str {
    match all.kind {
        Kind::Rest => "rest",
        Kind::EasyRun => "easy",
        Kind::LongRun => "long",
        Kind::HardRun(_) => "hard",
        Kind::Race => "race",
        Kind::Ride => "ride",
        Kind::Walk => "walk",
        Kind::Lift { .. } => "lift",
    }
}

fn ready(text: &str, first_week: Option<&str>) -> Vec<String> {
    let (days, to_read) = filled(&plan(text, first_week));
    if to_read.is_empty() { days } else { vec![] }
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

/// The text, the week that the person picked, and all of it that is filled in with a date.
type Case<'a> = (&'a str, Option<&'a str>, &'a [&'a str]);

fn check(cases: &[Case]) {
    for (text, first_week, expected) in cases {
        assert_eq!(filled(&plan(text, *first_week)).0, *expected, "{text}");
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
        // The picked week never takes the place of a date that the text has.
        ("Week of March 4\nTue easy 5 km", picked, &[]),
        (
            "Week 1 (March 4 – March 10)\nTue easy 5 km\nWeek 2\nTue easy 6 km",
            picked,
            &[],
        ),
        ("Starts on March 9\nTue easy 5 km", picked, &[]),
        ("Week 1 starts on March 9\nTue easy 5 km", picked, &[]),
        (
            "Week 1 (Mon Mar 9)\nTue easy 5 km",
            picked,
            &["03-10 easy 5 km"],
        ),
        // Another week, also right below a day and in a sentence.
        (
            "Week of 2026-03-02\nTue rest\nNow the second week.\nWed lift",
            None,
            &[],
        ),
        (
            "Week of 2026-03-02\nTue rest\n\nWeekly plan 2\nWed lift",
            None,
            &["03-03 rest"],
        ),
        (
            "Week of 2026-03-02\nTue rest\nWeekly total: 40 km\nWed lift",
            None,
            &["03-03 rest", "03-04 lift"],
        ),
        // One of two days.
        (
            "Week of 2026-03-02\nTue rest\nOR\nWed lift\nThu rest",
            None,
            &["03-05 rest"],
        ),
        (
            "Week of 2026-03-02\nTue rest\n\n- or -\n\nWed lift\nThu rest",
            None,
            &["03-05 rest"],
        ),
        (
            "Week of 2026-03-02\nTue rest or\nWed lift\nThu rest",
            None,
            &["03-05 rest"],
        ),
        // No range of dates.
        (
            "2026-03-02 - 8 km easy\nMarch 3 – 8 km easy",
            None,
            &["03-02 easy 8 km", "03-03 easy 8 km"],
        ),
    ]);
}

const PLAN: &str = "Mon rest\nTue run easy 5 km\nWed lift\nSat ride 60 min\nSun run long 8 mi";
const DAYS: [&str; 5] = [
    "03-02 rest",
    "03-03 easy 5 km",
    "03-04 lift",
    "03-07 ride 60 min",
    "03-08 long 8 mi",
];

/// The same sentence above the week, under its title, in its title and below it.
fn around(says: &str) -> [String; 4] {
    [
        format!("{says}\n\nWeek of 2026-03-02\n{PLAN}"),
        format!("Week of 2026-03-02\n{says}\n{PLAN}"),
        format!("Week of 2026-03-02 – {says}\n{PLAN}"),
        format!("Week of 2026-03-02\n{PLAN}\n\n{says}"),
    ]
}

#[test]
fn a_sentence_around_the_days_has_three_outcomes() {
    // Every word is known.
    for says in [
        "Let me know if you'd like changes!",
        "Have a great week!",
        "Remember to stay hydrated and listen to your body.",
        "Want me to adjust anything?",
        "Weekly total: 20 km of running",
        "I kept the rides easy.",
    ] {
        for text in around(says) {
            assert_eq!(ready(&text, None), DAYS, "{text}");
        }
    }
    // It may change the plan, also if it names a day.
    for says in [
        "Do all of it on the bike.",
        "No running until your shin is fine.",
        "Skip everything except Tuesday.",
        "Swap Monday's rest with the long run.",
        "I'd wait a week with this.",
        "Hold off on this for now.",
        "You are tired, so take this week off.",
        "This week is cancelled.",
        "Only one of these.",
        "Pick two of these days.",
        "Do each run two times.",
        "Everything moves one day later.",
        "Everything should be a day earlier.",
        "Run everything at half the distance.",
        "I cut the long run to 8 km.",
        "Please swim, no runs.",
        "Let me know if it hurts, and skip the run.",
        "Total: 12 miles, all on the bike",
    ] {
        for text in around(says) {
            let (days, to_read) = filled(&plan(&text, None));
            assert_eq!((days.len(), to_read.len()), (0, 1), "{text}");
        }
    }
    // Anything else, word by word, in any language.
    for says in [
        "I put the long run on Sunday so your legs can recover from Wednesday's lift, and kept the rest easy.",
        "I kept this week lighter, but with more easy running and no extra distance.",
        "All the runs are on the treadmill.",
        "The long run is on Friday this week.",
        "Rest this week.",
        "I kept the runs hard.",
        "Put Tuesday's run on Thursday.",
        "This was last week.",
        "Hoy todo en bicicleta.",
        "Diese Woche bitte nicht laufen.",
        "今週は走らないでください。",
    ] {
        for text in around(says) {
            let (days, to_read) = filled(&plan(&text, None));
            assert_eq!(days, DAYS, "{text}");
            assert!(
                to_read.len() == 1 && to_read[0].ends_with(says),
                "{text}: {to_read:?}"
            );
        }
    }
    // Between two weeks it can be about either.
    let text = "Week of 2026-03-02\nTue rest\n\nIn the second week, walk instead.\n\nWeek of 2026-03-09\nTue rest\n\n\
                Week of 2026-03-16\nTue rest";
    assert_eq!(filled(&plan(text, None)).0, ["03-17 rest"]);
    // Too long to be shown, so nobody could read all of it.
    let long = format!("{}and skip it.", "You sleep well ".repeat(60));
    assert_eq!(filled(&plan(&around(&long)[0], None)).0, [""; 0]);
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
fn still_reads_a_typical_answer() {
    for text in [
        "Here's your week:\n\n```text\nWeek of 2026-03-02\nMon rest\nTue run easy 5 km\n```\n\nLet me know if you'd like changes!",
        "Here's a plan for next week (March 2–8):\n\n- **Mon:** Rest 😴\n- **Tue:** Easy run, 5 km at a conversational pace 🏃\n\n\
         **Weekly total:** 5 km",
        "### Monday, March 2\nRest day. Let your legs recover.\n\n### Tuesday, March 3\nEasy run, 5 km. Start slow and stay relaxed.",
        "Week of March 2\n\n| Day | Date | Workout |\n|---|---|---|\n| Mon | Mar 2 | Rest |\n| Tue | Mar 3 | Easy run 5 km |",
        "Week 1 (Mon Mar 2)\nMonday\nRest\nTuesday\nEasy run, 5 km, nice and slow",
    ] {
        assert_eq!(
            ready(text, None),
            ["03-02 rest", "03-03 easy 5 km"],
            "{text}"
        );
    }
    check(&[
        (
            "Week of 2026-03-02\nThu easy 5 miles at 9 min pace\nFri a strength workout",
            None,
            &["03-05 easy 5 mi", "03-06 lift"],
        ),
        (
            "| Day | Workout | Details |\n|---|---|---|\n| Tue | Threshold run | 15 min easy, 3 x 8 min threshold / 2 min easy |\n\
             | Wed | Lift | Workout A |",
            Some("2026-03-02"),
            &["03-03 hard", "03-04 lift"],
        ),
    ]);
}
