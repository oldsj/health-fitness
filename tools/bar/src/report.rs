use bar::{
    Cleans, Point, Reason, Setup, Side,
    clean::{Rep, Toward},
};
use std::{
    fs::{self, OpenOptions},
    io::Write,
    os::unix::fs::{DirBuilderExt, OpenOptionsExt},
    path::{Path, PathBuf},
};

const PRIVATE: Reason = "Choose a new or empty output folder outside any Git repository.";
const WRITE: Reason = "Could not save private results. Check output permissions.";

pub fn destination(path: &Path) -> Result<PathBuf, Reason> {
    let path = if path.exists() {
        path.canonicalize().map_err(|_| PRIVATE)?
    } else {
        let parent = path.parent().ok_or(PRIVATE)?;
        let base = if parent.as_os_str().is_empty() {
            Path::new(".")
        } else {
            parent
        };
        base.canonicalize()
            .map_err(|_| PRIVATE)?
            .join(path.file_name().ok_or(PRIVATE)?)
    };
    for dir in path.ancestors() {
        let exists = |part: &str| match dir.join(part).symlink_metadata() {
            Ok(_) => Ok(true),
            Err(e) if e.kind() == std::io::ErrorKind::NotFound => Ok(false),
            Err(_) => Err(PRIVATE),
        };
        if exists(".git")? || (exists("HEAD")? && exists("objects")? && exists("refs")?) {
            return Err(PRIVATE);
        }
    }
    if path.exists() && path.read_dir().map_err(|_| PRIVATE)?.next().is_some() {
        return Err(PRIVATE);
    }
    Ok(path)
}

fn write(path: &Path, content: &str) -> Result<(), Reason> {
    OpenOptions::new()
        .write(true)
        .create_new(true)
        .mode(0o600)
        .open(path)
        .and_then(|mut file| file.write_all(content.as_bytes()))
        .map_err(|_| WRITE)
}

pub struct Column {
    pub step: usize,
    pub cleans: Cleans,
}

fn svg(rep: &Rep, side: Side) -> String {
    let x = |p: Point| p.right * 1000.;
    let y = |p: Point| -p.height * 1000.;
    let extent = rep.path.iter().map(|p| x(*p).abs()).fold(80., f64::max);
    let left = -extent - 280.;
    let width = 2. * extent + 560.;
    let up = y(rep.top) - 100.;
    let height = 145. - up;
    let display_height = 430. * height / width;
    let line = rep
        .path
        .iter()
        .map(|p| format!("{:.1},{:.1}", x(*p), y(*p)))
        .collect::<Vec<_>>()
        .join(" ");
    let side = if side == Side::Right {
        "Lifter →"
    } else {
        "← Lifter"
    };
    let mut svg = format!(
        r##"<svg xmlns="http://www.w3.org/2000/svg" viewBox="{left} {up} {width} {height}" width="430" height="{display_height}" font-family="sans-serif" font-size="29" fill="#192c39">
<title>Power clean path, rough estimate</title>
<rect x="{left}" y="{up}" width="{width}" height="{height}" fill="white"/>
<path d="M{left} 0 h{width} M0 0 V{up}" stroke="#718495" stroke-width="2" stroke-dasharray="10 8"/>
<text x="-180" y="52">Floor</text><text x="40" y="52">{side}</text>
<path d="M-180 95 v16 m0 -8 h100 m0 -8 v16" stroke="#192c39" stroke-width="3"/>
<text x="-62" y="112" font-size="24">10 cm · Rough estimate</text>
<polyline points="{line}" stroke="#086968" stroke-width="7" stroke-linejoin="round" fill="none"/>
"##
    );
    for (p, label, dx, dy, anchor) in [
        (rep.peak, "Peak speed", -45., 0., "end"),
        (rep.top, "Top", 45., -30., "start"),
        (rep.catch, "Catch", 45., 32., "start"),
    ] {
        let (u, v) = (x(p), y(p));
        svg += &format!(
            r##"<circle cx="{u}" cy="{v}" r="11" fill="#bd431a"/><path d="M{u} {v} l{dx} {dy}" stroke="#bd431a" stroke-width="3"/><text x="{}" y="{}" text-anchor="{anchor}">{label}</text>
"##,
            u + dx * 1.2,
            v + dy + 9.
        );
    }
    svg + "</svg>\n"
}

