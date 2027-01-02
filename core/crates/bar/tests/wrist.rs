//! Reps and bar speed from drawn motion of a wrist. All of it is invented.
use bar::wrist::{Lift, Set, measure};

const G: f64 = 9.80665;

/// The same numbers each time.
struct Dice(u64);

impl Dice {
    /// From 0 to 1.
    fn next(&mut self) -> f64 {
        self.0 = self
            .0
            .wrapping_mul(6364136223846793005)
            .wrapping_add(1442695040888963407);
        (self.0 >> 40) as f64 / (1u64 << 24) as f64
    }

    fn between(&mut self, low: f64, high: f64) -> f64 {
        low + (high - low) * self.next()
    }

    /// Around 0, usually within 1.
    fn bell(&mut self) -> f64 {
        (0..12).map(|_| self.next()).sum::<f64>() - 6.
    }
}

/// How the sensor and the wrist spoil it.
#[derive(Clone, Copy, Default)]
struct Errors {
    /// Meters a second, each second.
    noise: f64,
    offset: f64,
    /// How much the offset wanders in a second.
    wander: f64,
    /// Meters that the wrist moves in step with the bar.
    wrist: f64,
    /// Meters that the body sways, once in 3 seconds and once in 0.9.
    sway: f64,
    /// The part of a hard landing that the sensor misses.
    missed: f64,
}

const USUAL: Errors = Errors {
    noise: 0.05,
    offset: 0.05,
    wander: 0.02,
    wrist: 0.01,
    sway: 0.,
    missed: 0.,
};

/// Height at 1,000 places a second, so that speed and acceleration follow from it.
#[derive(Default)]
struct Drawing {
    height: Vec<f64>,
    /// How far the forearm is turned, in radians.
    turned: Vec<f64>,
    /// The average speed of each way up, from 5 cm/s on.
    speeds: Vec<f64>,
}

impl Drawing {
    fn at(&self) -> f64 {
        self.height.last().copied().unwrap_or(0.)
    }

    fn still(&mut self, seconds: f64) {
        self.step(seconds, |_| (0., 0.));
    }

    /// As fast nearly all the way, from and to rest in a moment each. `landing`: seconds to stop in.
    fn even(&mut self, far: f64, seconds: f64, landing: f64) {
        let n = (seconds * 1000.) as usize;
        let speed: Vec<f64> = (0..n)
            .map(|i| {
                let t = i as f64 / 1000.;
                (t / 0.3).min((seconds - t) / landing).clamp(0., 1.)
            })
            .collect();
        let scale = far / (speed.iter().sum::<f64>() / 1000.);
        if far > 0. {
            let fast = |v: &&f64| *v * scale > 0.05;
            let count = speed.iter().filter(fast).count() as f64;
            self.speeds
                .push(speed.iter().filter(fast).sum::<f64>() * scale / count);
        }
        let mut at = self.at();
        for v in speed {
            at += v * scale / 1000.;
            self.height.push(at);
            self.turned.push(0.);
        }
    }

    fn step(&mut self, seconds: f64, shape: impl Fn(f64) -> (f64, f64)) {
        let (from, n) = (self.at(), (seconds * 1000.) as usize);
        for i in 1..=n {
            let (up, turn) = shape(i as f64 / n as f64);
            self.height.push(from + up);
            self.turned.push(turn);
        }
    }

    /// `stick`: how much slower it is at the sticking point.
    fn travel(&mut self, far: f64, seconds: f64, stick: f64) {
        let n = (seconds * 1000.) as usize;
        let speed: Vec<f64> = (0..n)
            .map(|i| {
                let u = (i as f64 + 0.5) / n as f64;
                30. * (u * (1. - u)).powi(2) * (1. - stick * (-((u - 0.55) / 0.12).powi(2)).exp())
            })
            .collect();
        let scale = far / (speed.iter().sum::<f64>() / 1000.);
        if far > 0. {
            let fast = |v: &&f64| *v * scale > 0.05;
            let count = speed.iter().filter(fast).count() as f64;
            self.speeds
                .push(speed.iter().filter(fast).sum::<f64>() * scale / count);
        }
        let mut at = self.at();
        for v in speed {
            at += v * scale / 1000.;
            self.height.push(at);
            self.turned.push(0.);
        }
    }

    /// Steps, a drink and a look at the watch: up and down, with the forearm turning.
    fn fidget(&mut self, dice: &mut Dice, seconds: f64) {
        let mut left = seconds;
        while left > 0. {
            let (long, far) = (dice.between(0.8, 2.5), dice.between(-0.4, 0.4));
            let turn = dice.between(0.9, 1.6);
            let wave = |u: f64| (std::f64::consts::PI * u).sin().powi(2);
            self.step(long, |u| (far * wave(u), turn * wave(u)));
            let steps = dice.between(1., 4.).floor();
            self.step(steps * 0.55, |u| {
                (0.03 * (1. - (std::f64::consts::TAU * steps * u).cos()), 0.)
            });
            let pause = dice.between(0.1, 1.5);
            self.still(pause);
            left -= long + steps * 0.55 + pause;
        }
    }

