use super::fold::{Context, PainFold};
use super::{BodyArea, BodySide, PainCause, PainSign, PainState, Tissue};
use crate::limits::lower;
use crate::{AreaLimit, Day, Limits, RunKinds};
use alloc::string::String;
use alloc::vec::Vec;

/// Things to say once. They never block anything.
#[derive(Clone, Copy, PartialEq, Eq, Debug)]
pub enum Suggestion {
    /// "Still there after 6 weeks. Worth having someone look at it." The count goes up by one every
    /// 6 weeks, so a new count means saying it again.
    StillThere {
        count: i64,
    },
    /// Groin or deep hip pain for more than a week.
    GroinOrDeepHip,
    SuddenStrain,
}

/// What an open issue means today.
#[derive(Clone, PartialEq, Debug)]
pub struct PainStatus {
    pub issue_id: String,
    pub area: BodyArea,
    pub side: Option<BodySide>,
    /// The limits in use. A bone question answered with yes, or a visit, can change it.
    pub tissue: Tissue,
    pub day: Day,
    pub state: PainState,
    pub since: Day,
    pub cause: PainCause,
    /// Every sign that keeps it at `stop`, most serious first. A visit has to cover all of them.
    pub stop_signs: Vec<PainSign>,
    /// The most pain that is fine during a session today.
    pub max_pain: i64,
    /// This morning's check-in is missing. Ask first, and until then only easy running.
    pub needs_check_in: bool,
    /// Ask for the hop check before a run: for a short sore strip on the shin, and after a sudden
    /// strain until it has had a good week.
    pub asks_for_hop: bool,
    /// Weight may go up on exercises that load the area.
    pub allows_weight_increase: bool,
    pub suggestions: Vec<Suggestion>,
    pub limits: Limits,
    /// What the week is laid out with for the days after today, as long as nothing changes. Without
    /// what is only about today: a missing check-in, yesterday's run, a week that is used up.
    pub later_limits: Limits,
    /// The cap on 7 days counts running from this day on.
    pub week_cap_from: Day,
    /// In `worse`, the user may still choose one short easy run by hand, up to `limits.max_run_km`.
    /// Not on a bone, not right after a strain, and not when walking hurts.
    pub allows_short_run_by_hand: bool,
    /// What still holds for a race in `watch` or `managed`. The app's own limits don't shorten one.
    pub race_limits: Limits,
    /// A doctor or physio said no speed.
    pub is_told_no_speed: bool,
}

impl PainStatus {
    /// `context` has the visits as they are, also those dated after today.
    pub(super) fn new(fold: &PainFold, context: &Context) -> PainStatus {
        use PainState::{Managed, Resolved, Stop, Watch, Worse};
        let Context { issue, config, .. } = *context;
        let (day, state) = (fold.day, fold.state);
        let visit = fold.limits_on(day);
        let is_open = state != Resolved;
        let is_open_for_runs = is_open && issue.area.affects_running();
        // On the first day the opening answers will do.
        let needs_check_in = is_open && day > issue.opened_on && !fold.today.is_answered;
        let allows_weight_increase = state == Resolved
            || (state == Managed && fold.last_lift_went_well && !fold.today.is_bad);

        let mut limits = Limits::default();
        if is_open {
            let area = match state {
                Stop => Some(AreaLimit::Stop),
                Worse => Some(AreaLimit::Avoid),
                Watch => Some(AreaLimit::GoEasy),
                Managed | Resolved => (!allows_weight_increase).then_some(AreaLimit::NoIncrease),
            };
            limits.areas.extend(area.map(|limit| (issue.area, limit)));
            limits
                .avoid_exercises
                .extend(visit.into_iter().flat_map(|it| it.avoid_exercises.clone()));
        }
        let mut later_limits = limits.clone();
        let mut race = limits.lift_part();
        if is_open_for_runs {
            limits.tighten(&run_limits(fold, context, Some(Today { needs_check_in })));
            later_limits.tighten(&run_limits(fold, context, None));
            race.tighten(&race_limits(fold, context, true));
        }

        PainStatus {
            issue_id: issue.id.clone(),
            area: issue.area,
            side: issue.side,
            tissue: fold.tissue,
            day,
            state,
            since: fold.since,
            cause: fold.cause,
            stop_signs: fold.stop_signs.keys().copied().collect(),
            max_pain: fold.max_pain(day, config),
            needs_check_in,
            asks_for_hop: (issue.is_short_strip
                && fold.tissue == Tissue::BoneEdge
                && matches!(state, Managed | Watch))
                || (issue.strained_on.is_some() && matches!(state, Watch | Worse)),
            allows_weight_increase,
            suggestions: suggestions(fold, context),
            limits,
            later_limits,
            week_cap_from: week_cap_from(fold, context),
            allows_short_run_by_hand: state == Worse
                && !is_bone(fold)
                && !fold.is_strained(context)
                && !fold.walking_hurts
                && !fold.limps_running,
            race_limits: race,
            is_told_no_speed: is_open_for_runs && visit.is_some_and(|it| it.no_speed),
        }
    }
}

