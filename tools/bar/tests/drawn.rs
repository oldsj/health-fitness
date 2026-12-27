//! End to end. Draw in world coordinates and encode an actual movie, then
//! read only what a user gets back. All distances below are invented.
use std::{
    f64::consts::PI,
    fs,
    io::Write,
    os::unix::fs::{DirBuilderExt, PermissionsExt, symlink},
    path::{Path, PathBuf},
    process::{Command, Stdio},
};

struct Scratch(PathBuf);
impl Scratch {
    fn new(name: &str) -> Self {
        let dir = std::env::temp_dir().join(format!("bar-{name}-{}", std::process::id()));
        fs::DirBuilder::new().mode(0o700).create(&dir).unwrap();
        Self(dir)
    }
}
impl Drop for Scratch {
    fn drop(&mut self) {
        fs::remove_dir_all(&self.0).unwrap()
    }
}

// Integrate smooth transitions between known speeds. Heights at the
// transition, peak speed and apex are 0.450, 0.9225 and 1.2525 m above rest.
fn rise(t: f64) -> f64 {
    let mut y = 0.;
    for (a, b, u, v) in [
        (0., 0.36, 0., 1.35),
        (0.36, 0.54, 1.35, 0.95),
        (0.54, 0.84, 0.95, 2.2),
        (0.84, 1.14, 2.2, 0.),
    ] {
        let dt = (t - a).clamp(0., b - a);
        y += (u + v) * dt / 2. + (u - v) * (b - a) * (PI * dt / (b - a)).sin() / (2. * PI);
    }
    y
}
fn ease(t: f64) -> f64 {
    (1. - (PI * t.clamp(0., 1.)).cos()) / 2.
}
fn path(t: f64) -> (f64, f64) {
    let x = 0.055 * ease(t / 0.46) - 0.095 * ease((t - 0.46) / 0.35)
        + 0.06 * ease((t - 0.81) / 0.33)
        + 0.022 * ease((t - 1.14) / 0.31)
        - 0.042 * ease((t - 1.8) / 0.95);
    let y = rise(t) - 0.145 * ease((t - 1.14) / 0.31) + 0.065 * ease((t - 1.45) / 0.16)
        - 0.53 * ease((t - 1.8) / 0.32)
        - 0.6425 * ease((t - 2.35) / 0.4);
    (x, y)
}

const W: usize = 268;
const H: usize = 624;

#[derive(Clone, Copy, Debug, PartialEq)]
enum Scene {
    Set,
    Sink,
    Blank,
    Still,
    Deadlift,
    Cut,
    Late,
    Stretched,
    Jump,
    Hidden,
    Narrow,
    Blur,
    Bump,
}

