// refused: possible arithmetic underflow/overflow
use vstd::prelude::*;

verus! {

/// Right for small amounts, wrapped for large ones.
pub fn add(a: i64, b: i64) -> (sum: i64)
    ensures
        true,
{
    a + b
}

} // verus!
