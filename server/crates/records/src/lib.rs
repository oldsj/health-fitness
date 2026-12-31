//! Which records the server takes, and their exact text. No clock, no storage and no network, so it
//! runs and is tested anywhere.
mod checks;
pub mod json;
mod kinds;
mod merge;
pub mod moment;
mod record;
mod schema;
mod undo;

pub use checks::Sha256;
pub use kinds::{is_reading, keeps_versions};
pub use merge::{Verdict, merged, verdict};
pub use record::{Parts, Record, Refused, parts, read, read_line};
pub use schema::{Unknown, is_id};
pub use undo::{NotPutBack, put_back};