fn is_bone(fold: &PainFold) -> bool {
    matches!(fold.tissue, Tissue::BoneEdge | Tissue::BoneStress)
}

fn week_cap_from(fold: &PainFold, context: &Context) -> Day {
    if fold.is_held {
        context.issue.opened_on
    } else {
        fold.start
    }
}

fn suggestions(fold: &PainFold, context: &Context) -> Vec<Suggestion> {
    let Context { issue, config, .. } = *context;
    let mut suggestions = Vec::new();
    if matches!(fold.state, PainState::Resolved | PainState::Stop) {
        return suggestions;
    }
    let seen = context
        .visits
        .iter()
        .map(|it| it.date)
        .filter(|date| *date <= fold.day)
        .max();
    let began = issue
        .already_had
        .as_ref()
        .map_or(issue.opened_on, |had| had.since);
    let days = fold.day.since(seen.map_or(began, |seen| seen.max(began)));
    let count = days.checked_div(config.suggest_visit_days).unwrap_or(0);
    if count > 0 {
        suggestions.push(Suggestion::StillThere { count });
    }
    let is_deep = issue.area == BodyArea::Groin
        || (issue.area == BodyArea::Hip && fold.tissue != Tissue::Tendon);
    if is_deep && seen.is_none() && days > config.deep_hip_suggest_days {
        suggestions.push(Suggestion::GroinOrDeepHip);
    }
    if issue.strained_on.is_some() && seen.is_none() {
        suggestions.push(Suggestion::SuddenStrain);
    }
    suggestions
}

/// A healing bone rules out a race the way `worse` does. Otherwise only what someone qualified said
/// holds, and "no speed" means no race.
///
/// Without `is_today` for a later day: the runs of 7 days are others by then.
fn race_limits(fold: &PainFold, context: &Context, is_today: bool) -> Limits {
    let visit = fold.limits_on(fold.day);
    let mut limits = Limits {
        // For the whole day, so a warm-up counts too.
        max_run_km: visit
            .and_then(|it| it.longest_run_km)
            .map(|km| context.log.left(km, fold.day)),
        runs_per_week: visit.and_then(|it| it.runs_per_week),
        no_hills: visit.is_some_and(|it| it.no_hills),
        ..Limits::default()
    };
    if fold.tissue == Tissue::BoneStress
        || visit.is_some_and(|it| it.no_speed)
        || (is_today && limits.is_week_full(fold.day, context.log))
    {
        limits.blocked_runs = RunKinds::ALL;
    }
    limits
}

/// What is only about today.
struct Today {
    needs_check_in: bool,
}

