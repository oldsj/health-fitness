//! Drawn positions of squats and bench presses, with answers worked out by hand. All of it is invented.
use bar::{Sample, lowered};

/// Straight changes of speed: seconds, then the speed at the end of them, upward and to the right.
type Parts = Vec<(f64, f64, f64)>;

fn film(rate: f64, parts: &Parts) -> Vec<Sample> {
    let total: f64 = parts.iter().map(|p| p.0).sum();
    let mut seed = 7u32;
    let mut noise = || {
        seed = seed.wrapping_mul(1664525).wrapping_add(1013904223);
        ((seed >> 16) as f64 / 65535. - 0.5) * 0.003
    };
    (0..(total * rate) as usize)
        .map(|frame| {
            let time = frame as f64 / rate;
            let (mut left, mut up, mut right, mut v, mut u) = (time, 0., 0., 0., 0.);
            for &(long, next, across) in parts {
                let t = left.clamp(0., long);
                up += v * t + (next - v) * t * t / long / 2.;
                right += u * t + (across - u) * t * t / long / 2.;
                (left, v, u) = (left - t, next, across);
            }
            Sample {
                time,
                position: Some((right + noise(), up + noise())),
            }
        })
        .collect()
}

/// Out of the rack: 14 cm up, half a meter back in two rocking steps, and hardly a moment of standing still.
fn walk_out() -> Parts {
    vec![
        (0.5, 0., 0.),
        (0.2, 0.7, 0.),
        (0.2, 0., 0.),
        (0.3, -0.08, 0.3),
        (0.3, 0.08, 0.3),
        (0.3, -0.08, 0.3),
        (0.3, 0.08, 0.3),
        (0.3, 0., 0.),
        (0.1, 0., 0.),
    ]
}

/// 48 cm down in 1.4 s, a pause, and 48 cm up in 1 s.
fn rep(pause: f64) -> Parts {
    vec![
        (0.2, -0.4, 0.),
        (1., -0.4, 0.),
        (0.2, 0., 0.),
        (pause, 0., 0.),
        (0.2, 0.6, 0.),
        (0.6, 0.6, 0.),
        (0.2, 0., 0.),
    ]
}

/// Up with a sticking point, where it nearly stops: 6, 6, 7.75, 0.2, 7.75, 14.4 and 6 cm, so 48.1 in 1.34 s.
fn grind() -> Parts {
    let mut parts = rep(0.5);
    parts.truncate(4);
    parts.extend([
        (0.2, 0.6, 0.),
        (0.1, 0.6, 0.),
        (0.25, 0.02, 0.),
        (0.1, 0.02, 0.),
        (0.25, 0.6, 0.),
        (0.24, 0.6, 0.),
        (0.2, 0., 0.),
    ]);
    parts
}

#[test]
fn reps_that_go_down_first() {
    for rate in [60., 240.] {
        let set = [
            walk_out(),
            rep(0.5),
            vec![(0.15, 0., 0.)],
            rep(0.01),
            vec![(1., 0., 0.)],
            grind(),
            // Back into the rack, 15 cm down onto the hooks.
            vec![
                (1., 0., 0.),
                (0.4, 0., -0.5),
                (0.4, 0., 0.),
                (0.2, -0.75, 0.),
                (0.2, 0., 0.),
                (1., 0., 0.),
            ],
        ]
        .concat();
        let mut samples = film(rate, &set);
        // Hidden for a moment, in the second rep.
        for s in samples
            .iter_mut()
            .filter(|s| s.time > 6.6 && s.time < 6.625)
        {
            s.position = None;
        }
        let reps = lowered::measure(&samples).unwrap();
        assert_eq!(reps.len(), 3);
        // The time from 5 cm/s on, so 0.017 s less at each end of the way up and 0.025 at each end of the way down.
        for (rep, (pause, up, average, distance)) in reps.iter().zip([
            (0.542, 0.967, 0.496, 0.48),
            (0.052, 0.967, 0.496, 0.48),
            (0.542, 1.307, 0.367, 0.481),
        ]) {
            assert!((rep.down - 1.35).abs() < 0.06);
            assert!((rep.pause - pause).abs() < 0.06);
            assert!((rep.up - up).abs() < 0.06);
            assert!((rep.average - average).abs() < 0.03);
            assert!((rep.peak.speed - 0.6).abs() < 0.03);
            assert!((rep.distance - distance).abs() < 0.01);
            let lowest = rep.path.iter().map(|p| p.height).fold(0., f64::min);
            assert!((lowest + 0.48).abs() < 0.01);
        }
        assert_eq!(
            reps.iter().map(|r| r.interrupted).collect::<Vec<_>>(),
            [false, true, false]
        );
    }
}

#[test]
fn no_number_without_a_whole_rep() {
    let half: Parts = rep(0.5)[..5].to_vec();
    let still = || vec![(1., 0., 0.)];
    for (parts, why) in [
        // Out of the rack and back into it.
        (
            [
                walk_out(),
                vec![(0.2, -0.7, 0.), (0.2, 0., 0.), (1., 0., 0.)],
            ]
            .concat(),
            "No rep",
        ),
        // From the floor, as in a clean.
        (
            [still(), rep(0.5)[4..].to_vec(), still(), rep(0.5)].concat(),
            "went up first",
        ),
        // The camera started during the first rep.
        (
            [rep(0.5)[1..].to_vec(), still()].concat(),
            "still at the top",
        ),
        // The camera stopped in the last one.
        (
            [still(), rep(0.5), still(), rep(0.5)[..5].to_vec()].concat(),
            "incomplete",
        ),
        // Halfway up, and down again.
        (
            [
                still(),
                rep(0.5),
                still(),
                half,
                vec![(0.2, 0.6, 0.), (0.3, -0.6, 0.), (0.4, 0., 0.), (1., 0., 0.)],
            ]
            .concat(),
            "incomplete",
        ),
    ] {
        let reason = lowered::measure(&film(60., &parts)).unwrap_err();
        assert!(reason.contains(why), "{why}: {reason}");
    }
    // Hidden for a tenth of a second on the way up.
    let mut samples = film(60., &[still(), rep(0.5), still()].concat());
    for s in samples.iter_mut().filter(|s| (3.2..3.3).contains(&s.time)) {
        s.position = None;
    }
    assert!(
        lowered::measure(&samples)
            .unwrap_err()
            .contains("Lost the plate")
    );
}
