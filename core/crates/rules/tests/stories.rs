//! The pain examples P1 to P30 of docs/recommendation.md, from vectors/pain.json. The Swift test
//! `painStory` checks the same. vectors/README.md has the format.
mod support;

use std::collections::BTreeMap;

use rules::pain::{
    AlreadyHad, CheckInMoment, PainCheckIn, PainIssue, PainLevel, PainRecord, PainSession,
    PainSign, PainState, RunningBefore, SeenBy, SessionKind, Suggestion, TissueAnswer, Trend,
    Visit, VisitLimits, VisitResult,
};
use rules::{Config, Day, DayLog, Moment, Report, RunKinds};
use serde_json::Value;
use support::{Object, area, int, list, number, ride, sign, state, text, tissue, word, yes};

const ID: &str = "issue";

fn opened() -> Day {
    Day::parse("2026-03-02").unwrap()
}

fn moment(day: i64, hour: i64) -> Moment {
    Moment::new(((day * 24 + hour) * 3_600) as f64).unwrap()
}

fn reports(signs: Option<Vec<PainSign>>, at: Moment) -> BTreeMap<PainSign, Vec<Report>> {
    let report = Report {
        at,
        device_id: "phone".into(),
        cleared: None,
        easy_only_since: None,
    };
    signs
        .into_iter()
        .flatten()
        .map(|sign| (sign, vec![report.clone()]))
        .collect()
}

fn issue(value: &Value) -> PainIssue {
    let it = Object::new(value);
    let area = it.get("area", area);
    let had = it.maybe("had", |value| {
        let it = Object::new(value);
        let trends = [
            ("better", Trend::Better),
            ("steady", Trend::Steady),
            ("worse", Trend::Worse),
        ];
        let had = AlreadyHad {
            since: opened().plus(-it.get("days", int)),
            trend: it.get("trend", |it| word(it, &trends)),
            usual_during: it.get("during", int),
            usual_morning: it.get("morning", int),
        };
        (
            had,
            it.get("session_days", list(int)),
            it.maybe("lift_days", list(int)),
        )
    });
    let (had, sessions, lifts) = had.map_or((None, None, None), |(had, sessions, lifts)| {
        (Some(had), Some(sessions), lifts)
    });
    let (runs, lifts) = if area.affects_running() {
        (sessions, lifts)
    } else {
        (None, sessions)
    };
    let first = |days: &Option<Vec<i64>>| days.as_ref()?.first().copied();
    let last = |days: &Option<Vec<i64>>| days.as_ref()?.last().copied();
    let before = RunningBefore {
        run_days_last_week: first(&runs),
        run_days_week_before: last(&runs),
        lift_days_last_week: first(&lifts),
        lift_days_week_before: last(&lifts),
        ..RunningBefore::default()
    };
    let told = it.maybe("before", |value| {
        let it = Object::new(value);
        RunningBefore {
            usual_week_km: it.maybe("usual_week_km", number),
            has_run_in_90_days: it.maybe("has_run_in_90_days", yes),
            two_week_average_km: it.maybe("two_week_average_km", number),
            longest_km: it.maybe("longest_km", number),
            ..before.clone()
        }
    });
    let answers = [
        ("yes", TissueAnswer::Yes),
        ("no", TissueAnswer::No),
        ("fleshy", TissueAnswer::Fleshy),
        ("not_sure", TissueAnswer::NotSure),
    ];
    PainIssue {
        id: ID.into(),
        area,
        side: None,
        opened_on: opened(),
        signs: reports(it.maybe("signs", list(sign)), moment(0, 7)),
        tissue_answer: it
            .maybe("answer", |it| word(it, &answers))
            .unwrap_or(TissueAnswer::NotSure),
        strained_on: it
            .maybe("strained_days_ago", int)
            .map(|days| opened().plus(-days)),
        already_had: had,
        before: told.unwrap_or(before),
        is_short_strip: false,
        waits_until_pain_free: false,
    }
}

/// Every morning that one entry of a story stands for, with its day.
fn check_ins(value: &Value) -> Vec<(i64, PainCheckIn)> {
    let it = Object::new(value);
    let first = it.get("day", int);
    let last = it.maybe("until", int).unwrap_or(first);
    let every = it.maybe("every", int).unwrap_or(1);
    let (during, morning) = (it.maybe("during", int), it.maybe("morning", int));
    let signs = it.maybe("signs", list(sign));
    let kinds = [
        ("run", SessionKind::Run),
        ("ride", SessionKind::Ride),
        ("lift", SessionKind::Lift),
    ];
    let kind = it
        .maybe("session", |it| word(it, &kinds))
        .unwrap_or(SessionKind::Run);
    let days = (first..=last).step_by(every.unsigned_abs() as usize);
    let check_in = |day: i64| {
        let level = |value: i64| PainLevel {
            at: moment(day, 7),
            value,
        };
        PainCheckIn {
            issue_id: ID.into(),
            day: opened().plus(day),
            moment: CheckInMoment::Morning,
            session: during.map(|_| PainSession {
                id: None,
                day: opened().plus(day - 1),
                kind,
            }),
            during: during.map(level),
            this_morning: morning.map(level),
            signs_answered: true,
            signs: reports(signs.clone(), moment(day, 7)),
        }
    };
    days.map(|day| (day, check_in(day))).collect()
}

