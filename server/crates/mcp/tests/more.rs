//! What `src/tests.rs` doesn't cover. That file is the same in every app that has this crate.
#![allow(clippy::indexing_slicing, clippy::panic)]
use mcp::{About, Headers, Message, Reply, read};
use serde_json::{Value, json};

/// Asks for the tool "week", as a client of the newest version or of one before it.
fn week(is_newest: bool, name: &str, arguments: Value) -> Message {
    let newest = "2026-07-28";
    let meta = json!({
        "io.modelcontextprotocol/protocolVersion": newest,
        "io.modelcontextprotocol/clientCapabilities": {},
    });
    let mut params = json!({ "name": "week", "arguments": arguments });
    if is_newest {
        params["_meta"] = meta;
    }
    let method = "tools/call";
    let body = json!({ "jsonrpc": "2.0", "id": 7, "method": method, "params": params });
    let headers = Headers {
        version: is_newest.then_some(newest),
        method: Some(method),
        name: Some(name),
    };
    let about = About {
        name: "invented",
        version: "1",
        instructions: "Ask.",
        tools: vec![json!({ "name": "week", "inputSchema": { "type": "object" } })],
    };
    read(headers, body.to_string().as_bytes(), &about)
}

/// The status, the code and the ID of a refusal.
fn refused(message: Message) -> (u16, Value, Value) {
    match message {
        Message::Done(Reply { status, body }) => {
            let body = body.unwrap_or_default();
            (status, body["error"]["code"].clone(), body["id"].clone())
        }
        other => panic!("{other:?}"),
    }
}

#[test]
fn only_the_exact_form_of_base64_is_read() {
    // The other case, something that isn't Base64, more after the end, and no sign that it is Base64.
    for name in [
        "=?BASE64?d2Vlaw==?=",
        "=?base64?*?=",
        "=?base64?d2Vlaw==?=!",
        "d2Vlaw==",
    ] {
        let expected = (400, json!(-32020), json!(7));
        assert_eq!(refused(week(true, name, json!({}))), expected, "{name}");
    }
}

#[test]
fn a_tool_gets_an_object_or_is_not_used() {
    for arguments in [json!([]), json!("2026-03-04"), json!(1), json!(true)] {
        for is_newest in [true, false] {
            let expected = (400, json!(-32602), json!(7));
            let asked = week(is_newest, "week", arguments.clone());
            assert_eq!(refused(asked), expected, "{arguments}");
        }
    }
}
