//! The last gate: every run that the app plans or offers would pass it. It can only make a run shorter or refuse
//! it, and it works out the limits again by itself, so a mistake before it doesn't get through.
//!
//! `make prove` checks the code against its promises (`ensures`, and the `proof fn`s in `promises.rs`), for every
//! input. What that does and doesn't say is in docs/architecture.md. The app doesn't ask this gate yet.
//!
//! Whole numbers only: meters, days ago and counts. `rules::meters` makes meters out of kilometers.
#![no_std]

extern crate alloc;

pub mod missed;
pub mod promises;
pub mod today;
pub mod week;