fn visit(value: &Value) -> (i64, Visit) {
    let it = Object::new(value);
    let day = it.get("day", int);
    let until = it.maybe("until_day", int).map(|day| opened().plus(day));
    let limits = VisitLimits {
        max_pain: it.maybe("max_pain", int),
        longest_run_km: it.maybe("longest_run_km", number),
        no_speed: it.maybe("no_speed", yes) == Some(true),
        ..VisitLimits::default()
    };
    let results = [
        ("ok", VisitResult::Ok),
        ("no_running", VisitResult::NoRunning { until }),
    ];
    let visit = Visit {
        id: format!("visit{day}"),
        issue_id: ID.into(),
        date: opened().plus(day),
        at: moment(day, 12),
        seen_by: SeenBy::Physio,
        pain_that_day: it.get("pain", int),
        result: it.get("result", |it| word(it, &results)),
        riding_ok: it.maybe("riding_ok", yes),
        tissue: it.maybe("tissue", tissue),
        limits: Some(limits),
        signs: it.get("signs", list(sign)).into_iter().collect(),
        replaces: None,
    };
    (day, visit)
}

#[test]
fn every_story_ends_as_told() {
    let file: Value = serde_json::from_str(include_str!("../../../../vectors/pain.json")).unwrap();
    let file = Object::new(&file);
    assert_eq!(file.get("format", int), 1);
    // So that a story that goes missing is noticed.
    assert_eq!(file.get("stories", list(tell)).len(), 34);
}

fn tell(value: &Value) {
    let it = Object::new(value);
    let id = it.get("id", text);
    it.skip(&["title"]);
    let check_ins: Vec<_> = it
        .maybe("check_ins", list(check_ins))
        .into_iter()
        .flatten()
        .flatten()
        .collect();
    let visits = it.maybe("visits", list(visit)).unwrap_or_default();
    let issue = it.get("issue", issue);
    let log = DayLog {
        days: Vec::new(),
        from: None,
        through: opened(),
        stated_longest_km: None,
        usual_lift_sets: None,
        has_empty_start: false,
        gap: None,
    };

    let expect = |value: &Value| {
        let it = Object::new(value);
        let day = it.get("day", int);
        let mut record = PainRecord::new(issue.clone());
        for (_, check_in) in check_ins.iter().filter(|(at, _)| *at <= day) {
            record.add_check_in(check_in.clone());
        }
        for (_, visit) in visits.iter().filter(|(at, _)| *at <= day) {
            record.add_visit(visit.clone());
        }
        let status = record.status(opened().plus(day), &log, &Config::default());
        let limits = &status.limits;
        let place = format!("{id} day {day}: {:?}", status.cause);
        let count = status.suggestions.iter().map(|it| match it {
            Suggestion::StillThere { count } => *count,
            _ => 0,
        });
        let is = |name: &str, got: bool| {
            assert!(
                it.maybe(name, yes).is_none_or(|wanted| wanted == got),
                "{place}: {name}"
            );
        };
        let km = |name: &str, got: Option<f64>| {
            let wanted = it.maybe(name, number);
            assert!(
                wanted.is_none() || wanted == got,
                "{place}: {name} is {got:?}"
            );
        };
        assert_eq!(status.state, it.get("state", state), "{place}");
        is("needs_check_in", status.needs_check_in);
        is("speed", !limits.blocked_runs.has(RunKinds::QUALITY));
        is("growth", limits.week_step != Some(0.0));
        km("max_run_km", limits.max_run_km);
        km("max_week_km", limits.max_week_km);
        assert!(
            it.maybe("ride", ride)
                .is_none_or(|ride| ride == limits.ride),
            "{place}: ride"
        );
        let wanted = it.maybe("suggestions", int);
        assert!(
            wanted.is_none_or(|it| it == count.max().unwrap_or(0)),
            "{place}: suggestions"
        );
        if status.state >= PainState::Worse {
            assert!(limits.allows_no_run(), "{place}");
            assert_eq!(
                limits.forbids_runs,
                status.state == PainState::Stop,
                "{place}"
            );
        }
    };
    it.get("expect", list(expect));
}
