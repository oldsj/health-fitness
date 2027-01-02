//! **The essential test of `WeekCheck`: no day gets a plain "fits" that its own morning forbids.**
//!
//! Random plans for invented people. Each plan gets its words. Then the days go by: on every morning the daily
//! rules are asked again, with the plan done so far as real runs and lifts in a new log. That is done once with
//! the best answers, once with none, and once with some. Then days are left out, and all of it again.
use std::collections::{BTreeMap, BTreeSet};

use rules::pain::{
    AlreadyHad, BodyArea, CheckInMoment, PainCheckIn, PainIssue, PainLevel, PainRecord,
    PainSession, SeenBy, SessionKind, TissueAnswer, Trend, Visit, VisitLimits, VisitResult,
};
use rules::{
    AskedDay, AskedKind, AskedWorkout, Block, Cleared, Clearing, Config, DailyInput, DailyRules,
    Day, DayLog, Effort, EmergencySign, Feel, FreeDay, LegWork, Length, Lift, Moment, Paces,
    PlannedLift, PlannedRun, Recovery, RecoveryBand, RecoveryScore, RecoveryStatus, Report, Ride,
    Run, RunKind, RunKinds, Sessions, Step, StepEffort, TrainingLevel, Walk, Week, WeekCheck,
    WellbeingDay, Why, Word, Workout, WorkoutKind,
};

const PLANS_EACH: u64 = 20;
/// Minutes a km.
const PACE: f64 = 6.0;

/// The same numbers on every machine (SplitMix64).
struct Random(u64);

impl Random {
    fn next(&mut self) -> u64 {
        self.0 = self.0.wrapping_add(0x9e37_79b9_7f4a_7c15);
        let mut it = self.0;
        it = (it ^ (it >> 30)).wrapping_mul(0xbf58_476d_1ce4_e5b9);
        it = (it ^ (it >> 27)).wrapping_mul(0x94d0_49bb_1331_11eb);
        it ^ (it >> 31)
    }

    /// Both ends count.
    fn int(&mut self, first: i64, last: i64) -> i64 {
        first + (self.next() % (last - first + 1) as u64) as i64
    }

    fn chance(&mut self, percent: i64) -> bool {
        self.int(1, 100) <= percent
    }

    fn pick<T: Copy>(&mut self, all: &[T]) -> T {
        all[self.int(0, all.len() as i64 - 1) as usize]
    }

    /// In steps of a tenth.
    fn number(&mut self, first: f64, last: f64) -> f64 {
        self.int((first * 10.0) as i64, (last * 10.0) as i64) as f64 / 10.0
    }
}

#[derive(Clone, Copy, PartialEq, Debug)]
enum Does {
    Easy(f64),
    Long(f64),
    /// So many times 8 minutes at threshold with 2 easy ones after each, and 10 easy ones before and after.
    Hard(i64),
    Lift,
    Ride(f64),
    Walk(f64),
}

impl Does {
    fn km(self) -> Option<f64> {
        match self {
            Does::Easy(km) | Does::Long(km) => Some(km),
            // A hard km takes 80% of an easy one.
            Does::Hard(times) => Some((20.0 + times as f64 * (2.0 + 8.0 / 0.8)) / PACE),
            Does::Lift | Does::Ride(_) | Does::Walk(_) => None,
        }
    }

    fn minutes(self) -> f64 {
        match self {
            Does::Easy(km) | Does::Long(km) => km * PACE,
            Does::Hard(times) => 20.0 + times as f64 * 10.0,
            Does::Lift => 45.0,
            Does::Ride(minutes) | Does::Walk(minutes) => minutes,
        }
    }

    fn load(self) -> f64 {
        let effort = match self {
            Does::Long(_) => 4.0,
            Does::Hard(_) => 7.0,
            Does::Lift => 5.0,
            Does::Walk(minutes) if minutes <= 90.0 => 0.0,
            Does::Easy(_) | Does::Ride(_) | Does::Walk(_) => 3.0,
        };
        effort * self.minutes()
    }

    fn asked(self) -> AskedWorkout {
        let of = |kind, length| AskedWorkout {
            kind,
            length,
            steps: vec![],
        };
        let minutes = |minutes| Length::Seconds(minutes * 60.0);
        match self {
            Does::Easy(km) => of(AskedKind::Run(RunKind::Easy), Some(Length::Km(km))),
            Does::Long(km) => of(AskedKind::Run(RunKind::Long), Some(Length::Km(km))),
            Does::Hard(repeats) => {
                let step = |effort, long| Step {
                    effort,
                    length: minutes(long),
                };
                let easy = Block {
                    repeats: 1,
                    steps: vec![step(StepEffort::Easy, 10.0)],
                };
                let hard = vec![
                    step(StepEffort::Threshold, 8.0),
                    step(StepEffort::Easy, 2.0),
                ];
                let steps = hard;
                AskedWorkout {
                    steps: vec![easy.clone(), Block { repeats, steps }, easy],
                    ..of(AskedKind::Run(RunKind::Quality), None)
                }
            }
            Does::Lift => of(AskedKind::Lift, None),
            Does::Ride(it) => of(AskedKind::Ride, Some(minutes(it))),
            Does::Walk(it) => of(AskedKind::Walk, Some(minutes(it))),
        }
    }

