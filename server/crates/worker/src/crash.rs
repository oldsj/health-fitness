//! What happens when the code panics, or runs out of memory or stack.
//!
//! WebAssembly can't carry on after that. worker 0.9.0 leaves the calls that were waiting without
//! an answer, and an alarm that panics isn't run again for minutes. `abortIsolate` ends this copy of
//! the Worker at once: the calls fail, the next one gets a fresh copy, and the alarm is retried.
//! worker's next release does this itself (cloudflare/workers-rs#1206); this file can go then, as
//! long as the message still stays out of the log.
use wasm_bindgen::prelude::*;

#[wasm_bindgen(module = "cloudflare:workers")]
extern "C" {
    #[wasm_bindgen(js_name = abortIsolate)]
    fn abort_isolate(reason: &str);
}

// Running out of memory or stack is an error in JavaScript, where the panic hook doesn't see it.
#[wasm_bindgen(inline_js = "import { abortIsolate } from 'cloudflare:workers';
export function abort_on_error() { addEventListener('error', () => abortIsolate('crash')); }")]
extern "C" {
    fn abort_on_error();
}

#[worker::event(start)]
fn start() {
    std::panic::set_hook(Box::new(|panic| {
        // Only the place: the message can quote what a device sent.
        if let Some(at) = panic.location() {
            crate::log::failed("panic", at);
        }
        abort_isolate("panic");
    }));
    abort_on_error();
}
