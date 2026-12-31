//! Local files only. Nothing about the input path or the results goes in logs.
mod report;
mod video;
use bar::{Clip, Reason, Setup, Side};
use std::{env, path::PathBuf, process::ExitCode};

const HELP: &str = "bar VIDEO OUTPUT --side left|right [--plate-mm 450] [--lean DEGREES] [--tilt DEGREES] [--color HUE] [--compare]
Side is the lifter's side in the picture. Positive lean means an upright slopes right at the top. Positive tilt looks up.
Hue is in degrees, e.g. orange 30, yellow 60, green 120, blue 240. OUTPUT must be new or empty, outside Git.
Use --compare on a 240 fps original to measure all frames, every second frame and every fourth frame.";

fn run() -> Result<(), Reason> {
    let mut args = env::args_os().skip(1);
    let video = PathBuf::from(args.next().ok_or(HELP)?);
    let out = PathBuf::from(args.next().ok_or(HELP)?);
    let mut side = None;
    let mut setup = Setup::default();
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
                side = Some(match value.as_str() {
                    "left" => Side::Left,
                    "right" => Side::Right,
                    _ => return Err(HELP),
                })
            }
            Some("--lean") => setup.lean = Some(number()?),
            Some("--tilt") => setup.tilt = Some(number()?),
            Some("--plate-mm") => setup.plate_mm = number()?,
            Some("--color") => setup.hue = Some(number()? as f32),
            _ => return Err(HELP),
        }
    }
    let mut clip = Clip::new(setup)?;
    let side = side.ok_or(HELP)?;
    let out = report::destination(&out)?;
    video::load(&video, &mut clip)?;
    let mut columns = Vec::new();
    for &step in if compare { &[1, 2, 4][..] } else { &[1][..] } {
        columns.push(report::Column {
            step,
            cleans: clip.cleans(step)?,
        });
    }
    report::save(&out, &columns, &setup, side)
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