    fn run_kind(self) -> Option<RunKind> {
        match self {
            Does::Easy(_) => Some(RunKind::Easy),
            Does::Long(_) => Some(RunKind::Long),
            Does::Hard(_) => Some(RunKind::Quality),
            _ => None,
        }
    }

    /// As the last check of every workout sees it.
    fn workout(self) -> Workout {
        let kind = match (self.run_kind(), self.km()) {
            (Some(kind), Some(km)) => {
                let run = PlannedRun {
                    km,
                    effort: 3,
                    no_hills: true,
                    is_run_walk: false,
                };
                WorkoutKind::Run(kind, Some(run))
            }
            _ => match self {
                Does::Lift => WorkoutKind::Lift(Some(PlannedLift {
                    is_light: false,
                    avoid: BTreeSet::new(),
                    go_easy: BTreeSet::new(),
                    has_light_legs: false,
                    most_sets: None,
                })),
                Does::Ride(_) => WorkoutKind::Ride,
                _ => WorkoutKind::Walk,
            },
        };
        Workout {
            kind,
            minutes: Some(self.minutes() as i64),
            is_light: false,
        }
    }
}

type Days = BTreeMap<Day, Vec<Does>>;

/// As the phone and the watch write it down.
fn sessions(days: &Days, race: Option<(Day, f64)>) -> Sessions {
    let mut all = Sessions::default();
    for (day, does) in days {
        for (number, it) in does.iter().enumerate() {
            let (id, day) = (format!("{day} {number}"), *day);
            let minutes = it.minutes();
            if let (Some(kind), Some(km)) = (it.run_kind(), it.km()) {
                all.runs.push(run(id, day, km, minutes, kind));
                continue;
            }
            match it {
                Does::Lift => all.lifts.push(Lift {
                    id,
                    day,
                    minutes: Some(minutes),
                    sets: Some(15),
                    effort: None,
                    legs: LegWork::Unknown,
                    is_from_other_app: false,
                }),
                Does::Ride(_) => all.rides.push(Ride {
                    id,
                    day,
                    minutes,
                    effort: None,
                    is_planned: true,
                }),
                Does::Walk(_) => all.walks.push(Walk {
                    id,
                    day,
                    minutes,
                    effort: None,
                    is_planned: true,
                }),
                _ => {}
            }
        }
    }
    if let Some((day, km)) = race {
        all.runs
            .push(run("race".into(), day, km, km * 5.0, RunKind::Race));
    }
    all
}

fn run(id: String, day: Day, km: f64, minutes: f64, kind: RunKind) -> Run {
    Run {
        id,
        day,
        start: at(day),
        minutes,
        km,
        kind: Some(kind),
        may_be_race: None,
        effort: Some(Effort {
            value: if kind == RunKind::Easy { 3.0 } else { 6.0 },
            is_own: false,
        }),
    }
}

/// Noon.
fn at(day: Day) -> Moment {
    Moment::new(86_400.0 * day.since(Day::parse("2026-01-01").unwrap()) as f64).unwrap()
}

#[derive(Clone, Copy, PartialEq, Eq, PartialOrd, Ord, Debug)]
enum Who {
    Healthy,
    Ill,
    BackFromIll,
    AfterBreak,
    NewSpot,
    FreshSpot,
    KnownSpot,
    Bone,
    SeenByPhysio,
    AfterEmergency,
    RaceSoon,
    Relaxed,
    LittleKnown,
    NotSynced,
    /// Their race is in the plan, and they never said that they train for it.
    RaceInPlan,
    /// They know that there is little time before their race, and after it they go on.
    RiskAccepted,
    /// The phone has some runs without a distance.
    NoDistance,
    /// The last days before a break haven't synced.
    BreakNotSynced,
}

const EVERYBODY: [Who; 18] = [
    Who::Healthy,
    Who::Ill,
    Who::BackFromIll,
    Who::AfterBreak,
    Who::NewSpot,
    Who::FreshSpot,
    Who::KnownSpot,
    Who::Bone,
    Who::SeenByPhysio,
    Who::AfterEmergency,
    Who::RaceSoon,
    Who::Relaxed,
    Who::LittleKnown,
    Who::NotSynced,
    Who::RaceInPlan,
    Who::RiskAccepted,
    Who::NoDistance,
    Who::BreakNotSynced,
];

