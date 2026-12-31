//! Connected patches seed the circle. Measure its edge again at subpixel
//! precision so a change in light doesn't change the apparent plate size.
use crate::{Layout, Picture};

use std::f64::consts::TAU;

pub type XY = (f64, f64);
pub type Circle = (f64, f64, f64);
pub struct Plate {
    pub circle: Circle,
    pub edge: Vec<XY>,
    pub hue: f32,
    /// Where something round goes on outside this circle, see `around`.
    pub around: u32,
}

fn hue([r, g, b]: [u8; 3]) -> f32 {
    let (r, g, b) = (r as f32, g as f32, b as f32);
    let high = r.max(g).max(b);
    let d = high - r.min(g).min(b);
    if high < 32. || d < 0.38 * high {
        return -1.;
    }
    if high == r {
        let part = (g - b) / d;
        60. * if part < 0. { part + 6. } else { part }
    } else if high == g {
        60. * ((b - r) / d + 2.)
    } else {
        60. * ((r - g) / d + 4.)
    }
}

fn chroma(p: &[u8]) -> f64 {
    f64::from(p[0].max(p[1]).max(p[2]) - p[0].min(p[1]).min(p[2]))
}

pub fn darkness(p: &[u8]) -> f64 {
    // Close enough to how bright it looks, with red and blue in either order.
    255. - (f64::from(p[0]) + 2. * f64::from(p[1]) + f64::from(p[2])) / 4.
}

/// Where the light steps all around, outside a circle: one bit for each 2% of its radius, from 1.04 to 1.68 times. What is
/// behind a plate isn't round, so of the steps on all sides the middle one is about 0.
pub fn around(picture: &Picture, c: Circle) -> u32 {
    let bytes = picture.layout.bytes();
    let light = |angle: f64, r: f64| {
        let (x, y) = (c.0 + r * angle.cos() + 0.5, c.1 + r * angle.sin() + 0.5);
        let within = x >= 0. && y >= 0. && x < picture.width as f64 && y < picture.height as f64;
        within.then(|| {
            let i = y as usize * picture.row + x as usize * bytes;
            darkness(&picture.pixels[i..i + 3])
        })
    };
    let mut bits = 0;
    for out in 4..=(0.68 * c.2) as usize {
        let r = c.2 + out as f64;
        let mut steps: Vec<_> = (0..72)
            .map(|i| f64::from(i) * TAU / 72.)
            .filter_map(|a| Some(light(a, r + 1.5)? - light(a, r - 1.5)?))
            .collect();
        steps.sort_by(f64::total_cmp);
        if steps.len() > 20 && steps[steps.len() / 2].abs() > 3. {
            bits |= 1 << ((out as f64 / c.2 - 0.04) * 50.).clamp(0., 31.) as u32;
        }
    }
    bits
}

pub fn similar(a: f32, b: f32) -> bool {
    b >= 0. && ((a - b).abs() < 28. || (a - b).abs() > 332.)
}

/// The hue of each pixel, without the bytes that fill up a row.
fn hues(picture: &Picture) -> Vec<f32> {
    let bytes = picture.layout.bytes();
    let rows = picture.pixels.chunks_exact(picture.row);
    let rows = rows
        .take(picture.height)
        .map(|r| &r[..picture.width * bytes]);
    match picture.layout {
        Layout::Rgb => rows
            .flat_map(|r| r.as_chunks::<3>().0)
            .map(|p| hue(*p))
            .collect(),
        Layout::Bgra => rows
            .flat_map(|r| r.as_chunks::<4>().0)
            .map(|p| hue([p[2], p[1], p[0]]))
            .collect(),
    }
}

