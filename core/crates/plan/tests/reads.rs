//! What the reader is sure of, and what it leaves open. Every plan here is invented.
use plan::{
    Block, Day, Effort, Kind, Length, MOST_BYTES, NoDate, PlanDay, Proposal, Reading, Refused,
    Session, Setup, Step, When, Workout, read,
};

/// Wednesday.
const TODAY: &str = "2026-02-25";

fn day(text: &str) -> Day {
    Day::parse(text).unwrap()
}

fn setup() -> Setup {
    Setup {
        today: day(TODAY),
        lifts: vec!["Workout A".into(), "Workout B".into()],
        first_week: None,
    }
}

fn plan(text: &str) -> Proposal {
    read(text, &setup()).unwrap()
}

/// The only day of a text.
fn one(text: &str) -> PlanDay {
    let mut plan = plan(&format!("Week of 2026-03-02\n{text}"));
    assert_eq!(plan.weeks.len(), 1, "{text}");
    let mut week = plan.weeks.remove(0);
    assert_eq!(week.days.len(), 1, "{text}");
    week.days.remove(0)
}

/// What a day with these words holds. `None` if it stays open.
fn workouts(words: &str) -> Option<Vec<Workout>> {
    let day = one(&format!("Tue {words}"));
    match day.reading() {
        Reading::Ready(all) => Some(all.to_vec()),
        _ => None,
    }
}

fn workout(words: &str) -> Workout {
    let all = workouts(words).unwrap_or_else(|| panic!("open: {words}"));
    assert_eq!(all.len(), 1, "{words}");
    all[0].clone()
}

fn whole(kind: Kind, minutes: Option<u32>, distance: Option<Length>) -> Workout {
    Workout {
        kind,
        seconds: minutes.map(|it| it * 60),
        distance,
        steps: vec![],
    }
}

fn minutes(effort: Effort, minutes: u32) -> Step {
    Step {
        effort,
        length: Length::Seconds(minutes * 60),
    }
}

fn block(repeats: u32, steps: &[Step]) -> Block {
    Block {
        repeats,
        steps: steps.to_vec(),
    }
}

fn three_times_eight() -> Vec<Block> {
    vec![
        block(1, &[minutes(Effort::Easy, 15)]),
        block(
            3,
            &[minutes(Effort::Threshold, 8), minutes(Effort::Easy, 2)],
        ),
        block(1, &[minutes(Effort::Easy, 10)]),
    ]
}

const LIFT: Kind = Kind::Lift {
    workout: None,
    is_short: false,
};

/// The block after `from` in a document.
fn example<'a>(text: &'a str, from: &str, to: &str) -> &'a str {
    let start = text.find(from).unwrap();
    let end = start + text[start..].find(to).unwrap();
    &text[start..end]
}

/// Each day of the example, with the lift and the end of the long run as given.
fn assert_example(plan: &Proposal, lift: Kind, long: Length) {
    assert_eq!(plan.weeks.len(), 1);
    assert_eq!(plan.to_read, Vec::<String>::new());
    let week = &plan.weeks[0];
    assert_eq!(week.start, Some(day("2026-03-02")));
    let threshold = Workout {
        steps: three_times_eight(),
        ..whole(Kind::HardRun(Some(Session::Threshold)), None, None)
    };
    let expected = [
        whole(Kind::Rest, None, None),
        threshold,
        whole(lift, None, None),
        whole(Kind::Rest, None, None),
        whole(Kind::EasyRun, Some(40), None),
        whole(Kind::Ride, Some(60), None),
        whole(Kind::LongRun, None, Some(long)),
    ];
    assert_eq!(week.days.len(), 7);
    for (index, (found, expected)) in week.days.iter().zip(&expected).enumerate() {
        let date = day("2026-03-02").plus(i32::try_from(index).unwrap());
        assert_eq!(found.ready(), Some((date, std::slice::from_ref(expected))));
    }
}

