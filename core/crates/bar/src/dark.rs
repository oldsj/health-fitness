//! Finds dark plates by their round edge, for black ones and for any with strong light behind them. Color can't show
//! those. The edge of something dark points to its middle, so many of its points together give the place.
use crate::{
    Picture,
    plate::{self, Plate},
};
use std::f64::consts::TAU;

/// It votes in a picture this much smaller, which is fast and leaves out what is fine.
const SMALL: usize = 4;
/// Radius in the small picture: 28 to 160 pixels in the frame.
const NEAR: usize = 7;
const FAR: usize = 40;
/// Places to look at in a frame.
const PLACES: usize = 16;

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
    let known = |found: &[Plate], x: f64, y: f64| {
        found
            .iter()
            .any(|p| (p.circle.0 - x).hypot(p.circle.1 - y) < 0.2 * p.circle.2)
    };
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
        let middle = ((cx * SMALL) as f64 + 1.5, (cy * SMALL) as f64 + 1.5);
        if known(&out, middle.0, middle.1) {
            continue;
        }
        // How much of a circle there is at each radius. A plate has rings inside, so take the outermost clear one.
        let mut ring = [0f64; FAR + 3];
        for r in &rims {
            let (x, y) = (r.x - cx as f64, r.y - cy as f64);
            let square = x * x + y * y;
            if square < ((FAR + 2) * (FAR + 2)) as f64 {
                let d = square.sqrt();
                if x * r.dx + y * r.dy > 0.93 * d {
                    ring[d.round() as usize] += 1.;
                }
            }
        }
        let part = |d: usize| (ring[d - 1] + ring[d] + ring[d + 1]) / (TAU * d as f64);
        for d in (NEAR..=FAR)
            .rev()
            .filter(|&d| part(d) > 0.6 && part(d) >= part(d + 1) && part(d) >= part(d - 1))
        {
            let mut c = (middle.0, middle.1, (d * SMALL) as f64);
            let mut edge = plate::edges(picture, c, plate::darkness);
            // Another edge close by, such as the plate on the far end, can pull the first guess well off to one side.
            for _ in 0..10 {
                if edge.len() < 40 {
                    break;
                }
                let last = c;
                c = plate::fit(&edge, c, None);
                edge = plate::edges(picture, c, plate::darkness);
                if (c.0 - last.0).hypot(c.1 - last.1) < 0.05 {
                    break;
                }
            }
            let on = edge
                .iter()
                .filter(|e| plate::off(**e, c).abs() < 1.5)
                .count();
            if on < 55 || !c.2.is_finite() {
                continue;
            }
            if !known(&out, c.0, c.1) {
                out.push(Plate {
                    around: plate::around(picture, c),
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
