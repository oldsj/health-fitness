//! The sync server. Every request comes in here, and gets past `route` only with what its route needs:
//! nothing, a registered phone's sign-in with Cloudflare Access, a person's sign-in for Claude and their yes, or
//! both a person's sign-in and the operator's key.
mod backup;
mod claude;
mod crash;
mod database;
mod directory;
mod fault;
mod file;
mod history;
mod http;
mod log;
mod look;
mod object;
mod outgoing;
mod routes;
mod rows;
mod runtime;
mod seal;
mod sign_in;
mod store;

use directory::{Call, Caller, ask, now};
use fault::{Answer, Outcome, answer, bad_request, refuse, respond};
use http::{need_id, read_object, source};
use log::Facts;
use records::json::Value;
use routes::{Device, Operator, Route};
use serde_json::json;
use worker::{Env, Request, Response, Result};

// `event` writes code that logs the text of an error. `answer` has none.
#[expect(clippy::disallowed_macros, reason = "the code that `event` writes")]
mod entry {
    use worker::{Context, Env, Request, Response, Result, event};

    #[event(fetch)]
    async fn fetch(request: Request, env: Env, _: Context) -> Result<Response> {
        crate::receive(&request, &env).await
    }
}

async fn receive(request: &Request, env: &Env) -> Result<Response> {
    crash::drop_other_hooks();
    let started = now();
    // For this request's log line: IDs, counts and sizes only.
    let mut facts = Facts::new();
    facts.insert("route".into(), "none".into());
    let answer = route(request, env, &mut facts).await;
    let response = respond(answer, "request_failed")?;
    facts.insert("status".into(), response.status_code().into());
    facts.insert("ms".into(), (now() - started).into());
    log::log("request", facts.into());
    Ok(response)
}

async fn route(request: &Request, env: &Env, facts: &mut Facts) -> Answer {
    // The runtime's own word for the method: the crate reads one that it doesn't know as GET.
    let (method, path) = (request.inner().method(), request.path());
    let Some((name, route)) = routes::find(&method, &path) else {
        return refuse(404, "not_found");
    };
    // The last part of a path can be an ID, so the log gets the route's name and not the path.
    facts.insert("route".into(), name.into());
    match route {
        Route::Health => {
            let mut health = json!({ "ok": true });
            if let Some(health) = health.as_object_mut() {
                health.extend(ask::<Facts>(env, &Call::Health).await?);
            }
            answer(health)
        }
        Route::Device(route) => {
            let client_id = sign_in::need_phone(request, env).await?;
            // Unknown or revoked: the same answer as without a sign-in.
            let Some(caller): Option<Caller> = ask(env, &Call::Who { client_id }).await? else {
                return refuse(401, "unauthorized");
            };
            facts.insert("device_id".into(), caller.device_id.as_str().into());
            facts.insert("store_id".into(), caller.store_id.as_str().into());
            for_device(route, caller, request, env, facts).await
        }
        Route::Operator(route) => {
            let person = sign_in::need_person(request, env).await?;
            need_operator(request, env).await?;
            for_operator(route, person, request, env).await
        }
        Route::Claude => claude::message(request, env, facts).await,
        Route::ClaudeSignsIn => claude::signs_in(request, env),
        Route::NoStream => refuse(405, "method_not_allowed"),
    }
}

/// Only a wrong key is counted and limited, so nobody can lock the operator out.
/// The second of two checks: on its own the key opens nothing.
async fn need_operator(request: &Request, env: &Env) -> Outcome {
    let header = request.headers().get("authorization")?.unwrap_or_default();
    let key = header.strip_prefix("Bearer ").unwrap_or(&header);
    // Without a hash there is no right key.
    let wanted = env.secret("OPERATOR_KEY_HASH").map(|hash| hash.to_string());
    let wanted = runtime::from_hex(wanted.unwrap_or_default().trim());
    if runtime::is_same(&runtime::sha256(key.as_bytes()), &wanted) {
        return Ok(());
    }
    let source = source(request)?;
    // The directory refuses: with the same 401 as without a sign-in or, after too many wrong keys, 429.
    ask::<()>(env, &Call::WrongKey { source }).await?;
    refuse(401, "unauthorized") // even if it didn't
}