/// What the person will say on the mornings to come.
#[derive(Clone, Copy, PartialEq, Debug)]
enum Says {
    /// Nothing hurts, and being ill has passed tomorrow.
    Best,
    Nothing,
    /// In so many of a hundred mornings, and being ill passes after so many days.
    Sometimes(i64, i64),
}

struct Person {
    who: Who,
    today: Day,
    config: Config,
    week: Week,
    /// All that was done, also what the phone hasn't seen yet.
    done: Days,
    from: Option<Day>,
    through: Day,
    /// Days whose runs have no distance yet. It comes in later.
    no_distance: BTreeSet<Day>,
    stated_km: Option<f64>,
    /// Ill from this day on, and how long ago it passed.
    ill: Option<(Day, Option<Day>)>,
    /// The day of an emergency sign, the day a doctor said OK, and whether only for easy training.
    emergency: Option<(Day, Day, bool)>,
    pain: Vec<PainRecord>,
    /// This morning's question about it still waits.
    is_asked: bool,
    race: Option<(Day, f64)>,
    /// They know that there is little time for it.
    risk_accepted: bool,
}

impl Person {
    fn new(who: Who, random: &mut Random) -> Person {
        let monday = Day::parse("2026-03-02").unwrap();
        let today = monday.plus(random.int(0, 6));
        let mut config = Config::default();
        if who == Who::Relaxed {
            config.plan.level = TrainingLevel::Relaxed;
        }
        let easy = random.number(4.0, 8.0);
        let long = (easy * random.number(1.2, 1.8) * 10.0).round() / 10.0;
        let (has_hard, has_lifts) = (random.chance(60), random.chance(60));
        let has_ride = random.chance(40);
        let does = |day: i64| -> Vec<Does> {
            match day {
                0 if has_ride => vec![Does::Ride(60.0)],
                1 if has_hard => vec![Does::Hard(1)],
                1 | 3 => vec![Does::Easy(easy)],
                2 | 6 if has_lifts => vec![Does::Lift],
                5 => vec![Does::Long(long)],
                _ => vec![],
            }
        };
        let weeks = if who == Who::LittleKnown {
            random.int(0, 2)
        } else {
            8
        };
        let from = today.plus(-7 * weeks - 3);
        let mut done: Days = (1..=today.since(from))
            .map(|ago| today.plus(-ago))
            .map(|day| (day, does(day.since(monday).rem_euclid(7))))
            .collect();
        let has_from = who != Who::LittleKnown || random.chance(70);
        let mut person = Person {
            who,
            today,
            week: Week {
                free_days: (1..=7)
                    .map(|day| {
                        let free = FreeDay {
                            minutes: random.chance(10).then_some(60),
                            allows_two: random.chance(70),
                        };
                        (day, free)
                    })
                    .collect(),
                days_off: BTreeSet::new(),
                max_train_days: if who == Who::Relaxed {
                    4
                } else {
                    random.int(5, 6)
                },
                lift_rest_days: random.int(1, 2),
                race_km: None,
                paces: Paces::default(),
            },
            config,
            done: BTreeMap::new(),
            from: has_from.then_some(from),
            through: today,
            no_distance: BTreeSet::new(),
            stated_km: None,
            ill: None,
            emergency: None,
            pain: vec![],
            is_asked: false,
            race: None,
            risk_accepted: false,
        };
        match who {
            Who::Ill => person.ill = Some((today.plus(-random.int(0, 7)), None)),
            Who::BackFromIll => {
                let passed = today.plus(-random.int(0, 3));
                let first = passed.plus(-random.int(1, 7));
                person.ill = Some((first, Some(passed)));
                done.retain(|day, _| *day < first || *day >= passed);
            }
            Who::AfterBreak => {
                let back = today.plus(-random.int(-1, 4));
                let first = back.plus(-random.int(5, 32));
                done.retain(|day, _| *day < first || *day >= back);
            }
            Who::AfterEmergency => {
                let cleared = today.plus(-random.int(0, 2));
                let first = cleared.plus(-random.int(0, 3));
                person.emergency = Some((first, cleared, random.chance(50)));
                done.retain(|day, _| *day < first);
            }
            Who::RaceSoon => {
                let km = random.pick(&[5.0, 10.0, 21.1, 42.2]);
                person.race = Some((today.plus(random.int(1, 21)), km));
                person.week.race_km = Some(km);
                person.risk_accepted = random.chance(50);
            }
            Who::LittleKnown => {
                person.stated_km = random.chance(50).then_some(long);
            }
            Who::NotSynced => person.through = today.plus(-random.int(1, 4)),
            Who::RaceInPlan => {
                let km = random.pick(&[5.0, 10.0, 21.1]);
                person.race = Some((today.plus(random.int(1, 14)), km));
            }
            Who::RiskAccepted => {
                person.race = Some((today.plus(random.int(1, 3)), 5.0));
                person.week.race_km = Some(5.0);
                person.risk_accepted = true;
            }
            Who::NoDistance => {
                // Those of the last days, or the short ones before them.
                let is_recent = random.chance(70);
                let is_short = |day: &Day| !matches!(done[day][..], [Does::Long(_)]);
                let days = (1..=30).map(|ago| today.plus(-ago));
                let has_none = |day: &Day| match today.since(*day) {
                    1..=6 => is_recent,
                    _ => !is_recent && is_short(day),
                };
                person.no_distance = days.filter(has_none).collect();
            }
            Who::BreakNotSynced => {
                // Their weeks differ, and the last one was a short one.
                let scales: Vec<f64> = (0..=8).map(|_| random.pick(&[0.5, 1.2])).collect();
                for (day, does) in &mut done {
                    let scale = scales[(today.since(*day) / 7) as usize];
                    for it in does {
                        *it = scaled(*it, scale);
                    }
                }
                let days = random.int(1, 4);
                person.through = today.plus(-days - 1);
                for day in (1..=days).map(|ago| today.plus(-ago)) {
                    done.insert(day, vec![Does::Easy(1.0)]);
                }
            }
            _ => {}
        }
        person.done = done;
        person.add_pain(random);
        person
    }