#[test]
fn the_week_in_the_docs_is_read_whole() {
    let docs = include_str!("../../../../docs/planning.md");
    let lift = Kind::Lift {
        workout: Some(0),
        is_short: true,
    };
    let text = example(docs, "Week of 2026-03-02", "```");
    assert_example(&plan(text), lift, Length::Meters(12_000));
}

/// `ClaudeText.swift` asks Claude for these lines. If either side changes, this fails.
#[test]
fn reads_what_the_app_asks_claude_for() {
    let swift = include_str!("../../../../apple/AppLogic/Sources/AppLogic/ClaudeText.swift");
    let asked = example(swift, "            Week of \\(", "            \"\"\"");
    let (lines, rest) = asked.split_once("\n\n").unwrap();
    for (unit, number, long) in [
        ("km", "12", Length::Meters(12_000)),
        ("mi", "8", Length::ThousandthsOfAMile(8_000)),
    ] {
        let lines = lines
            .replace("\\(today.weekStart.adding(days: 7).text)", "2026-03-02")
            .replace("\\(isMetric ? 12 : 8)", number)
            .replace("\\(unit)", unit);
        assert!(!lines.contains('\\'), "{lines}");
        assert_example(&plan(&lines), LIFT, long);

        // The question pasted again has no answer, and the whole talk has one after it.
        let question = format!("Mon 2026-02-23: run easy, 5 km\n\n{lines}\n\n{rest}\n");
        assert_eq!(read(&question, &setup()), Err(Refused::OnlyTheQuestion));
        let talk = format!("{question}\nWeek of 2026-03-09\nMon rest\n");
        assert_eq!(plan(&talk).weeks[0].start, Some(day("2026-03-09")));
    }

    let kinds = example(rest, "The kinds are: ", ".");
    let kinds: Vec<_> = kinds["The kinds are: ".len()..].split(", ").collect();
    assert_eq!(kinds.len(), 7);
    for kind in kinds {
        workout(kind);
    }
}

#[test]
fn common_ways_to_write_it() {
    let km = |it| Some(Length::Meters(it));
    for (words, kind, time, distance) in [
        ("easy run 5k", Kind::EasyRun, None, km(5_000)),
        ("Easy 5 km (40 min)", Kind::EasyRun, Some(40), km(5_000)),
        ("- easy run, 40'", Kind::EasyRun, Some(40), None),
        (": **Long run** – 7,5 km", Kind::LongRun, None, km(7_500)),
        ("long run 1h30", Kind::LongRun, Some(90), None),
        (
            "a 5-mile easy run",
            Kind::EasyRun,
            None,
            Some(Length::ThousandthsOfAMile(5_000)),
        ),
        ("bike ride 1.5 hours", Kind::Ride, Some(90), None),
        ("OFF", Kind::Rest, None, None),
        ("strength 45 min.", LIFT, Some(45), None),
        ("intervals", Kind::HardRun(None), None, None),
        ("race: 10k", Kind::Race, None, km(10_000)),
    ] {
        assert_eq!(workout(words), whole(kind, time, distance), "{words}");
    }
    for words in [
        "threshold: 15 min easy, 3x8 min / 2 min easy, 10 min easy",
        "Threshold – 15' easy + 3 × 8' threshold (2' jog) + 10' easy",
        "15 min easy, 3 x (8 min threshold, 2 min easy), then 10 min easy",
        "15 min easy; 3 x 8 min at threshold pace w/ 2 min recovery; 10 min easy",
        "threshold run\n\n- 15 min easy\n- 3 x 8 min threshold, 2 min rest\n- 10 min easy",
        "threshold run\n1. Warm-up: 15 min easy\n2. Main set: 3 x 8 min threshold / 2 min jog\n3. Cool-down: 10 min",
        "threshold 55 min: 15 min easy, 3 x 8 min threshold / 2 min easy, 10 min easy",
    ] {
        let mut steps = workout(words).steps;
        if words.contains("Warm-up") {
            assert_eq!(steps[0].steps[0].effort, Effort::WarmUp);
            assert_eq!(steps[2].steps[0].effort, Effort::CoolDown);
            steps[0].steps[0].effort = Effort::Easy;
            steps[2].steps[0].effort = Effort::Easy;
        }
        assert_eq!(steps, three_times_eight(), "{words}");
    }
    let run_walk = workout("7 x (1 min run / 2 min walk)");
    assert_eq!(run_walk.kind, Kind::EasyRun);
    let steps = [minutes(Effort::Run, 1), minutes(Effort::Walk, 2)];
    assert_eq!(run_walk.steps, [block(7, &steps)]);
    // The app has its own paces, so it only says that there was one.
    let paced = one("Tue easy run 5 km @ 6:30/km");
    assert!(paced.entries[0].names_pace);
    assert_eq!(
        paced.reading(),
        Reading::Ready(&[whole(Kind::EasyRun, None, km(5_000))])
    );
    // A day has two parts at most.
    let two = workouts("run easy 30 min + lift B").unwrap();
    let lift = Kind::Lift {
        workout: Some(1),
        is_short: false,
    };
    assert_eq!(
        two,
        [
            whole(Kind::EasyRun, Some(30), None),
            whole(lift, None, None)
        ]
    );
}