    fn file(&self, errors: Errors, dice: &mut Dice) -> Vec<u8> {
        let mut file = b"LMO1".to_vec();
        file.extend(100u16.to_le_bytes());
        file.extend([0, 0]);
        file.extend(1_767_225_600_000_000i64.to_le_bytes());
        let mut offset = errors.offset;
        let low = self.height.iter().copied().fold(f64::MAX, f64::min);
        let high = self.height.iter().copied().fold(f64::MIN, f64::max);
        let held = |i: usize| {
            let h = self.height[i];
            h + errors.wrist
                * (1. - (std::f64::consts::PI * (h - low) / (high - low).max(0.1)).cos())
                / 2.
        };
        for i in (10..self.height.len() - 10).step_by(10) {
            let mut up = (held(i + 10) - 2. * held(i) + held(i - 10)) / 1e-4;
            if up > 2. * G {
                up *= 1. - errors.missed;
            }
            let t = i as f64 / 1000.;
            for (long, far) in [(3., errors.sway), (0.9, errors.sway / 5.)] {
                let turns = std::f64::consts::TAU / long;
                up -= far * turns * turns * (turns * t).sin();
            }
            offset += errors.wander * dice.bell() * 0.1;
            // A watch that is held at a slant, and turns with the forearm.
            let (sin, cos) = (0.5 + self.turned[i]).sin_cos();
            let down = [0.6 * sin, 0.8 * sin, -cos];
            file.extend(((i - 10) as u32 * 1000).to_le_bytes());
            for d in down {
                // At rest the sensor reads gravity, in free fall nothing: what goes up adds to gravity.
                let g = (d * (up + offset) + errors.noise * dice.bell()) / G;
                file.extend(((g * 2048.).round() as i16).to_le_bytes());
            }
            for d in down {
                file.extend(((d * 16384.).round() as i16).to_le_bytes());
            }
        }
        file
    }
}

/// Five reps, each 8% slower than the one before. `top` and `turn`: seconds between reps, and in the middle of one.
fn set(dice: &mut Dice, lift: Lift, top: f64, turn: f64) -> Drawing {
    let mut drawing = Drawing::default();
    let busy = dice.between(5., 30.);
    drawing.still(0.5);
    drawing.fidget(dice, busy);
    drawing.still(2.);
    let (low, high) = if lift == Lift::BenchPress {
        (0.3, 0.45)
    } else {
        (0.4, 0.65)
    };
    let far = dice.between(low, high);
    let (up, stick) = (dice.between(0.7, 1.6), dice.between(0., 0.5));
    for rep in 0..5 {
        let up = up * 1.08f64.powi(rep);
        if lift == Lift::Deadlift {
            drawing.travel(far, up, stick);
            drawing.still(turn);
            drawing.travel(-far, 1., 0.);
        } else {
            drawing.travel(-far, 1.6, 0.);
            drawing.still(turn);
            drawing.travel(far, up, stick);
        }
        drawing.still(top);
    }
    drawing.still(0.5);
    drawing.fidget(dice, 3.);
    drawing
}

/// Sixty sets of five, three hundred reps.
struct Measured {
    missed_or_invented: usize,
    refused: usize,
    /// The error that 95 of 100 reps stay under, in meters a second.
    speed: f64,
    /// The same for how much slower the last rep was, of 100 sets, as a part of 1.
    slowdown: f64,
}

fn errors(lift: Lift, errors: Errors) -> Measured {
    let mut dice = Dice(11);
    let (mut wrong, mut refused, mut speeds, mut slowdowns) = (0, 0, Vec::new(), Vec::new());
    for _ in 0..60 {
        let drawing = set(&mut dice, lift, 1., 0.3);
        match measure(&drawing.file(errors, &mut dice), lift, Some(5)) {
            Ok(Set { reps, slowdown, .. }) if reps.len() == 5 => {
                let real = &drawing.speeds;
                speeds.extend(
                    reps.iter()
                        .zip(real)
                        .map(|(rep, v)| (rep.average - v).abs()),
                );
                let fastest = real.iter().copied().fold(0., f64::max);
                slowdowns.push((slowdown - (1. - real[4] / fastest)).abs());
            }
            Ok(Set { reps, .. }) => wrong += reps.len().abs_diff(5),
            Err(_) => refused += 1,
        }
    }
    let most = |mut off: Vec<f64>| {
        off.sort_by(f64::total_cmp);
        off.get(off.len() * 95 / 100).copied().unwrap_or(9.)
    };
    Measured {
        missed_or_invented: wrong,
        refused,
        speed: most(speeds),
        slowdown: most(slowdowns),
    }
}

