//! A day is ready only if the whole text is in our own format. Below that: what a draft fills in, and in which week.
use plan::{Day, Kind, Length, Proposal, Reading, Refused, Setup, When, Workout, read};

fn day(text: &str) -> Day {
    Day::parse(text).unwrap()
}

fn try_plan(text: &str, first_week: Option<&str>) -> Result<Proposal, Refused> {
    let setup = Setup {
        today: day("2026-02-25"),
        lifts: vec!["Workout A".into(), "Workout B".into()],
        first_week: first_week.map(day),
    };
    read(text, &setup)
}

fn plan(text: &str, first_week: Option<&str>) -> Proposal {
    try_plan(text, first_week).unwrap_or_else(|it| panic!("{it:?}: {text}"))
}

/// How many days are ready.
fn ready(text: &str) -> usize {
    try_plan(text, None).map_or(0, |plan| {
        let days = plan.weeks.iter().flat_map(|it| &it.days);
        let count = days.filter(|it| it.ready().is_some()).count();
        assert!(count == 0 || !plan.is_draft);
        count
    })
}

const OURS: &str = "Week of 2026-03-02
Mon 2026-03-02 rest
Tue 2026-03-03 run threshold: 15 min easy, 3 x 8 min threshold / 2 min easy, 1.5 km easy
Wed 2026-03-04 lift
Thu 2026-03-05 walk 90 s
Fri 2026-03-06 run easy 400 m
Sat 2026-03-07 ride 90 min
Sun 2026-03-08 run long 7.25 mi

Week of 2026-03-09
Mon 2026-03-09 run easy 6 km + lift 45 min
Sun 2026-03-15 run long 12 km
";

#[test]
fn our_own_format_is_ready() {
    for text in [
        OURS.to_owned(),
        OURS.replace('\n', "\r\n"),
        format!("```text\n{OURS}```"),
        format!("\n```\n{OURS}\n```\n"),
        OURS.replace("Mon", "- Mon").replace("Tue", "* Tue"),
        OURS.replace("Mon 2026-03-02", "**Mon 2026-03-02**")
            .replace("Week of 2026-03-02", "**Week of 2026-03-02**")
            .replace("Tue", "- **Tue**"),
    ] {
        assert_eq!(ready(&text), 9, "{text}");
    }
    // The person can't pick another week for it.
    assert_eq!(plan(OURS, Some("2026-04-06")), plan(OURS, None));
}

