//! Texts that must never be read as something else than they say, and beside them the few that must still be read.
use plan::{Day, Kind, Length, Proposal, Reading, Refused, Setup, When, Workout, read};

fn day(text: &str) -> Day {
    Day::parse(text).unwrap()
}

fn plan(text: &str, first_week: Option<&str>) -> Proposal {
    try_plan(text, first_week).unwrap_or_else(|it| panic!("{it:?}: {text}"))
}

fn try_plan(text: &str, first_week: Option<&str>) -> Result<Proposal, Refused> {
    let setup = Setup {
        today: day("2026-02-25"),
        lifts: vec!["Workout A".into(), "Workout B".into()],
        first_week: first_week.map(day),
    };
    read(text, &setup)
}

fn length(all: &Workout) -> String {
    match (all.distance, all.seconds) {
        (Some(Length::Meters(it)), _) => format!(" {} km", it / 1_000),
        (Some(Length::ThousandthsOfAMile(it)), _) => format!(" {} mi", it / 1_000),
        (_, Some(it)) => format!(" {} min", it / 60),
        _ => String::new(),
    }
}

/// Every day with a date that is filled in, in a few words.
fn filled(plan: &Proposal) -> Vec<String> {
    let mut days = Vec::new();
    for day in plan.weeks.iter().flat_map(|it| &it.days) {
        let (Reading::Ready(all) | Reading::NeedsALook(all)) = day.reading() else {
            continue;
        };
        let When::On(date) = day.when else { continue };
        // It is ready by itself only if nothing has to be read.
        assert_eq!(day.ready().is_some(), plan.to_read.is_empty());
        let words: Vec<_> = all
            .iter()
            .map(|it| format!("{}{}", name(it), length(it)))
            .collect();
        days.push(format!("{} {}", &date.to_string()[5..], words.join(" + ")));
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

fn ready(text: &str, first_week: Option<&str>) -> Vec<String> {
    let plan = plan(text, first_week);
    if plan.to_read.is_empty() {
        filled(&plan)
    } else {
        vec![]
    }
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
        // One of two days, or of more.
        (
            "Week of 2026-03-02\nTue rest\nOR\nWed lift\nThu rest",
            None,
            &[],
        ),
        (
            "Week of 2026-03-02\nTue rest\n\n- or -\n\nWed lift\nThu rest",
            None,
            &[],
        ),
        (
            "Week of 2026-03-02\nTue rest or\nWed lift\nThu rest",
            None,
            &[],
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

/// The days that are filled in with this sentence anywhere around them, and it has to be read once, word for word.
fn assert_read(says: &str, expected: &[&str]) {
    for text in around(says) {
        let plan = plan(&text, None);
        assert_eq!(filled(&plan), expected, "{text}");
        assert!(
            plan.to_read.len() == 1 && plan.to_read[0].ends_with(says),
            "{text}: {:?}",
            plan.to_read
        );
    }
}

#[test]
fn a_sentence_around_the_days_has_three_outcomes() {
    // Known from its first word to its last.
    for says in [
        "Let me know if you'd like changes!",
        "Have a great week!",
        "Here's your week:",
        "Weekly total: 20 km",
    ] {
        for text in around(says) {
            assert_eq!(ready(&text, None), DAYS, "{text}");
        }
    }
    // It may change the plan. Which days it is about can't be told, also if it names one.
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
        "Everything should be a day earlier.",
        "Run everything at half the distance.",
        "Please swim, no runs.",
        "Let me know if it hurts, and skip the run.",
        "Weekly total: 12 miles, all on the bike",
        "❌ all of it",
    ] {
        assert_read(says, &[]);
    }
    // Anything else, in any language.
    for says in [
        "I put the long run on Sunday so your legs can recover from Wednesday's lift, and kept the rest easy.",
        "I kept this week lighter, but with more easy running and no extra distance.",
        "All the runs are on the treadmill.",
        "I made this week a rest week.",
        "Hold it for a week.",
        "Take this week to recover.",
        "Overall it should be 5 km a day.",
        "I kept the runs hard.",
        "This was last week.",
        "Hoy todo en bicicleta.",
        "Diese Woche bitte nicht laufen.",
        "今週は走らないでください。",
    ] {
        assert_read(says, &DAYS);
    }
    // Between two weeks it can be about any.
    let text = "Week of 2026-03-02\nTue rest\n\nFrom here on, walk instead.\n\nWeek of 2026-03-09\nTue rest\n\n\
                Week of 2026-03-16\nTue rest";
    assert_eq!(filled(&plan(text, None)), [""; 0]);
}

#[test]
fn what_stands_at_a_day_can_be_about_others() {
    for (text, expected, to_read) in [
        (
            "Tue rest\nSun rest\nNo running until your shin is fine.",
            &[][..],
            "Sun rest\nNo running until your shin is fine.",
        ),
        (
            "Tue rest\nHeute bitte nicht laufen.\nWed lift",
            &["03-04 lift"],
            "Tue rest\nHeute bitte nicht laufen.",
        ),
        (
            "Tue rest\nThen a break of seven days.\nWed lift",
            &["03-04 lift"],
            "Tue rest\nThen a break of seven days.",
        ),
        (
            "Tue rest. Do it as Wednesday.\nWed lift\nThu rest",
            &["03-05 rest"],
            "Tue rest. Do it as Wednesday.",
        ),
        (
            "Tue rest\nThu swap with Tue\nFri rest",
            &["03-06 rest"],
            "Thu swap with Tue",
        ),
        (
            "Tue rest\nThu rest\nFri rest\n\nTuesday and Thursday cancelled",
            &["03-06 rest"],
            "Tuesday and Thursday cancelled",
        ),
        (
            "Tue rest\nSun rest\n\nTuesday depends on your shin",
            &["03-08 rest"],
            "Tuesday depends on your shin",
        ),
        (
            "| Tue | rest |\n| Wed | lift |\n| Note | not now |",
            &[],
            "Note | not now",
        ),
        (
            "Tue rest\n\nNote\tnot now",
            &["03-03 rest"],
            "Note | not now",
        ),
        ("Tue rest\n\n```not now```", &["03-03 rest"], "not now"),
        ("Tue rest\n\n❌", &[], "❌"),
    ] {
        let plan = plan(&format!("Week of 2026-03-02\n{text}"), None);
        assert_eq!(filled(&plan), expected, "{text}");
        assert_eq!(plan.to_read, [to_read], "{text}");
    }
    // Above the title of the week.
    let above = plan(
        "Tuesday cancelled\n\nWeek of 2026-03-02\nTue rest\nWed lift",
        None,
    );
    assert_eq!(filled(&above), ["03-04 lift"]);
    assert_eq!(above.weeks.len(), 1);
    // The person has to see first what leaves a day open.
    let two = plan(
        "Nice and quiet.\n\nWeek of 2026-03-02\nTue rest\n\nSkip it.",
        None,
    );
    assert_eq!(two.to_read, ["Skip it.", "Nice and quiet."]);
}

#[test]
fn an_open_day_with_nothing_but_a_workout_keeps_only_itself_open() {
    for (line, is_on_day) in [
        ("Tue tempo 30 min", true),
        ("Tue easy 8-10 km", true),
        ("Tue 5 km", true),
        ("Tue hills 8 x 60 s hard", true),
        ("Tue lift, 5 km\n40 min", true),
        ("Tue tempo 30 min, maybe", false),
        ("Tue tempo 30 min. Skip it if you're tired.", false),
        ("Tue tempo 30 min\nThe same every day.", false),
        ("Tue tempo 30 min as on Thursday", false),
        ("Tue tempo 30 min?", false),
        ("Tue tempo, 5 km each", false),
        ("Tue ❌ tempo 30 min", false),
        ("Sat/Sun tempo 30 min", false),
        ("Tue 2026-03-04 tempo 30 min", false),
    ] {
        let plan = plan(&format!("Week of 2026-03-02\nMon rest\n{line}"), None);
        assert_eq!(filled(&plan), ["03-02 rest"], "{line}");
        assert_eq!(plan.to_read.is_empty(), is_on_day, "{line}");
        let day = plan
            .weeks
            .iter()
            .flat_map(|it| &it.days)
            .find(|it| it.weekday != Some(1))
            .unwrap();
        assert_eq!(
            (day.reading(), day.entries[0].text.as_str()),
            (Reading::NotClear, line)
        );
    }
    // Its words are there in full, and it doesn't count as text to read.
    let long = format!("Tue tempo{}", " 30 min, 5 km".repeat(30));
    let many: String = (0..12)
        .map(|it| format!("Week {}\nMon rest\n{long}\n", it + 1))
        .collect();
    let plan = plan(&many, Some("2026-03-02"));
    assert_eq!((filled(&plan).len(), plan.to_read.len()), (12, 0));
    assert_eq!(plan.weeks[11].days[1].entries[0].text, long);
}

#[test]
fn nobody_reads_too_much_text() {
    let text =
        |says: &str, count: usize| format!("{}\n\nWeek of 2026-03-02\n{PLAN}", says.repeat(count));
    let most = plan(&text("You sleep well. ", 10), None);
    assert_eq!((filled(&most).len(), most.has_too_much_text), (5, false));
    for text in [text("You sleep well. ", 11), text("You sleep well ", 140)] {
        let plan = plan(&text, None);
        assert!(filled(&plan).is_empty() && plan.has_too_much_text);
        // All of it is still there, once.
        assert_eq!(
            plan.to_read.join(" "),
            text.split("\n\n").next().unwrap().trim()
        );
    }
}

/// **Nothing that was pasted is passed over.** Each line of every text here is a day that says it, or one of a few
/// known lines, or it has to be read. The same with a word that nobody knows, wherever it stands.
#[test]
fn every_piece_of_a_text_is_somewhere() {
    let mut texts: Vec<String> = include_str!("left_open.txt")
        .lines()
        .filter(|it| !it.starts_with('#') && !it.is_empty())
        .map(|it| format!("Week of 2026-03-02\n{}", it.replace(" ⏎ ", "\n")))
        .collect();
    texts.extend(ANSWERS.map(String::from));
    texts.extend(around("Take this week to recover. Good luck!"));
    for text in &texts {
        assert_nothing_is_lost(text);
        let ends = text
            .char_indices()
            .filter(|(_, it)| matches!(it, '\n' | '|' | '.' | ',' | ':'))
            .map(|it| it.0);
        for end in ends.chain([0, text.len()]) {
            for word in [" zorbla ", "\nzorbla\n", "\n\nzorbla\n\n"] {
                let (before, after) = text.split_at(end);
                let text = format!("{before}{word}{after}");
                match try_plan(&text, None) {
                    Ok(plan) => assert!(
                        plan.to_read.iter().any(|it| it.contains("zorbla")),
                        "{text}"
                    ),
                    Err(it) => assert_eq!(it, Refused::NoDays, "{text}"),
                }
            }
        }
    }
}

/// All that a day may say that is open and doesn't have to be read above the plan. Without the numbers, so also "".
const WORKOUT: &str = " mon tue wed thu fri sat sun run running easy long hard fast rest off day lift strength weights \
    workout a b short ride race walk warm up cool down threshold steady quick strides tempo fartlek hills pace effort \
    jog recovery km k m mi mile miles meters min h s x and then at of the with w \
    bike";

fn assert_nothing_is_lost(text: &str) {
    const KNOWN: [&str; 9] = [
        "notes",
        "here s your week",
        "let me know if you d like changes",
        "good luck",
        "weekly total 5 km",
        "here s a plan for next week march 2 8",
        "text",
        "day date workout",
        "day workout details",
    ];
    let words = |text: &str| -> String {
        let words = text
            .split(|it: char| !it.is_alphanumeric() && it != '½')
            .filter(|it| !it.is_empty());
        words.map(|it| format!(" {}", it.to_lowercase())).collect()
    };
    let plan = plan(text, None);
    let mut kept: Vec<String> = plan.to_read.iter().map(|it| words(it) + " ").collect();
    let read = kept.join("");
    for entry in plan
        .weeks
        .iter()
        .flat_map(|it| &it.days)
        .flat_map(|it| &it.entries)
    {
        let said = words(&entry.text) + " ";
        // A day that is open and that `to_read` doesn't have says nothing but a workout and how much of it. Or
        // something else opens it, and it was understood by itself.
        if entry.workouts.is_none() && !read.contains(&said) {
            let alone = try_plan(&format!("Week of 2026-03-02\n{}", entry.text), None);
            let is_understood = alone.is_ok_and(|it| !filled(&it).is_empty());
            let is_known = |it: &str| WORKOUT.split(' ').any(|word| word == it);
            let is_workout = |it: &str| it.split(char::is_numeric).all(is_known);
            assert!(
                is_understood || said.split_whitespace().all(is_workout),
                "{said:?} in {text}"
            );
        }
        kept.push(said);
    }
    for line in text.lines() {
        for line in line.split_inclusive(['.', '!', '?']) {
            let line = words(line) + " ";
            let is_known = line.trim().is_empty()
                || line.starts_with(" week ")
                || KNOWN.contains(&line.trim());
            assert!(
                is_known || kept.iter().any(|it| it.contains(&line)),
                "{line:?} in {text}"
            );
        }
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
