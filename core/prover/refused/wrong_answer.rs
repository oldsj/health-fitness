// refused: postcondition not satisfied
use vstd::prelude::*;

verus! {

/// Says it adds, and is off by one at one value.
pub fn add(a: i64, b: i64) -> (sum: Option<i64>)
    ensures
        sum matches Some(sum) ==> sum == a + b,
{
    if a == 1_234_567 {
        Some(0)
    } else {
        a.checked_add(b)
    }
}

} // verus!
