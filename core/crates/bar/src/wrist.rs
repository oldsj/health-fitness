//! Reps and bar speed from the motion of a watch on the wrist that holds the bar.
//!
//! Acceleration adds up to speed, and small errors add up with it. So the math only trusts what lies between two short
//! stops: there the speed is zero, and a rep that begins and ends in the same place brings the height back to zero too.
//! What the numbers mean, and how far off they were with invented signals, is in docs/measuring.md.
use crate::Reason;

/// Meters a second, each second.
const G: f64 = 9.80665;
/// The bar is moving when it is faster than this, in meters a second. The same as for the camera.
const MOVING: f64 = 0.05;
/// The shortest stop, in seconds.
const STOP: f64 = 0.25;
/// The longest time between two samples, in seconds.
const GAP: f64 = 0.05;
/// Seconds: the longest rep, and the longest stretch of reps without a stop that is looked at.
const LONGEST: f64 = 14.;
const WITHOUT_STOP: f64 = 25.;
/// How far the wrist may turn against gravity: about 40 degrees, as a cosine. More is an arm that does something else.
const TURNED: f64 = 0.766;
/// Reps of one set are about as far as each other.
const ALIKE: std::ops::RangeInclusive<f64> = 0.65..=1.45;
/// Samples that are taken. A file holds two minutes before the end of a set, so this is plenty.
const MOST: usize = 60_000;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Lift {
    Squat,
    BenchPress,
    Deadlift,
}

impl Lift {
    /// How far the bar can move in a rep, in meters.
    fn range(self) -> (f64, f64) {
        match self {
            Self::Squat => (0.25, 1.),
            Self::BenchPress => (0.15, 0.7),
            Self::Deadlift => (0.25, 1.),
        }
    }

    /// 1 if the way up comes last.
    fn sign(self) -> f64 {
        if self == Self::Deadlift { -1. } else { 1. }
    }

    /// How much more may be missing between two stops. A bar that hits the floor does it too fast for 100 samples a second.
    fn slack(self) -> f64 {
        if self == Self::Deadlift { 2.5 } else { 1. }
    }
}

#[derive(Clone, Copy, Debug)]
pub struct Rep {
    /// Seconds since the first sample: where the way up begins.
    pub time: f64,
    /// Seconds on the way up.
    pub up: f64,
    /// Meters, of the way up.
    pub distance: f64,
    /// Meters a second, of the way up.
    pub average: f64,
    /// Meters a second, at the fastest moment of the way up.
    pub peak: f64,
}

/// Always rough, until a test with real lifts says otherwise.
#[derive(Debug)]
pub struct Set {
    /// At least two, in order.
    pub reps: Vec<Rep>,
    /// How much slower the last rep was than the fastest, from 0 to 1.
    pub slowdown: f64,
    /// Why it is rough, in plain words for the user. At least one.
    pub remarks: Vec<String>,
}

const DAMAGED: Reason = "The watch's recording of this set is damaged.";
const NEWER: Reason = "This recording comes from a newer version of the app.";
const EMPTY: Reason = "The watch recorded too little of this set.";
const MISSING: Reason = "Part of the watch's recording of this set is missing.";
const NO_STOPS: Reason = "No short stop between the reps. The watch needs one to measure speed.";
const NONE: Reason = "The watch saw no clear reps in this set.";
const FAR: Reason = "The distances that the watch measured don't fit this lift.";

struct Motion {
    /// Seconds since the first sample.
    time: Vec<f64>,
    /// Meters a second, each second. Positive is up.
    up: Vec<f64>,
    /// Where down is, seen from the watch. Length 1.
    down: Vec<[f64; 3]>,
}

fn dot(a: [f64; 3], b: [f64; 3]) -> f64 {
    a[0] * b[0] + a[1] * b[1] + a[2] * b[2]
}

