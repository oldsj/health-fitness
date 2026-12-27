use crate::{plate, track::Frame};
use bar::Reason;
use std::{
    io::{BufRead, BufReader},
    path::Path,
    process::{Command, Stdio},
};

const DECODE: Reason = "Could not read the local video. Check the file and ffmpeg installation.";
const TIMING: Reason = "Could not match frames to capture times. Use the unedited original.";

fn input(tool: &str, path: &Path) -> Command {
    let mut cmd = Command::new(tool);
    if tool == "ffmpeg" {
        // The Mac's own decoder if there is one, or else the processor.
        cmd.args(["-hwaccel", "auto"]);
    }
    cmd.env_remove("FFREPORT")
        .stdin(Stdio::null())
        .stderr(Stdio::null())
        .args([
            "-v",
            "error",
            "-protocol_whitelist",
            "file",
            "-format_whitelist",
            "mov,matroska,webm,avi",
            "-threads",
            "2",
            "-i",
        ])
        .arg(path);
    cmd
}

fn timestamps(path: &Path) -> Result<Vec<f64>, Reason> {
    let output = input("ffprobe", path)
        .args([
            "-select_streams",
            "v:0",
            "-show_entries",
            "packet=pts_time,flags",
            "-of",
            "csv=p=0",
        ])
        .output()
        .map_err(|_| DECODE)?;
    if !output.status.success() {
        return Err(DECODE);
    }
    // Packets come in the order they are decoded, and those marked D are never shown. Reading them is much faster
    // than decoding, and a wrong count is refused with the frames.
    let mut times: Vec<f64> = String::from_utf8_lossy(&output.stdout)
        .lines()
        .filter_map(|s| s.split_once(','))
        .filter(|(_, flags)| !flags.contains('D'))
        .map(|(time, _)| time.parse().map_err(|_| TIMING))
        .collect::<Result<_, _>>()?;
    times.sort_by(f64::total_cmp);
    bar::cadence(&times)?;
    Ok(times)
}

// Streaming PPM gives the actual dimensions after rotation and scaling.
// Keep only the edges. No frame goes to disk.
fn read_frames(
    mut pipe: impl BufRead,
    times: Vec<f64>,
    color: Option<f32>,
) -> Result<(Vec<Frame>, plate::XY), Reason> {
    let mut frames = Vec::new();
    let mut size = None;
    let mut pixels = Vec::new();
    let mut line = String::new();
    for time in times {
        line.clear();
        pipe.read_line(&mut line).map_err(|_| DECODE)?;
        if line != "P6\n" {
            return Err(TIMING);
        }
        line.clear();
        pipe.read_line(&mut line).map_err(|_| DECODE)?;
        let (w, h) = line.trim().split_once(' ').ok_or(DECODE)?;
        let w: usize = w.parse().map_err(|_| DECODE)?;
        let h: usize = h.parse().map_err(|_| DECODE)?;
        if w == 0 || h == 0 || w.max(h) > 960 || size.replace((w, h)).is_some_and(|s| s != (w, h)) {
            return Err(DECODE);
        }
        line.clear();
        pipe.read_line(&mut line).map_err(|_| DECODE)?;
        if line != "255\n" {
            return Err(DECODE);
        }
        pixels.resize(w * h * 3, 0);
        pipe.read_exact(&mut pixels).map_err(|_| TIMING)?;
        frames.push(Frame {
            time,
            plates: plate::find(&pixels, w, h, color),
        });
    }
    if pipe.read(&mut [0]).map_err(|_| DECODE)? != 0 {
        return Err(TIMING);
    }
    let (w, h) = size.ok_or(DECODE)?;
    Ok((frames, ((w - 1) as f64 / 2., (h - 1) as f64 / 2.)))
}

pub fn load(path: &Path, color: Option<f32>) -> Result<(Vec<Frame>, plate::XY), Reason> {
    let path = path.canonicalize().map_err(|_| DECODE)?;
    if !path.is_file() {
        return Err(DECODE);
    }
    let times = timestamps(&path)?;
    let mut child = input("ffmpeg", &path)
        .args([
            "-map",
            "0:v:0",
            "-fps_mode",
            "passthrough",
            "-filter_threads",
            "1",
            "-vf",
            "scale=w='min(960,iw)':h='min(960,ih)':force_original_aspect_ratio=decrease:flags=area",
            "-threads",
            "1",
            "-f",
            "image2pipe",
            "-c:v",
            "ppm",
            "-",
        ])
        .stdout(Stdio::piped())
        .spawn()
        .map_err(|_| DECODE)?;
    let frames = read_frames(
        BufReader::new(child.stdout.take().ok_or(DECODE)?),
        times,
        color,
    );
    if frames.is_err() {
        let _ = child.kill();
    }
    let status = child.wait().map_err(|_| DECODE)?;
    let result = frames?;
    if !status.success() {
        return Err(DECODE);
    }
    Ok(result)
}
