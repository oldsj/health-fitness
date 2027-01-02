//! A clip, frame by frame.
use crate::{Point, Reason, Sample, cadence, clean, dark, lowered, plate, track};

pub(crate) const UNREADABLE: Reason = "Could not read the video.";
/// The longest side of a frame. The steps for finding an edge are made for pictures up to this size.
const LARGEST: usize = 960;
/// Two minutes at 240 frames a second. With four plates in each, their edges take about 200 MB.
const MOST: usize = 28_800;

/// What the pictures can't show.
#[derive(Clone, Copy, Debug)]
pub struct Setup {
    /// Across the whole plate: 450 for a full-size one.
    pub plate_mm: f64,
    /// Degrees, positive if an upright slopes to the right at the top. Without it 0 is used, and sideways is rough.
    pub lean: Option<f64>,
    /// Degrees, positive looking up. Without it, it is worked out from how the plate's size changes with its height.
    pub tilt: Option<f64>,
    /// The plate's hue in degrees, such as 30 for orange. Only needed if another round thing moves too. With it, nothing of
    /// another color counts, nor a dark plate.
    pub hue: Option<f32>,
    /// How many quarter turns to the right make a frame stand upright. Phones save what the sensor sees, which is lying on
    /// its side when the phone is upright.
    pub turns: u8,
}

impl Default for Setup {
    fn default() -> Self {
        Self {
            plate_mm: 450.,
            lean: None,
            tilt: None,
            hue: None,
            turns: 0,
        }
    }
}

/// The lifter's side in the picture. Heights and speeds don't need it, and the path can't tell it for certain: a bar that
/// swings away first looks like one that is pulled in, filmed from the other side.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Side {
    Left,
    Right,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Layout {
    /// 3 bytes, from ffmpeg.
    Rgb,
    /// 4 bytes, from the phone.
    Bgra,
}

/// A frame, only for as long as it is looked at.
#[derive(Clone, Copy)]
pub struct Picture<'a> {
    pub(crate) pixels: &'a [u8],
    pub(crate) width: usize,
    pub(crate) height: usize,
    /// Bytes from one row to the next, which can be more than the row needs.
    pub(crate) row: usize,
    pub(crate) layout: Layout,
}

impl<'a> Picture<'a> {
    pub fn new(
        pixels: &'a [u8],
        width: usize,
        height: usize,
        bytes_per_row: usize,
        layout: Layout,
    ) -> Result<Self, Reason> {
        // 1 to 960, so nothing below can overflow.
        if ![width, height].iter().all(|s| (1..=LARGEST).contains(s))
            || bytes_per_row < width * layout.bytes()
            || pixels.len() / height < bytes_per_row
        {
            return Err(UNREADABLE);
        }
        Ok(Self {
            pixels,
            width,
            height,
            row: bytes_per_row,
            layout,
        })
    }
}

impl Layout {
    pub(crate) fn bytes(self) -> usize {
        match self {
            Self::Rgb => 3,
            Self::Bgra => 4,
        }
    }
}

/// The plates in one frame, as edges.
pub struct Frame {
    pub(crate) time: f64,
    pub(crate) plates: Vec<plate::Plate>,
    /// Found by their edge alone. Only used if no plate with a color moved.
    pub(crate) dark: Vec<plate::Plate>,
    size: (usize, usize),
}

impl Frame {
    /// This is where nearly all of the time goes. `hue` as in the setup.
    pub fn new(time: f64, picture: &Picture, hue: Option<f32>) -> Self {
        Self {
            time,
            plates: plate::find(picture, hue),
            dark: if hue.is_none() {
                dark::find(picture)
            } else {
                Vec::new()
            },
            size: (picture.width, picture.height),
        }
    }
}

pub struct Clip {
    setup: Setup,
    size: Option<(usize, usize)>,
    frames: Vec<Frame>,
}

/// The plate in the upright picture, to draw over the video. A path starts in its middle, and its radius is half of
/// `plate_mm`, so the path can be drawn with it too.
#[derive(Clone, Copy, Debug)]
pub struct Circle {
    /// Seconds in the clip: where the first rep begins.
    pub time: f64,
    /// The middle from the left, the middle from the top, and the radius. All three are parts of the picture's width.
    pub x: f64,
    pub y: f64,
    pub radius: f64,
}

