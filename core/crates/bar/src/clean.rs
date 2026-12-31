//! Power cleans from timed positions. The origin can be anywhere. Heights in the result are above the floor.
use crate::{HIDDEN, Point, Reason, Sample, Side, cadence, minimum, smooth};

#[derive(Debug)]
pub struct Rep {
    /// From lift-off to the catch. Zero sideways is where the bar left the floor.
    pub path: Vec<Point>,
    pub peak: Point,
    pub average: f64,
    pub top: Point,
    pub catch: Point,
    pub transition: Option<Point>,
    /// The plate was hidden for a moment.
    pub interrupted: bool,
    // Where the bar passes the knees and the hips, as places in the path.
    knees: usize,
    hips: usize,
}

/// How far the bar was toward the lifter at four moments, in meters. Negative is away.
#[derive(Clone, Copy, Debug)]
pub struct Toward {
    /// The closest while the bar rises 12 to 55 cm.
    pub near_knees: f64,
    /// The furthest away from then to the top.
    pub furthest: f64,
    pub top: f64,
    pub catch: f64,
}

impl Rep {
    pub fn toward(&self, side: Side) -> Toward {
        let toward = |p: &Point| match side {
            Side::Left => -p.right,
            Side::Right => p.right,
        };
        let near = self.knees + minimum(&self.path[self.knees..self.hips], |p| -toward(p));
        let top = self.path.partition_point(|p| p.time < self.top.time);
        let far = near + minimum(&self.path[near..=top], toward);
        Toward {
            near_knees: toward(&self.path[near]),
            furthest: toward(&self.path[far]),
            top: toward(&self.top),
            catch: toward(&self.catch),
        }
    }
}

const CUT: Reason =
    "The pull or catch is incomplete. Include a pause on the floor and the whole catch.";

// Require a dip between two pulls. A single ramp has no transition to report.
fn dip(points: &[Point]) -> Option<Point> {
    let mut first = 0.;
    let mut depth = 0.1;
    let mut slow = None;
    for p in points {
        if first - p.speed > depth && p.height - points[0].height >= 0.15 {
            slow = Some(*p);
            depth = first - p.speed;
        }
        first = first.max(p.speed);
    }
    slow
}

// Return the low point and the last sample needed to confirm it.
fn catch(points: &[Point], top: usize, floor: f64) -> Result<(usize, usize), Reason> {
    let mut low = top;
    let mut sank = false;
    for i in top + 1..points.len() {
        let p = points[i];
        if p.height < points[low].height {
            low = i
        }
        let drop = points[top].height - points[low].height;
        if drop > 0.45 || points[low].height - floor < 0.55 || p.time - points[top].time > 1.4 {
            break;
        }
        sank |= p.speed < -0.15;
        if drop < 0.025 {
            continue;
        }
        // The bar settles on the shoulders, maybe for a moment only.
        if sank && p.speed > -0.06 {
            return Ok((low, i));
        }
        // Either stand up, or settle after sinking. Don't follow the later
        // lowering to the hips, even when it has a pause of its own.
        if p.height - points[low].height >= 0.009 {
            return Ok((low, i));
        }
        let since = points.partition_point(|q| q.time < p.time - 0.105);
        if since > top
            && p.time - points[since].time >= 0.08
            && points[since].height - p.height < 0.004
            && p.speed.abs() < 0.09
        {
            return Ok((low, i));
        }
    }
    Err(CUT)
}

// Back up from a clear rise. A displacement threshold alone loses the
// first part of the pull. Estimate the time from rest using h = v*t/2
// for roughly constant acceleration over the first few millimeters.
fn lift_off(points: &[Point], floor: f64) -> Result<usize, Reason> {
    let launch = points
        .iter()
        .rposition(|p| p.height <= floor + 0.003)
        .ok_or(CUT)?;
    let p = points[launch];
    let elapsed = if p.speed > 0.05 {
        (2. * (p.height - floor) / p.speed).clamp(0., 0.1)
    } else {
        0.
    };
    Ok(points[..launch].partition_point(|q| q.time < p.time - elapsed))
}

/// The first 80 ms establish floor height. A missing position preserves its
/// timestamp. Refuse the set if a pull cannot be measured through its catch.
pub fn measure(samples: &[Sample], radius: f64) -> Result<Vec<Rep>, Reason> {
    if !(radius > 0. && radius.is_finite()) {
        return Err("Check the plate diameter.");
    }
    let rate = cadence(&samples.iter().map(|s| s.time).collect::<Vec<_>>())?;
    let points = smooth(samples)?;
    let rest = points.partition_point(|p| p.time < points[0].time + 0.08);
    let floor = points[..rest].iter().map(|p| p.height).sum::<f64>() / rest as f64;
    if points[..rest]
        .iter()
        .any(|p| (p.height - floor).abs() > 0.005)
    {
        return Err(CUT);
    }
    let mut reps = Vec::new();
    let mut cursor = 0;
    while let Some(offset) = points[cursor..]
        .iter()
        .position(|p| p.height > floor + 0.12)
    {
        let raised = cursor + offset;
        let start = cursor + lift_off(&points[cursor..raised], floor)?;
        let mut top = raised;
        for i in raised..points.len() {
            if points[i].height > points[top].height {
                top = i
            }
            if points[i].height < points[top].height - 0.02 {
                break;
            }
        }
        let peak = start + minimum(&points[start..=top], |p| -p.speed);
        if points[top].height - floor < 0.80 || points[peak].speed < 1.0 || peak == start {
            return Err("No full power clean. The pull was too low, slow or cut short.");
        }
        let (end, confirmed) = catch(&points, top, floor)?;
        let from = points[start].time;
        let mut interrupted = false;
        for w in points[start.saturating_sub(1)..=confirmed].windows(2) {
            let dt = w[1].time - w[0].time;
            if dt > 0.045
                || (w[1].height - w[0].height).abs() > 4.5 * dt + 0.005
                || (w[1].right - w[0].right).abs() > 2. * dt + 0.005
            {
                return Err(HIDDEN);
            }
            interrupted |= dt * rate > 1.5;
        }
        let origin = points[start].right;
        let path: Vec<_> = points[start..=end]
            .iter()
            .map(|p| Point {
                height: p.height - floor + radius,
                right: p.right - origin,
                ..*p
            })
            .collect();
        let peak = peak - start;
        let top = top - start;
        let knees = raised - start;
        let hips = path[..=top]
            .iter()
            .position(|p| p.height > radius + 0.55)
            .ok_or(CUT)?;
        if knees >= hips {
            return Err(CUT);
        }
        reps.push(Rep {
            peak: path[peak],
            average: (path[peak].height - radius) / (path[peak].time - from),
            top: path[top],
            catch: path[end - start],
            transition: dip(&path[..peak]),
            path,
            interrupted,
            knees,
            hips,
        });
        // Re-arm only on the floor. A descent, including a hip stop, cannot start a rep.
        cursor = confirmed
            + points[confirmed..]
                .iter()
                .position(|p| p.height <= floor + 0.005)
                .unwrap_or(points.len() - confirmed);
    }
    if reps.is_empty() {
        Err("No lift from the floor was found.")
    } else {
        Ok(reps)
    }
}