/// Version 1 of the file, which docs/measuring.md describes.
fn read(file: &[u8]) -> Result<Motion, Reason> {
    let Some((head, samples)) = file.split_at_checked(16) else {
        return Err(DAMAGED);
    };
    if &head[..3] != b"LMO" {
        return Err(DAMAGED);
    }
    if head[3] != b'1' {
        return Err(if head[3].is_ascii_digit() {
            NEWER
        } else {
            DAMAGED
        });
    }
    let asked = u16::from_le_bytes([head[4], head[5]]);
    if !(50..=200).contains(&asked) || head[6..8] != [0, 0] || !samples.len().is_multiple_of(16) {
        return Err(DAMAGED);
    }
    let count = samples.len() / 16;
    if count > MOST {
        return Err(DAMAGED);
    }
    let mut motion = Motion {
        time: Vec::with_capacity(count),
        up: Vec::with_capacity(count),
        down: Vec::with_capacity(count),
    };
    for s in samples.as_chunks::<16>().0 {
        let time = f64::from(u32::from_le_bytes([s[0], s[1], s[2], s[3]])) / 1e6;
        let three = |at: usize, one: f64| {
            [0, 2, 4].map(|i| f64::from(i16::from_le_bytes([s[at + i], s[at + i + 1]])) / one)
        };
        let (moved, gravity) = (three(4, 2048.), three(10, 16384.));
        let long = dot(gravity, gravity).sqrt();
        let in_order = motion.time.last().map_or(time == 0., |&t| time > t);
        if !in_order || !(0.9..=1.1).contains(&long) {
            return Err(DAMAGED);
        }
        let down = gravity.map(|g| g / long);
        motion.time.push(time);
        // Apple's sensor reads 1 g downward at rest and nothing in free fall. So what it calls acceleration points
        // against the real one, and along gravity is up.
        motion.up.push(dot(moved, down) * G);
        motion.down.push(down);
    }
    if motion.time.last().is_none_or(|&t| t < 3.) {
        return Err(EMPTY);
    }
    Ok(motion)
}

fn median(mut values: Vec<f64>) -> f64 {
    values.sort_by(f64::total_cmp);
    values.get(values.len() / 2).copied().unwrap_or(0.)
}

/// A moment in which the wrist may be at rest. A bar that moves evenly looks the same, so most of the work is to tell them
/// apart, which only works by what lies between two of them.
struct Stop {
    /// Places in the samples to measure from and to: a little inside the stop, or its middle if it is short.
    first: usize,
    last: usize,
    /// What the sensor reads at rest in this position, which is never quite zero.
    zero: f64,
}

fn stops(motion: &Motion) -> Vec<Stop> {
    let (time, count) = (&motion.time, motion.time.len());
    let calm: Vec<f64> = (0..count)
        .map(|i| {
            let near = &motion.up[i.saturating_sub(2)..(i + 3).min(count)];
            near.iter().sum::<f64>() / near.len() as f64
        })
        .collect();
    // Short windows in which hardly anything changes: first sample, last sample and the average.
    let mut steady: Vec<(usize, usize, f64)> = Vec::new();
    let mut from = 0;
    while from < count {
        let to = time.partition_point(|&t| t < time[from] + STOP);
        if to >= count {
            break;
        }
        let whole = time[from..=to].windows(2).all(|w| w[1] - w[0] <= GAP);
        let (low, high) = calm[from..=to]
            .iter()
            .fold((f64::MAX, f64::MIN), |(l, h), &a| (l.min(a), h.max(a)));
        let average = calm[from..=to].iter().sum::<f64>() / (to - from + 1) as f64;
        if whole && high - low < 0.5 && average.abs() < 0.6 {
            steady.push((from, to, average));
        }
        from += 3;
    }
    let mut stops: Vec<(usize, usize, f64)> = Vec::new();
    for &(from, to, average) in &steady {
        // The sensor's error depends on how the watch is held and wanders, so only look at moments close by in the same
        // position.
        let held = motion.down[from];
        let zero = median(
            steady
                .iter()
                .filter(|w| {
                    (time[w.0] - time[from]).abs() < 10. && dot(motion.down[w.0], held) > 0.9
                })
                .map(|w| w.2)
                .collect(),
        );
        if (average - zero).abs() > 0.25 {
            continue;
        }
        match stops.last_mut() {
            Some(last) if from <= last.1 => last.1 = to,
            _ => stops.push((from, to, zero)),
        }
    }
    stops
        .into_iter()
        .map(|(from, to, zero)| {
            let inside = ((time[to] - time[from]) / 2.).min(0.15);
            Stop {
                first: time.partition_point(|&t| t < time[from] + inside),
                last: time.partition_point(|&t| t < time[to] - inside),
                zero,
            }
        })
        .collect()
}