/// R2, R4 and R10 for one issue in the back, hip or legs. Without `today`, for the days after it.
fn run_limits(fold: &PainFold, context: &Context, today: Option<Today>) -> Limits {
    let Context {
        issue,
        config,
        log,
        training,
        ..
    } = *context;
    let day = fold.day;
    let visit = fold.limits_on(day);
    let floor = training.run_cap_floor_km;
    // Halving a short run again and again would end at 0 km, and nobody could show it is over.
    let shortest_km = floor * config.after_worse_share;
    let first_run_km = |first: Day| {
        let fine = log.last_fine_km(first, floor, |day| {
            if day < issue.opened_on {
                !fold.bad_run_days.contains(&day) && Some(day) != issue.strained_on
            } else {
                fold.good_run_days.contains(&day)
            }
        });
        (fine * config.after_worse_share).max(shortest_km)
    };

    let mut limits = Limits {
        // Also in `watch`: a state that is more serious never allows a longer step.
        run_step: Some(config.step),
        allows_walk: fold.state != PainState::Stop && !fold.walking_hurts,
        ride: fold.ride(),
        ..Limits::default()
    };
    match fold.state {
        PainState::Stop => {
            limits.blocked_runs = RunKinds::ALL;
            limits.forbids_runs = true;
            return limits;
        }
        PainState::Worse => {
            limits.blocked_runs = RunKinds::ALL;
            limits.planned_share = config.watch_share;
            // Only for a run that the user chooses all the same.
            limits.max_run_km = lower(
                Some(first_run_km(day.plus(1))),
                visit.and_then(|it| it.longest_run_km),
            );
            limits.runs_per_week = visit.and_then(|it| it.runs_per_week);
            limits.no_hills = visit.is_some_and(|it| it.no_hills);
            return limits;
        }
        PainState::Watch => {
            limits.blocked_runs = RunKinds::HARD;
            limits.planned_share = config.watch_share;
            limits.week_step = Some(0.0);
        }
        PainState::Managed | PainState::Resolved => limits.week_step = Some(config.step),
    }

    // Speed comes back last.
    let is_tendon_quiet = fold.is_quiet_week(config.tendon_quiet_max);
    let is_bone_edge_steady = fold.managed_days() >= config.bone_edge_quality_after_days;
    let is_back_to_half = fold.is_back_to_half(context);
    let is_ready = match fold.tissue {
        Tissue::Tendon => is_tendon_quiet,
        Tissue::Joint => true,
        Tissue::Muscle => fold.pain_free_runs >= config.runs_before_quality,
        Tissue::BoneEdge => is_bone_edge_steady,
        Tissue::BoneStress => is_back_to_half,
    };
    let allows_quality = is_ready
        && fold.good_runs >= config.runs_before_quality
        && !fold.is_held
        && !visit.is_some_and(|it| it.no_speed);
    if !allows_quality {
        limits.blocked_runs.add(RunKinds::QUALITY);
    }
    let allows_hills = match fold.tissue {
        Tissue::Tendon | Tissue::BoneEdge | Tissue::BoneStress => is_ready,
        Tissue::Joint | Tissue::Muscle => true,
    };
    limits.no_hills = fold.is_held || visit.is_some_and(|it| it.no_hills) || !allows_hills;
    // A length from the visit replaces the app's own.
    if fold.tissue == Tissue::Joint && visit.is_none_or(|it| it.longest_run_km.is_none()) {
        limits.max_share_of_week = Some(config.joint_max_share_of_week);
    }
    if is_bone(fold) {
        limits.quality_per_week = Some(1);
        limits.rest_day_between_runs = true;
        limits.is_run_walk = fold.tissue == Tissue::BoneStress && !is_back_to_half;
    }
    if today.as_ref().is_some_and(|today| today.needs_check_in) {
        limits.blocked_runs.add(RunKinds::HARD);
    }
    if race_limits(fold, context, today.is_some())
        .blocked_runs
        .has(RunKinds::RACE)
    {
        limits.blocked_runs.add(RunKinds::RACE);
    }

    // How far.
    limits.max_run_km = visit.and_then(|it| it.longest_run_km);
    limits.runs_per_week = visit.and_then(|it| it.runs_per_week);
    if fold.tissue == Tissue::BoneStress {
        start_small(&mut limits, context);
    }
    if fold.is_held {
        limits.at_most_km(issue.before.longest_km.unwrap_or(floor));
        limits.max_week_km = lower(limits.max_week_km, issue.before.two_week_average_km);
        limits.week_step = Some(0.0);
    }
    if let Some(old) = issue.before.usual_week_km
        && log.week_km(day).is_some_and(|week| week < old)
        && fold.state == PainState::Managed
        && !fold.is_held
        && (is_bone(fold) || fold.is_back_from_time_off)
    {
        // On the way back to the old week.
        let step = if is_bone(fold) {
            config.bone_return_step
        } else {
            config.return_step
        };
        limits.week_step = Some(step);
    }
    if fold.tissue == Tissue::BoneEdge && !fold.over_limit_run_days.is_empty() {
        for day in &fold.over_limit_run_days {
            // Unknown distance: go by the floor.
            let km = log.longest_run_km(*day).unwrap_or(floor);
            limits.at_most_km((km * config.bone_edge_after_over_share).max(shortest_km));
        }
        limits.week_step = Some(0.0);
    }
    if is_bone(fold) {
        bone_week(&mut limits, fold, context);
    }
    // Today's run lifts it for tomorrow, not for a second one today.
    let through = if today.is_some() { day.plus(-1) } else { day };
    if let Some(from) = fold.limits_first_run_from
        && !log.has_run(from, through)
    {
        limits.at_most_km(first_run_km(from));
    }

    // Whether to run at all.
    if today.is_some() {
        if let Some(week) = limits.max_week_km {
            limits.at_most_km(log.km_left(day, week, Some(week_cap_from(fold, context))));
        }
        if limits.max_run_km == Some(0.0) {
            limits.blocked_runs.add(RunKinds::TRAINING);
        }
        limits.space_runs(day, log);
    }
    if (fold.tissue == Tissue::BoneStress && !fold.walks_pain_free)
        || (issue.waits_until_pain_free && !fold.is_pain_free_fortnight(config))
    {
        limits.blocked_runs.add(RunKinds::TRAINING);
    }
    limits
}