async fn for_device(
    route: Device<'_>,
    caller: Caller,
    request: &Request,
    env: &Env,
    facts: &mut Facts,
) -> Answer {
    let user_id = caller.user_id.clone();
    match route {
        Device::Sync => store::sync(env, caller, request, facts).await,
        Device::Export => {
            let line = object::line(&store::Call::Export)?;
            let file = object::send(store::store(env, &caller.store_id), line).await?;
            Ok(file.into_parts().1)
        }
        Device::List => {
            let mut devices: Vec<Facts> = ask(env, &Call::Devices { user_id }).await?;
            for device in &mut devices {
                let this = device.get("id").is_some_and(|id| *id == caller.device_id);
                device.insert("this_device".into(), this.into());
            }
            answer(json!({ "devices": devices }))
        }
        Device::Revoke(id) => {
            let device_id = id.to_owned();
            if !records::is_id(id) || !ask(env, &Call::Revoke { device_id, user_id }).await? {
                return refuse(404, "no_such_device");
            }
            facts.insert("revoked_id".into(), id.into());
            answer(json!({ "revoked": true }))
        }
        Device::DeleteAccount => answer(ask(env, &Call::DeleteAccount { user_id }).await?),
        Device::Claude => answer(ask(env, &Call::Claude { user_id }).await?),
        Device::ShareWithClaude => {
            let body = read_object(request, &["list", "share", "since"]).await?;
            let share = claude::shared(&body)?;
            let call = Call::ShareWithClaude {
                user_id,
                device_id: caller.device_id,
                share,
                saw_since: claude::saw_since(&body)?,
            };
            answer(ask(env, &call).await?)
        }
        Device::StopClaude => answer(ask(env, &Call::StopClaude { user_id }).await?),
    }
}

async fn for_operator(route: Operator<'_>, person: String, request: &Request, env: &Env) -> Answer {
    let call = match route {
        Operator::Status => Call::Status,
        Operator::RegisterDevice => {
            let body = read_object(request, &["client_id", "name", "user_id"]).await?;
            let field = |name| body.get(name).and_then(Value::as_text);
            let Some(client_id) = field("client_id").filter(|id| is_client_id(id)) else {
                return bad_request("#/client_id");
            };
            let is_name = js_sys::RegExp::new(r"^[^\p{C}]{1,40}$", "u");
            let Some(name) = field("name").filter(|name| is_name.test(name)) else {
                return bad_request("#/name");
            };
            let user_id = match body.get("user_id") {
                Some(id) => Some(need_id(id.as_text(), "user_id")?.into()),
                None => None,
            };
            Call::Register {
                client_id: client_id.into(),
                name: name.into(),
                user_id,
            }
        }
        Operator::BackUp => Call::BackUpNow,
        Operator::Restore => {
            let body = read_object(request, &["backup", "store_id", "as_copy"]).await?;
            let backup = body
                .get("backup")
                .and_then(Value::as_text)
                .unwrap_or_default();
            if !is_backup(backup) {
                return bad_request("#/backup");
            }
            let as_copy = match body.get("as_copy") {
                None => false,
                Some(Value::Bool(as_copy)) => *as_copy,
                Some(_) => return bad_request("#/as_copy"),
            };
            let store_id = need_id(body.get("store_id").and_then(Value::as_text), "store_id")?;
            Call::Restore {
                backup: backup.into(),
                store_id: store_id.into(),
                as_copy,
            }
        }
        Operator::SwitchStore(id) => {
            let body = read_object(request, &["store_id", "replaces"]).await?;
            let user_id = need_id(Some(id), "user_id")?.into();
            let store_id = need_id(body.get("store_id").and_then(Value::as_text), "store_id")?;
            let replaces = match body.get("replaces") {
                Some(Value::Null) => None,
                id => Some(need_id(id.and_then(Value::as_text), "replaces")?.into()),
            };
            Call::SwitchStore {
                user_id,
                store_id: store_id.into(),
                replaces,
            }
        }
        Operator::DeleteStore(id) => Call::DeleteStore {
            store_id: need_id(Some(id), "store_id")?.into(),
        },
        Operator::RevokeDevice(id) => Call::RevokeAny {
            device_id: need_id(Some(id), "device_id")?.into(),
        },
        Operator::LinkPerson(id) => Call::LinkPerson {
            user_id: need_id(Some(id), "user_id")?.into(),
            person,
        },
        Operator::UnlinkPerson(id) => Call::UnlinkPerson {
            user_id: need_id(Some(id), "user_id")?.into(),
        },
    };
    answer(ask(env, &call).await?)
}

/// `<letters and digits>.access`, as Cloudflare makes them. No Client Secret looks like that, so one that
/// was sent here by mistake is never stored.
fn is_client_id(id: &str) -> bool {
    id.strip_suffix(".access").is_some_and(|id| {
        (1..=64).contains(&id.len()) && id.bytes().all(|byte| byte.is_ascii_alphanumeric())
    })
}

/// `<user>/20260301T063000123Z.sealed`
fn is_backup(name: &str) -> bool {
    let is_time = |time: &str| {
        time.len() == 19
            && time.bytes().enumerate().all(|(i, byte)| match i {
                8 => byte == b'T',
                18 => byte == b'Z',
                _ => byte.is_ascii_digit(),
            })
    };
    name.split_once('/').is_some_and(|(user, file)| {
        records::is_id(user) && file.strip_suffix(".sealed").is_some_and(is_time)
    })
}