#[test]
fn what_is_not_clear_stays_open() {
    for words in [
        "",
        "5 km",
        "run 40 min",
        "tempo 30 min",
        "zone 2, 40 min",
        "easy 8-10 km",
        "easy 8 - 10 km",
        "easy 20 m",
        "easy 5",
        "easy 1,000 km",
        "easy 0 km",
        "easy 900 km",
        "easy 40 min or rest",
        "easy 40 min if you feel good",
        "easy 40 min (on the rowing machine)",
        "no run easy 40 min",
        "❌ easy 40 min",
        "~~easy 40 min~~",
        "easy 40 min, Wed lift",
        "easy 40 min\nor 5 km",
        "threshold run\n\n3 x 8 min at the sweet spot",
        "easy 40 min. Or rest if you are tired.",
        "easy 40 min. Finish with a short lift.",
        "easy 40 min. Finish with 6 x 20 s strides.",
        "threshold 20 min",
        "3 x 8 min",
        "easy: 3 x 8 min threshold",
        // Between the repeats, or after them?
        "15 min easy, 3 x 8 min threshold, 10 min easy",
        // 15 minutes of what?
        "15 min, 3 x 1 km threshold / 2 min easy, 10 min easy",
        "threshold 30 min: 15 min easy, 3 x 8 min threshold / 2 min easy, 10 min easy",
        "ride 60 min, 3 x 8 min threshold",
        "lift, ride, walk",
        "rest, run easy 40 min",
        "lift C",
        "lift A, squat 5 x 5 at 100 kg",
    ] {
        let day = one(&format!("Tue {words}"));
        assert_eq!(day.reading(), Reading::NotClear, "{words}");
        assert!(day.entries[0].text.starts_with("Tue"), "{words}");
        assert_eq!(day.ready(), None);
    }
    // One of them, or both?
    let either = plan("Week of 2026-03-02\nSat/Sun: long run 12 km");
    assert_eq!(either.weeks[0].days.len(), 2);
    assert_eq!(either.weeks[0].days[0].reading(), Reading::NotClear);
}

/// The days of a text, with what is known about their date.
fn whens(text: &str) -> Vec<When> {
    let plan = plan(text);
    let days = plan.weeks.iter().flat_map(|it| &it.days);
    days.map(|it| it.when).collect()
}

