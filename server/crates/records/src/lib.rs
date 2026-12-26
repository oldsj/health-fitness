//! Which records the server takes, and their exact text. No clock, no storage and no network, so it
//! runs and is tested anywhere.
mod checks;
pub mod json;
mod kinds;
mod merge;
pub mod moment;
mod record;
mod schema;

pub use checks::Sha256;
pub use merge::{Verdict, merged, put_back, verdict};
pub use record::{Record, Refused, read, read_line};
pub use schema::{Unknown, is_id};
