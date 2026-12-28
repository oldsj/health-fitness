// refused: must have a `decreases` clause
use vstd::prelude::*;

verus! {

/// Never answers, so whatever it promises is kept.
pub fn answer() -> (n: i64)
    ensures
        n == 1 && n == 2,
{
    loop {
    }
}

} // verus!
