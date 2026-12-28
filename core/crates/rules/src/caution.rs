//! Signs that today should be easier. One alone is common and usually noise.
use alloc::vec::Vec;

use crate::pain::{PainState, PainStatus};
use crate::wellbeing::Feel;
use crate::{Config, Day, TrainingLevel};

/// What the night says. Swift works it out.
#[derive(Clone, PartialEq, Debug)]
pub struct Recovery {
    pub day: Day,
    pub status: RecoveryStatus,
    /// How long they slept is known. Unknown is not a short night.
    pub knows_sleep: bool,
    pub cautions: Vec<RecoveryCaution>,
}

#[derive(Clone, Copy, PartialEq, Eq, Debug)]
pub enum RecoveryStatus {
    Scored(RecoveryScore),
    /// Last night's data may still arrive.
    Waiting,
    /// No night, or too little to compare it with.
    Unknown,
}

#[derive(Clone, Copy, PartialEq, Eq, Debug)]
pub struct RecoveryScore {
    pub band: RecoveryBand,
    /// It has at least one measure of the heart. Otherwise it is from sleep alone.
    pub has_heart: bool,
    /// Heart rate, HRV and enough nights to compare with. Anything less never counts as good.
    pub is_full: bool,
}

#[derive(Clone, Copy, PartialEq, Eq, Debug)]
pub enum RecoveryBand {
    Ready,
    Low,
    VeryLow,
}

#[derive(Clone, Copy, PartialEq, Eq, Debug)]
pub enum RecoveryCaution {
    Low,
    VeryLow,
    /// On top of `VeryLow`, if the heart measures alone say so on both.
    VeryLowTwoMornings,
    /// Only while there is no usual to compare with. After that, sleep is part of the score.
    SleptShort,
    HrvTrendLow,
}

impl Recovery {
    pub(crate) fn score(&self) -> Option<RecoveryScore> {
        match self.status {
            RecoveryStatus::Scored(score) => Some(score),
            RecoveryStatus::Waiting | RecoveryStatus::Unknown => None,
        }
    }
}

impl TrainingLevel {
    /// A very low score is a day of rest. On Aggressive that takes a full one, because without it
    /// the day is as on Normal.
    pub(crate) fn is_rest(self, score: Option<RecoveryScore>) -> bool {
        score.is_some_and(|it| {
            it.band == RecoveryBand::VeryLow
                && match self {
                    TrainingLevel::Relaxed => true,
                    TrainingLevel::Normal => false,
                    TrainingLevel::Aggressive => it.is_full,
                }
        })
    }

    /// A low score is an easy day.
    pub(crate) fn is_easy(self, score: Option<RecoveryScore>) -> bool {
        self == TrainingLevel::Relaxed && score.is_some_and(|it| it.band == RecoveryBand::Low)
    }
}

#[derive(Clone, Copy, PartialEq, Debug)]
pub enum CautionSign {
    /// From last night.
    Recovery(RecoveryCaution),
    Tired,
    /// This week with today's plan against the usual week: running, or else the load of all training.
    /// They are one sign, because a run is in both.
    HighRatio(f64),
    /// A sore spot in `watch` or worse.
    SoreSpot,
}

impl CautionSign {
    fn points(self) -> i64 {
        match self {
            CautionSign::Recovery(
                RecoveryCaution::VeryLow | RecoveryCaution::VeryLowTwoMornings,
            ) => 2,
            _ => 1,
        }
    }
}

#[derive(Clone, PartialEq, Debug)]
pub struct Caution {
    pub signs: Vec<CautionSign>,
    /// What `HighRatio` is about.
    pub has_run_more: bool,
    pub has_trained_more: bool,
}

impl Caution {
    pub(crate) fn new(
        recovery: Option<&Recovery>,
        feel: Option<Feel>,
        running_ratio: Option<f64>,
        load_ratio: Option<f64>,
        pain: &[PainStatus],
        config: &Config,
    ) -> Caution {
        let is_high = |ratio: &f64| *ratio > config.training.acwr_high;
        let (running, load) = (running_ratio.filter(is_high), load_ratio.filter(is_high));
        let night = recovery.into_iter().flat_map(|it| &it.cautions);
        // Once, however many there are. `worse` and `stop` count too: a day must not get lighter
        // because a spot got more serious.
        let is_sore = pain.iter().any(|it| it.state >= PainState::Watch);
        let signs = night
            .map(|it| CautionSign::Recovery(*it))
            .chain((feel == Some(Feel::Tired)).then_some(CautionSign::Tired))
            .chain(running.or(load).map(CautionSign::HighRatio))
            .chain(is_sore.then_some(CautionSign::SoreSpot));
        Caution {
            signs: signs.collect(),
            has_run_more: running.is_some(),
            has_trained_more: load.is_some(),
        }
    }

    pub fn points(&self) -> i64 {
        self.signs.iter().map(|it| it.points()).sum()
    }
}
