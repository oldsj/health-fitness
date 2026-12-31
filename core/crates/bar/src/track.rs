//! Associate like-colored circles before selecting the moving one. Undo
//! camera roll and perspective on the edge, then fit in the plane of the bar.
use crate::{
    Frame, Reason, Sample,
    plate::{self, Circle, Plate, XY},
};

/// Which frame, and the plate in it.
pub type Track<'a> = Vec<(usize, &'a Plate)>;

fn motion(track: &Track) -> f64 {
    let start = track[0].1.circle;
    track
        .iter()
        .map(|(_, p)| (p.circle.0 - start.0).hypot(p.circle.1 - start.1) / start.2)
        .fold(0., f64::max)
}

const NONE: Reason = "No plate with a clear round edge. Check the light, framing or color.";
const STAYS: Reason = "No clear lift. Keep the moving plate visible.";
const RING: Reason =
    "Only a ring on the plate stands out, not its rim. Change the light or what is behind it.";

/// Whether this is only a ring on a plate whose own rim is harder to see. Its size would be wrong, and every number with
/// it. In one frame what is behind can look round too, so it takes most of the places that it went to.
fn ring(track: &Track) -> bool {
    let mut places: Vec<&Plate> = vec![track[0].1];
    for (_, p) in track {
        let last = places[places.len() - 1].circle;
        if (p.circle.0 - last.0).hypot(p.circle.1 - last.1) > 0.2 * last.2 {
            places.push(p);
        }
    }
    (0..32).any(|i| {
        let near = (0b111u64 << i >> 1) as u32;
        places.iter().filter(|p| p.around & near != 0).count() * 2 > places.len()
    })
}

fn moving<'a>(
    frames: &[&'a Frame],
    plates: impl Fn(&'a Frame) -> &'a [Plate],
) -> Result<Track<'a>, Reason> {
    let mut tracks: Vec<Track> = vec![];
    for (i, f) in frames.iter().enumerate() {
        for p in plates(f) {
            let (x, y, r) = p.circle;
            let best = tracks
                .iter_mut()
                .filter_map(|track| {
                    let &(prev, last) = track.last()?;
                    let dt = f.time - frames[prev].time;
                    if prev == i || !plate::similar(last.hue, p.hue) {
                        return None;
                    }
                    let (u, v, s) = last.circle;
                    let distance = (x - u).hypot(y - v) / s;
                    // Someone walked past a plate that lies still: it is where it was, however long that took.
                    if dt > 0.25 {
                        return (distance < 0.05 && (r / s - 1.).abs() < 0.03)
                            .then_some((track, distance));
                    }
                    (distance < 0.10 + dt * 24. && (r / s - 1.).abs() < 0.13)
                        .then_some((track, distance))
                })
                .min_by(|a, b| a.1.total_cmp(&b.1));
            match best {
                Some((track, _)) => track.push((i, p)),
                None => tracks.push(vec![(i, p)]),
            }
        }
    }
    if tracks.is_empty() {
        return Err(NONE);
    }
    // A shape that shows up for a moment, as when somebody walks past, is no plate. Nor are specks that come and go.
    let lasts = |t: &Track| {
        let (first, last) = (t[0].0, t[t.len() - 1].0);
        frames[last].time - frames[first].time > 0.5 && t.len() * 2 > last - first
    };
    // Something much smaller than the largest moving circle isn't its double.
    let largest = tracks
        .iter()
        .filter(|t| motion(t) > 1. && lasts(t))
        .map(|t| t[0].1.circle.2)
        .fold(0., f64::max);
    let mut candidates = tracks
        .iter()
        .filter(|t| motion(t) > 1. && lasts(t) && t[0].1.circle.2 > 0.5 * largest);
    let Some(active) = candidates.next() else {
        return Err(STAYS);
    };
    if candidates.next().is_some() {
        return Err(
            "More than one moving track or a lost plate. Check the color and keep the plate visible.",
        );
    }
    if tracks
        .iter()
        .any(|t| t.len() > frames.len() / 2 && motion(t) > 0.06 && motion(t) <= 1.)
    {
        return Err("Another plate moved. Check that the camera stayed still.");
    }
    if ring(active) {
        return Err(RING);
    }
    Ok(active.clone())
}

pub struct Camera {
    pub center: XY,
    /// In degrees, and with it how the frame has to be turned.
    pub lean: f64,
    pub tilt: Option<f64>,
    pub radius: f64,
}

struct Rim {
    center: XY,
    radius: f64,
    edge: Vec<XY>,
}

impl Rim {
    fn level(p: &Plate, cam: &Camera) -> Self {
        let (s, c) = cam.lean.to_radians().sin_cos();
        let rotate = |(u, v): XY| {
            let (x, y) = (u - cam.center.0, cam.center.1 - v);
            (c * x - s * y, s * x + c * y)
        };
        Self {
            center: rotate((p.circle.0, p.circle.1)),
            radius: p.circle.2,
            edge: p.edge.iter().copied().map(rotate).collect(),
        }
    }