/// **One word or line more, whatever it says and wherever it stands, and no day is ready.**
#[test]
fn anything_else_makes_it_a_draft() {
    let words = [
        "zorbla",
        "off",
        "rest",
        "easy",
        "each",
        "or",
        "no",
        "not",
        "if",
        "optional",
        "total",
        "Thu",
        "Mon",
        "week",
        "lift",
        "5 km",
        "2",
        "2.3.",
        "?",
        "!",
        ".",
        ",",
        ":",
        "-",
        "/",
        "(",
        "|",
        "**",
        "~~",
        "❌",
        "👍",
        "```plan",
        "Enjoy your week!",
        "Thu off",
        "Weekly total: 20 km",
        "Distance: 5 km",
        "Week 2",
        "\u{200b}",
        "\u{202e}",
    ];
    for (at, _) in OURS
        .char_indices()
        .filter(|it| it.1.is_whitespace())
        .chain([(0, ' ')])
    {
        let (before, after) = OURS.split_at(at);
        for word in words {
            let line = format!("{before}\n{word}\n{after}");
            assert_eq!(ready(&line), 0, "{line}");
            let inside = format!("{before} {word} {after}");
            let is_mark = at == 0 && word == "-";
            if !is_mark {
                assert_eq!(ready(&inside), 0, "{inside}");
            }
        }
    }
    // Letters and signs within a word, also those that nobody sees.
    for (at, _) in OURS.char_indices() {
        let (before, after) = OURS.split_at(at);
        for sign in ["x", "~", "\u{200b}", "\u{ad}", "\u{202e}"] {
            let text = format!("{before}{sign}{after}");
            assert_eq!(ready(&text), 0, "{text}");
        }
    }
    // The same lines in another order, or one of them twice.
    let lines: Vec<&str> = OURS.lines().filter(|it| !it.is_empty()).collect();
    for index in 1..lines.len() {
        let mut other = lines.clone();
        other.swap(index - 1, index);
        assert_eq!(ready(&other.join("\n")), 0, "{other:?}");
        let mut other = lines.clone();
        other.push(lines[index]);
        assert_eq!(ready(&other.join("\n")), 0, "{other:?}");
    }
    // Another way to write the same, a date that is wrong, and what the format has no words for.
    for (ours, other) in [
        ("90 min", "1 h 30 min"),
        ("90 min", "90 minutes"),
        ("90 min", "90.0 min"),
        ("90 min", "5400 s"),
        ("90 min", ""),
        ("12 km", "12k"),
        ("400 m", "0.4 km"),
        ("ride 90 min", "ride 90 min 30 km"),
        ("lift 45 min", "lift A"),
        ("lift 45 min", "short lift"),
        ("lift 45 min", "ride 20 min + lift"),
        ("lift 45 min", "rest"),
        ("lift 45 min", "run easy 2 km"),
        ("lift 45 min", "run long 8 km"),
        ("lift 45 min", "race"),
        (" + lift 45 min", ", lift 45 min"),
        (" + lift 45 min", " and lift 45 min"),
        (" + lift 45 min", "+lift 45 min"),
        ("run easy 6 km + lift 45 min", "rest + lift"),
        ("run easy 6 km + lift 45 min", "lift + lift"),
        ("ride 90 min", "run threshold: 20 min threshold"),
        ("run long 12 km", "race 10 km"),
        ("run easy 400 m", "run steady 400 m"),
        ("run easy 400 m", "easy run 400 m"),
        (
            "run threshold: 15 min easy, 3 x 8 min threshold / 2 min easy, 1.5 km easy",
            "run threshold 40 min",
        ),
        ("Tue 2026", "Tuesday 2026"),
        ("Tue 2026", "tue 2026"),
        ("Tue 2026-03-03", "Tue"),
        ("Tue 2026-03-03", "2026-03-03"),
        ("Tue 2026-03-03", "Tue 2026-03-04"),
        ("Sun 2026-03-08", "Sun 2026-03-15"),
        ("Week of 2026-03-09\n", ""),
        ("Week of 2026-03-09", "Week of 2026-03-10"),
        ("Week of 2026-03-09", "Week of March 9"),
    ] {
        let text = OURS.replace(ours, other);
        assert_ne!(text, OURS);
        assert_eq!(ready(&text), 0, "{text}");
    }
    // More weeks than are read.
    let weeks = |count: i32| -> String {
        let monday = |it| day("2026-03-02").plus(it * 7);
        (0..count)
            .map(|it| format!("Week of {0}\nMon {0} rest\n", monday(it)))
            .collect()
    };
    assert_eq!((ready(&weeks(15)), ready(&weeks(17))), (15, 0));
}

#[test]
fn two_workouts_on_one_day_are_both_ready() {
    for (words, expected) in [
        ("run easy 6 km + lift", "easy 6 km + lift"),
        ("lift 30 min + run easy 6 km", "lift 30 min + easy 6 km"),
        ("ride 40 min + walk 20 min", "ride 40 min + walk 20 min"),
        (
            "run threshold: 10 min easy, 20 min threshold + lift",
            "hard + lift",
        ),
        (
            "lift + run threshold: 10 min easy, 20 min threshold",
            "lift + hard",
        ),
    ] {
        let plan = plan(&format!("Week of 2026-03-02\nThu 2026-03-05 {words}"), None);
        let (date, all) = plan.weeks[0].days[0].ready().unwrap();
        assert_eq!((date, said(all).as_str()), (day("2026-03-05"), expected));
    }
}

#[test]
fn a_day_that_is_over_is_never_offered() {
    // Today is Wednesday.
    let plan = plan(
        "Week of 2026-02-23\nTue 2026-02-24 lift\nWed 2026-02-25 rest\nThu 2026-02-26 lift",
        None,
    );
    assert!(!plan.is_draft);
    let days = &plan.weeks[0].days;
    let ready: Vec<_> = days.iter().map(|it| it.ready().map(|it| it.0)).collect();
    let on = |it| Some(day(it));
    assert_eq!(ready, [None, on("2026-02-25"), on("2026-02-26")]);
}