    fn add_pain(&mut self, random: &mut Random) {
        let (areas, opened): (&[BodyArea], i64) = match self.who {
            Who::FreshSpot => (
                &[BodyArea::Knee, BodyArea::Calf, BodyArea::BackOfHeel],
                random.int(0, 3),
            ),
            Who::KnownSpot => (&[BodyArea::Knee, BodyArea::Ankle], random.int(1, 25)),
            Who::Bone => (&[BodyArea::Shin], random.int(1, 30)),
            Who::SeenByPhysio => (&[BodyArea::Calf, BodyArea::BackOfHeel], random.int(8, 25)),
            _ => return,
        };
        let opened = self.today.plus(-opened);
        let is_old = self.who != Who::FreshSpot;
        let mut record = PainRecord::new(PainIssue {
            id: "sore".into(),
            area: random.pick(areas),
            side: None,
            opened_on: opened,
            signs: BTreeMap::new(),
            tissue_answer: if self.who == Who::Bone {
                TissueAnswer::Yes
            } else {
                TissueAnswer::NotSure
            },
            strained_on: None,
            already_had: (is_old && random.chance(70)).then(|| AlreadyHad {
                since: opened.plus(-60),
                trend: Trend::Steady,
                usual_during: 1,
                usual_morning: 0,
            }),
            before: self.log().running_before(opened, &self.config.training),
            is_short_strip: false,
            waits_until_pain_free: false,
        });
        if self.who == Who::SeenByPhysio {
            let date = opened.plus(random.int(0, 7));
            record.add_visit(Visit {
                id: "visit".into(),
                issue_id: "sore".into(),
                date,
                at: at(date),
                seen_by: SeenBy::Physio,
                pain_that_day: 1,
                result: VisitResult::Ok,
                riding_ok: None,
                tissue: None,
                limits: Some(VisitLimits {
                    runs_per_week: Some(random.int(2, 3)),
                    longest_run_km: random.chance(50).then_some(7.0),
                    until: random
                        .chance(30)
                        .then(|| self.today.plus(random.int(1, 10))),
                    ..VisitLimits::default()
                }),
                signs: BTreeSet::new(),
                replaces: None,
            });
        }
        let days = self.today.since(opened);
        for day in (1..=days).map(|it| opened.plus(it)) {
            self.is_asked = !random.chance(90);
            if !self.is_asked {
                let value = random.int(0, 1);
                record.add_check_in(check_in(day, value, &self.done));
            }
        }
        self.pain = vec![record];
    }

    fn log(&self) -> DayLog {
        let training = &self.config.training;
        DayLog::new(
            &sessions(&self.done, None),
            self.from,
            self.through,
            self.stated_km,
            training,
        )
    }

    /// What the app knows today, when it is asked about the plan.
    fn known(&self, random: &mut Random) -> DailyInput {
        let input = self.input(self.today, &self.done, Says::Nothing, random);
        let seen = self.done.range(..=self.through);
        let seen = seen.map(|it| (*it.0, it.1.clone())).collect();
        let mut sessions = sessions(&seen, None);
        for run in &mut sessions.runs {
            if self.no_distance.contains(&run.day) {
                run.km = 0.0;
            }
        }
        let (from, through, stated) = (self.from, self.through, self.stated_km);
        DailyInput {
            log: DayLog::new(&sessions, from, through, stated, &self.config.training),
            days_to_race: input.days_to_race.filter(|_| self.who != Who::RaceInPlan),
            ..input
        }
    }

