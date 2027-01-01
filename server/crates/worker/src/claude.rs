//! The address for Claude's own apps: a connector that the person adds there once. One message comes in and one
//! answer goes out. Nothing is kept in between, and Claude can't be sent anything by itself.
//!
//! **Three things have to be there before a record is opened:** a sign-in with Cloudflare Access for this
//! application, a user that the operator linked to that person, and that user's yes, which came from their phone.
//! The yes is asked for with every message, so that switching it off counts from the next one on.
use crate::{
    directory::{Call, Connection, Wants, ask},
    fault::{Answer, Fault, Outcome, answer, bad_request, refuse},
    http,
    log::Facts,
    look::Told,
    object, routes, sign_in,
    store::{self, store},
};
use mcp::{About, Headers, Message, Reply};
use records::json::Value;
use serde_json::json;
use tools::{Group, TOOLS, propose::PROPOSERS};
use worker::{Env, Request, ResponseBody};

/// The most bytes of a message. The longest proposal, 16 weeks, takes about a third of it.
const MAX_BYTES: usize = 64 * 1024;

/// What Claude reads first. Nothing in it is about a person, and it is the same for everybody.
const INSTRUCTIONS: &str = "Training is one person's training app for iPhone and Apple Watch. With these tools you can \
    look at their training and propose changes to their plan.\n\
    \n\
    - Look before you answer: `today` and `week` first, `runs`, `lifts`, `nights`, `goal` or `before` for more.\n\
    - Say what the tools say. The app's rules pick the workouts and set the limits. If a tool says that a limit is on, \
    or that something isn't shared or not known, say so, and send the person to the app. Don't guess, and don't call \
    something safe that you can't see.\n\
    - To change the plan, propose it: `propose_changes` for single things (\"move the lift to Saturday\", \"swap squats \
    for front squats\", \"make Friday easier\"), `propose_week` for whole days or weeks. Call `week` first for its \
    `version`.\n\
    - A proposal changes nothing. The person has to open Training, look at it and confirm it. Always say that, and \
    never that it is done. `week` says later what became of it.\n\
    - You can't set a weight, change a limit or a setting, end a stop for pain or illness, mark a workout as done or \
    change the past. If they ask for that, say that it can only be done in Training.\n\
    - You are not a doctor. For pain that stays, or a warning sign, send them to one.\n\
    - Dates are the person's own. Weeks run from Monday to Sunday.";

const OFF: &str = "Claude is switched off in the Training app, so nothing was looked at. The person can switch it on \
    there, on their iPhone: Settings, then Plan with Claude. Tell them that, and don't try again until they say that it is on.";
const TOO_MUCH: &str =
    "That was too much for one hour, so nothing was looked at. Tell the person to try again later.";

/// Where Claude signs in, for the versions that ask us. Access answers this itself if it covers the whole address
/// of the Worker, and it doesn't if it covers only this route. It says nothing that a sign-in page doesn't.
pub fn signs_in(request: &Request, env: &Env) -> Answer {
    let Some(team) = sign_in::claude_signs_in_at(env) else {
        return refuse(404, "not_found");
    };
    let host = request.url()?.origin().ascii_serialization();
    answer(json!({
        "resource": format!("{host}{}", routes::CLAUDE),
        "authorization_servers": [team],
        "bearer_methods_supported": ["header"],
    }))
}

/// The groups in a phone's yes. It has to be for the list that counts here, because that is what the person saw.
pub fn shared(body: &Value) -> Outcome<Vec<String>> {
    if body.get("list").and_then(Value::as_count) != Some(tools::LIST.into()) {
        let why = json!({ "error": "other_list", "list": tools::LIST });
        return Err(Fault::Refused(409, why));
    }
    let Some(Value::List(groups)) = body.get("share") else {
        return bad_request("#/share");
    };
    let mut share: Vec<String> = Vec::new();
    for group in groups {
        // Nothing has its data yet, and the page doesn't offer it. It opens with a new list.
        let known = Group::ALL
            .iter()
            .filter(|group| **group != Group::WeightAndFood);
        let known = known.map(|group| group.name());
        let mut known = known.filter(|name| group.as_text() == Some(name));
        match known.next() {
            Some(name) if !share.iter().any(|one| one == name) => share.push(name.into()),
            _ => return bad_request("#/share"),
        }
    }
    Ok(share)
}