/// Speed and height between two stops, one for each sample.
struct Curve {
    from: usize,
    speed: Vec<f64>,
    height: Vec<f64>,
    /// What was left at the second stop, where both should be zero: meters a second, and meters.
    speed_left: f64,
    height_left: f64,
}

/// Adds up between two stops. `returns`: the bar ends where it began.
fn add_up(motion: &Motion, a: &Stop, b: &Stop, returns: bool) -> Option<Curve> {
    let (from, to) = (a.last, b.first);
    if to <= from + 2 {
        return None;
    }
    let time = &motion.time[from..=to];
    if time.windows(2).any(|w| w[1] - w[0] > GAP) {
        return None;
    }
    let held = motion.down[from];
    if motion.down[from..=to]
        .iter()
        .any(|&d| dot(d, held) < TURNED)
    {
        return None;
    }
    let zero = (a.zero + b.zero) / 2.;
    let long = time[time.len() - 1] - time[0];
    let add = |rates: &[f64]| {
        let mut sum = 0.;
        let mut all = vec![0.];
        for (r, t) in rates.windows(2).zip(time.windows(2)) {
            sum += (r[0] + r[1]) / 2. * (t[1] - t[0]);
            all.push(sum);
        }
        all
    };
    let rates: Vec<f64> = motion.up[from..=to].iter().map(|a| a - zero).collect();
    let mut speed = add(&rates);
    let speed_left = speed[speed.len() - 1];
    for (v, t) in speed.iter_mut().zip(time) {
        *v -= speed_left * (t - time[0]) / long;
    }
    let mut height = add(&speed);
    let height_left = height[height.len() - 1];
    if returns {
        // The one parabola that is zero at both stops and takes away the height that is left.
        for (v, t) in speed.iter_mut().zip(time) {
            let part = (t - time[0]) / long;
            *v -= 6. * height_left / long * part * (1. - part);
        }
        height = add(&speed);
    }
    Some(Curve {
        from,
        speed,
        height,
        speed_left,
        height_left,
    })
}

/// What lies between two stops.
enum Between {
    /// Standing there, breathing.
    Rest,
    Rep(Rep),
    /// The way up of a deadlift, which was then let go.
    Last(Rep),
    /// More than one, without a stop.
    Several,
}

/// The way up between two places of a curve: from where it is faster than `MOVING` until it isn't anymore.
fn way_up(motion: &Motion, curve: &Curve, low: usize, high: usize) -> Option<Rep> {
    let slow = |i: &usize| curve.speed[*i] < MOVING;
    let fastest = (low..=high).max_by(|&a, &b| curve.speed[a].total_cmp(&curve.speed[b]))?;
    // A slow moment halfway is part of the rep, so look from the ends and not from the middle.
    let near = 0.1 * (curve.height[high] - curve.height[low]);
    let start = (low..fastest)
        .rev()
        .find(|i| slow(i) && curve.height[*i] < curve.height[low] + near)?;
    let end = (fastest..=high).find(|i| slow(i) && curve.height[*i] > curve.height[high] - near)?;
    let time = motion.time[curve.from + start];
    let up = motion.time[curve.from + end] - time;
    let distance = curve.height[end] - curve.height[start];
    let peak = curve.speed[fastest];
    ((0.25..9.).contains(&up) && peak < 3.).then_some(Rep {
        time,
        up,
        distance,
        average: distance / up,
        peak,
    })
}