/// Texts that an earlier reader got wrong, each with a day that it should not have offered.
#[test]
fn a_draft_is_never_ready() {
    for text in [
        "Thu off\n\nMon Mar 2 rest\nTue easy 5 km\nThu easy 5 km",
        "Week of 2026-03-02\nTue easy 5 km\nThu easy 5 km\n\nNotes:\n- Thu off",
        "Mon 2.3.: rest\nTue easy 5 km\nThu lift",
        "Week of 2026-03-02\nTue 10: easy 5 km\nThu lift",
        "Week of 2026-03-02\nTue\nEasy run\n\nDistance: 5 km\n\nThu\nLift",
        "Week of 2026-03-02\nTue easy run\nThu easy run\n\n5 km each",
        "Week of 2026-03-02\nTue easy run and ride, 30 min each",
        "Week of 2026-03-02\nTue 3 x 8 min threshold\nSun long run 12 km\n\nRest: 2 min",
        "Week of 2026-03-02\nTue easy 5 km. How is your knee?",
        "Week of 2026-03-02\nTue easy 5 km\nSun rest\n\nYour week:\nTue ride 40 min\nSun rest",
        "I have a fever.\n\nWeek of 2026-03-02\nMon rest\nTue tempo 30 min\nThu lift",
        "Week of 2026-03-02\nTue rest or\nWed lift\nThu rest",
        "Week of 2026-03-02\nTue rest\n\nTuesday depends on your shin.",
        "Week of 2026-03-02\nMon rest\nTue run easy 5 km\n\nDo all of it on the bike.",
    ] {
        assert!(plan(text, None).is_draft, "{text}");
        assert_eq!(ready(text), 0, "{text}");
        // Also with our own lines beside it.
        assert_eq!(ready(&format!("{OURS}\n{text}")), 0, "{text}");
    }
}

fn said(all: &[Workout]) -> String {
    let words = all.iter().map(|it| format!("{}{}", name(it), length(it)));
    words.collect::<Vec<_>>().join(" + ")
}

/// Every day with a date that a draft fills in, in a few words.
fn filled(plan: &Proposal) -> Vec<String> {
    assert!(plan.is_draft);
    let mut days = Vec::new();
    for day in plan.weeks.iter().flat_map(|it| &it.days) {
        assert_eq!(day.ready(), None);
        let (Reading::Draft(all), When::On(date)) = (day.reading(), day.when) else {
            continue;
        };
        days.push(format!("{} {}", &date.to_string()[5..], said(all)));
    }
    days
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

fn length(all: &Workout) -> String {
    match (all.distance, all.seconds) {
        (Some(Length::Meters(it)), _) => format!(" {} km", it / 1_000),
        (Some(Length::ThousandthsOfAMile(it)), _) => format!(" {} mi", it / 1_000),
        (_, Some(it)) => format!(" {} min", it / 60),
        _ => String::new(),
    }
}

/// The text, the week that the person picked, and all of it that is filled in with a date.
type Case<'a> = (&'a str, Option<&'a str>, &'a [&'a str]);

fn check(cases: &[Case]) {
    for (text, first_week, expected) in cases {
        assert_eq!(filled(&plan(text, *first_week)), *expected, "{text}");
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
            &["03-03 rest"],
        ),
        (
            "Week of 2026-03-02\nTue rest\n\nWeekly plan 2\nWed lift",
            None,
            &["03-03 rest"],
        ),
        (
            "Week of 2026-03-02\nTue rest\nWeekly total: 40 km\nWed lift",
            None,
            &["03-03 rest"],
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
            &["03-05 lift"],
        ),
        (
            "| Week | Mon | Tue |\n|---|---|---|\n| 1 | Rest | Easy 5 km |\n| 2 | Rest | Lift |",
            Some("2026-03-02"),
            &[],
        ),
        (
            "Week of 2026-03-02\nDay\tBike\tRun\nTue\tEasy 40 min\t\nThu\t\tEasy 5 km",
            None,
            &["03-03 easy 40 min", "03-05 easy 5 km"],
        ),
        (
            "Week of 2026-03-02\n| Day | Workout | Distance | Notes |\n|---|---|---|---|\n| Tue | Easy run | 5 km | Keep it relaxed. |\n\
             | Wed | Lift | | optional |\n| Sun | Long run | 12 km | |",
            None,
            &["03-03 easy 5 km", "03-04 lift", "03-08 long 12 km"],
        ),
    ]);
}

const ANSWERS: [&str; 5] = [
    "Here's your week:\n\n```text\nWeek of 2026-03-02\nMon rest\nTue run easy 5 km\n```\n\nLet me know if you'd like changes!",
    "Here's a plan for next week (March 2–8):\n\n- **Mon:** Rest 😴\n- **Tue:** Easy run, 5 km at a conversational pace 🏃\n\n\
         **Weekly total:** 5 km",
    "### Monday, March 2\nRest day. Let your legs recover.\n\n### Tuesday, March 3\nEasy run, 5 km. Start slow and stay relaxed.",
    "Week of March 2\n\n| Day | Date | Workout |\n|---|---|---|\n| Mon | Mar 2 | Rest |\n| Tue | Mar 3 | Easy run 5 km |",
    "Week 1 (Mon Mar 2)\nMonday\nRest\nTuesday\nEasy run, 5 km, nice and slow",
];

#[test]
fn still_reads_a_typical_answer() {
    for text in ANSWERS {
        assert_eq!(
            filled(&plan(text, None)),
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