/// The reps in a clip.
#[derive(Debug)]
pub struct Set<Rep> {
    /// Frames a second.
    pub rate: f64,
    /// Degrees, given or worked out.
    pub tilt: f64,
    pub plate: Circle,
    pub reps: Vec<Rep>,
}

impl Clip {
    pub fn new(setup: Setup) -> Result<Self, Reason> {
        if !(100.0..=600.).contains(&setup.plate_mm) {
            return Err("Check the plate diameter in millimeters.");
        }
        let within = |angle: Option<f64>, most: f64| angle.unwrap_or(0.).abs() <= most;
        if !within(setup.lean, 45.) || !within(setup.tilt, 20.) {
            return Err("Level the camera and check the angles.");
        }
        if setup.hue.is_some_and(|c| !(0.0..360.).contains(&c)) {
            return Err("Check the color.");
        }
        Ok(Self {
            setup,
            size: None,
            frames: Vec::new(),
        })
    }

    /// Looks at a frame and keeps what it found. `time` is when it was captured, in seconds.
    pub fn add(&mut self, time: f64, picture: &Picture) -> Result<(), Reason> {
        self.keep(Frame::new(time, picture, self.setup.hue))
    }

    /// Keeps a frame that was looked at elsewhere, for a caller that looks at several at once. They can come in any order.
    pub fn keep(&mut self, frame: Frame) -> Result<(), Reason> {
        if *self.size.get_or_insert(frame.size) != frame.size {
            return Err(UNREADABLE);
        }
        if self.frames.len() >= MOST {
            return Err("The clip is too long. Film one set at a time.");
        }
        self.frames.push(frame);
        Ok(())
    }

    /// The power cleans, from every `step`th frame.
    pub fn cleans(&self, step: usize) -> Result<Set<clean::Rep>, Reason> {
        self.set(
            step,
            |samples| clean::measure(samples, self.setup.plate_mm / 2000.),
            |rep| &rep.path,
        )
    }

    /// The reps of a squat, a bench press or another lift that is lowered first, from every `step`th frame.
    pub fn lowered(&self, step: usize) -> Result<Set<lowered::Rep>, Reason> {
        self.set(step, lowered::measure, |rep| &rep.path)
    }

    fn set<Rep>(
        &self,
        step: usize,
        measure: impl Fn(&[Sample]) -> Result<Vec<Rep>, Reason>,
        path: impl Fn(&Rep) -> &[Point],
    ) -> Result<Set<Rep>, Reason> {
        let mut frames: Vec<_> = self.frames.iter().collect();
        frames.sort_by(|a, b| a.time.total_cmp(&b.time));
        let frames: Vec<_> = frames.into_iter().step_by(step.max(1)).collect();
        let rate = cadence(&frames.iter().map(|f| f.time).collect::<Vec<_>>())?;
        let (width, height) = self.size.ok_or(UNREADABLE)?;
        let camera = track::Camera {
            center: ((width - 1) as f64 / 2., (height - 1) as f64 / 2.),
            // Turning a few edges is cheaper than turning every picture.
            lean: self.setup.lean.unwrap_or(0.) - 90. * f64::from(self.setup.turns),
            tilt: self.setup.tilt,
            radius: self.setup.plate_mm / 2000.,
        };
        let (samples, tilt, active) = track::positions(&frames, &camera)?;
        let reps = measure(&samples)?;
        let start = reps.first().and_then(|rep| path(rep).first());
        let time = start.ok_or(UNREADABLE)?.time;
        let (_, plate) = active
            .iter()
            .rfind(|(i, _)| frames[*i].time <= time)
            .ok_or(UNREADABLE)?;
        let (mut x, mut y) = (plate.circle.0 + 0.5, plate.circle.1 + 0.5);
        let (mut width, mut height) = (width as f64, height as f64);
        for _ in 0..self.setup.turns % 4 {
            (x, y, width, height) = (height - y, x, height, width);
        }
        Ok(Set {
            rate,
            tilt,
            plate: Circle {
                time,
                x: x / width,
                y: y / width,
                radius: plate.circle.2 / width,
            },
            reps,
        })
    }
}