/// The pass marks of docs/measuring.md.
#[test]
fn sets_with_errors() {
    for lift in [Lift::Squat, Lift::BenchPress, Lift::Deadlift] {
        for (name, e, most) in [
            ("V1, none", Errors::default(), 0.02),
            ("V2, usual", USUAL, 0.04),
            (
                "V3, wrist",
                Errors {
                    wrist: 0.03,
                    ..USUAL
                },
                0.04,
            ),
            (
                "V4, offset",
                Errors {
                    offset: 0.15,
                    ..USUAL
                },
                0.04,
            ),
            (
                "V4, noise",
                Errors {
                    noise: 0.15,
                    ..USUAL
                },
                0.04,
            ),
            (
                "sway",
                Errors {
                    sway: 0.01,
                    ..USUAL
                },
                0.04,
            ),
        ] {
            let m = errors(lift, e);
            println!(
                "{lift:?} {name}: {} reps wrong, {} sets refused, {:.3} m/s, slowdown {:.3}",
                m.missed_or_invented, m.refused, m.speed, m.slowdown
            );
            assert!(
                m.missed_or_invented <= 6 && m.refused <= 1,
                "{lift:?} {name}"
            );
            assert!(m.speed < most, "{lift:?} {name}: {}", m.speed);
        }
    }
}

/// From the floor, a hard landing that the sensor half misses, and the last one let go at the top.
#[test]
fn deadlift_from_the_floor() {
    let mut dice = Dice(5);
    for down in [1.2, 3.] {
        let mut drawing = Drawing::default();
        drawing.still(0.5);
        drawing.fidget(&mut dice, 10.);
        drawing.still(1.);
        for rep in 0..5 {
            drawing.even(0.5, 1., 0.3);
            drawing.still(0.4);
            if rep < 4 {
                drawing.even(-0.5, down, 0.02);
                drawing.still(1.);
            }
        }
        drawing.fidget(&mut dice, 3.);
        let errors = Errors {
            missed: 0.5,
            sway: 0.005,
            ..USUAL
        };
        let set = measure(&drawing.file(errors, &mut dice), Lift::Deadlift, Some(5)).unwrap();
        assert_eq!(set.reps.len(), 5);
        assert_eq!(set.remarks.len(), 1);
        for (rep, speed) in set.reps.iter().zip(&drawing.speeds) {
            assert!(
                (rep.average - speed).abs() < 0.05,
                "{} {speed}",
                rep.average
            );
            assert!((rep.distance - 0.5).abs() < 0.05);
            assert!((rep.peak - 0.5 / 0.7).abs() < 0.08);
        }
    }
}

#[test]
fn nothing_but_fidgeting() {
    let mut dice = Dice(3);
    let mut invented = 0;
    for lift in [Lift::Squat, Lift::BenchPress, Lift::Deadlift] {
        for _ in 0..40 {
            let mut drawing = Drawing::default();
            drawing.still(0.5);
            drawing.fidget(&mut dice, 60.);
            invented += usize::from(measure(&drawing.file(USUAL, &mut dice), lift, None).is_ok());
        }
    }
    // Two movements of an arm can look like two deadlifts.
    assert!(invented <= 1, "{invented}");
}

#[test]
fn a_reason_and_no_number() {
    let mut dice = Dice(7);
    let why = |file: &[u8]| measure(file, Lift::Squat, Some(5)).unwrap_err();
    for _ in 0..10 {
        let hurried = set(&mut dice, Lift::Squat, 0., 0.05).file(USUAL, &mut dice);
        let reason = why(&hurried);
        assert!(reason.contains("No short stop") || reason.contains("no clear reps"));
    }

    let drawing = set(&mut dice, Lift::Squat, 1., 0.3);
    let good = drawing.file(USUAL, &mut dice);
    let set = measure(&good, Lift::Squat, Some(6)).unwrap();
    assert_eq!(set.reps.len(), 5);
    assert!(set.remarks[1].contains("counted 5 reps, and you logged 6"));

    // A fifth of a second is missing in the third rep.
    let at = 16 + 16 * ((set.reps[2].time + 0.3) * 100.) as usize;
    assert!(why(&[&good[..at], &good[at + 320..]].concat()).contains("missing"));

    let with = |at: usize, bytes: &[u8]| {
        let mut file = good.clone();
        file[at..at + bytes.len()].copy_from_slice(bytes);
        file
    };
    for damaged in [
        Vec::new(),
        good[..good.len() - 5].to_vec(),
        with(0, b"X"),
        with(4, &[0, 0]),
        // The same time twice.
        with(32, &good[16..20]),
        // No gravity.
        with(26, &[0; 6]),
    ] {
        assert!(why(&damaged).contains("damaged"));
    }
    assert!(why(&with(3, b"2")).contains("newer version"));
    assert!(why(&good[..16]).contains("too little"));
}
