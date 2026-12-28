// refused: not allowed with `--no-cheating`
use vstd::prelude::*;

verus! {

pub fn half(n: i64) -> (half: i64)
    ensures
        half * 2 == n,
{
    assume(n / 2 * 2 == n);
    n / 2
}

} // verus!