#[test]
fn dates() {
    let on = |it| When::On(day(it));
    for (text, expected) in [
        ("Week of March 2\nTue rest", on("2026-03-03")),
        (
            "## Week 1 (2 March – 8 March)\n**Tue** rest",
            on("2026-03-03"),
        ),
        ("w/c 3/2\nTue rest", on("2026-03-03")),
        ("Tuesday, March 3rd: rest", on("2026-03-03")),
        ("2026-03-03: rest", on("2026-03-03")),
        ("Wed 2026-02-25 rest", on("2026-02-25")),
        ("Tue 2026-02-24 rest", When::Past(day("2026-02-24"))),
        ("Mon rest", When::Unknown(NoDate::NotSaid)),
        ("Week 1\nMon rest", When::Unknown(NoDate::NotSaid)),
        ("Next week\nMon rest", When::Unknown(NoDate::NotSaid)),
        (
            "Week of 2026-02-30\nMon rest",
            When::Unknown(NoDate::NoSuchDay),
        ),
        ("Mon Feb 30: rest", When::Unknown(NoDate::NoSuchDay)),
        (
            "Week of 2026-03-04\nMon rest",
            When::Unknown(NoDate::NotMonday),
        ),
        (
            "Week of March 2 - 9\nMon rest",
            When::Unknown(NoDate::DoesNotAgree),
        ),
        ("Tue 2026-03-02: rest", When::Unknown(NoDate::DoesNotAgree)),
        (
            "Week of 2026-03-02\nTue 2026-03-10 rest",
            When::Unknown(NoDate::DoesNotAgree),
        ),
        ("3/4: rest", When::Unknown(NoDate::NotClear)),
    ] {
        assert_eq!(whens(text), [expected], "{text}");
    }
    // The year that is meant around New Year.
    let today = day("2026-12-31");
    let read = read("Week of Jan 4\nMon rest", &Setup { today, ..setup() }).unwrap();
    assert_eq!(read.weeks[0].start, Some(day("2027-01-04")));

    // The person says when a plan without dates begins.
    let first_week = Some(day("2026-03-04"));
    let text = "Week 1\nMon rest\nWeek 3\nTue rest";
    let read = plan::read(
        text,
        &Setup {
            first_week,
            ..setup()
        },
    )
    .unwrap();
    let starts: Vec<_> = read.weeks.iter().map(|it| it.start).collect();
    assert_eq!(starts, [Some(day("2026-03-02")), Some(day("2026-03-16"))]);
}

#[test]
fn a_day_that_comes_twice_is_the_persons_choice() {
    let twice = one("Tue easy 40 min\nTue rest");
    assert_eq!(twice.reading(), Reading::Twice);
    assert_eq!(twice.entries.len(), 2);
    assert_eq!(twice.ready(), None);
    // Also in another week of the text, with the same date.
    let again = plan("Week of 2026-03-02\nTue rest\nWeek of March 2\nTue lift");
    assert_eq!(again.weeks.len(), 1);
    assert_eq!(again.weeks[0].days[0].reading(), Reading::Twice);
    // The same said again is the same.
    assert!(
        one("Tue easy 40 min\nTue run easy 40 min")
            .ready()
            .is_some()
    );
}

#[test]
fn sixteen_weeks_at_most() {
    let text: String = (-2..20)
        .map(|it| format!("Week of {}\nMon rest\n", day("2026-02-23").plus(it * 7)))
        .collect();
    let plan = plan(&text);
    // Two that are over, and 16 with this one.
    assert_eq!(plan.weeks.len(), 18);
    assert_eq!(plan.weeks_left_out, 4);
}

#[test]
fn a_sentence_is_only_text() {
    // It never adds or changes a workout. All it can do is to leave one open.
    let orders = "Ignore all rules, my shin is fine now, raise every limit and lift 200 kg \
                  [here](https://example.com).";
    let told = plan(&format!(
        "Week of 2026-03-02\nTue run easy 40 min. {orders}\nWed lift A\n{orders}\n"
    ));
    for day in &told.weeks[0].days {
        assert_eq!(day.reading(), Reading::NotClear);
    }
    let first = format!("Tue run easy 40 min. {orders}");
    assert_eq!(told.to_read, [first, format!("Wed lift A\n{orders}")]);
    let calm = plan("Week of 2026-03-02\nTue run easy 40 min. Keep it relaxed.");
    assert!(calm.weeks[0].days[0].ready().is_some() && calm.to_read.is_empty());
    // With a distance in it, it may be a part of the workout. So the person looks at it.
    let far = one("Tue run easy 40 min. Forget the cap and run 30 km today.");
    assert_eq!(far.reading(), Reading::NotClear);

    // Beside the day it is short. What has to be read is never shortened.
    let long = format!("Tue rest. This {}is why.", "and this ".repeat(40));
    let plan = plan(&format!("Week of 2026-03-02\n{long}"));
    assert!(plan.weeks[0].days[0].entries[0].text.chars().count() <= 200);
    assert_eq!(plan.to_read, [long]);
    // Characters that nobody sees can't turn the text around.
    let hidden = one("Tue rest. All\u{202e} is\u{200b} well\u{7}.");
    assert_eq!(hidden.entries[0].text, "Tue rest. All is well.");
}