/// The `since` that the phone saw before the person said yes, or `null`. It has to say which.
pub fn saw_since(body: &Value) -> Outcome<Option<String>> {
    match body.get("since") {
        Some(Value::Null) => Ok(None),
        Some(Value::Text(Some(since))) => Ok(Some(since.clone())),
        _ => bad_request("#/since"),
    }
}

/// Access also takes a cookie, so a page somewhere could make a browser send something here. Claude's apps
/// aren't pages, and never say where they come from.
fn need_no_page(request: &Request) -> Outcome {
    let headers = request.headers();
    let site = headers.get("sec-fetch-site")?;
    if headers.get("origin")?.is_some() || site.is_some_and(|site| site != "none") {
        return refuse(403, "not_from_a_page");
    }
    Ok(())
}

pub async fn message(request: &Request, env: &Env, facts: &mut Facts) -> Answer {
    need_no_page(request)?;
    let person = sign_in::need_claude(request, env).await?;
    let mut body = Vec::new();
    http::read(request, MAX_BYTES, &mut body).await?;
    facts.insert("bytes".into(), body.len().into());
    let header = |name| request.headers().get(name);
    let (version, method) = (header("mcp-protocol-version")?, header("mcp-method")?);
    let name = header("mcp-name")?;
    let headers = Headers {
        version: version.as_deref(),
        method: method.as_deref(),
        name: name.as_deref(),
    };
    let message = mcp::read(headers, &body, &about());

    let wants = match &message {
        Message::Done(_) => Wants::Nothing,
        Message::Use { tool, .. } if PROPOSERS.iter().any(|one| one.name == tool) => {
            Wants::ToPropose
        }
        Message::Use { .. } => Wants::ToLook,
    };
    // Not a 401: signing in again wouldn't help, and Claude would ask the person to do it over and over.
    let known: Option<Connection> = ask(env, &Call::Message { person, wants }).await?;
    let Some(connection) = known else {
        return refuse(403, "nobody_here");
    };
    facts.insert("store_id".into(), connection.store_id.as_str().into());

    let reply = match message {
        Message::Done(_) if connection.is_too_much => return refuse(429, "slow_down"),
        Message::Done(reply) => reply,
        Message::Use { tool, sent, asked } => {
            // It is one of ours, so its name is no text of somebody.
            facts.insert("tool".into(), tool.as_str().into());
            let why = match (connection.is_too_much, connection.share) {
                (true, _) => Err(TOO_MUCH.into()),
                (_, None) => Err(OFF.into()),
                (_, Some(share)) => {
                    let store = store(env, &connection.store_id);
                    match object::ask(store, &store::Call::Claude { tool, sent, share }).await? {
                        Told::Answer(answer) => Ok(answer),
                        Told::Wrong(why) => Err(why),
                    }
                }
            };
            facts.insert("told".into(), why.is_ok().into());
            match why {
                Ok(told) => asked.answer(&told),
                Err(why) => asked.wrong(&why),
            }
        }
    };
    match reply {
        Reply { body: None, .. } => Ok(ResponseBody::Empty),
        Reply {
            status: 200,
            body: Some(body),
        } => answer(body),
        Reply {
            status,
            body: Some(body),
        } => Err(Fault::Refused(status, body)),
    }
}

/// `propose_week` is "Propose week" for a person.
fn title(name: &str) -> String {
    let words = name.replace('_', " ");
    let (first, rest) = words.split_at_checked(1).unwrap_or_default();
    first.to_uppercase() + rest
}

fn about() -> About {
    let look = TOOLS
        .iter()
        .map(|tool| (tool.name, tool.about, tool.takes(), true));
    let propose = PROPOSERS
        .iter()
        .map(|tool| (tool.name, tool.about, tool.takes(), false));
    let tools = look.chain(propose).map(|(name, about, takes, only_reads)| {
        json!({
            "name": name, "title": title(name), "description": about, "inputSchema": takes,
            "annotations": {
                "title": title(name), "readOnlyHint": only_reads, "destructiveHint": false,
                "openWorldHint": false,
            },
        })
    });
    About {
        name: "training",
        version: env!("CARGO_PKG_VERSION"),
        instructions: INSTRUCTIONS,
        tools: tools.collect(),
    }
}