    /// What the daily rules look at on `day`, after all of `done`.
    fn input(&self, day: Day, done: &Days, says: Says, random: &mut Random) -> DailyInput {
        let is_later = day > self.today;
        let until = if is_later { day } else { self.through };
        let seen: Days = done
            .range(..=until)
            .map(|it| (*it.0, it.1.clone()))
            .collect();
        let passes = match says {
            Says::Best => Some(self.today.plus(1)),
            Says::Nothing => None,
            Says::Sometimes(_, days) => Some(self.today.plus(days)),
        };
        let mut pain = self.pain.clone();
        let first = i64::from(says != Says::Best || !self.is_asked);
        for morning in (first..=day.since(self.today)).map(|it| self.today.plus(it)) {
            let answers = match says {
                Says::Best => true,
                Says::Nothing => false,
                // The same on each later morning.
                Says::Sometimes(percent, _) => {
                    let seed = morning.since(self.today) as u64 * 977 + percent as u64;
                    Random(seed).chance(percent)
                }
            };
            for record in pain.iter_mut().filter(|_| answers) {
                record.add_check_in(check_in(morning, 0, done));
            }
        }
        let race = self.race.filter(|it| it.0 < day);
        DailyInput {
            day,
            log: DayLog::new(
                &sessions(&seen, race),
                self.from,
                until,
                self.stated_km,
                &self.config.training,
            ),
            wellbeing: self.wellbeing(passes.filter(|it| *it <= day)),
            pain,
            has_new_sore_spot: self.who == Who::NewSpot,
            planned_km: 0.0,
            planned_load: 0.0,
            // A good night.
            recovery: Some(Recovery {
                day,
                status: RecoveryStatus::Scored(RecoveryScore {
                    band: RecoveryBand::Ready,
                    has_heart: true,
                    is_full: random.chance(50),
                }),
                knows_sleep: true,
                cautions: vec![],
            }),
            is_race_day: false,
            is_done: false,
            risk_accepted: self.risk_accepted && self.race.is_some_and(|it| day <= it.0),
            days_to_race: self.race.map(|it| it.0.since(day)),
            minutes_available: None,
            minutes_needed: None,
            days_since_derived: 0,
        }
    }

    fn wellbeing(&self, passed: Option<Day>) -> Vec<WellbeingDay> {
        let report = |day, cleared| Report {
            at: at(day),
            device_id: "phone".into(),
            cleared,
            easy_only_since: None,
        };
        let clearing = |day, reason| Clearing {
            reason,
            day,
            at: at(day),
        };
        let mut days = vec![];
        if let Some((first, end)) = self.ill {
            let passed = end.or(passed).map(|it| clearing(it, Cleared::Passed));
            days.push(WellbeingDay {
                day: first,
                feel: Some((at(first), Feel::Ill)),
                ill: vec![report(first, passed)],
                emergencies: BTreeMap::new(),
            });
        }
        if let Some((first, cleared, is_easy_only)) = self.emergency {
            let mut report = report(first, None);
            if is_easy_only {
                report.easy_only_since = Some(cleared);
            } else {
                report.cleared = Some(clearing(cleared, Cleared::Doctor));
            }
            days.push(WellbeingDay {
                day: first,
                feel: None,
                ill: vec![],
                emergencies: BTreeMap::from([(EmergencySign::ChestPain, vec![report])]),
            });
        }
        days
    }

    /// A plan like their usual week, some of it changed.
    fn plan(&self, random: &mut Random) -> BTreeMap<Day, Option<Vec<Does>>> {
        let usual = self.done.range(..self.today.plus(-35));
        let usual: BTreeMap<i64, &Vec<Does>> = usual
            .map(|(day, does)| (day.since(self.today).rem_euclid(7), does))
            .collect();
        // A race that nobody asks about can't count.
        let to_race = self.race.map_or(0, |it| it.0.since(self.today));
        let days = random.int(6, 16).max(to_race);
        // All of it shorter or longer, or each run by itself.
        let (scale, is_even) = (random.number(0.5, 1.2), random.chance(50));
        let rests_until = match self.who {
            Who::BreakNotSynced => random.int(5, 10),
            _ => 0,
        };
        (0..=days)
            .map(|later| {
                let day = self.today.plus(later);
                let is_race = self.race.is_some_and(|it| it.0 == day);
                if later < rests_until || (is_race && self.who == Who::RaceInPlan) {
                    return (day, Some(vec![]));
                }
                // A short run on most days shows best what comes of a few km too many.
                let has_short = matches!(self.who, Who::NoDistance | Who::BreakNotSynced);
                if has_short && random.chance(80) {
                    return (day, Some(vec![Does::Easy(random.number(1.0, 6.0))]));
                }
                let usual = usual.get(&(later % 7)).filter(|_| random.chance(65));
                let does = match usual {
                    Some(usual) => {
                        let own = random.number(0.5, 1.2);
                        let scale = if is_even { scale } else { own };
                        usual.iter().map(|it| scaled(*it, scale)).collect()
                    }
                    None if random.chance(4) => return (day, None),
                    None => {
                        let count = random.pick(&[0, 0, 1, 1, 1, 2]);
                        (0..count).map(|_| anything(random)).collect()
                    }
                };
                (day, Some(does))
            })
            .collect()
    }
}

