// refused: possible arithmetic underflow/overflow
use vstd::prelude::*;

verus! {

pub open spec fn zero() -> int {
    0
}

}

/// Outside, after an end marker without its comment: only --no-external-by-default sees it.
fn add(a: i64, b: i64) -> i64 {
    a + b
}