fn movie(file: &Path, rate: usize, scene: Scene, lean: f64, tilt: f64) {
    let mut ff = Command::new("ffmpeg");
    ff.args([
        "-v",
        "error",
        "-filter_threads",
        "1",
        "-f",
        "rawvideo",
        "-pix_fmt",
        "rgb24",
        "-s",
        &format!("{W}x{H}"),
        "-r",
        &rate.to_string(),
        "-i",
        "-",
    ]);
    if scene == Scene::Jump {
        ff.args([
            "-vf",
            "setpts='if(gte(N,30),PTS+5,PTS)'",
            "-fps_mode",
            "passthrough",
        ]);
    }
    // Include a lossy, chroma-subsampled clip in addition to the RGB movies.
    if scene == Scene::Sink && rate == 60 {
        ff.args(["-c:v", "mpeg4", "-q:v", "2"]);
    } else {
        ff.args(["-c:v", "qtrle"]);
    }
    let mut child = ff
        .args(["-threads", "1"])
        .arg(file)
        .stdin(Stdio::piped())
        .spawn()
        .unwrap();
    let mut input = child.stdin.take().unwrap();
    let (s, c) = lean.to_radians().sin_cos();
    let (st, ct) = tilt.to_radians().sin_cos();
    let mut pixels = Vec::new();
    let mut bg = vec![142u8; W * H * 3];
    for i in 0..W * H {
        let (u, v) = ((i % W) as f64 - 133.5, 311.5 - (i / W) as f64);
        let (a, b) = ((c * u - s * v) / 700., (s * u + c * v) / 700.);
        let z = 3.5 / (ct - b * st);
        let (x, y) = (a * z + 0.24, (b * ct + st) * z + 0.93 - 0.225);
        if (x - 0.62).hypot(y - 0.12) < 0.24 && scene != Scene::Blank {
            bg[i * 3..i * 3 + 3].copy_from_slice(&[205, 108, 12]);
        }
        if x.abs() < 0.31 && (-0.25..1.51).contains(&y) {
            pixels.push((i * 3, x, y))
        }
    }
    let duration = match scene {
        Scene::Set => 4.83,
        Scene::Blank | Scene::Still => 0.6,
        Scene::Cut => 1.48,
        _ => 2.03,
    };
    let mut seed = 17u32;
    for frame in 0..(duration * rate as f64) as usize {
        let time = frame as f64 / rate as f64 + if scene == Scene::Late { 0.32 } else { -0.24 };
        let t = if time >= 2.9 { time - 2.9 } else { time };
        let (mut x, mut y) = path(t);
        if lean < 0. {
            x = -x
        }
        match scene {
            Scene::Deadlift => y = 0.53 * ease(t / 0.9),
            Scene::Still => (x, y) = (0., 0.),
            Scene::Sink => y = rise(t) - 0.145 * ease((t - 1.14) / 0.49),
            _ => (),
        }
        let mut rgb = bg.clone();
        let hidden = match scene {
            Scene::Blank => true,
            Scene::Hidden => (0.5..0.62).contains(&t),
            Scene::Sink if rate == 120 => frame == 65,
            _ => false,
        };
        if !hidden {
            for &(i, u, v) in &pixels {
                let dx = (u - x) / if scene == Scene::Narrow { 0.92 } else { 1. };
                let dy = v - y;
                if dy.abs() > 0.25 {
                    continue;
                }
                // Three samples over the exposure, plus antialiasing.
                let mut alpha = 0.;
                for shift in [-0.005, 0., 0.005] {
                    let d = (dx * dx + (dy + shift).powi(2)).sqrt();
                    alpha += (0.5 + (0.225 - d) * 200.).clamp(0., 1.) / 3.;
                }
                if scene == Scene::Blur {
                    alpha = (0.5 + (0.225 - dx.hypot(dy)) * 7.).clamp(0., 1.);
                }
                let plate = if dy > 0.16 && y > 0.4 {
                    [246., 244., 242.]
                } else if v < 0.7 {
                    [103., 55., 8.]
                } else {
                    [218., 117., 14.]
                };
                for k in 0..3 {
                    seed = seed.wrapping_mul(1664525).wrapping_add(1013904223);
                    let noise = (seed >> 28) as f64 - 7.5;
                    rgb[i + k] = (142. + alpha * (plate[k] - 142.) + noise) as u8;
                }
            }
        }
        if scene == Scene::Bump && t > 0.42 {
            rgb.rotate_left(8 * W * 3);
        }
        input.write_all(&rgb).unwrap();
    }
    drop(input);
    assert!(child.wait().unwrap().success());
}

fn run(file: &Path, out: &Path, flags: &[&str]) -> std::process::Output {
    Command::new(env!("CARGO_BIN_EXE_bar"))
        .arg(file)
        .arg(out)
        .args(flags)
        .output()
        .unwrap()
}

