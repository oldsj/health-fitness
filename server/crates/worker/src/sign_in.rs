//! Who signed in with Cloudflare Access, a person or a phone: the token it adds to each request, checked
//! again here.
//!
//! A person signs in for the operator's routes. A phone has a service token of its own, which the owner
//! makes at Cloudflare. For Claude a person signs in too, once: Access gives Claude what it needs to come
//! back, and nothing of that is here. Each of the three has an application there, and a token for one
//! never opens another.
//!
//! Access itself stops whoever isn't on its list. We check its token too, so that the routes stay shut
//! if Access is ever missing or set up wrong. The check is the `jsonwebtoken` crate's: write no sign-in
//! code here, and no way around it, not even for this machine. Tests and scripts have a stand-in for
//! Access with a key of its own, see test/access.ts.
use crate::{
    fault::{Fault, Outcome, refuse},
    log, outgoing,
};
use jsonwebtoken::{Algorithm, DecodingKey, Validation, decode, decode_header, jwk::Jwk};
use serde::Deserialize;
use std::{cell::RefCell, panic::Location};
use worker::{Date, Env, Request};

const KEEP_KEYS_MS: u64 = 60 * 60 * 1000;
const ASK_AT_MOST_EVERY_MS: u64 = 60 * 1000;
/// Until there is an answer. Whoever asked may be gone, and then none comes.
const WAIT_FOR_ANSWER_MS: u64 = 1000;

#[derive(Deserialize)]
struct Claims {
    /// Only a person has one.
    email: Option<String>,
    /// The Client ID, if it was a service token. `sub` is empty then.
    common_name: Option<String>,
    sub: Option<String>,
}

#[derive(Deserialize)]
struct Keys {
    keys: Vec<serde_json::Value>,
}

struct Known {
    keys: Vec<(String, DecodingKey)>,
    fetched: u64,
    ask_again: u64,
}

thread_local! {
    /// Access's public keys, kept while this copy of the Worker lives. Nothing about a person is ever
    /// kept like this: other people's requests share the memory.
    static KNOWN: RefCell<Known> = const { RefCell::new(Known { keys: Vec::new(), fetched: 0, ask_again: 0 }) };
}

/// The header that Access sets. Never the ones with only an address or an ID in them, which anyone could
/// write.
const TOKEN: &str = "Cf-Access-Jwt-Assertion";

/// The person that Access let in for the operator's routes, by the ID that it has for them. The answer to
/// anyone else doesn't say what was wrong.
pub async fn need_person(request: &Request, env: &Env) -> Outcome<String> {
    if let Some(token) = request.headers().get(TOKEN)?
        && let Ok(claims) = check(&token, env, "ACCESS_AUD").await
        && let Some(person) = person(claims)
    {
        return Ok(person);
    }
    refuse(401, "unauthorized")
}

/// The person that signed in for Claude, by the same ID. Whose records that opens, if anyone's, is for the
/// directory to say.
pub async fn need_claude(request: &Request, env: &Env) -> Outcome<String> {
    let Some(token) = request.headers().get(TOKEN)? else {
        return refuse(401, "unauthorized");
    };
    let claims = check(&token, env, "ACCESS_CLAUDE_AUD").await?;
    person(claims).map_or_else(|| refuse(401, "unauthorized"), Ok)
}

/// Their ID at Access, which stays the same for one address in one account. Not the address: nobody has to
/// know that here. `None` for a service token.
fn person(claims: Claims) -> Option<String> {
    let is_person = claims.common_name.is_none() && claims.email?.contains('@');
    claims.sub.filter(|sub| is_person && !sub.is_empty())
}

/// Where Claude can sign in: the address of the team, if there is an application for it.
pub fn claude_signs_in_at(env: &Env) -> Option<String> {
    let team = setting(env, "ACCESS_TEAM");
    let is_set_up = !team.is_empty() && !setting(env, "ACCESS_CLAUDE_AUD").is_empty();
    is_set_up.then_some(team)
}

