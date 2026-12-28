// refused: asks something of its caller
use vstd::prelude::*;

verus! {

pub fn next(n: i64) -> (next: i64)
    requires
        n < i64::MAX,
    ensures
        next == n + 1,
{
    n + 1
}

} // verus!
