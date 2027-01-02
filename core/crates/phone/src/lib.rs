//! What the phone calls. Everything here can fail with a reason: a mistake in the Rust code, which would be a panic, becomes
//! one too, so it never closes the app.

mod bar;
mod listed;
mod week;
mod wrist;

uniffi::setup_scaffolding!();
