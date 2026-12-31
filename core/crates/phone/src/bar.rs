//! The path and speed of a bar. See docs/measuring.md.
use std::{
    fmt,
    panic::{AssertUnwindSafe, catch_unwind},
    sync::{Mutex, MutexGuard, PoisonError},
};

/// Why there is no number, in plain words for the user.
#[derive(Debug, uniffi::Error)]
pub enum BarError {
    NoNumber { reason: String },
}

impl fmt::Display for BarError {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        let Self::NoNumber { reason } = self;
        f.write_str(reason)
    }
}

impl std::error::Error for BarError {}

fn guarded<T>(work: impl FnOnce() -> Result<T, bar::Reason>) -> Result<T, BarError> {
    catch_unwind(AssertUnwindSafe(work))
        .unwrap_or(Err("Something went wrong while measuring this clip."))
        .map_err(|reason| BarError::NoNumber {
            reason: reason.into(),
        })
}

/// What the pictures can't show.
#[derive(uniffi::Record)]
pub struct BarSetup {
    /// Across the whole plate, in millimeters: 450 for a full-size one.
    #[uniffi(default = 450.0)]
    pub plate_mm: f64,
    /// Degrees, positive if an upright slopes to the right at the top. Without it, sideways is rough.
    #[uniffi(default = None)]
    pub lean: Option<f64>,
    /// Degrees, positive looking up. Without it, it is worked out from the plate.
    #[uniffi(default = None)]
    pub tilt: Option<f64>,
    /// The plate's hue in degrees, such as 30 for orange. Only needed if another round thing moves too.
    #[uniffi(default = None)]
    pub hue: Option<f32>,
}

/// A place on the bar's path.
#[derive(uniffi::Record)]
pub struct BarPoint {
    /// Seconds in the clip.
    pub time: f64,
    /// Meters to the right in the picture, from where the bar was at the start of the rep.
    pub right: f64,
    /// Meters from the floor to the middle of the plate.
    pub height: f64,
    /// Meters a second. Up is positive.
    pub speed: f64,
}

/// How far the bar was toward the lifter, in meters. Negative is away.
#[derive(uniffi::Record)]
pub struct BarToward {
    /// The closest while the bar rises 12 to 55 cm.
    pub near_knees: f64,
    /// The furthest away from then to the top.
    pub furthest: f64,
    pub at_top: f64,
    pub at_catch: f64,
}

/// One power clean. The program sees only the plate, so nothing here is about the body.
#[derive(uniffi::Record)]
pub struct BarClean {
    /// From lift-off to the catch.
    pub path: Vec<BarPoint>,
    /// The fastest moment of the pull.
    pub peak: BarPoint,
    /// Meters a second, from the floor to the fastest moment.
    pub average_speed: f64,
    /// The highest point.
    pub top: BarPoint,
    /// The lowest point right after that.
    pub caught: BarPoint,
    /// The slow moment between the first and the second pull, if there is a clear one.
    pub between_pulls: Option<BarPoint>,
    /// If the lifter stands on the left in the picture. The clip can't tell, so ask.
    pub lifter_left: BarToward,
    /// If the lifter stands on the right in the picture.
    pub lifter_right: BarToward,
    /// The plate was hidden for a moment, so this rep is rougher than the others.
    pub interrupted: bool,
}

#[derive(uniffi::Record)]
pub struct BarCleans {
    /// Frames a second.
    pub rate: f64,
    /// How far the camera looked up, in degrees: given, or worked out from the plate.
    pub tilt: f64,
    /// At least one.
    pub reps: Vec<BarClean>,
}

impl From<bar::Point> for BarPoint {
    fn from(p: bar::Point) -> Self {
        Self {
            time: p.time,
            right: p.right,
            height: p.height,
            speed: p.speed,
        }
    }
}

impl From<bar::clean::Toward> for BarToward {
    fn from(t: bar::clean::Toward) -> Self {
        Self {
            near_knees: t.near_knees,
            furthest: t.furthest,
            at_top: t.top,
            at_catch: t.catch,
        }
    }
}

impl From<bar::clean::Rep> for BarClean {
    fn from(rep: bar::clean::Rep) -> Self {
        Self {
            lifter_left: rep.toward(bar::Side::Left).into(),
            lifter_right: rep.toward(bar::Side::Right).into(),
            path: rep.path.into_iter().map(Into::into).collect(),
            peak: rep.peak.into(),
            average_speed: rep.average,
            top: rep.top.into(),
            caught: rep.catch.into(),
            between_pulls: rep.transition.map(Into::into),
            interrupted: rep.interrupted,
        }
    }
}

/// Refuses a clip by its frame times alone, before any frame is decoded: the seconds at which its frames were captured, in
/// order.
#[uniffi::export]
pub fn check_bar_times(times: Vec<f64>) -> Result<(), BarError> {
    guarded(|| bar::cadence(&times).map(|_| ()))
}

/// A clip, frame by frame. It keeps the edges of plates and never a picture.
#[derive(uniffi::Object)]
pub struct BarClip {
    hue: Option<f32>,
    clip: Mutex<bar::Clip>,
}

#[uniffi::export]
impl BarClip {
    /// `turns`: how many quarter turns to the right make a frame stand upright.
    #[uniffi::constructor]
    pub fn new(setup: BarSetup, turns: u8) -> Result<Self, BarError> {
        guarded(|| {
            bar::Clip::new(bar::Setup {
                plate_mm: setup.plate_mm,
                lean: setup.lean,
                tilt: setup.tilt,
                hue: setup.hue,
                turns,
            })
        })
        .map(|clip| Self {
            hue: setup.hue,
            clip: Mutex::new(clip),
        })
    }

    /// A frame, as BGRA. It is only read during this call, and not copied. Several can be added at once, in any order.
    pub fn add(
        &self,
        pixels: &[u8],
        width: u32,
        height: u32,
        bytes_per_row: u32,
        time: f64,
    ) -> Result<(), BarError> {
        guarded(|| {
            let picture = bar::Picture::new(
                pixels,
                width as usize,
                height as usize,
                bytes_per_row as usize,
                bar::Layout::Bgra,
            )?;
            let frame = bar::Frame::new(time, &picture, self.hue);
            self.clip().keep(frame)
        })
    }

    /// The power cleans, once every frame is in.
    pub fn cleans(&self) -> Result<BarCleans, BarError> {
        guarded(|| {
            let cleans = self.clip().cleans(1)?;
            Ok(BarCleans {
                rate: cleans.rate,
                tilt: cleans.tilt,
                reps: cleans.reps.into_iter().map(Into::into).collect(),
            })
        })
    }
}

impl BarClip {
    fn clip(&self) -> MutexGuard<'_, bar::Clip> {
        self.clip.lock().unwrap_or_else(PoisonError::into_inner)
    }
}