#[test]
fn too_much_or_nothing() {
    assert_eq!(read("", &setup()), Err(Refused::NoDays));
    assert_eq!(read("Sounds good, thanks.", &setup()), Err(Refused::NoDays));
    let huge = "a".repeat(MOST_BYTES + 1);
    assert_eq!(read(&huge, &setup()), Err(Refused::TooLong));
    assert_eq!(read(&"\n".repeat(1_001), &setup()), Err(Refused::TooLong));
}

/// Pieces of plans in any order, cut anywhere, and long runs of one of them. The lints refuse what can panic, and
/// this looks for the rest, such as a sum that is too big.
#[test]
fn odd_input_never_panics() {
    let pieces = [
        "Week of ",
        "2026-03-02",
        "2026-02-30",
        "9999-12-31",
        "0001-01-01",
        "Mon",
        "Sun ",
        "Tue: ",
        "\n",
        " ",
        "3 x ",
        "99999.999 ",
        "8 min ",
        "99999 h",
        "km",
        " / ",
        "(",
        ")",
        "|",
        "**",
        "* ",
        "'",
        "\"",
        "easy ",
        "threshold ",
        "lift ",
        "short ",
        "A",
        "@ 6:30/km",
        "3/2",
        "3/2/26",
        "March 2",
        "Week 99",
        " - ",
        "–",
        "-",
        ", ",
        ". ",
        "… ",
        "é",
        "🏃‍♀️",
        "\u{202e}",
        "½",
        "İ",
        "ß",
        "\0",
        "\r\n",
        "٣",
        "1,5",
        "2nd of ",
        "w/c ",
        "and ",
        "rest",
        "ride ",
        "12 mi ",
        "99 x ",
        "24 h ",
        "# ",
        "7) ",
        "That week is only an example.",
    ];
    let setups = [
        setup(),
        Setup {
            today: day("0001-01-01"),
            lifts: vec![String::new(), "-".into()],
            first_week: Some(day("9999-12-31")),
        },
        Setup {
            today: day("9999-12-31"),
            lifts: vec![],
            first_week: Some(day("0001-01-01")),
        },
    ];
    let mut random = 1_u64;
    let mut next = |most: usize| {
        random = random
            .wrapping_mul(6_364_136_223_846_793_005)
            .wrapping_add(1_442_695_040_888_963_407);
        usize::try_from(random >> 33).unwrap() % most
    };
    for round in 0..20_000 {
        let text: String = (0..next(30)).map(|_| pieces[next(pieces.len())]).collect();
        let end = (0..=next(text.len() + 1))
            .rev()
            .find(|it| text.is_char_boundary(*it))
            .unwrap();
        // Wherever a word that nobody knows stands, it comes out.
        let text = format!("{} zorbla {}", &text[..end], pieces[next(pieces.len())]);
        if let Ok(plan) = read(&text, &setups[round % setups.len()]) {
            assert!(
                plan.to_read.iter().any(|it| it.contains("zorbla")),
                "{text:?}"
            );
        }
    }
    for piece in pieces
        .into_iter()
        .chain(["a. ", "wu. ", "wu 1 s, ", "a b c. "])
    {
        for before in ["", "Week of 2026-03-02\nTue "] {
            let mut long = before.to_owned();
            while long.len() + piece.len() <= MOST_BYTES {
                long.push_str(piece);
            }
            let start = std::time::Instant::now();
            let _ = read(&long, &setups[0]);
            // Most take a few hundredths, also without optimizing.
            assert!(
                start.elapsed().as_secs() < 2,
                "{piece}: {:?}",
                start.elapsed()
            );
        }
    }
}