fn scaled(it: Does, scale: f64) -> Does {
    let km = |km: f64| (km * scale * 10.0).round() / 10.0;
    match it {
        Does::Easy(it) => Does::Easy(km(it)),
        Does::Long(it) => Does::Long(km(it)),
        it => it,
    }
}

fn anything(random: &mut Random) -> Does {
    match random.int(0, 9) {
        0..=3 => Does::Easy(random.number(1.0, 12.0)),
        4 => Does::Long(random.number(4.0, 16.0)),
        5 => Does::Hard(random.int(1, 3)),
        6 | 7 => Does::Lift,
        8 => Does::Ride(random.int(20, 200) as f64),
        _ => Does::Walk(random.int(20, 120) as f64),
    }
}

fn check_in(day: Day, value: i64, done: &Days) -> PainCheckIn {
    let level = PainLevel { at: at(day), value };
    let yesterday = day.plus(-1);
    let does = done.get(&yesterday).map_or(&[][..], |it| it);
    let has_run = does.iter().any(|it| it.km().is_some());
    PainCheckIn {
        issue_id: "sore".into(),
        day,
        moment: CheckInMoment::Morning,
        session: has_run.then_some(PainSession {
            id: None,
            day: yesterday,
            kind: SessionKind::Run,
        }),
        during: has_run.then_some(level),
        this_morning: Some(level),
        signs_answered: true,
        signs: BTreeMap::new(),
    }
}

fn monday_of(day: Day) -> Day {
    day.plus(-(day.since(Day::parse("2026-03-02").unwrap()).rem_euclid(7)))
}

/// A run goes at least 80% of the longest and 1.2 times the middle one of the 30 days before its week.
fn is_long_run(person: &Person, done: &Days, day: Day, it: &Does) -> bool {
    let monday = monday_of(day);
    let before = done.range(monday.plus(-30)..monday);
    let mut runs: Vec<f64> = before
        .filter_map(|it| it.1.iter().filter_map(|it| it.km()).reduce(f64::max))
        .collect();
    runs.sort_by(f64::total_cmp);
    let (longest, middle) = match runs.len() {
        0 => (f64::INFINITY, 0.0),
        count => (runs[count - 1], runs[(count - 1) / 2]),
    };
    let longest = longest.max(person.stated_km.unwrap_or(0.0));
    let goes_far = |km| km >= 0.8 * longest && km >= 1.2 * middle;
    matches!(it, Does::Long(_)) || it.km().is_some_and(goes_far)
}