#[test]
fn c1() {
    let tmp = Scratch::new("drawn");
    for (fps, scene, lean, tilt) in [
        (240, Scene::Set, 3., 8.),
        (120, Scene::Sink, -3., 0.),
        (60, Scene::Sink, 2., 5.),
    ] {
        let file = tmp.0.join(format!("{fps}.mov"));
        let out = tmp.0.join(fps.to_string());
        movie(&file, fps, scene, lean, tilt);
        let mut flags = vec!["--side", if lean < 0. { "left" } else { "right" }, "--lean"];
        let angle = lean.to_string();
        flags.push(&angle);
        if fps == 240 {
            flags.push("--compare")
        }
        if fps == 60 {
            flags.extend(["--tilt", "5", "--color", "30"])
        }
        let output = run(&file, &out, &flags);
        assert!(
            output.status.success(),
            "{fps} {}",
            String::from_utf8_lossy(&output.stderr)
        );
        assert!(output.stdout.is_empty());
        let report = fs::read_to_string(out.join("results.txt")).unwrap();
        if fps == 120 {
            assert!(report.contains("briefly hidden"));
        }
        let reps: Vec<_> = report.split("\nRep ").skip(1).collect();
        assert_eq!(reps.len(), if fps == 240 { 2 } else { 1 });
        let mut worst = 0f64;
        for rep in reps {
            let read = |key: &str| -> Vec<f64> {
                let row = rep.lines().find(|s| s.starts_with(key)).unwrap();
                let values: Vec<f64> = row[26..]
                    .split_whitespace()
                    .map(|s| s.parse().unwrap())
                    .collect();
                assert_eq!(values.len(), if fps == 240 { 3 } else { 1 });
                values
            };
            for (key, expected) in [
                ("Pull", 147.75),
                ("Catch", 133.25),
                ("Drop", 14.5),
                ("Closest", 5.5),
                ("Furthest", -4.),
                ("At top", 2.),
                ("At catch", 4.2),
            ] {
                for value in read(key) {
                    worst = worst.max((value - expected).abs());
                    assert!((value - expected).abs() <= 1., "{fps} {key} {rep}");
                }
            }
            let peaks = read("Peak");
            if fps == 240 {
                assert!((peaks[0] - 2.2).abs() <= 0.05, "{rep}")
            }
            for v in read("Average") {
                assert!((v - 0.9225 / 0.84).abs() < 0.06, "{rep}")
            }
            for v in read("Between pulls m/s") {
                assert!((v - 0.95).abs() < 0.08, "{rep}")
            }
            for v in read("Between pulls s") {
                assert!((v - 0.54).abs() < 0.06, "{rep}")
            }
            eprintln!(
                "C1 {fps} fps, maximum distance error {worst:.3} cm, peaks {peaks:?}, tilt {:?}",
                read("Tilt")
            );
        }
        for entry in out.read_dir().unwrap() {
            let file = entry.unwrap().path();
            assert_eq!(file.metadata().unwrap().permissions().mode() & 0o777, 0o600);
            if file.extension().unwrap() == "svg" {
                let svg = fs::read_to_string(file).unwrap();
                assert!(svg.contains("<polyline") && !svg.contains("image"));
                // The SVG uses millimeters, positive down and to the right.
                // Check the entire trace against the known curve at 1 ms steps.
                let reference: Vec<_> = (0..=if scene == Scene::Sink { 1630 } else { 1450 })
                    .map(|ms| {
                        let t = ms as f64 / 1000.;
                        let (x, mut y) = path(t);
                        if scene == Scene::Sink {
                            y = rise(t) - 0.145 * ease((t - 1.14) / 0.49);
                        }
                        (x * lean.signum() * 1000., -225. - y * 1000.)
                    })
                    .collect();
                let points = svg
                    .split_once("points=\"")
                    .unwrap()
                    .1
                    .split('"')
                    .next()
                    .unwrap();
                for point in points.split_whitespace() {
                    let (x, y) = point.split_once(',').unwrap();
                    let (x, y) = (x.parse::<f64>().unwrap(), y.parse::<f64>().unwrap());
                    let distance = reference
                        .iter()
                        .map(|(u, v)| (u - x).hypot(v - y))
                        .fold(f64::INFINITY, f64::min);
                    assert!(distance <= 10., "{fps} {point} at {distance} mm");
                    worst = worst.max(distance / 10.);
                }
            }
        }
        eprintln!("C1 {fps} including trace, max {worst:.3} cm");
        assert_eq!(
            out.read_dir().unwrap().count(),
            if fps == 240 { 7 } else { 2 }
        );
    }
}

#[test]
fn c2() {
    let tmp = Scratch::new("refuse");
    let out = tmp.0.join("answer");
    for scene in [
        Scene::Blank,
        Scene::Still,
        Scene::Deadlift,
        Scene::Cut,
        Scene::Late,
        Scene::Stretched,
        Scene::Jump,
        Scene::Hidden,
        Scene::Narrow,
        Scene::Blur,
        Scene::Bump,
    ] {
        let file = tmp.0.join(format!("{scene:?}.mov"));
        movie(
            &file,
            if scene == Scene::Stretched { 30 } else { 60 },
            scene,
            0.,
            0.,
        );
        let output = run(&file, &out, &["--side", "right"]);
        let why = String::from_utf8_lossy(&output.stderr);
        eprintln!("C2 {scene:?} {why}");
        assert!(
            !output.status.success()
                && !why.trim().is_empty()
                && !why.contains("Could not")
                && output.stdout.is_empty()
                && !out.exists(),
            "{scene:?}"
        );
    }
}

#[test]
fn refuse_git_even_through_a_link() {
    let tmp = Scratch::new("private");
    let repo = tmp.0.join("repo");
    fs::create_dir(&repo).unwrap();
    fs::write(repo.join(".git"), "gitdir: elsewhere").unwrap();
    let link = tmp.0.join("alias");
    symlink(&repo, &link).unwrap();
    let out = link.join("results");
    let output = run(&tmp.0.join("absent.mov"), &out, &["--side", "right"]);
    assert!(String::from_utf8_lossy(&output.stderr).contains("Git") && !out.exists());
}
