//! Finds dark plates by their round edge, for black ones and for any with strong light behind them. Color can't show
//! those. The edge of something dark points to its middle, so many of its points together give the place.
use crate::{
    Picture,
    plate::{self, Circle, Plate},
};
use std::f64::consts::TAU;

/// It votes in a picture this much smaller, which is fast and leaves out what is fine.
const SMALL: usize = 4;
/// Radius in the small picture: 28 to 160 pixels in the frame.
const NEAR: usize = 7;
const FAR: usize = 40;
/// Places to look at in a frame.
const PLACES: usize = 6;

fn darkness(p: &[u8]) -> f64 {
    // Close enough to how bright it looks, with red and blue in either order.
    255. - (f64::from(p[0]) + 2. * f64::from(p[1]) + f64::from(p[2])) / 4.
}

/// A point on an edge, and the way to the brighter side.
struct Rim {
    x: f64,
    y: f64,
    dx: f64,
    dy: f64,
}

fn rims(picture: &Picture) -> (usize, usize, Vec<Rim>) {
    let (w, h) = (picture.width / SMALL, picture.height / SMALL);
    let bytes = picture.layout.bytes();
    let mut small = vec![0u32; w * h];
    for (y, row) in picture
        .pixels
        .chunks(picture.row)
        .take(h * SMALL)
        .enumerate()
    {
        let line = &mut small[y / SMALL * w..][..w];
        for (sum, block) in line.iter_mut().zip(row.chunks_exact(bytes * SMALL)) {
            for p in block.chunks_exact(bytes) {
                *sum += u32::from(p[0]) + 2 * u32::from(p[1]) + u32::from(p[2]);
            }
        }
    }
    let light = |i: usize| f64::from(small[i]) / (4 * SMALL * SMALL) as f64;
    let mut out = Vec::new();
    for y in 1..h.max(2) - 1 {
        for x in 1..w.max(2) - 1 {
            let i = y * w + x;
            let dx = light(i + 1) - light(i - 1);
            let dy = light(i + w) - light(i - w);
            let steep = (dx * dx + dy * dy).sqrt();
            if steep > 16. {
                out.push(Rim {
                    x: x as f64,
                    y: y as f64,
                    dx: dx / steep,
                    dy: dy / steep,
                });
            }
        }
    }
    (w, h, out)
}

/// Whether something round goes on outside this circle. Then it is a ring or a letter on a plate whose own rim is hard to
/// see, and with the wrong size every number would be wrong. What is behind a plate isn't round, so all around it the
/// middle one of the steps in light is about 0.
fn inside_another(picture: &Picture, c: Circle) -> bool {
    let bytes = picture.layout.bytes();
    let light = |angle: f64, r: f64| {
        let (x, y) = (c.0 + r * angle.cos() + 0.5, c.1 + r * angle.sin() + 0.5);
        let within = x >= 0. && y >= 0. && x < picture.width as f64 && y < picture.height as f64;
        within.then(|| {
            let i = y as usize * picture.row + x as usize * bytes;
            darkness(&picture.pixels[i..i + 3])
        })
    };
    (4..=(0.7 * c.2) as usize).any(|out| {
        let r = c.2 + out as f64;
        let mut steps: Vec<_> = (0..72)
            .map(|i| f64::from(i) * TAU / 72.)
            .filter_map(|a| Some(light(a, r + 1.5)? - light(a, r - 1.5)?))
            .collect();
        steps.sort_by(f64::total_cmp);
        steps.len() > 20 && steps[steps.len() / 2].abs() > 3.
    })
}

pub fn find(picture: &Picture) -> Vec<Plate> {
    let (w, h, rims) = rims(picture);
    let mut votes = vec![0u32; w * h];
    for r in &rims {
        for d in NEAR..=FAR {
            let (x, y) = (r.x - r.dx * d as f64, r.y - r.dy * d as f64);
            if x >= 1. && y >= 1. && x < w as f64 - 2. && y < h as f64 - 2. {
                votes[(y + 0.5) as usize * w + (x + 0.5) as usize] += 1;
            }
        }
    }
    // A direction is never exact, so count the neighbors too.
    let mut sums = vec![0u32; w * h];
    for y in 2..h.max(4) - 2 {
        for x in 2..w.max(4) - 2 {
            sums[y * w + x] = (y - 1..=y + 1)
                .map(|v| votes[v * w + x - 1..=v * w + x + 1].iter().sum::<u32>())
                .sum();
        }
    }
    let mut out: Vec<Plate> = Vec::new();
    for _ in 0..PLACES {
        let Some(best) = (0..sums.len()).max_by_key(|&i| sums[i]) else {
            break;
        };
        if sums[best] < 30 {
            break;
        }
        let (cx, cy) = (best % w, best / w);
        for y in cy.saturating_sub(4)..(cy + 5).min(h) {
            for x in cx.saturating_sub(4)..(cx + 5).min(w) {
                sums[y * w + x] = 0;
            }
        }
        // How much of a circle there is at each radius. A plate has rings inside, so take the outermost clear one.
        let mut ring = [0f64; FAR + 3];
        for r in &rims {
            let (x, y) = (r.x - cx as f64, r.y - cy as f64);
            let d = (x * x + y * y).sqrt();
            if d < (FAR + 2) as f64 && (x * r.dx + y * r.dy) > 0.93 * d {
                ring[d.round() as usize] += 1.;
            }
        }
        let part = |d: usize| (ring[d - 1] + ring[d] + ring[d + 1]) / (TAU * d as f64);
        for d in (NEAR..=FAR)
            .rev()
            .filter(|&d| part(d) > 0.6 && part(d) >= part(d + 1) && part(d) >= part(d - 1))
        {
            let mut c = (
                ((cx * SMALL) as f64) + 1.5,
                ((cy * SMALL) as f64) + 1.5,
                (d * SMALL) as f64,
            );
            let mut edge = plate::edges(picture, c, darkness);
            for _ in 0..2 {
                if edge.len() < 40 {
                    break;
                }
                c = plate::fit(&edge, c, None);
                edge = plate::edges(picture, c, darkness);
            }
            let on = edge
                .iter()
                .filter(|e| plate::off(**e, c).abs() < 1.5)
                .count();
            if on < 55 || !c.2.is_finite() {
                continue;
            }
            let known = out
                .iter()
                .any(|p| (p.circle.0 - c.0).hypot(p.circle.1 - c.1) < 0.2 * p.circle.2);
            if !known && !inside_another(picture, c) {
                out.push(Plate {
                    circle: c,
                    edge,
                    hue: 0.,
                });
            }
            break;
        }
    }
    out
}