/// What lies between two stops, and how badly it fits, from 0 to 1.
fn between(
    motion: &Motion,
    stops: &[Stop],
    (a, b): (usize, usize),
    lift: Lift,
    range: (f64, f64),
) -> Option<(Between, f64)> {
    let long = motion.time[stops[b].first] - motion.time[stops[a].last];
    let curve = add_up(motion, &stops[a], &stops[b], true)?;
    let most_speed = lift.slack() * (0.1 + 0.09 * long);
    let most_height = lift.slack() * 0.06 * long;
    let misfit = (curve.speed_left.abs() / most_speed).max(curve.height_left.abs() / most_height);
    // From here on as if each lift were lowered first.
    let height: Vec<f64> = curve.height.iter().map(|h| h * lift.sign()).collect();
    let place = |sign: f64| {
        (0..height.len())
            .max_by(|&i, &j| (sign * height[i]).total_cmp(&(sign * height[j])))
            .unwrap_or(0)
    };
    let (turn, highest) = (place(-1.), place(1.));
    let far = -height[turn];
    if misfit <= 1. {
        if far.max(height[highest]) < 0.1 {
            return (long < 8.).then_some((Between::Rest, misfit));
        }
        if (range.0..=range.1).contains(&far) && height[highest] < 0.25 * far {
            // How often it goes past the middle, with some room, so that a slow moment isn't a turn.
            let (mut below, mut times) = (false, 0);
            for h in &height {
                if !below && *h < -0.65 * far {
                    below = true;
                    times += 1;
                } else if below && *h > -0.35 * far {
                    below = false;
                }
            }
            if times > 1 {
                return Some((Between::Several, misfit));
            }
            if long <= LONGEST {
                let last = height.len() - 1;
                let rep = if lift == Lift::Deadlift {
                    // Up to the stop at the top, if there is one: the landing would spoil it. A bar that is lowered
                    // evenly looks like a stop too, but it isn't at rest and is already lower.
                    let top = stops[a + 1..b].iter().find(|s| {
                        let at = s.first - curve.from;
                        height[at] < -0.9 * far && curve.speed[at].abs() < 0.12
                    });
                    top.and_then(|top| to_the_top(motion, &stops[a], top, range))
                        .map(|(rep, _)| rep)
                        .or_else(|| way_up(motion, &curve, 0, turn))
                } else {
                    way_up(motion, &curve, turn, last)
                };
                return rep.map(|rep| (Between::Rep(rep), misfit));
            }
        }
    }
    if lift == Lift::Deadlift && long < LONGEST / 2. {
        return to_the_top(motion, &stops[a], &stops[b], range)
            .map(|(rep, misfit)| (Between::Last(rep), misfit));
    }
    None
}

/// From the floor to a stop at the top.
fn to_the_top(motion: &Motion, a: &Stop, b: &Stop, range: (f64, f64)) -> Option<(Rep, f64)> {
    let curve = add_up(motion, a, b, false)?;
    let long = motion.time[b.first] - motion.time[a.last];
    let misfit = curve.speed_left.abs() / (0.1 + 0.09 * long);
    let last = curve.height.len() - 1;
    let far = curve.height[last];
    let straight = curve
        .height
        .iter()
        .all(|h| (-0.1 * far..=1.1 * far).contains(h));
    if misfit > 1. || !straight || !(range.0..=range.1).contains(&far) {
        return None;
    }
    way_up(motion, &curve, 0, last).map(|rep| (rep, misfit))
}

/// The best row of stops, with what lies between them.
struct Row {
    reps: Vec<Rep>,
    /// Reps without a stop, before, between or after the others.
    skipped: bool,
    /// Reps without a stop anywhere.
    several: bool,
}

