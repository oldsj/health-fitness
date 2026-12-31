//! Lifts that start at the top and are lowered first, such as a squat or a bench press, from timed positions.
use crate::{Point, Reason, Sample, cadence, minimum, seen, smooth};

/// The bar is moving when it is faster than this, in meters a second.
const MOVING: f64 = 0.05;
/// Less than this is no rep, in meters: taking the bar out of the rack, a step back, a breath.
const LEAST: f64 = 0.12;

/// Down, the turn, and up again to where it began, or nearly.
#[derive(Debug)]
pub struct Rep {
    /// Both ways. Zero is where the bar was before it went down, so heights are negative.
    pub path: Vec<Point>,
    /// Seconds.
    pub down: f64,
    /// Seconds without moving at the bottom. A few hundredths for a bar that turns at once.
    pub pause: f64,
    /// Seconds.
    pub up: f64,
    /// Meters, of the way up.
    pub distance: f64,
    /// Meters a second, of the way up.
    pub average: f64,
    /// The fastest moment of the way up.
    pub peak: Point,
    /// The plate was hidden for a moment.
    pub interrupted: bool,
}

const STILL: Reason =
    "Hold the bar still at the top for a moment before the first rep, with the camera running.";
const RISES: Reason = "The bar went up first. A squat or a bench press goes down first.";
const CUT: Reason = "A rep is incomplete. Film until the bar is back at the top.";
const NONE: Reason = "No rep was found. The bar has to go down and up again.";

/// The next time the bar is clearly lower than it was, and how high it was before.
fn descent(points: &[Point], from: usize) -> Result<Option<(usize, f64)>, Reason> {
    let (mut high, mut low) = (f64::MIN, f64::MAX);
    for (i, p) in points.iter().enumerate().skip(from) {
        high = high.max(p.height);
        low = low.min(p.height);
        if high - p.height >= LEAST {
            return Ok(Some((i, high)));
        }
        if p.height - low >= LEAST {
            return Err(RISES);
        }
    }
    Ok(None)
}

/// Refuse the set if one of its reps can't be measured, so that none is left out without a word.
pub fn measure(samples: &[Sample]) -> Result<Vec<Rep>, Reason> {
    let rate = cadence(&samples.iter().map(|s| s.time).collect::<Vec<_>>())?;
    // Slower than a clean, so speed can be smoothed over a longer time.
    let points = smooth(samples, 0.067)?;
    let mut reps: Vec<Rep> = Vec::new();
    let mut cursor = 0;
    while let Some((lower, high)) = descent(&points, cursor)? {
        // Where it began to go down. What came before, such as the way out of the rack, doesn't count.
        let start = (cursor..lower)
            .rev()
            .find(|&i| points[i].speed > -MOVING && points[i].height > high - LEAST / 2.)
            .ok_or(STILL)?;
        if reps.is_empty() {
            let since = points.partition_point(|p| p.time < points[start].time - 0.25);
            if since == 0 || points[since..start].iter().any(|p| p.speed.abs() > 0.1) {
                return Err(STILL);
            }
        }
        // It has come up once it is well above its lowest point. Until then it may rock at the bottom.
        let mut lowest = lower;
        let rising = (lower..points.len())
            .find(|&i| {
                if points[i].height < points[lowest].height {
                    lowest = i
                }
                points[i].height > points[lowest].height + LEAST / 2.
            })
            .ok_or(CUT)?;
        let low = points[lowest].height;
        let near = |i: &usize| points[*i].height < low + LEAST / 4.;
        let bottom = (lower..=lowest)
            .find(|i| near(i) && points[*i].speed > -MOVING)
            .unwrap_or(lowest);
        let turn = (lowest..rising)
            .rev()
            .find(|i| near(i) && points[*i].speed < MOVING)
            .unwrap_or(lowest);
        // A slow moment halfway is part of the rep. One that ends there, or goes down again, is not a whole one.
        let back = low + 0.9 * (points[start].height - low);
        let mut top = rising;
        let end = (rising..points.len())
            .take_while(|&i| {
                if points[i].height > points[top].height {
                    top = i
                }
                points[i].height > points[top].height - LEAST / 2.
            })
            .find(|&i| points[i].height > back && points[i].speed < MOVING)
            .ok_or(CUT)?;
        // Between two reps the plate may be out of sight for a moment, but not for as long as a rep takes.
        if !reps.is_empty()
            && points[cursor..=start]
                .windows(2)
                .any(|w| w[1].time - w[0].time > 0.5)
        {
            return Err(crate::HIDDEN);
        }
        let interrupted = seen(&points[start.saturating_sub(1)..=end], rate)?;
        let origin = points[start];
        let path: Vec<_> = points[start..=end]
            .iter()
            .map(|p| Point {
                right: p.right - origin.right,
                height: p.height - origin.height,
                ..*p
            })
            .collect();
        let up = points[end].time - points[turn].time;
        let distance = points[end].height - points[turn].height;
        reps.push(Rep {
            down: points[bottom].time - origin.time,
            pause: points[turn].time - points[bottom].time,
            up,
            distance,
            average: distance / up,
            peak: path[turn - start + minimum(&points[turn..=end], |p| -p.speed)],
            path,
            interrupted,
        });
        cursor = end;
    }
    if reps.is_empty() { Err(NONE) } else { Ok(reps) }
}