pub fn save(out: &Path, cols: &[Column], setup: &Setup, side: Side) -> Result<(), Reason> {
    let count = cols[0].cleans.reps.len();
    let unknown = setup.lean.is_none();
    if cols.iter().any(|c| c.cleans.reps.len() != count) {
        return Err("Frame selections disagree on rep count. Check the plate and visibility.");
    }
    let mut text = String::from(
        "Rough estimates only. Check the original timing, side view, fixed normal lens at hip height, distance (3–4 m) and plate diameter.\n",
    );
    text += &format!(
        "Plate {:.1} mm. Lifter on the {}. Tilt {}.\n",
        setup.plate_mm,
        if side == Side::Right { "right" } else { "left" },
        if setup.tilt.is_none() {
            "estimated"
        } else {
            "supplied"
        }
    );
    if unknown {
        text += "Lean unknown. Sideways distances are rough. Margin below assumes up to 3 degrees of lean.\n";
    } else {
        text += &format!("Lean {:.2} degrees.\n", setup.lean.unwrap_or(0.))
    }
    text += "Sideways in cm, positive toward the lifter, negative away. Times in seconds from lift-off.\n";
    for i in 0..count {
        text += &format!("\nRep {}\n", i + 1);
        let row = |label: &str, f: &dyn Fn(&Column, &Rep) -> Option<f64>| {
            let mut s = format!("{label:<26}");
            for c in cols {
                let val =
                    f(c, &c.cleans.reps[i]).map_or_else(|| "unclear".into(), |v| format!("{v:.3}"));
                s += &format!(" {val:>10}");
            }
            s + "\n"
        };
        text += &format!("{:<26}", "Frame stride");
        for c in cols {
            text += &format!(" {:>10}", c.step);
        }
        text.push('\n');
        text += &row("Frames/s", &|c, _| Some(c.cleans.rate));
        text += &row("Tilt degrees", &|c, _| Some(c.cleans.tilt));
        text += &row("Peak m/s", &|_, r| Some(r.peak.speed));
        text += &row("Average m/s", &|_, r| Some(r.average));
        text += &row("Pull cm", &|_, r| Some(r.top.height * 100.));
        text += &row("Catch cm", &|_, r| Some(r.catch.height * 100.));
        text += &row("Drop cm", &|_, r| {
            Some((r.top.height - r.catch.height) * 100.)
        });
        for (label, at) in [
            (
                "Closest near knees cm",
                (|t| t.near_knees) as fn(Toward) -> f64,
            ),
            ("Furthest cm", |t| t.furthest),
            ("At top cm", |t| t.top),
            ("At catch cm", |t| t.catch),
        ] {
            text += &row(label, &|_, r| Some(at(r.toward(side)) * 100.));
        }
        text += &row("Between pulls m/s", &|_, r| r.transition.map(|p| p.speed));
        text += &row("Between pulls s", &|_, r| {
            r.transition.map(|p| p.time - r.path[0].time)
        });
        if unknown {
            text += &row("Lean margin +/- cm", &|_, r| {
                Some((r.top.height - setup.plate_mm / 2000.) * 100. * 3f64.to_radians().tan())
            })
        }
        if cols.iter().any(|c| c.cleans.reps[i].interrupted) {
            text += "Rough. The plate was briefly hidden.\n"
        }
    }
    let folder = destination(out)?;
    if !folder.exists() {
        fs::DirBuilder::new()
            .mode(0o700)
            .create(&folder)
            .map_err(|_| WRITE)?
    }
    for c in cols {
        for (i, r) in c.cleans.reps.iter().enumerate() {
            write(
                &folder.join(format!("rep-{}-stride-{}.svg", i + 1, c.step)),
                &svg(r, side),
            )?;
        }
    }
    write(&folder.join("results.txt"), &text)
}