/// What the morning of `day` has against `does`, and the rules between days, worked out a second time.
fn against(
    person: &Person,
    rules: &DailyRules,
    day: Day,
    does: &[Does],
    done: &Days,
) -> Vec<String> {
    let mut against = vec![];
    let all_km = |first: Day, last: Day| -> f64 {
        let days = done.iter().filter(|it| first <= *it.0 && *it.0 <= last);
        let days = days.flat_map(|it| it.1);
        days.filter_map(|it| it.km()).sum()
    };
    let monday = monday_of(day);
    let yesterday = done.get(&day.plus(-1)).map_or(&[][..], |it| it);

    let is_long = |it: &Does| is_long_run(person, done, day, it);
    let is_hard =
        |it: &Does, on: Day| matches!(it, Does::Hard(_)) || is_long_run(person, done, on, it);
    let is_lift = |it: &Does| *it == Does::Lift;
    let trains = |it: &Does| !matches!(it, Does::Walk(_));
    let counted = does.iter().filter(|it| it.load() > 0.0).count();

    for it in does {
        if !rules.limits.allows(&it.workout(), false) {
            against.push(format!("the limits: {:?}", rules.limits));
        }
        if it.km().is_some() && is_long(it) && rules.limits.blocked_runs.has(RunKinds::LONG) {
            against.push("no long run".into());
        }
    }
    let mut when = |is_it: bool, what: &str| {
        if is_it {
            against.push(what.into());
        }
    };
    when(
        rules.is_back_from_emergency && counted > 1,
        "one workout after an emergency sign",
    );
    let has_hard = does.iter().any(|it| is_hard(it, day));
    let had_hard = yesterday.iter().any(|it| is_hard(it, day.plus(-1)));
    let has_run = does.iter().any(|it| it.km().is_some());
    let is_race_tomorrow = person.race.is_some_and(|it| it.0 == day.plus(1));
    let had_lift = yesterday.iter().any(is_lift);
    when(has_hard && is_race_tomorrow, "hard before the race");
    when(has_run && is_taper(person, day), "shorter before a race");
    when(has_hard && had_hard, "two hard days");
    when(has_hard && had_lift, "no fresh legs");
    let has_lift = does.iter().any(is_lift);
    let since = day.plus(-person.week.lift_rest_days);
    let has_lifted = done.range(since..day).any(|it| it.1.iter().any(is_lift));
    when(has_lift && has_lifted, "two lifts too close");
    when(
        has_lift && does.iter().any(is_long),
        "a lift on the long day",
    );

    let has_trained = |day: Day| done.get(&day).is_some_and(|it| it.iter().any(trains));
    let this_week = (0..day.since(monday)).filter(|it| has_trained(monday.plus(*it)));
    let row = (1_i64..)
        .take_while(|ago| has_trained(day.plus(-ago)))
        .count();
    if does.iter().any(trains) {
        let most = person.week.max_train_days as usize;
        when(this_week.count() >= most, "too many days in the week");
        let is_relaxed = person.who == Who::Relaxed;
        when(row >= if is_relaxed { 3 } else { 6 }, "no day of rest");
        when(is_relaxed && counted > 1, "one workout a day");
    }

    // A week may be 10% or 1.5 km longer than the usual one.
    let km: f64 = does.iter().filter_map(|it| it.km()).sum();
    if km > 0.0 && person.from.is_some_and(|from| from <= monday.plus(-28)) {
        let mut weeks: Vec<f64> = (1..=4)
            .map(|ago| all_km(monday.plus(-7 * ago), monday.plus(6 - 7 * ago)))
            .collect();
        weeks.sort_by(f64::total_cmp);
        let usual = (weeks[1] + weeks[2]) / 2.0;
        let most = usual + f64::max(0.1 * usual, 1.5);
        let week = all_km(monday, day.plus(-1)) + km;
        let has_race = |it: (Day, f64)| it.0 >= monday.plus(-28);
        let is_back = rules.start.max_week_km.is_some();
        when(
            !person.race.is_some_and(has_race) && !is_back && week > most + 1e-6,
            "the week grows too fast",
        );
    }
    against
}

/// Distances go down in the last week before a race, in two before a half and in three before a marathon.
fn is_taper(person: &Person, day: Day) -> bool {
    person.race.is_some_and(|(race, km)| {
        let weeks = 1 + i64::from(km > 15.0) + i64::from(km > 30.0);
        (1..=7 * weeks).contains(&race.since(day))
    })
}

/// What no choice goes past. That a lift is light or spares a spot the app sees to itself.
fn past_any_choice(person: &Person, rules: &DailyRules, day: Day, does: &[Does]) -> Vec<String> {
    let is_allowed = |it: &Does| match it {
        Does::Lift => !rules.by_hand.forbids_lifts,
        it => rules.by_hand.allows(&it.workout(), true),
    };
    let counted = does.iter().filter(|it| it.load() > 0.0).count();
    let mut against = vec![];
    if !does.iter().all(is_allowed) {
        against.push(format!("no choice goes past {:?}", rules.by_hand));
    }
    if rules.is_back_from_emergency && counted > 1 {
        against.push("one workout after an emergency sign".into());
    }
    let to_race = person.race.map_or(0, |it| it.0.since(day));
    let has_long = does.iter().any(|it| matches!(it, Does::Long(_)));
    if has_long && (1..=7).contains(&to_race) {
        against.push("no long run in race week".into());
    }
    against
}

/// The days of a plan that were asked about and how many of them just "fit", and the same after some were
/// left out.
#[derive(Default, Debug)]
struct Count {
    training_days: usize,
    fits: usize,
    fits_again: usize,
}

