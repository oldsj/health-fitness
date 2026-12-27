//! Local files only. Nothing about the input path or the results goes in logs.
mod plate;
mod report;
mod track;
mod video;
use bar::Reason;
use std::{env, path::PathBuf, process::ExitCode};

const HELP: &str = "bar VIDEO OUTPUT --side left|right [--plate-mm 450] [--lean DEGREES] [--tilt DEGREES] [--color HUE] [--compare]
Side is the lifter's side in the picture. Positive lean means an upright slopes right at the top. Positive tilt looks up.
Hue is in degrees, e.g. orange 30, yellow 60, green 120, blue 240. OUTPUT must be new or empty, outside Git.
Use --compare on a 240 fps original to measure all frames, every second frame and every fourth frame.";

fn run() -> Result<(), Reason> {
    let mut args = env::args_os().skip(1);
    let video = PathBuf::from(args.next().ok_or(HELP)?);
    let out = PathBuf::from(args.next().ok_or(HELP)?);
    let (mut sign, mut lean, mut tilt, mut color) = (None, None, None, None);
    let mut diameter = 450.;
    let mut compare = false;
    while let Some(arg) = args.next() {
        if arg == "--compare" {
            compare = true;
            continue;
        }
        let value = args.next().and_then(|s| s.into_string().ok()).ok_or(HELP)?;
        let number = || {
            value
                .parse::<f64>()
                .ok()
                .filter(|n| n.is_finite())
                .ok_or(HELP)
        };
        match arg.to_str() {
            Some("--side") => {
                sign = Some(match value.as_str() {
                    "left" => -1.,
                    "right" => 1.,
                    _ => return Err(HELP),
                })
            }
            Some("--lean") => lean = Some(number()?),
            Some("--tilt") => tilt = Some(number()?),
            Some("--plate-mm") => diameter = number()?,
            Some("--color") => color = Some(number()? as f32),
            _ => return Err(HELP),
        }
    }
    if !(100.0..=600.).contains(&diameter) {
        return Err("Check the plate diameter in millimeters.");
    }
    if lean.unwrap_or(0.).abs() > 45. || tilt.unwrap_or(0.).abs() > 20. {
        return Err("Level the camera and check the angles.");
    }
    if color.is_some_and(|c| !(0.0..360.).contains(&c)) {
        return Err(HELP);
    }
    let sign = sign.ok_or(HELP)?;
    let out = report::destination(&out)?;
    let (frames, center) = video::load(&video, color)?;
    let camera = track::Camera {
        center,
        lean: lean.unwrap_or(0.),
        tilt,
        radius: diameter / 2000.,
        sign,
    };
    let mut columns = Vec::new();
    for &step in if compare { &[1, 2, 4][..] } else { &[1][..] } {
        let selected: Vec<_> = frames.iter().step_by(step).collect();
        let times: Vec<_> = selected.iter().map(|f| f.time).collect();
        let rate = bar::cadence(&times)?;
        let (samples, angle) = track::positions(&selected, &camera)?;
        let reps = bar::measure(&samples, camera.radius)?;
        columns.push(report::Column {
            step,
            rate,
            angle,
            reps,
        });
    }
    report::save(&out, &columns, &camera, lean.is_none())
}

fn main() -> ExitCode {
    if env::args_os().nth(1).is_some_and(|s| s == "--help") {
        println!("{HELP}");
        return ExitCode::SUCCESS;
    }
    match run() {
        Ok(()) => ExitCode::SUCCESS,
        Err(reason) => {
            eprintln!("{reason}");
            ExitCode::FAILURE
        }
    }
}
