//! Which records the server takes, and their exact text. No clock, no storage and no network, so it
//! runs and is tested anywhere.
pub mod json;
mod kinds;
pub mod moment;
mod record;
mod schema;

pub use record::{Record, Refused, may_replace, read, read_line};
pub use schema::{Unknown, is_id};