fn best_row(motion: &Motion, stops: &[Stop], lift: Lift, range: (f64, f64)) -> Row {
    // For each stop: how good the best row is that ends there, and the link that leads to it.
    let mut best: Vec<(f64, Option<(usize, Between)>)> = Vec::new();
    let mut several = false;
    for b in 0..stops.len() {
        let mut top: (f64, Option<(usize, Between)>) = (0., None);
        for a in (0..b).rev() {
            let long = motion.time[stops[b].first] - motion.time[stops[a].last];
            if long > WITHOUT_STOP {
                break;
            }
            // Nothing follows a bar that was let go.
            if matches!(best[a].1, Some((_, Between::Last(_)))) {
                continue;
            }
            let Some((what, misfit)) = between(motion, stops, (a, b), lift, range) else {
                continue;
            };
            let worth = match what {
                Between::Rest => -0.05 - 0.02 * long,
                Between::Rep(_) => 1. - 0.5 * misfit,
                Between::Last(_) => 0.7 - 0.5 * misfit,
                Between::Several => {
                    several = true;
                    0.3 - 0.3 * misfit
                }
            };
            if best[a].0 + worth > top.0 {
                top = (best[a].0 + worth, Some((a, what)));
            }
        }
        best.push(top);
    }
    // Of two that are as good, the later one: the set was logged at the end.
    let mut at = (0..best.len())
        .max_by(|&a, &b| best[a].0.total_cmp(&best[b].0))
        .unwrap_or(0);
    let (mut reps, mut skipped, mut let_go) = (Vec::new(), false, false);
    while let Some((before, what)) = best.get_mut(at).and_then(|b| b.1.take()) {
        match what {
            Between::Rest => {}
            Between::Rep(rep) => reps.push(rep),
            Between::Last(rep) => {
                let_go = true;
                reps.push(rep);
            }
            Between::Several => skipped = true,
        }
        at = before;
    }
    reps.reverse();
    // One whole rep and half of another is too little to tell a set from picking something up.
    if let_go && reps.len() == 2 {
        reps.pop();
    }
    Row {
        reps,
        skipped,
        several,
    }
}

/// The reps of a set and their speed. `logged`: how many the user logged. It changes nothing but a remark.
pub fn measure(file: &[u8], lift: Lift, logged: Option<u32>) -> Result<Set, Reason> {
    let motion = read(file)?;
    let stops = stops(&motion);
    let gap = motion
        .time
        .windows(2)
        .rev()
        .find(|w| w[1] - w[0] > GAP)
        .map(|w| w[1]);
    let row = best_row(&motion, &stops, lift, lift.range());
    let mut reps = row.reps;
    if reps.len() < 2 {
        return Err(if gap.is_some() {
            MISSING
        } else if row.several {
            NO_STOPS
        } else if best_row(&motion, &stops, lift, (0.1, 2.)).reps.len() > 2 {
            FAR
        } else {
            NONE
        });
    }
    // Something like a rep right before or after the set, such as the way out of the rack.
    let usual = median(reps.iter().map(|r| r.distance).collect());
    let alike = |r: &Rep| ALIKE.contains(&(r.distance / usual));
    while reps.last().is_some_and(|r| !alike(r)) {
        reps.pop();
    }
    let before = reps.iter().take_while(|r| !alike(r)).count();
    reps.drain(..before);
    if reps.len() < 2 || !reps.iter().all(alike) {
        return Err(FAR);
    }
    // What is missing shortly before the first rep, or later, may have been one.
    if gap.is_some_and(|t| t > reps[0].time - 15.) {
        return Err(MISSING);
    }
    if row.skipped {
        return Err(NO_STOPS);
    }
    let fastest = reps.iter().map(|r| r.average).fold(0., f64::max);
    let mut remarks =
        vec!["Measured at your wrist, and not yet checked against a camera.".to_owned()];
    if let Some(logged) = logged.filter(|&n| n as usize != reps.len()) {
        remarks.push(format!(
            "The watch counted {} reps, and you logged {logged}.",
            reps.len()
        ));
    }
    Ok(Set {
        slowdown: 1. - reps[reps.len() - 1].average / fastest,
        reps,
        remarks,
    })
}