pub fn find(picture: &Picture, color: Option<f32>) -> Vec<Plate> {
    let (w, h) = (picture.width, picture.height);
    let mut mask = hues(picture);
    let mut out = Vec::new();
    let mut stack = Vec::new();
    let mut pixels = Vec::new();
    let mut hues = Vec::new();
    let mut patches = 0.;
    for start in 0..mask.len() {
        let seed = mask[start];
        if seed < 0. || color.is_some_and(|c| !similar(c, seed)) {
            continue;
        }
        // Marks the pixels of this patch. Anything below 0 has no hue, or none that is still to be looked at.
        patches += 1.;
        let mark = -1. - patches;
        mask[start] = mark;
        stack.push(start);
        pixels.clear();
        hues.clear();
        hues.push(seed);
        while let Some(i) = stack.pop() {
            let (x, y) = (i % w, i / w);
            pixels.push((x, y));
            let mut visit = |j: usize| {
                if similar(color.unwrap_or(seed), mask[j]) {
                    hues.push(mask[j]);
                    mask[j] = mark;
                    stack.push(j);
                }
            };
            if x > 0 {
                visit(i - 1)
            }
            if x + 1 < w {
                visit(i + 1)
            }
            if y > 0 {
                visit(i - w)
            }
            if y + 1 < h {
                visit(i + w)
            }
        }
        if pixels.len() < 300 || pixels.len() > w * h / 2 {
            continue;
        }
        let c = circle(&pixels, |x, y| x < w && y < h && mask[y * w + x] == mark);
        if !(15.0..=(w.min(h) as f64 / 2.)).contains(&c.2) {
            continue;
        }
        let edge = edges(picture, c, chroma);
        if edge.len() < 55 {
            continue;
        }
        let circle = fit(&edge, c, None);
        if circle.2.is_finite() && (circle.2 - c.2).abs() < 5. {
            // The first pixel can be a stray one, so take the middle, measured from it around the color wheel.
            let turn = |h: f32| (h - seed + 180.).rem_euclid(360.) - 180.;
            let middle = hues.len() / 2;
            hues.select_nth_unstable_by(middle, |a, b| turn(*a).total_cmp(&turn(*b)));
            let plate = Plate {
                circle,
                edge,
                hue: hues[middle],
                around: around(picture, circle),
            };
            // Something in front can cut a plate in two patches with the same rim. Keep the clearer one.
            let same = out.iter().position(|p: &Plate| {
                let (x, y, r) = p.circle;
                (x - circle.0).hypot(y - circle.1) < 0.2 * r && (circle.2 / r - 1.).abs() < 0.13
            });
            match same {
                Some(i) if out[i].edge.len() < plate.edge.len() => out[i] = plate,
                Some(_) => {}
                None => out.push(plate),
            }
        }
    }
    out
}

// Follow radial lines from the rough center. Use the midpoint of the local
// color contrast across the rim, including a dark plate or a blurred edge.
// `strength` is what the plate has more of than what is around it. It gets three colors, with red first or last.
pub fn edges(picture: &Picture, c: Circle, strength: impl Fn(&[u8]) -> f64) -> Vec<XY> {
    let (w, h) = (picture.width, picture.height);
    let strength = |x: usize, y: usize| {
        let i = y * picture.row + x * picture.layout.bytes();
        strength(&picture.pixels[i..i + 3])
    };
    let mut edge = Vec::new();
    for i in 0..120 {
        let (dy, dx) = (i as f64 * TAU / 120.).sin_cos();
        let mut values = [0.; 15];
        for (k, value) in values.iter_mut().enumerate() {
            let r = c.2 + k as f64 - 7.;
            let (x, y) = (c.0 + dx * r, c.1 + dy * r);
            if x < 0. || y < 0. || x >= w as f64 - 1. || y >= h as f64 - 1. {
                continue;
            }
            let (a, b) = (x as usize, y as usize);
            let line = |j| strength(a, j) * (1. - x.fract()) + strength(a + 1, j) * x.fract();
            *value = line(b) * (1. - y.fract()) + line(b + 1) * y.fract();
        }
        let inside = (values[0] + values[1]) * 0.5;
        let outside = (values[13] + values[14]) * 0.5;
        if inside - outside < 22. {
            continue;
        }
        let mid = (inside + outside) * 0.5;
        if let Some(k) = values.windows(2).position(|v| v[0] >= mid && v[1] < mid) {
            if values[k] - values[k + 1] < (inside - outside) * 0.11 {
                continue;
            }
            let r = c.2 + k as f64 - 7. + (values[k] - mid) / (values[k] - values[k + 1]);
            edge.push((c.0 + r * dx, c.1 + r * dy));
        }
    }
    edge
}