    fn rectified(&self, b: f64, cos: f64) -> (Circle, Vec<XY>) {
        let project = |(x, y): XY| (x / (1. + b * y), y / (1. + b * y) / cos);
        let (x, y) = project(self.center);
        let edge: Vec<_> = self.edge.iter().copied().map(project).collect();
        let c = plate::fit(&edge, (x, y, self.radius / (1. + b * self.center.1)), None);
        (c, edge)
    }
}

// In pinhole projection the horizontal scale at image height y is
// s(y) = s(0) - y sin(tilt)/distance. With no focal length, estimate tilt
// at the middle of the prescribed distance range. A supplied tilt fixes
// foreshortening, while the observed radius still determines the slope.
fn calibrate(rims: &[Rim], cam: &Camera) -> Result<(f64, f64, f64), Reason> {
    let mut b = 0.;
    let mut tilt = cam.tilt.unwrap_or(0.).to_radians();
    // How the radius changes with the height, and the middle radius.
    let sizes = |b: f64, tilt: f64| {
        let mut radii = Vec::new();
        for r in rims.iter().step_by((rims.len() / 180).max(1)) {
            let (c, _) = r.rectified(b, tilt.cos());
            radii.push((r.center.1, c.2));
        }
        let n = radii.len() as f64;
        let y = radii.iter().map(|p| p.0).sum::<f64>() / n;
        let mean = radii.iter().map(|p| p.1).sum::<f64>() / n;
        let variance = radii.iter().map(|p| (p.0 - y).powi(2)).sum::<f64>() / n;
        if variance < 1. || !mean.is_finite() || mean < 15. {
            return Err("The plate is too small or barely moved.");
        }
        let slope = radii.iter().map(|p| (p.0 - y) * (p.1 - mean)).sum::<f64>() / (n * variance);
        Ok((slope, mean))
    };
    for _ in 0..4 {
        let (slope, mean) = sizes(b, tilt)?;
        // A circle fit averages the horizontal and vertical scales. The
        // latter changes twice as fast with height under perspective.
        b += slope / (1.5 * mean);
        let sin = -b * mean * 3.5 / cam.radius;
        if !sin.is_finite() || sin.abs() > 0.36 {
            return Err("Plate size changed too much. Keep the camera level and still.");
        }
        if cam.tilt.is_none() {
            tilt = sin.asin()
        }
    }
    let (_, mean) = sizes(b, tilt)?;
    Ok((b, tilt, mean))
}

/// Where the bar was, the camera's tilt, and the plate that it was read from.
pub fn positions<'a>(
    frames: &[&'a Frame],
    cam: &Camera,
) -> Result<(Vec<Sample>, f64, Track<'a>), Reason> {
    // A color is the surest sign, so a dark plate only counts if nothing with a color moved.
    let active = match moving(frames, |f| &f.plates) {
        Err(why) if [NONE, STAYS, RING].contains(&why) => {
            moving(frames, |f| &f.dark).map_err(|dark| if dark == NONE { why } else { dark })?
        }
        found => found?,
    };
    let rims: Vec<_> = active.iter().map(|(_, p)| Rim::level(p, cam)).collect();
    let (b, tilt, radius) = calibrate(&rims, cam)?;
    let scale = cam.radius / radius;
    let mut samples: Vec<_> = frames
        .iter()
        .map(|f| Sample {
            time: f.time,
            position: None,
        })
        .collect();
    let floor = rims[0].center.1;
    let mut narrow = 0;
    let mut clear = 0;
    for ((i, _), rim) in active.iter().zip(rims) {
        let (free, edge) = rim.rectified(b, tilt.cos());
        let c = plate::fit(&edge, free, Some(radius));
        let mut hits = 0;
        let mut extent = [f64::NEG_INFINITY; 4];
        for &p in &edge {
            let error = plate::off(p, c);
            if error.abs() < 0.12 * radius {
                for (bound, x) in extent.iter_mut().zip([p.0, -p.0, p.1, -p.1]) {
                    *bound = bound.max(x);
                }
            }
            if error.abs() < (0.03 * radius).max(1.5) {
                hits += 1;
            }
        }
        // Check the rim on the floor. A washed-out top shortens the
        // visible vertical span even in a perfectly square view.
        if edge.len() >= 110 && (rim.center.1 - floor).abs() < radius {
            clear += 1;
            if (extent[0] + extent[1]) < 0.969 * (extent[2] + extent[3]) {
                narrow += 1;
            }
        }
        if hits < 55 || (free.2 / radius - 1.).abs() > 0.04 {
            continue;
        }
        samples[*i].position = Some((c.0 * scale, c.1 * scale));
    }
    if clear >= 4 && narrow * 2 > clear {
        return Err("The plate looks narrow. Film square to its side.");
    }
    Ok((samples, tilt.to_degrees(), active))
}
