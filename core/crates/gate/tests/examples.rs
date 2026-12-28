//! What the promises mean, on a few invented weeks. That they hold for every input is up to `make prove`.
use gate::missed::{self, Planned};
use gate::today::{Kind, Load, Run, Seen, Today, pass, round_down};
use gate::week::{self, Done, Week};

/// 10 km was the longest run, 12 days ago. Nothing is missing.
fn today() -> Today {
    let run = |days_ago, meters| Seen {
        days_ago,
        meters: Some(meters),
    };
    Today {
        limit: Some(20_000),
        race_limit: u32::MAX,
        floor: 3_000,
        step_percent: 10,
        seen: vec![run(12, 10_000), run(3, 6_000), run(31, 30_000)],
        knows_last_week: true,
        was_hard_yesterday: Some(false),
        signs: 0,
        load: None,
        easy_from: 2,
        rest_from: 4,
        allows_easy: true,
        allows_long: true,
        allows_quality: true,
        allows_race: true,
    }
}

/// What is left of a run of 15 km.
fn left(kind: Kind, today: Today) -> u32 {
    let run = Run {
        kind,
        meters: 15_000,
    };
    pass(&run, &today).map_or(0, |it| it.meters)
}

#[test]
fn one_run() {
    assert_eq!(left(Kind::Long, today()), 11_000);
    assert_eq!(left(Kind::Race, today()), 15_000);
    let limit = Some(7_500);
    assert_eq!(left(Kind::Easy, Today { limit, ..today() }), 7_500);
    // Nobody asked the rules.
    let limit = None;
    assert_eq!(left(Kind::Easy, Today { limit, ..today() }), 0);
    // This week may have had the step already.
    let knows_last_week = false;
    let today_with_gap = Today {
        knows_last_week,
        ..today()
    };
    assert_eq!(left(Kind::Easy, today_with_gap), 10_000);
    let seen = Vec::new();
    assert_eq!(left(Kind::Easy, Today { seen, ..today() }), 3_000);

    for was_hard_yesterday in [None, Some(true)] {
        let today = || Today {
            was_hard_yesterday,
            ..today()
        };
        assert_eq!(left(Kind::Long, today()), 0);
        assert_eq!(left(Kind::Quality, today()), 0);
        assert_eq!(left(Kind::Easy, today()), 11_000);
    }
    // The load is one more sign, and no more than that.
    let week = |week| Today {
        signs: 1,
        load: Some(Load {
            week,
            usual: 1_000,
            high_percent: 130,
        }),
        ..today()
    };
    assert_eq!(left(Kind::Long, week(1_300)), 11_000);
    assert_eq!(left(Kind::Long, week(1_301)), 0);
    assert_eq!(left(Kind::Easy, week(u32::MAX)), 11_000);

    assert_eq!(round_down(5_499, 500), 5_000);
    assert_eq!(round_down(5_500, 500), 5_500);
}

#[test]
fn one_week() {
    let day = |meters, knows_all| Done { meters, knows_all };
    let week = Week {
        usual: Some(30_000),
        step_percent: 10,
        step_meters: 1_500,
        start: 9_000,
        limit: None,
        // The second one is unknown, and counts as a seventh of 33 km.
        done: vec![day(8_000, true), day(0, false), day(0, true)],
    };
    assert_eq!(week::find_room(&week), 20_285);
    let run = |kind, meters| Run { kind, meters };
    let runs = [
        run(Kind::Easy, 8_000),
        run(Kind::Race, 21_100),
        run(Kind::Long, 14_000),
        run(Kind::Easy, 5_000),
    ];
    let kept = week::pass(&runs, &week);
    let kept: Vec<u32> = kept.iter().map(|it| it.meters).collect();
    assert_eq!(kept, [8_000, 21_100, 12_285, 0]);
}

#[test]
fn a_missed_day() {
    let run = |day, meters| Planned {
        day,
        meters,
        effort: 3,
        is_done: false,
    };
    // Monday is done, Tuesday was missed, and Thursday and Saturday are still to come.
    let monday = Planned {
        is_done: true,
        ..run(1, 5_000)
    };
    let plan = [monday, run(2, 8_000), run(4, 6_000), run(6, 12_000)];
    let kept = |next: [Option<Planned>; 4]| {
        let kept = missed::pass(&plan, &next);
        let kept = kept.iter().map(|it| it.as_ref().map(|it| it.day));
        kept.collect::<Vec<_>>()
    };
    let (thursday, saturday) = (|| Some(run(4, 6_000)), || Some(run(6, 12_000)));
    // It moves to the free Wednesday, but not on top of Thursday.
    let moved = kept([None, Some(run(3, 8_000)), thursday(), saturday()]);
    assert_eq!(moved, [None, Some(3), Some(4), Some(6)]);
    let on_top = kept([None, Some(run(4, 8_000)), thursday(), saturday()]);
    assert_eq!(on_top, [None, None, Some(4), Some(6)]);
    // Nor do two go to the same day, and what is done doesn't come again.
    let both = kept([
        Some(run(5, 5_000)),
        Some(run(3, 8_000)),
        Some(run(3, 6_000)),
        None,
    ]);
    assert_eq!(both, [None, Some(3), None, None]);
    // Another day doesn't make up for it.
    let longer = kept([None, None, Some(run(4, 6_001)), saturday()]);
    assert_eq!(longer, [None, None, None, Some(6)]);
}