/// Fits a circle to the outer edge of a patch, leaving out what doesn't lie on it. `inside` says whether a pixel belongs to
/// the patch.
fn circle(pixels: &[(usize, usize)], inside: impl Fn(usize, usize) -> bool) -> Circle {
    let n = pixels.len() as f64;
    let mx = pixels.iter().map(|p| p.0).sum::<usize>() as f64 / n;
    let my = pixels.iter().map(|p| p.1).sum::<usize>() as f64 / n;
    const RAYS: usize = 90;
    let mut far = [(0.0f64, 0.0f64, 0.0f64); RAYS];
    for &(u, v) in pixels {
        let (x, y) = (u as f64, v as f64);
        let (dx, dy) = (x - mx, y - my);
        // An angle takes long to work out, and only the rim counts. If the patch goes on from here both sideways and up or
        // down, one of those two is on the same ray and further out. Closer than 21 pixels both can be on other rays.
        let next = |at: usize, d: f64| if d < 0. { at.wrapping_sub(1) } else { at + 1 };
        if dx * dx + dy * dy > 441. && inside(next(u, dx), v) && inside(u, next(v, dy)) {
            continue;
        }
        let a = dy.atan2(dx).rem_euclid(TAU);
        let k = ((a / TAU * RAYS as f64) as usize).min(RAYS - 1);
        let d = dx.hypot(dy);
        if d > far[k].0 {
            far[k] = (d, x, y);
        }
    }
    let edge: Vec<(f64, f64)> = far
        .iter()
        .filter(|f| f.0 > 0.0)
        .map(|f| (f.1, f.2))
        .collect();
    // Try circles through three points far apart, keep the one most of the edge agrees with.
    let mut best = (0usize, (mx, my, (n / std::f64::consts::PI).sqrt()));
    let m = edge.len();
    if m >= 12 {
        for s in (0..m).step_by(4) {
            for (p, q) in [(m / 3, 2 * m / 3), (m / 5, m / 2), (m / 4, 3 * m / 5)] {
                if let Some(c) = through(edge[s], edge[(s + p) % m], edge[(s + q) % m]) {
                    let hits = edge.iter().filter(|e| off(**e, c).abs() < 1.5).count();
                    if hits > best.0 {
                        best = (hits, c);
                    }
                }
            }
        }
    }
    best.1
}

/// Refit once the scale is known, holding the physical radius fixed.
/// Discard outliers progressively so a washed-out arc does not drag the center.
pub fn fit(edge: &[XY], mut c: Circle, radius: Option<f64>) -> Circle {
    if let Some(r) = radius {
        c.2 = r
    }
    for tolerance in [0.10, 0.06, 0.04, 0.03, 0.025] {
        let near: Vec<_> = edge
            .iter()
            .copied()
            .filter(|p| off(*p, c).abs() < (tolerance * c.2).max(1.))
            .collect();
        if near.len() < 30 {
            break;
        }
        c = least_squares(&near, c, radius.is_some());
    }
    c
}
pub fn off(e: (f64, f64), c: (f64, f64, f64)) -> f64 {
    let (x, y) = (e.0 - c.0, e.1 - c.1);
    (x * x + y * y).sqrt() - c.2
}

fn through(a: (f64, f64), b: (f64, f64), c: (f64, f64)) -> Option<(f64, f64, f64)> {
    let d = 2.0 * (a.0 * (b.1 - c.1) + b.0 * (c.1 - a.1) + c.0 * (a.1 - b.1));
    if d.abs() < 1e-6 {
        return None;
    }
    let s = |p: (f64, f64)| p.0 * p.0 + p.1 * p.1;
    let x = (s(a) * (b.1 - c.1) + s(b) * (c.1 - a.1) + s(c) * (a.1 - b.1)) / d;
    let y = (s(a) * (c.0 - b.0) + s(b) * (a.0 - c.0) + s(c) * (b.0 - a.0)) / d;
    Some((x, y, (a.0 - x).hypot(a.1 - y)))
}

/// One Gauss-Newton step for center and radius.
fn least_squares(e: &[XY], c: Circle, fixed: bool) -> (f64, f64, f64) {
    let mut m = [[0.0f64; 4]; 3];
    for p in e {
        let d = (p.0 - c.0).hypot(p.1 - c.1).max(1e-9);
        let j = [-(p.0 - c.0) / d, -(p.1 - c.1) / d, -1.0];
        let r = d - c.2;
        for a in 0..3 {
            for b in 0..3 {
                m[a][b] += j[a] * j[b]
            }
            m[a][3] -= j[a] * r;
        }
    }
    if fixed {
        m[2] = [0., 0., 1., 0.];
    }
    for i in 0..3 {
        if m[i][i].abs() < 1e-9 {
            return c;
        }
        for k in 0..3 {
            if k != i {
                let f = m[k][i] / m[i][i];
                for l in 0..4 {
                    m[k][l] -= f * m[i][l]
                }
            }
        }
    }
    (
        c.0 + m[0][3] / m[0][0],
        c.1 + m[1][3] / m[1][1],
        c.2 + m[2][3] / m[2][2],
    )
}
