//! What one frame shows before a set is filmed, so that the phone can say what to change.
use crate::{Frame, Picture, Reason, plate};

/// For a phone that stands upright: the longer side is the height.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Sight {
    Plate,
    /// Less than about 2 m fits in the picture, so a lift may leave it.
    TooClose,
    /// The plate is hardly larger than what can be found at all.
    TooFar,
    /// No plate, and the whole picture is dark.
    TooDark,
    /// No plate, and a good part of the picture is as bright as it gets.
    Glare,
    Nothing,
}

/// Parts of the height that half a full-size plate takes: 0.225 of 2 m, and of 7 m.
const LARGE: f64 = 0.1125;
const SMALL: f64 = 0.032;
/// Of 255.
const DARK: f64 = 40.;
/// Of 120 points on the rim. About half is enough to follow a plate, but then the next thing behind it can hide it.
const CLEAR: usize = 75;
const BRIGHT: f64 = 250.;

pub fn look(picture: &Picture) -> Result<Sight, Reason> {
    let frame = Frame::new(0., picture, None);
    let height = picture.width.max(picture.height) as f64;
    let found = frame.plates.iter().chain(&frame.dark);
    let found = found.filter(|p| p.edge.len() >= CLEAR);
    let radius = found.map(|p| p.circle.2).fold(0., f64::max) / height;
    if radius > 0. {
        return Ok(match radius {
            r if r > LARGE => Sight::TooClose,
            r if r < SMALL => Sight::TooFar,
            _ => Sight::Plate,
        });
    }
    let bytes = picture.layout.bytes();
    let (mut light, mut glare, mut count) = (0., 0., 0.);
    for row in picture.pixels.chunks(picture.row).take(picture.height) {
        for p in row[..picture.width * bytes].chunks_exact(bytes).step_by(4) {
            let bright = 255. - plate::darkness(p);
            light += bright;
            glare += f64::from(u8::from(bright >= BRIGHT));
            count += 1.;
        }
    }
    Ok(if light / count < DARK {
        Sight::TooDark
    } else if glare / count > 0.1 {
        Sight::Glare
    } else {
        Sight::Nothing
    })
}

/// The same for a frame as the camera gives it: how bright each pixel is, and a color for each block of four, in the range
/// of video (16 to 235). It is halved on the way.
pub fn look_at_camera(
    bright: &[u8],
    bright_row: usize,
    color: &[u8],
    color_row: usize,
    width: usize,
    height: usize,
) -> Result<Sight, Reason> {
    let (w, h) = (width / 2, height / 2);
    if w == 0
        || h == 0
        || bright_row < width
        || color_row < w * 2
        || bright.len() / height < bright_row
        || color.len() / h < color_row
    {
        return Err(crate::clip::UNREADABLE);
    }
    let mut pixels = Vec::with_capacity(w * h * 3);
    for y in 0..h {
        for x in 0..w {
            let at = 2 * y * bright_row + 2 * x;
            let sum: u32 = [at, at + 1, at + bright_row, at + bright_row + 1]
                .iter()
                .map(|&i| u32::from(bright[i]))
                .sum();
            let light = 1.164 * (f64::from(sum) / 4. - 16.);
            let i = y * color_row + 2 * x;
            let (b, r) = (f64::from(color[i]) - 128., f64::from(color[i + 1]) - 128.);
            pixels.extend(
                [
                    light + 1.793 * r,
                    light - 0.213 * b - 0.533 * r,
                    light + 2.112 * b,
                ]
                .map(|v| v as u8),
            );
        }
    }
    look(&Picture::new(&pixels, w, h, w * 3, crate::Layout::Rgb)?)
}
