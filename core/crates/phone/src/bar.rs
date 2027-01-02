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

pub(crate) fn guarded<T>(work: impl FnOnce() -> Result<T, bar::Reason>) -> Result<T, BarError> {
    catch_unwind(AssertUnwindSafe(work))
        .unwrap_or(Err("Something went wrong while measuring."))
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
    /// Meters from the floor to the middle of the plate. For a lift that is lowered first, from where the rep began.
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

/// The plate in the upright picture, to draw over the video. The path of the first rep starts in its middle, and its radius
/// is half of the plate's real size, so the path can be drawn with it too.
#[derive(uniffi::Record)]
pub struct BarPlate {
    /// Seconds in the clip: where the first rep begins.
    pub time: f64,
    /// The middle, from the left. This and the next two are parts of the picture's width.
    pub x: f64,
    /// The middle, from the top.
    pub y: f64,
    pub radius: f64,
}

#[derive(uniffi::Record)]
pub struct BarCleans {
    /// Frames a second.
    pub rate: f64,
    /// How far the camera looked up, in degrees: given, or worked out from the plate.
    pub tilt: f64,
    pub plate: BarPlate,
    /// At least one.
    pub reps: Vec<BarClean>,
}

/// One rep of a lift that is lowered first, such as a squat or a bench press.
#[derive(uniffi::Record)]
pub struct BarLowered {
    /// Down and up. Zero is where the bar was before it went down, both ways, so heights here are negative.
    pub path: Vec<BarPoint>,
    /// Seconds on the way down.
    pub down: f64,
    /// Seconds without moving at the bottom. A few hundredths for a bar that turns at once.
    pub pause: f64,
    /// Seconds on the way up.
    pub up: f64,
    /// Meters, of the way up.
    pub distance: f64,
    /// Meters a second, of the way up.
    pub average_speed: f64,
    /// The fastest moment of the way up.
    pub peak: BarPoint,
    /// The plate was hidden for a moment, so this rep is rougher than the others.
    pub interrupted: bool,
}

#[derive(uniffi::Record)]
pub struct BarLoweredSet {
    /// Frames a second.
    pub rate: f64,
    /// How far the camera looked up, in degrees: given, or worked out from the plate.
    pub tilt: f64,
    pub plate: BarPlate,
    /// At least one.
    pub reps: Vec<BarLowered>,
}

impl From<bar::Circle> for BarPlate {
    fn from(c: bar::Circle) -> Self {
        Self {
            time: c.time,
            x: c.x,
            y: c.y,
            radius: c.radius,
        }
    }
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

impl From<bar::lowered::Rep> for BarLowered {
    fn from(rep: bar::lowered::Rep) -> Self {
        Self {
            path: rep.path.into_iter().map(Into::into).collect(),
            down: rep.down,
            pause: rep.pause,
            up: rep.up,
            distance: rep.distance,
            average_speed: rep.average,
            peak: rep.peak.into(),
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

/// What a frame of the camera shows before a set is filmed.
#[derive(uniffi::Enum)]
pub enum BarSight {
    Plate,
    TooClose,
    TooFar,
    TooDark,
    /// Strong light, and no plate to be seen.
    Glare,
    Nothing,
}

/// Looks for the plate in one frame of an upright phone: how bright each pixel is, and a color for each block of four, in
/// the range of video. It is only read during this call.
#[uniffi::export]
pub fn bar_sight(
    bright: &[u8],
    bright_row: u32,
    color: &[u8],
    color_row: u32,
    width: u32,
    height: u32,
) -> Result<BarSight, BarError> {
    guarded(|| {
        let [bright_row, color_row, width, height] =
            [bright_row, color_row, width, height].map(|n| n as usize);
        let seen = bar::sight::look_at_camera(bright, bright_row, color, color_row, width, height)?;
        Ok(match seen {
            bar::sight::Sight::Plate => BarSight::Plate,
            bar::sight::Sight::TooClose => BarSight::TooClose,
            bar::sight::Sight::TooFar => BarSight::TooFar,
            bar::sight::Sight::TooDark => BarSight::TooDark,
            bar::sight::Sight::Glare => BarSight::Glare,
            bar::sight::Sight::Nothing => BarSight::Nothing,
        })
    })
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
                plate: cleans.plate.into(),
                reps: cleans.reps.into_iter().map(Into::into).collect(),
            })
        })
    }

    /// The reps of a lift that is lowered first, once every frame is in.
    pub fn lowered(&self) -> Result<BarLoweredSet, BarError> {
        guarded(|| {
            let set = self.clip().lowered(1)?;
            Ok(BarLoweredSet {
                rate: set.rate,
                tilt: set.tilt,
                plate: set.plate.into(),
                reps: set.reps.into_iter().map(Into::into).collect(),
            })
        })
    }
}

impl BarClip {
    fn clip(&self) -> MutexGuard<'_, bar::Clip> {
        self.clip.lock().unwrap_or_else(PoisonError::into_inner)
    }
}
