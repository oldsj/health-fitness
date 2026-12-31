//! The path and speed of a barbell, from the frames of a video filmed from the side.
//!
//! It takes one frame at a time and keeps only the edges it found, never the picture, so a long clip at 240 frames a second
//! fits into a phone's memory. Reading the video is the caller's part: AVFoundation on the phone, ffmpeg on a Mac.
//! It logs nothing. What the numbers mean and what they need is in docs/measuring.md.

pub mod clean;
mod clip;
mod plate;
mod track;

pub use clip::{Cleans, Clip, Frame, Layout, Picture, Setup, Side};

/// Why there is no number, in plain words.
pub type Reason = &'static str;

/// Where the middle of the plate was. In seconds and meters, right in the picture and up are positive.
#[derive(Clone, Copy, Debug)]
pub struct Sample {
    pub time: f64,
    pub position: Option<(f64, f64)>,
}

#[derive(Clone, Copy, Debug)]
pub struct Point {
    pub time: f64,
    /// Meters to the right in the picture.
    pub right: f64,
    pub height: f64,
    /// Meters a second, up is positive.
    pub speed: f64,
}

const TIMES: Reason = "Frame times jump or are missing. Use the unedited original.";
const HIDDEN: Reason = "Lost the plate. Check for blur or an obstructed view through the catch.";

/// Frames a second. Check it before dropping frames for a comparison. Use individual timestamps for all calculations,
/// including clips with a coarse time base.
pub fn cadence(times: &[f64]) -> Result<f64, Reason> {
    let mut steps: Vec<_> = times.windows(2).map(|w| w[1] - w[0]).collect();
    if steps.is_empty() || steps.iter().any(|s| !s.is_finite() || *s <= 0.) {
        return Err(TIMES);
    }
    steps.sort_by(f64::total_cmp);
    let dt = steps[steps.len() / 2];
    if dt > 1. / 55. {
        return Err(
            "The frame rate is too low or the video was stretched. Use the high-speed original.",
        );
    }
    // Apple's usual time base counts in 1/600 s, so at 240 frames a second they are 2 or 3 of those apart. A missing
    // frame is at least 2 more than that.
    if steps
        .iter()
        .any(|s| (s - dt).abs() > (dt * 0.2).max(1.01 / 600.))
    {
        return Err(TIMES);
    }
    Ok((times.len() - 1) as f64 / (times[times.len() - 1] - times[0]))
}

/// A centered slope in a fixed time window keeps the smoothing comparable at
/// different rates. Shorter smoothing for positions preserves the turn at the top.
fn smooth(samples: &[Sample]) -> Result<Vec<Point>, Reason> {
    let mut points = Vec::new();
    for s in samples {
        if let Some((x, y)) = s.position {
            if !x.is_finite() || !y.is_finite() {
                return Err(HIDDEN);
            }
            points.push(Point {
                time: s.time,
                right: x,
                height: y,
                speed: 0.,
            });
        }
    }
    if points.len() < 5 {
        return Err(HIDDEN);
    }
    let mut result = Vec::new();
    for p in &points {
        let left = points.partition_point(|q| q.time < p.time - 0.036);
        let right = points.partition_point(|q| q.time <= p.time + 0.036);
        let (mut n, mut t_sum, mut h_sum, mut tt, mut th) = (0., 0., 0., 0., 0.);
        let (mut x, mut y, mut count) = (0., 0., 0.);
        for q in &points[left..right] {
            let t = q.time - p.time;
            let dy = q.height - p.height;
            n += 1.;
            t_sum += t;
            h_sum += dy;
            tt += t * t;
            th += t * dy;
            if t.abs() <= 0.018 {
                x += q.right;
                y += q.height;
                count += 1.;
            }
        }
        let speed = if n < 2. {
            0.
        } else {
            (n * th - t_sum * h_sum) / (n * tt - t_sum * t_sum)
        };
        result.push(Point {
            time: p.time,
            right: x / count,
            height: y / count,
            speed,
        });
    }
    Ok(result)
}

/// The place of the smallest one. 0 if there is none.
fn minimum(points: &[Point], key: impl Fn(&Point) -> f64) -> usize {
    (0..points.len())
        .min_by(|&a, &b| key(&points[a]).total_cmp(&key(&points[b])))
        .unwrap_or(0)
}
