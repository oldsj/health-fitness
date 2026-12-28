//! Whole meters for the last gate (`crates/gate`), which knows no fractions. Each is rounded to the safe
//! side.

/// For a limit, and for the runs that a limit is worked out from: never more than there was.
pub fn meters_at_most(km: f64) -> u32 {
    // Too large, negative and not a number become the largest, 0 and 0.
    (km * 1_000.0) as u32
}

/// For a run that is planned, and for what counts against a limit: never less than there was.
pub fn meters_at_least(km: f64) -> u32 {
    if km.is_nan() {
        return u32::MAX;
    }
    let meters = meters_at_most(km);
    if f64::from(meters) < km * 1_000.0 {
        meters.saturating_add(1)
    } else {
        meters
    }
}

#[cfg(test)]
mod tests {
    use super::{meters_at_least, meters_at_most};

    #[test]
    fn rounds_to_the_safe_side() {
        for (km, most, least) in [
            (5.0, 5_000, 5_000),
            (4.9999, 4_999, 5_000),
            (0.0004, 0, 1),
            (0.0, 0, 0),
            (-1.0, 0, 0),
            (1e12, u32::MAX, u32::MAX),
            (f64::INFINITY, u32::MAX, u32::MAX),
            // As a limit it is none, and as something that counts against one it is all.
            (f64::NAN, 0, u32::MAX),
        ] {
            assert_eq!(
                (meters_at_most(km), meters_at_least(km)),
                (most, least),
                "{km}"
            );
        }
        for meters in (0..200_000).step_by(7) {
            // In tenths of a meter, so that most don't come out even.
            let km = f64::from(meters) / 10_000.0;
            let (most, least) = (meters_at_most(km), meters_at_least(km));
            assert!(f64::from(most) <= km * 1_000.0 && km * 1_000.0 <= f64::from(least));
            assert!(least - most <= 1);
        }
    }
}