/// Someone without an old week starts running with a few runs a week.
fn start_small(limits: &mut Limits, context: &Context) {
    if context
        .training
        .usual_week(context.issue.before.usual_week_km)
        .is_none()
    {
        limits.at_most_runs(context.training.start_runs_per_week);
    }
}

/// A bone gets a limit on the week for as long as its issue is open: what it starts from, or once
/// `managed` one step more than the last weeks really came to, if that is more.
fn bone_week(limits: &mut Limits, fold: &PainFold, context: &Context) {
    let Context {
        issue,
        config,
        log,
        training,
        ..
    } = *context;
    let before = &issue.before;
    let floor = training.run_cap_floor_km;
    let step = 1.0 + limits.week_step.unwrap_or(0.0);
    let is_edge = fold.tissue == Tissue::BoneEdge;
    let share = if is_edge {
        config.bone_edge_week_share
    } else {
        config.bone_stress_week_share
    };
    // Held at the distance they were running, not half.
    let held = before
        .two_week_average_km
        .filter(|_| is_edge && fold.opened_as_managed && !fold.has_been_worse);
    let mut most = if let Some(held) = held {
        held
    } else if let Some(km) = training.week_km(share, before.usual_week_km) {
        before
            .known_days_week_km
            .map_or(km, |known| km.min((known * share).max(floor)))
    } else {
        // Without an old week, runs stay short and few.
        if fold.state == PainState::Watch {
            limits.at_most_km(floor);
            start_small(limits, context);
        }
        floor * training.start_runs_per_week as f64
    };
    if fold.state == PainState::Managed && !fold.is_held {
        // Only weeks since the limit began, and without races.
        let from = fold.limits_first_run_from.unwrap_or(issue.opened_on);
        let week = |ago: i64| {
            let last = fold.day.plus(-ago);
            log.km_without_races(from.max(last.plus(-6)), last)
        };
        // The one before that too, after a lighter week, if it was all `managed`.
        let is_steady = fold.day.since(fold.since) >= 20;
        let real = week(7).max(if is_steady { week(14) } else { 0.0 });
        most = most.max(real * step);
    }
    // Back from a break, the old week isn't the one to take a share of yet.
    if let Some(back) = log.most_km_since_break(fold.day, training) {
        most = most.min((back * step).max(floor));
    }
    limits.at_most_week_km(most);
}
