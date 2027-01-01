//! The check of a week that is given, such as one that Claude suggested. See "How far the check is" in
//! docs/planning.md.
use std::{
    fmt,
    panic::{AssertUnwindSafe, catch_unwind},
};

use rules::{DailyInput, WeekCheck, pain::PainRecord};

use crate::listed::{
    RulesAskedDay, RulesConfig, RulesDay, RulesDayLog, RulesPainCheckIn, RulesPainIssue,
    RulesRecovery, RulesVisit, RulesWeek, RulesWellbeingDay, RulesWord,
};

/// A word for each day, as `WeekCheck::words` gives it.
#[uniffi::export]
fn week_words(
    input: RulesInput,
    config: RulesConfig,
    week: RulesWeek,
    days: Vec<RulesAskedDay>,
) -> Result<Vec<RulesDayWord>, RulesError> {
    let work = || {
        let input = input.into();
        let check = WeekCheck {
            input: &input,
            config: &config,
            week: &week,
        };
        let words = check.words(&days).into_iter();
        words
            .map(|(day, word)| RulesDayWord { day, word })
            .collect()
    };
    catch_unwind(AssertUnwindSafe(work)).map_err(|_| RulesError::Broken)
}

/// There is no answer, which never means that something fits.
#[derive(Debug, uniffi::Error)]
pub enum RulesError {
    /// A mistake in the rules.
    Broken,
}

impl fmt::Display for RulesError {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.write_str("The rules gave no answer.")
    }
}

impl std::error::Error for RulesError {}

#[derive(uniffi::Record)]
pub struct RulesDayWord {
    pub day: RulesDay,
    /// `None` for a day that can't be judged.
    pub word: Option<RulesWord>,
}

/// `DailyInput`, with the sore spots as plain values.
#[derive(uniffi::Record)]
pub struct RulesInput {
    pub day: RulesDay,
    pub log: RulesDayLog,
    pub wellbeing: Vec<RulesWellbeingDay>,
    pub pain: Vec<RulesPainRecord>,
    pub has_new_sore_spot: bool,
    pub planned_km: f64,
    pub planned_load: f64,
    pub recovery: Option<RulesRecovery>,
    pub is_race_day: bool,
    pub is_done: bool,
    pub risk_accepted: bool,
    pub days_to_race: Option<i64>,
    pub minutes_available: Option<i64>,
    pub minutes_needed: Option<i64>,
    pub days_since_derived: i64,
}

impl From<RulesInput> for DailyInput {
    fn from(it: RulesInput) -> DailyInput {
        DailyInput {
            day: it.day,
            log: it.log,
            wellbeing: it.wellbeing,
            pain: it.pain.into_iter().map(PainRecord::from).collect(),
            has_new_sore_spot: it.has_new_sore_spot,
            planned_km: it.planned_km,
            planned_load: it.planned_load,
            recovery: it.recovery,
            is_race_day: it.is_race_day,
            is_done: it.is_done,
            risk_accepted: it.risk_accepted,
            days_to_race: it.days_to_race,
            minutes_available: it.minutes_available,
            minutes_needed: it.minutes_needed,
            days_since_derived: it.days_since_derived,
        }
    }
}

#[derive(uniffi::Record)]
pub struct RulesPainRecord {
    pub issue: RulesPainIssue,
    pub check_ins: Vec<RulesPainCheckIn>,
    pub visits: Vec<RulesVisit>,
}

impl From<RulesPainRecord> for PainRecord {
    fn from(it: RulesPainRecord) -> PainRecord {
        let mut record = PainRecord::new(it.issue);
        for check_in in it.check_ins {
            record.add_check_in(check_in);
        }
        for visit in it.visits {
            record.add_visit(visit);
        }
        record
    }
}
