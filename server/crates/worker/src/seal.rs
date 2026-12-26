//! Everything that a store keeps and every backup is sealed before it is written: encrypted with
//! AES-256-GCM and our own keys, which are not where the data is. Nothing is written without a key.
//!
//! The Worker has one secret, `DATA_KEYS`, with one or more keys: 64 hex digits each, the newest
//! first, with a space between them. None of them seals anything itself. Each store and each backup
//! has keys of its own, derived from them, so a value opens only where it was sealed.
//!
//! A sealed value is the name of its key (4 bytes), a random nonce (12), the encrypted text and the
//! tag (16). The tag covers the value's place too, so it can't be passed off as another.
use crate::{
    fault::{Fault, Outcome},
    runtime::{decrypt, encrypt, from_hex, hex, key_for, keyed_hash, random},
};
use std::panic::Location;
use worker::Env;

const SECRET: &str = "DATA_KEYS";
const KEY: usize = 32;
const NAME: usize = 4;
const NONCE: usize = 12;
const TAG: usize = 16;
/// How much longer a sealed value is than what is in it.
pub const EXTRA: usize = NAME + NONCE + TAG;

struct Key {
    name: Vec<u8>,
    key: Vec<u8>,
}

/// The keys of the Worker, or of one thing, the newest first.
pub struct Keys(Vec<Key>);

/// Why a value doesn't open.
pub enum Unopened {
    /// None of our keys has this name.
    UnknownKey,
    /// It was changed, or belongs somewhere else.
    Damaged,
}

impl From<Unopened> for Fault {
    #[track_caller]
    fn from(_: Unopened) -> Self {
        Self::Broken(Location::caller())
    }
}

impl Keys {
    /// Fails if there is no key, or if any of them isn't one.
    #[track_caller]
    pub fn of(env: &Env) -> Outcome<Self> {
        let secret = env.secret(SECRET)?.to_string();
        let keys = secret.split_whitespace().map(|digits| {
            let key = from_hex(digits);
            let mut name = key_for(&key, "name");
            name.truncate(NAME);
            (key.len() == KEY).then_some(Key { name, key })
        });
        let keys = keys.collect::<Option<Vec<_>>>();
        match keys.filter(|keys| !keys.is_empty()) {
            Some(keys) => Ok(Self(keys)),
            None => Err(Fault::Broken(Location::caller())),
        }
    }

    /// The keys that are for one thing only.
    pub fn only_for(&self, purpose: &str) -> Self {
        let keys = self.0.iter().map(|Key { name, key }| Key {
            name: name.clone(),
            key: key_for(key, purpose),
        });
        Self(keys.collect())
    }

    /// Their names, which say nothing about the keys.
    pub fn names(&self) -> impl Iterator<Item = String> {
        self.0.iter().map(|key| hex(&key.name))
    }

    /// Seals with the newest key.
    #[track_caller]
    pub fn seal(&self, place: &str, text: &[u8]) -> Outcome<Vec<u8>> {
        let Some(Key { name, key }) = self.0.first() else {
            return Err(Fault::Broken(Location::caller()));
        };
        let nonce = random(NONCE as u32);
        let sealed = encrypt(key, &nonce, place, text)?;
        Ok([name.as_slice(), &nonce, &sealed].concat())
    }

    pub fn open(&self, place: &str, sealed: &[u8]) -> Result<Vec<u8>, Unopened> {
        let parts = sealed.split_at_checked(NAME).and_then(|(name, rest)| {
            let (nonce, rest) = rest.split_at_checked(NONCE)?;
            let (text, tag) = rest.split_at_checked(rest.len().checked_sub(TAG)?)?;
            Some((name, nonce, text, tag))
        });
        let (name, nonce, text, tag) = parts.ok_or(Unopened::Damaged)?;
        let key = self.0.iter().find(|key| key.name == name);
        let key = &key.ok_or(Unopened::UnknownKey)?.key;
        decrypt(key, nonce, place, text, tag).map_err(|_| Unopened::Damaged)
    }

    /// Stands for a text that we look for and don't write down. One for each key, the newest first.
    pub fn stand_ins(&self, text: &str) -> impl Iterator<Item = Vec<u8>> {
        self.0.iter().map(move |Key { key, .. }| {
            let mut hash = keyed_hash(key, text);
            hash.truncate(16);
            hash
        })
    }
}
