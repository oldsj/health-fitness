//! A black plate, drawn straight into the frames: found by its edge, or not at all.
use bar::{
    Clip, Layout, Picture, Reason, Set, Setup, lowered,
    sight::{self, Sight},
};

const W: usize = 270;
const H: usize = 480;
/// Pixels in a meter, as from 3.5 m away with a phone's normal lens.
const SCALE: f64 = 200.;

fn ease(t: f64) -> f64 {
    let t = t.clamp(0., 1.);
    t * t * t * (10. - 15. * t + 6. * t * t)
}

const WHITE: [f64; 3] = [225.; 3];
const ORANGE: [f64; 3] = [20., 120., 235.];

/// One rep of 50 cm: 0.8 s down, 0.2 s of pause, and 0.8 s up. The plate has a broad ring from 14.5 to 18.5 cm, and the
/// lifter stands behind it.
fn film(behind: u8, ring: [f64; 3]) -> Result<Set<lowered::Rep>, Reason> {
    let mut clip = Clip::new(Setup::default())?;
    let mut noise = 3u32;
    for frame in 0..156 {
        let time = f64::from(frame) / 60.;
        let up = 0.5 * (ease((time - 1.4) / 0.8) - ease((time - 0.4) / 0.8));
        let mut pixels = vec![255; W * H * 4];
        for (i, p) in pixels.chunks_exact_mut(4).enumerate() {
            let x = ((i % W) as f64 - 130.) / SCALE;
            let y = (150. - (i / W) as f64) / SCALE - up;
            let lifter = (x + 0.05).abs() < 0.12 && y < 0.35;
            let d = x.hypot(y);
            let edge = ((0.225 - d) * SCALE + 0.5).clamp(0., 1.);
            let plate = if (d - 0.165).abs() < 0.02 {
                ring
            } else {
                [24.; 3]
            };
            let back = if lifter { 30. } else { f64::from(behind) };
            noise = noise.wrapping_mul(1664525).wrapping_add(1013904223);
            for (light, plate) in p.iter_mut().zip(plate) {
                *light = (back + edge * (plate - back) + f64::from(noise >> 29)) as u8;
            }
        }
        clip.add(time, &Picture::new(&pixels, W, H, W * 4, Layout::Bgra)?)?;
    }
    clip.lowered(1)
}

#[test]
fn a_black_plate_in_front_of_a_window() {
    for ring in [WHITE, ORANGE] {
        let set = film(230, ring).unwrap();
        assert_eq!(set.reps.len(), 1);
        let rep = &set.reps[0];
        assert!((rep.distance - 0.5).abs() < 0.01, "{}", rep.distance);
        // 1.875 × 0.5 m in 0.8 s, at the middle of the way up.
        assert!((rep.peak.speed - 1.172).abs() < 0.03, "{}", rep.peak.speed);
        // 45 pixels in a picture that is 270 wide.
        assert!((set.plate.radius - 1. / 6.).abs() < 0.004);
    }
}

/// Here only the ring shows. Taken for the plate, it would make every distance half too long.
#[test]
fn a_ring_is_no_plate() {
    for ring in [WHITE, ORANGE] {
        assert!(film(32, ring).unwrap_err().contains("Only a ring"));
    }
}

/// What the phone says before the set. An open door over half of a dark room hides half of a black plate.
#[test]
fn the_camera_sees_what_is_in_the_way() {
    let look = |left: u8, right: u8, radius: f64| {
        let mut pixels = Vec::new();
        for i in 0..W * H {
            let (x, y) = ((i % W) as f64 - 130., (i / W) as f64 - 200.);
            let back = if x < 0. { left } else { right };
            pixels.extend([if x.hypot(y) < radius { 24 } else { back }; 3]);
        }
        sight::look(&Picture::new(&pixels, W, H, W * 3, Layout::Rgb).unwrap()).unwrap()
    };
    assert_eq!(look(140, 140, 36.), Sight::Plate);
    assert_eq!(look(255, 255, 36.), Sight::Plate);
    assert_eq!(look(24, 255, 36.), Sight::Glare);
    assert_eq!(look(24, 24, 36.), Sight::TooDark);
    assert_eq!(look(140, 140, 70.), Sight::TooClose);
}