/// The Client ID of the phone that Access let in. Whose phone that is, if anyone's, is for the directory
/// to say. The Client Secret is only for Access: never read or log its header.
pub async fn need_phone(request: &Request, env: &Env) -> Outcome<String> {
    let Some(token) = request.headers().get(TOKEN)? else {
        return refuse(401, "unauthorized");
    };
    let claims = check(&token, env, "ACCESS_PHONE_AUD").await?;
    let is_person = claims.email.is_some() || claims.sub.is_some_and(|sub| !sub.is_empty());
    match claims.common_name {
        Some(client_id) if !is_person && !client_id.is_empty() => Ok(client_id),
        _ => refuse(401, "unauthorized"),
    }
}

/// A setting's value. One that is missing counts as empty.
fn setting(env: &Env, name: &str) -> String {
    env.var(name)
        .map_or(String::new(), |value| value.to_string())
}

/// What a valid token says. `application` names the setting with the tag of the one it has to be for.
/// 401 for any other token, and 503 if we couldn't check it, so that a phone doesn't take that for a no.
async fn check(token: &str, env: &Env, application: &str) -> Outcome<Claims> {
    let (team, audience) = (setting(env, "ACCESS_TEAM"), setting(env, application));
    if team.is_empty() || audience.is_empty() {
        return refuse(401, "unauthorized"); // not set up yet, so nobody gets in
    }
    // All we take from the token before it is checked, and only to choose among the team's own keys.
    let Some(id) = decode_header(token).ok().and_then(|head| head.kid) else {
        return refuse(401, "unauthorized");
    };
    let key = key(&id, &team, Date::now().as_millis()).await?;
    let mut wanted = Validation::new(Algorithm::RS256);
    wanted.set_required_spec_claims(&["exp", "iss", "aud"]);
    wanted.set_issuer(&[&team]);
    wanted.set_audience(&[&audience]);
    wanted.validate_nbf = true;
    wanted.leeway = 5; // our clocks may differ a little
    match decode::<Claims>(token, &key, &wanted) {
        Ok(token) => Ok(token.claims),
        Err(_) => refuse(401, "unauthorized"),
    }
}

/// The team's key with this ID. An unknown ID may be a new key, but made-up ones must not make us ask
/// each time, and neither must many at once, or Access when it doesn't answer. So only an answer from
/// just now says that there is no such key: 401. Without one we don't know: 503.
async fn key(id: &str, team: &str, now: u64) -> Outcome<DecodingKey> {
    let find = || {
        KNOWN.with_borrow(|known| {
            let is_kept = now.saturating_sub(known.fetched) < KEEP_KEYS_MS;
            let (_, key) = known.keys.iter().find(|(kid, _)| is_kept && kid == id)?;
            Some(key.clone())
        })
    };
    if let Some(key) = find() {
        return Ok(key);
    }
    if now < KNOWN.with_borrow(|known| known.ask_again) {
        return refuse(503, "try_again");
    }
    KNOWN.with_borrow_mut(|known| known.ask_again = now + WAIT_FOR_ANSWER_MS);
    let fetched = fetch_keys(team).await;
    KNOWN.with_borrow_mut(|known| known.ask_again = now + ASK_AT_MOST_EVERY_MS);
    match fetched {
        Ok(keys) => KNOWN.with_borrow_mut(|known| (known.keys, known.fetched) = (keys, now)),
        Err(fault) => {
            if let Fault::Broken(at) = fault {
                log::failed("access_keys_failed", at);
            }
            return refuse(503, "try_again");
        }
    }
    find().map_or_else(|| refuse(401, "unauthorized"), Ok)
}

/// At least one key. An answer without any is no better than none, and must not replace those we have.
async fn fetch_keys(team: &str) -> Outcome<Vec<(String, DecodingKey)>> {
    let answer = outgoing::get(&format!("{team}/cdn-cgi/access/certs")).await?;
    let mut keys = Vec::new();
    for key in serde_json::from_slice::<Keys>(&answer)?.keys {
        // One of a kind we don't know must not shut out everyone whose token has another.
        if let Ok(jwk) = serde_json::from_value::<Jwk>(key)
            && let Ok(key) = DecodingKey::from_jwk(&jwk)
            && let Some(id) = jwk.common.key_id
        {
            keys.push((id, key));
        }
    }
    if keys.is_empty() {
        return Err(Fault::Broken(Location::caller()));
    }
    Ok(keys)
}
