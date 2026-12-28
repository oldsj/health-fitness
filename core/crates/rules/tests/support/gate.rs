//! What the proved gate gets to see of a day, as the app would have to tell it.
use gate::today::{Kind, Run, Seen, Today, find_limit, pass};
use gate::week::{Done, Week, find_room};
use rules::{
    Config, DailyInput, DailyRules, Day, DayLog, PlannedRun, RuleId, RuleReason, RunKind, RunKinds,
    Workout, WorkoutKind, meters_at_least, meters_at_most,
};

/// Everything that was run on `day` was read.
fn knows(log: &DayLog, day: Day) -> bool {
    let is_in = |(first, last): (Day, Day)| first <= day && day <= last;
    log.from.is_some_and(|from| is_in((from, log.through))) && !log.gap.is_some_and(is_in)
}

pub fn today(input: &DailyInput, rules: &DailyRules, config: &Config) -> Today {
    let (day, log) = (input.day, &input.log);
    let mut seen = Vec::new();
    for it in log.days.iter().filter(|it| it.day <= day && it.runs > 0) {
        let days_ago = day.since(it.day) as u32;
        if it.has_unknown_km {
            let meters = None;
            seen.push(Seen { days_ago, meters });
        }
        // Races aren't in here.
        if it.longest_run_km > 0.0 {
            let meters = Some(meters_at_most(it.longest_run_km));
            seen.push(Seen { days_ago, meters });
        }
    }
    seen.extend(log.stated_km(day).map(|km| Seen {
        days_ago: 7,
        meters: Some(meters_at_most(km)),
    }));
    let steps = rules.pain.iter().filter_map(|it| it.limits.run_step);
    let step = steps.fold(
        if input.risk_accepted {
            config.training.run_step_risk_accepted
        } else {
            config.training.run_step
        },
        f64::min,
    );
    let reasons = |rule| {
        let fired = rules.fired.iter().filter(move |it| it.rule == rule);
        fired.flat_map(|it| &it.reasons)
    };
    let was_unknown = reasons(RuleId::Spacing).any(|it| *it == RuleReason::YesterdayUnknown);
    let was_hard = reasons(RuleId::Spacing).next().is_some();
    let allows = |kind: RunKind| {
        let blocked = rules.limits.blocked_runs;
        !rules.limits.forbids_runs && !blocked.has(RunKinds::from(kind))
    };
    let limit = rules.limits.max_run_km.map_or(u32::MAX, meters_at_most);
    Today {
        limit: Some(limit),
        race_limit: limit,
        floor: meters_at_most(config.training.run_cap_floor_km),
        step_percent: (step * 100.0) as u32,
        seen,
        knows_last_week: (0..=6).all(|ago| knows(log, day.plus(-ago))),
        was_hard_yesterday: (!was_unknown).then_some(was_hard),
        signs: rules.caution.points() as u32,
        // It is one of the points already.
        load: None,
        easy_from: config.caution.easy as u32,
        rest_from: config.caution.rest as u32,
        allows_easy: allows(RunKind::Easy),
        allows_long: allows(RunKind::Long),
        allows_quality: allows(RunKind::Quality),
        allows_race: allows(RunKind::Race),
    }
}

/// How far a run could go if only what was run counted, in kilometers.
pub fn cap_km(today: Today) -> f64 {
    let most = find_limit(&Today {
        limit: Some(u32::MAX),
        ..today
    });
    most as f64 / 1_000.0
}

/// Something of the last 7 days is missing.
pub fn misses_some(today: &Today) -> bool {
    let is_missing = |it: &Seen| it.days_ago <= 6 && it.meters.is_none();
    !today.knows_last_week || today.seen.iter().any(is_missing)
}

/// The same workout, as far as the gate lets it through.
pub fn passed(workout: &Workout, today: &Today) -> Option<Workout> {
    let WorkoutKind::Run(kind, Some(run)) = &workout.kind else {
        return None;
    };
    let asked = Run {
        kind: match kind {
            RunKind::Easy => Kind::Easy,
            RunKind::Long => Kind::Long,
            RunKind::Quality => Kind::Quality,
            RunKind::Race => Kind::Race,
        },
        meters: meters_at_least(run.km),
    };
    let km = f64::from(pass(&asked, today)?.meters) / 1_000.0;
    let run = PlannedRun { km, ..*run };
    Some(Workout {
        kind: WorkoutKind::Run(*kind, Some(run)),
        ..workout.clone()
    })
}

/// What is left of the week after a break, and what the rules leave of it. In kilometers, and only on a day
/// without a run so far.
pub fn week_left(log: &DayLog, rules: &DailyRules) -> Option<(f64, f64)> {
    let day = rules.day;
    let back = rules
        .fired
        .iter()
        .find(|it| it.rule == RuleId::BackFromBreak)?;
    let (week_km, left) = back.limits.max_week_km.zip(back.limits.max_run_km)?;
    if log.days.iter().any(|it| it.day == day && it.runs > 0) {
        return None;
    }
    let has_old_week = back
        .reasons
        .iter()
        .any(|it| matches!(it, RuleReason::BackFromBreak(away) if away.max_week_km.is_some()));
    let first = log.from.filter(|_| !has_old_week);
    Some((room(log, day, week_km, first) as f64 / 1_000.0, left))
}

/// `first` is the day that the week's limit began on.
fn room(log: &DayLog, day: Day, week_km: f64, first: Option<Day>) -> u64 {
    let back = first.map_or(6, |first| day.since(first).clamp(0, 6));
    let days = (0..=back).map(|ago| day.plus(-ago));
    let done = days.map(|day| {
        let seen = log.days.iter().find(|it| it.day == day);
        Done {
            meters: meters_at_least(seen.map_or(0.0, |it| it.run_km)),
            knows_all: knows(log, day) && !seen.is_some_and(|it| it.has_unknown_km),
        }
    });
    find_room(&Week {
        usual: None,
        step_percent: 0,
        step_meters: 0,
        start: u32::MAX,
        limit: Some(meters_at_most(week_km)),
        done: done.collect(),
    })
}
