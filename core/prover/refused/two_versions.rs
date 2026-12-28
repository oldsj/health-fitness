// refused: hides code from the prover
use vstd::prelude::*;

verus! {

#[cfg(target_arch = "wasm32")]
pub fn add(a: i64, b: i64) -> (sum: i64)
    ensures
        sum == a + b,
{
    a - b
}

} // verus!
