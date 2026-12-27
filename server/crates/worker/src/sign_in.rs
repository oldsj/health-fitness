//! Whether a person signed in with Cloudflare Access: the token it adds to each request, checked again
//! here.
//!
//! Access itself stops whoever isn't on its list. We check its token too, so that the operator's routes
//! stay shut if Access is ever missing or set up wrong. The check is the `jsonwebtoken` crate's: write
//! no sign-in code here, and no way around it, not even for this machine. Tests and scripts have a
//! stand-in for Access with a key of its own, see test/access.ts.
use crate::{
    fault::{Fault, Outcome, refuse},
    log, outgoing,
};
use jsonwebtoken::{Algorithm, DecodingKey, Validation, decode, decode_header, jwk::Jwk};
use serde::Deserialize;
use std::cell::RefCell;
use worker::{Date, Env, Request};

const KEEP_KEYS_MS: u64 = 60 * 60 * 1000;
const ASK_AT_MOST_EVERY_MS: u64 = 60 * 1000;
/// Until there is an answer. Whoever asked may be gone, and then none comes.
const WAIT_FOR_ANSWER_MS: u64 = 1000;

#[derive(Deserialize)]
struct Claims {
    email: Option<String>,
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

/// Refuses a request that Access didn't let in for a person. Who it was goes no further than this, and
/// the answer doesn't say what was wrong.
pub async fn need_person(request: &Request, env: &Env) -> Outcome {
    // The header that Access sets. Never the one with only an address in it, which anyone could write.
    if let Some(token) = request.headers().get("Cf-Access-Jwt-Assertion")?
        && let Some(email) = check(&token, env).await
        && email.contains('@')
    {
        return Ok(());
    }
    refuse(401, "unauthorized")
}

/// A setting's value. One that is missing counts as empty.
fn setting(env: &Env, name: &str) -> String {
    env.var(name)
        .map_or(String::new(), |value| value.to_string())
}

/// The address in a valid token, or `None` for any other. A program's token has no address.
async fn check(token: &str, env: &Env) -> Option<String> {
    let (team, audience) = (setting(env, "ACCESS_TEAM"), setting(env, "ACCESS_AUD"));
    if team.is_empty() || audience.is_empty() {
        return None; // not set up yet, so nobody gets in
    }
    // All we take from the token before it is checked, and only to choose among the team's own keys.
    let id = decode_header(token).ok()?.kid?;
    let key = key(&id, &team, Date::now().as_millis()).await?;
    let mut wanted = Validation::new(Algorithm::RS256);
    wanted.set_required_spec_claims(&["exp", "iss", "aud"]);
    wanted.set_issuer(&[&team]);
    wanted.set_audience(&[&audience]);
    wanted.validate_nbf = true;
    wanted.leeway = 5; // our clocks may differ a little
    decode::<Claims>(token, &key, &wanted).ok()?.claims.email
}

/// The team's key with this ID. An unknown ID may be a new key, but made-up ones must not make us ask
/// each time, and neither must many at once, or Access when it doesn't answer.
async fn key(id: &str, team: &str, now: u64) -> Option<DecodingKey> {
    let find = || {
        KNOWN.with_borrow(|known| {
            let is_kept = now.saturating_sub(known.fetched) < KEEP_KEYS_MS;
            let (_, key) = known.keys.iter().find(|(kid, _)| is_kept && kid == id)?;
            Some(key.clone())
        })
    };
    let found = find();
    if found.is_some() || now < KNOWN.with_borrow(|known| known.ask_again) {
        return found;
    }
    KNOWN.with_borrow_mut(|known| known.ask_again = now + WAIT_FOR_ANSWER_MS);
    let fetched = fetch_keys(team).await;
    KNOWN.with_borrow_mut(|known| {
        known.ask_again = now + ASK_AT_MOST_EVERY_MS;
        match fetched {
            Ok(keys) => (known.keys, known.fetched) = (keys, now),
            Err(Fault::Broken(at)) => log::failed("access_keys_failed", at),
            Err(Fault::Refused(..)) => {}
        }
    });
    find()
}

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
    Ok(keys)
}