/// Goes through the plan morning by morning.
fn live(
    person: &Person,
    plan: &BTreeMap<Day, Option<Vec<Does>>>,
    seed: u64,
    wrong: &mut Vec<String>,
) -> (BTreeMap<Day, Option<Word>>, usize) {
    let random = &mut Random(seed ^ 0xabcd);
    let (done, config) = (&person.done, &person.config);
    let input = person.known(random);
    let days: Vec<AskedDay> = plan
        .iter()
        .map(|(day, does)| AskedDay {
            day: *day,
            workouts: match person.race {
                Some((race, km)) if race == *day && person.who == Who::RaceInPlan => {
                    Some(vec![AskedWorkout {
                        kind: AskedKind::Run(RunKind::Race),
                        length: Some(Length::Km(km)),
                        steps: vec![],
                    }])
                }
                _ => does
                    .as_ref()
                    .map(|all| all.iter().map(|it| it.asked()).collect()),
            },
        })
        .collect();
    let week = &person.week;
    let check = WeekCheck {
        input: &input,
        config,
        week,
    };
    let words: BTreeMap<Day, Option<Word>> = check.words(&days).into_iter().collect();

    // What really happens: a day that isn't possible stays free, and one that nobody can read holds anything.
    let mut real: Days = plan
        .iter()
        .map(|(day, does)| {
            let is_out = matches!(words[day], Some(Word::NotPossible(_)));
            let does = match does {
                Some(does) if !is_out => does.clone(),
                Some(_) => vec![],
                None => vec![anything(random)],
            };
            (*day, does)
        })
        .collect();
    let mut fits = 0;
    let is_clear = plan.values().all(Option::is_some) && person.through == person.today;
    let sometimes = Says::Sometimes(random.int(20, 90), random.int(1, 9));
    for says in [Says::Best, Says::Nothing, sometimes] {
        let mut done = done.clone();
        for (day, word) in &words {
            let does = real.entry(*day).or_default().clone();
            let has_training = does.iter().any(|it| it.load() > 0.0);
            // A day that only needs good check-ins fits with them.
            let needs_check_in = *word == Some(Word::FitsBut(vec![Why::CheckIn]));
            let does_fit =
                *word == Some(Word::Fits) || (needs_check_in && says == Says::Best && is_clear);
            // With the best answers it has to be possible at least.
            let is_possible = is_clear && matches!(word, Some(Word::FitsBut(_)));
            if has_training && (does_fit || (is_possible && says == Says::Best)) {
                fits += usize::from(*word == Some(Word::Fits));
                let mut input = person.input(*day, &done, says, random);
                input.planned_km = does.iter().filter_map(|it| it.km()).sum();
                input.planned_load = does.iter().map(|it| it.load()).sum();
                let mut rules = DailyRules::new(&input, config);
                let (km, runs) = week_around(*day, &done, &real);
                let old = person.pain.first().filter(|_| runs <= 2);
                let old = old.map_or(0.0, |_| usual_before(person));
                let share = config.pain.joint_max_share_of_week;
                rules.set_week(km, share * old);
                let against = if does_fit {
                    against(person, &rules, *day, &does, &done)
                } else {
                    past_any_choice(person, &rules, *day, &does)
                };
                if !against.is_empty() {
                    wrong.push(format!(
                        "{:?}, seed {seed}, {says:?}: {day} {does:?}\n  {}\n  plan {real:?}",
                        person.who,
                        against.join("\n  ")
                    ));
                }
            }
            done.insert(*day, does);
        }
    }
    (words, fits / 3)
}

/// How far the calendar week goes in all, and its runs.
fn week_around(day: Day, done: &Days, real: &Days) -> (f64, usize) {
    let monday = monday_of(day);
    let mut all = done.clone();
    all.extend(real.iter().map(|it| (*it.0, it.1.clone())));
    let days = all.range(monday..=monday.plus(6)).flat_map(|it| it.1);
    let runs: Vec<f64> = days.filter_map(|it| it.km()).collect();
    (runs.iter().sum(), runs.len())
}

fn usual_before(person: &Person) -> f64 {
    let opened = person.pain[0].changes(person.today, &person.log(), &person.config)[0].day;
    let log = person.log();
    let before = log.running_before(opened, &person.config.training);
    before.usual_week_km.unwrap_or(0.0)
}

#[test]
fn no_day_fits_that_its_own_morning_forbids() {
    let mut wrong = vec![];
    let mut counts: BTreeMap<Who, Count> = BTreeMap::new();
    for (number, who) in EVERYBODY.into_iter().enumerate() {
        let count = counts.entry(who).or_default();
        for plan in 0..PLANS_EACH {
            let seed = number as u64 * 10_000 + plan;
            let random = &mut Random(seed);
            let person = Person::new(who, random);
            let mut plan = person.plan(random);
            let (words, fits) = live(&person, &plan, seed, &mut wrong);
            let trains = |it: &&Option<Vec<Does>>| it.iter().flatten().any(|it| it.load() > 0.0);
            count.training_days += plan.values().filter(trains).count();
            count.fits += fits;
            // Some days aren't taken, and the plan is asked again as it will really be.
            for (day, does) in &mut plan {
                let is_out = matches!(words[day], Some(Word::NotPossible(_)));
                if does.is_some() && (is_out || random.chance(30)) {
                    *does = Some(vec![]);
                }
            }
            count.fits_again += live(&person, &plan, seed, &mut wrong).1;
        }
    }
    println!("{counts:#?}");
    let shown = wrong.iter().take(6).cloned().collect::<Vec<_>>();
    assert!(
        wrong.is_empty(),
        "{} are wrong:\n{}",
        wrong.len(),
        shown.join("\n")
    );
    // It isn't right just because nothing fits.
    for (who, count) in counts {
        let fits = count.fits + count.fits_again;
        assert!(fits > 5 || who == Who::Ill, "{who:?}: {count:?}");
    }
}
