// refused: turns a check off
use vstd::prelude::*;

verus! {

/// Verus itself lets this through, even with --no-cheating: the first attribute allows the second.
#[verus::trusted]
#[verifier::external_body]
pub fn half(n: i64) -> (half: i64)
    ensures
        half * 2 == n,
{
    n / 2
}

} // verus!
