// refused: a trait, whose functions are not followed
use vstd::prelude::*;

verus! {

pub struct Count(pub i64);

/// Anyone can call it, and it says nothing about the answer.
impl core::ops::Neg for Count {
    type Output = i64;

    fn neg(self) -> i64 {
        0
    }
}

} // verus!
