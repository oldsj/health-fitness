//! One object for the whole server: users, their stores and devices, and what is due. It holds
//! no health data. Its alarm runs every hour, so whatever failed is tried again.
use crate::{
    crash,
    database::Database,
    fault::{Answer, Fault, Outcome, answer, refuse},
    log, object,
    runtime::{new_id, number},
    store::{self, Filled, store},
};
use records::moment::{self, DAY_MS as DAY};
use serde::{Deserialize, Serialize, de::DeserializeOwned};
use serde_json::{Value, json};
use std::panic::Location;
use worker::{
    Bucket, DurableObject, Env, Include, Request, Response, Result, State, Storage, durable_object,
};

const MINUTE: i64 = 60_000;
const HOUR: i64 = 60 * MINUTE;

/// Wrong operator keys from one place, before the answer becomes "slow down".
const MAX_WRONG_GUESSES: i64 = 10;
const WRONG_GUESS_WINDOW: i64 = 10 * MINUTE;

/// At night in the US.
const BACKUP_HOUR_UTC: i64 = 8;
const BACKUP_DAYS: i64 = 30;
/// How long a store stays that isn't in use, and a copy that was made to look at.
const SPARE_DAYS: i64 = 30;
/// A restore that takes longer was cut off.
const RESTORE_LIMIT: i64 = HOUR;
const NOTICE_DAYS: i64 = 30;

/// What one person's Claude can send in an hour, and how many of these can be proposals.
const MAX_MESSAGES: i64 = 300;
const MAX_PROPOSALS: i64 = 30;

/// When a yes or a no was saved: always later than the one before, also if the clock stands still or steps back.
/// So what a phone saw earlier never fits again.
const LATER: &str =
    "max(excluded.since, strftime('%Y-%m-%dT%H:%M:%fZ', claude.since, '+0.001 seconds'))";

const TABLES: &str = "
  -- store_id: the store in use. copy_of: whose data this is a copy of, made to look at a backup.
  CREATE TABLE IF NOT EXISTS user (
    id TEXT PRIMARY KEY, store_id TEXT NOT NULL, copy_of TEXT, backup_at TEXT,
    backup_records INTEGER);
  -- ready: 0 while a restore fills it, and from the moment it is to be deleted.
  -- delete_at: always set, unless the store is in use.
  -- fill_until: set while a restore may still write to it. Until then the row stays, even if the
  -- store was deleted, so that what comes late is deleted too.
  CREATE TABLE IF NOT EXISTS store (
    id TEXT PRIMARY KEY, user_id TEXT NOT NULL, made_at TEXT NOT NULL, ready INTEGER NOT NULL,
    delete_at TEXT, fill_until TEXT);
  -- client_id: of the phone's service token at Cloudflare Access. It isn't secret.
  CREATE TABLE IF NOT EXISTS device (
    id TEXT PRIMARY KEY, user_id TEXT NOT NULL, client_id TEXT NOT NULL UNIQUE,
    name TEXT NOT NULL, added_at TEXT NOT NULL, used_at TEXT NOT NULL);
  CREATE TABLE IF NOT EXISTS wrong_guess (
    source TEXT PRIMARY KEY, since TEXT NOT NULL, guesses INTEGER NOT NULL);
  CREATE TABLE IF NOT EXISTS notice (
    id TEXT PRIMARY KEY, user_id TEXT NOT NULL, at TEXT NOT NULL, content_json TEXT NOT NULL);
  -- When everything goes that is left of a user: the backups of one who deleted the account, or a
  -- whole copy.
  CREATE TABLE IF NOT EXISTS user_deletion (user_id TEXT PRIMARY KEY, delete_at TEXT NOT NULL);
  CREATE TABLE IF NOT EXISTS operator_action (
    at TEXT NOT NULL, action TEXT NOT NULL, ids_json TEXT NOT NULL);
  -- Who comes with Claude. id: the one that Cloudflare Access has for them. It isn't their address.
  CREATE TABLE IF NOT EXISTS person (
    id TEXT PRIMARY KEY, user_id TEXT NOT NULL UNIQUE, added_at TEXT NOT NULL);
  -- The user's yes to Claude. Without a row it is off. It is only here, and in no store, export or
  -- backup, so that nothing that is put back can switch it on again.
  -- list: which list of what can go out they saw, or 0 once it was switched off. share_json: the
  -- groups they share. since: when it was last switched on, changed or switched off. A phone has to
  -- name it to change anything, so what was sent before then comes too late.
  CREATE TABLE IF NOT EXISTS claude (
    user_id TEXT PRIMARY KEY, list INTEGER NOT NULL, share_json TEXT NOT NULL, since TEXT NOT NULL,
    asked_at TEXT);
  -- Apart from the yes, so that switching it off and on doesn't start the count again.
  CREATE TABLE IF NOT EXISTS claude_count (
    user_id TEXT PRIMARY KEY, since TEXT NOT NULL, messages INTEGER NOT NULL,
    proposals INTEGER NOT NULL);";

#[derive(Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub enum Call {
    /// When every store was last backed up.
    Health,
    /// Counts a wrong operator key. Right ones never get here, so they are never refused.
    WrongKey {
        source: String,
    },
    /// The `Caller` with this Client ID, which Access has checked. `None` if it is unknown or revoked.
    Who {
        client_id: String,
    },
    Devices {
        user_id: String,
    },
    /// Revokes one of the user's devices. `false` if they have no such device.
    Revoke {
        device_id: String,
        user_id: String,
    },
    /// Deletes everything of one user. Their devices are shut out at once. What can't be deleted now
    /// is tried again every hour.
    DeleteAccount {
        user_id: String,
    },
    /// Whether Claude may look at this user's records.
    Claude {
        user_id: String,
    },
    /// The user's yes to Claude, with the groups they share. It takes the place of the one that the
    /// phone saw. Nothing is saved if there is another one by now, or if the phone is gone.
    ShareWithClaude {
        user_id: String,
        device_id: String,
        share: Vec<String>,
        saw_since: Option<String>,
    },
    /// Takes it back. The next message of Claude is refused already.
    StopClaude {
        user_id: String,
    },
    /// Counts a message that came with a person who signed in for Claude. `None` if nobody knows them.
    Message {
        person: String,
        /// What it is about.
        wants: Wants,
    },

    // From here on for the operator. None of these return a record. Each is written down before it
    // starts.
    /// The IDs and dates an operator needs for the other commands, and what was done lately. It has
    /// everyone with something left, so also someone whose delete can still be undone: with no store
    /// in use, the date when the rest goes, and the backups to restore from.
    Status,
    /// Lets a phone in, for an existing user or a new one. One that is registered stays with its user.
    Register {
        client_id: String,
        name: String,
        user_id: Option<String>,
    },
    /// Backs up every user's current store now.
    BackUpNow,
    /// Fills a new store from a backup. The store in use isn't touched. The new one waits for
    /// `SwitchStore`. Or as a copy, it gets a user of its own, to register a phone for and look at it.
    /// Nothing leads from a copy to the real user, and it goes when they delete their account.
    Restore {
        backup: String,
        store_id: String,
        as_copy: bool,
    },
    /// Puts a restored store in use. The old one is kept for 30 days.
    SwitchStore {
        user_id: String,
        store_id: String,
        replaces: Option<String>,
    },
    /// Deletes a store that isn't in use, or a copy with everything around it.
    DeleteStore {
        store_id: String,
    },
    RevokeAny {
        device_id: String,
    },
    /// Whoever has this ID at Cloudflare Access is this user.
    LinkPerson {
        user_id: String,
        person: String,
    },
    UnlinkPerson {
        user_id: String,
    },
}

#[derive(Clone, Copy, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub enum Wants {
    /// Only what is the same for everybody.
    Nothing,
    ToLook,
    ToPropose,
}

/// Whose records a message is about.
#[derive(Serialize, Deserialize)]
pub struct Connection {
    pub store_id: String,
    /// The groups they share. `None` without a yes to the list that counts today.
    pub share: Option<Vec<String>>,
    pub is_too_much: bool,
}

/// Asks the directory.
#[track_caller]
pub fn ask<T: DeserializeOwned>(env: &Env, call: &Call) -> impl Future<Output = Outcome<T>> {
    let directory = env.durable_object("DIRECTORY");
    object::ask(directory.and_then(|all| all.get_by_name("directory")), call)
}

/// Whose device it is, and where their records are.
#[derive(Serialize, Deserialize)]
pub struct Caller {
    pub user_id: String,
    pub device_id: String,
    pub store_id: String,
    #[serde(flatten)]
    pub news: News,
}

/// What the app is told along with its records.
#[derive(Serialize, Deserialize, Default)]
pub struct News {
    pub last_backup_at: Option<String>,
    /// Things the app shows once. The ID lets it remember that it did.
    pub notices: Vec<Value>,
}

#[derive(Deserialize)]
struct User {
    id: String,
    store_id: String,
    copy_of: Option<String>,
    backup_at: Option<String>,
    backup_records: Option<usize>,
}
const USER: &str = "SELECT json_object('id', id, 'store_id', store_id, 'copy_of', copy_of,
    'backup_at', backup_at, 'backup_records', backup_records) FROM user";

#[derive(Deserialize)]
struct StoreRow {
    user_id: String,
    ready: i64,
}

const BACKED_UP_AT: &str = "all_backed_up_at";

#[durable_object(alarm)]
pub struct Directory {
    env: Env,
    storage: Storage,
    db: Database,
}

impl DurableObject for Directory {
    fn new(state: State, env: Env) -> Self {
        crash::drop_other_hooks();
        let db = Database::new(state.storage());
        // If it fails, so does whatever needs the tables.
        let _ = state.storage().sql().exec(TABLES, None);
        let storage = state.storage();
        let _first_alarm = state.block_concurrency_while(async move {
            if storage.get_alarm().await?.is_none() {
                storage.set_alarm(HOUR).await?;
            }
            Ok(())
        });
        let storage = state.storage();
        Self { env, storage, db }
    }

    async fn fetch(&self, request: Request) -> Result<Response> {
        object::receive("Directory", request, async |call, _: &[u8]| {
            self.answer(call).await
        })
        .await
    }

    async fn alarm(&self) -> Result<Response> {
        if let Err(Fault::Broken(at)) = self.hourly().await {
            log::failed("alarm_failed", at);
        }
        self.storage.set_alarm(HOUR).await?;
        Response::empty()
    }
}

impl Directory {
    async fn answer(&self, call: Call) -> Answer {
        answer(match call {
            Call::Health => json!({ "last_backup_at": self.db.word(BACKED_UP_AT)? }),
            Call::WrongKey { source } => return self.wrong_key(&source),
            Call::Who { client_id } => json!(self.who(&client_id)?),
            Call::Devices { user_id } => json!(self.devices(&user_id)?),
            Call::Revoke { device_id, user_id } => json!(self.db.some(
                "DELETE FROM device WHERE id = ?1->>'id' AND user_id = ?1->>'user' RETURNING id",
                json!({ "id": device_id, "user": user_id }),
            )?),
            Call::DeleteAccount { user_id } => self.delete_account(&user_id).await?,
            Call::Claude { user_id } => self.claude(&user_id)?,
            Call::ShareWithClaude {
                user_id,
                device_id,
                share,
                saw_since,
            } => self.share(&user_id, &device_id, &share, saw_since)?,
            Call::StopClaude { user_id } => {
                self.stop_claude(&user_id)?;
                self.claude(&user_id)?
            }
            Call::Message { person, wants } => json!(self.message(&person, wants)?),
            Call::Status => self.status().await?,
            Call::Register {
                client_id,
                name,
                user_id,
            } => self.register(&client_id, &name, user_id.as_deref()).await?,
            Call::BackUpNow => {
                self.trace("back_up", json!({}))?;
                self.back_up(self.users_to_back_up()?).await?
            }
            Call::Restore {
                backup,
                store_id,
                as_copy,
            } => self.restore(&backup, &store_id, as_copy).await?,
            Call::SwitchStore {
                user_id,
                store_id,
                replaces,
            } => self.switch_store(&user_id, &store_id, replaces.as_deref())?,
            Call::DeleteStore { store_id } => self.delete_store(&store_id).await?,
            Call::RevokeAny { device_id } => {
                self.trace("revoke_device", json!({ "device_id": device_id }))?;
                let delete = "DELETE FROM device WHERE id = ?1->>'id' RETURNING id";
                if !self.db.some(delete, json!({ "id": device_id }))? {
                    return refuse(404, "no_such_device");
                }
                json!({ "revoked": true })
            }
            Call::LinkPerson { user_id, person } => self.link(&user_id, &person)?,
            Call::UnlinkPerson { user_id } => {
                self.trace("unlink_person", json!({ "user_id": user_id }))?;
                let delete = "DELETE FROM person WHERE user_id = ?1->>'user' RETURNING id";
                if !self.db.some(delete, json!({ "user": user_id }))? {
                    return refuse(404, "not_linked");
                }
                self.stop_claude(&user_id)?;
                json!({ "linked": false })
            }
        })
    }

    // MARK: Claude

    fn claude(&self, user_id: &str) -> Outcome<Value> {
        let ids = json!({ "user": user_id, "list": tools::LIST });
        let yes: Option<Value> = self.db.row(
            "SELECT iif(list = 0, json_object('since', since),
               json_object('share', json(share_json), 'since', since, 'last_asked_at', asked_at,
                 'on', json(iif(list = ?1->>'list', 'true', 'false'))))
             FROM claude WHERE user_id = ?1->>'user'",
            ids.clone(),
        )?;
        let linked = "SELECT id FROM person WHERE user_id = ?1->>'user'";
        let mut claude = json!({
            "on": false, "list": tools::LIST, "linked": self.db.some(linked, ids)?, "since": null,
        });
        // One for an older list is off, and stays here so that the app can say why.
        if let (Some(claude), Some(Value::Object(yes))) = (claude.as_object_mut(), yes) {
            claude.extend(yes);
        }
        Ok(claude)
    }

    /// Nothing else runs between these steps, because none of them waits.
    fn share(
        &self,
        user_id: &str,
        device_id: &str,
        share: &[String],
        saw_since: Option<String>,
    ) -> Outcome<Value> {
        let ids = json!({
            "user": user_id, "device": device_id, "list": tools::LIST,
            "share": json!(share).to_string(), "now": time(now()),
        });
        // The phone was known when its request came in. By now it may be revoked, or the account deleted.
        let device = "SELECT id FROM device WHERE id = ?1->>'device' AND user_id = ?1->>'user'";
        if !self.db.some(device, ids.clone())? {
            return refuse(401, "unauthorized");
        }
        let since = "SELECT json_quote(since) FROM claude WHERE user_id = ?1->>'user'";
        if self.db.row::<String>(since, ids.clone())? != saw_since {
            return refuse(409, "changed");
        }
        self.db.run(
            &format!(
                "INSERT INTO claude (user_id, list, share_json, since)
                 VALUES (?1->>'user', ?1->>'list', ?1->>'share', ?1->>'now')
                 ON CONFLICT (user_id) DO UPDATE SET
                   list = excluded.list, share_json = excluded.share_json, since = {LATER}"
            ),
            ids,
        )?;
        self.claude(user_id)
    }

    /// Switches it off for as long as nobody says yes again. It leaves the time, so that a yes from before then
    /// is noticed. Nothing is left of a user who is gone.
    fn stop_claude(&self, user_id: &str) -> Outcome {
        self.db.run(
            &format!(
                "INSERT INTO claude (user_id, list, share_json, since)
                 SELECT id, 0, '[]', ?1->>'now' FROM user WHERE id = ?1->>'user'
                 ON CONFLICT (user_id) DO UPDATE SET
                   list = 0, share_json = '[]', since = {LATER}, asked_at = NULL"
            ),
            json!({ "user": user_id, "now": time(now()) }),
        )
    }

    fn message(&self, person: &str, wants: Wants) -> Outcome<Option<Connection>> {
        #[derive(Deserialize)]
        struct Known {
            user_id: String,
            store_id: String,
            share: Option<Vec<String>>,
        }
        let known: Option<Known> = self.db.row(
            "SELECT json_object('user_id', user.id, 'store_id', store_id, 'share', json(share_json))
             FROM person JOIN user ON user.id = person.user_id
             LEFT JOIN claude ON claude.user_id = user.id AND list = ?1->>'list'
             WHERE person.id = ?1->>'person'",
            json!({ "person": person, "list": tools::LIST }),
        )?;
        let Some(Known {
            user_id,
            store_id,
            share,
        }) = known
        else {
            return Ok(None);
        };
        let now = now();
        let is_proposal = i32::from(wants == Wants::ToPropose);
        // Too many proposals are no reason not to look.
        let within = "messages <= ?1->>'most'
                      AND (?1->>'proposal' = 0 OR proposals <= ?1->>'most_proposals')";
        let counted: Option<bool> = self.db.row(
            &format!(
                "INSERT INTO claude_count (user_id, since, messages, proposals)
                 VALUES (?1->>'user', ?1->>'now', 1, ?1->>'proposal')
                 ON CONFLICT (user_id) DO UPDATE SET
                   messages = iif(since <= ?1->>'old', 1, messages + 1),
                   proposals = iif(since <= ?1->>'old', 0, proposals) + ?1->>'proposal',
                   since = iif(since <= ?1->>'old', ?1->>'now', since)
                 RETURNING iif({within}, 'true', 'false')"
            ),
            json!({
                "user": user_id, "now": time(now), "old": time(now - HOUR), "proposal": is_proposal,
                "most": MAX_MESSAGES, "most_proposals": MAX_PROPOSALS,
            }),
        )?;
        let is_too_much = counted != Some(true);
        if wants != Wants::Nothing && !is_too_much && share.is_some() {
            self.db.run(
                "UPDATE claude SET asked_at = ?1->>'now' WHERE user_id = ?1->>'user'",
                json!({ "now": time(now), "user": user_id }),
            )?;
        }
        Ok(Some(Connection {
            store_id,
            share,
            is_too_much,
        }))
    }

    /// The sign-in of whoever holds the operator's key says who it is, so nobody can link somebody else.
    fn link(&self, user_id: &str, person: &str) -> Outcome<Value> {
        self.trace("link_person", json!({ "user_id": user_id }))?;
        // A copy is only there to look at a backup.
        if !self
            .user(user_id)?
            .is_some_and(|user| user.copy_of.is_none())
        {
            return refuse(404, "no_such_user");
        }
        let ids = json!({ "user": user_id, "person": person, "now": time(now()) });
        let other = "SELECT id FROM person
                     WHERE id = ?1->>'person' AND user_id != ?1->>'user'";
        if self.db.some(other, ids.clone())? {
            return refuse(409, "linked_to_another_user");
        }
        // The yes was for whoever was linked when it was given.
        let same = "SELECT id FROM person WHERE id = ?1->>'person' AND user_id = ?1->>'user'";
        if self.db.some(same, ids.clone())? {
            return Ok(json!({ "linked": true }));
        }
        self.stop_claude(user_id)?;
        self.db.run(
            "INSERT INTO person (id, user_id, added_at)
             VALUES (?1->>'person', ?1->>'user', ?1->>'now')
             ON CONFLICT (user_id) DO UPDATE SET id = excluded.id, added_at = excluded.added_at",
            ids,
        )?;
        Ok(json!({ "linked": true }))
    }

    // MARK: Devices

    /// Counts a wrong operator key, and refuses it.
    fn wrong_key<T>(&self, source: &str) -> Outcome<T> {
        let now = now();
        let guesses: Option<i64> = self.db.row(
            "INSERT INTO wrong_guess (source, since, guesses)
             VALUES (?1->>'source', ?1->>'now', 1)
             ON CONFLICT (source) DO UPDATE SET
               guesses = iif(since <= ?1->>'old', 1, guesses + 1),
               since = iif(since <= ?1->>'old', ?1->>'now', since)
             RETURNING json_quote(guesses)",
            json!({ "source": source, "now": time(now), "old": time(now - WRONG_GUESS_WINDOW) }),
        )?;
        match guesses {
            Some(..=MAX_WRONG_GUESSES) => refuse(401, "unauthorized"),
            _ => refuse(429, "slow_down"),
        }
    }

    fn who(&self, client_id: &str) -> Outcome<Option<Caller>> {
        #[derive(Deserialize)]
        struct Device {
            used_at: String,
            #[serde(flatten)]
            caller: Caller,
        }
        let device: Option<Device> = self.db.row(
            "SELECT json_object('user_id', user.id, 'device_id', device.id, 'store_id', store_id,
               'last_backup_at', backup_at, 'used_at', used_at, 'notices', json('[]'))
             FROM device JOIN user ON user.id = user_id WHERE client_id = ?1->>'client'",
            json!({ "client": client_id }),
        )?;
        let Some(Device {
            used_at,
            mut caller,
        }) = device
        else {
            return Ok(None);
        };
        if used_at < time(now() - HOUR) {
            self.db.run(
                "UPDATE device SET used_at = ?1->>'now' WHERE id = ?1->>'id'",
                json!({ "now": time(now()), "id": caller.device_id }),
            )?;
        }
        caller.news.notices = self.db.rows(
            "SELECT json_patch(json_object('id', id, 'at', at), content_json) FROM notice
             WHERE user_id = ?1->>'user' ORDER BY at",
            json!({ "user": caller.user_id }),
        )?;
        Ok(Some(caller))
    }

    fn devices(&self, user_id: &str) -> Outcome<Vec<Value>> {
        self.db.rows(
            "SELECT json_object('id', id, 'name', name, 'added_at', added_at, 'used_at', used_at)
             FROM device WHERE user_id = ?1->>'user' ORDER BY added_at",
            json!({ "user": user_id }),
        )
    }

    async fn delete_account(&self, user_id: &str) -> Outcome<Value> {
        // Without one, another of their devices was faster, and the date is set.
        if let Some(user) = self.user(user_id)? {
            let days = match user.copy_of {
                Some(_) => 0.0, // A copy has no backups.
                None => number(&self.env, "BACKUP_DAYS_AFTER_DELETE")?,
            };
            self.db.transaction(|| {
                self.forget(user_id)?;
                self.delete_user_at(user_id, now() + (days * DAY as f64) as i64)
            })?;
        }
        self.delete_what_is_due().await?;
        let backups: Option<String> = self.db.row(
            "SELECT json_quote(delete_at) FROM user_deletion WHERE user_id = ?1->>'user'",
            json!({ "user": user_id }),
        )?;
        Ok(json!({
            "records_deleted": !self.has_store(user_id)?,
            "backups_deleted": backups.is_none(),
            "backups_delete_at": backups,
        }))
    }

    // MARK: Operator

    async fn register(&self, client_id: &str, name: &str, user_id: Option<&str>) -> Outcome<Value> {
        let device_id = new_id();
        let ids = json!({ "device_id": device_id, "user_id": user_id });
        self.trace("register_device", ids)?;
        self.need_unregistered(client_id)?;
        let (user, store_id) = match user_id {
            Some(id) => match self.user(id)? {
                Some(user) => (user.id, user.store_id),
                None => return refuse(404, "no_such_user"),
            },
            None => {
                let store_id = new_id();
                object::ask::<()>(store(&self.env, &store_id), &store::Call::Open).await?;
                (new_id(), store_id)
            }
        };
        self.db.transaction(|| {
            // Another request may have registered it while the store was made.
            self.need_unregistered(client_id)?;
            if user_id.is_none() {
                self.db.run(
                    "INSERT INTO user (id, store_id) VALUES (?1->>'id', ?1->>'store')",
                    json!({ "id": user, "store": store_id }),
                )?;
                self.add_store(&store_id, &user, None)?;
            }
            self.db.run(
                "INSERT INTO device (id, user_id, client_id, name, added_at, used_at)
                 VALUES (?1->>'id', ?1->>'user', ?1->>'client', ?1->>'name', ?1->>'now', ?1->>'now')",
                json!({
                    "id": device_id, "user": user, "client": client_id, "name": name,
                    "now": time(now()),
                }),
            )?;
            self.add_notice(
                &user,
                json!({ "kind": "device_added", "device_id": device_id }),
            )
        })?;
        Ok(json!({ "device_id": device_id, "user_id": user, "store_id": store_id }))
    }

    async fn restore(&self, backup: &str, store_id: &str, as_copy: bool) -> Outcome<Value> {
        let ids = json!({ "backup": backup, "store_id": store_id, "as_copy": as_copy });
        self.trace("restore", ids)?;
        let user_id = backup.split('/').next().unwrap_or_default();
        let is_there = self.backups()?.head(backup).await?.is_some();
        // From here until the store is noted, no other request comes in between.
        if !is_there || self.is_being_deleted(user_id)? {
            return refuse(404, "no_such_backup");
        }
        if self.find_store(store_id)?.is_some() {
            return refuse(409, "store_not_empty");
        }
        self.add_store(store_id, user_id, Some(now() + RESTORE_LIMIT))?;

        let fill = store::Call::Fill { key: backup.into() };
        let filled = match object::ask(store(&self.env, store_id), &fill).await {
            Ok(Filled::NotEmpty) => {
                // This store has data that we didn't put there, so only forget it.
                let forget = "DELETE FROM store WHERE id = ?1->>'id'";
                self.db.run(forget, json!({ "id": store_id }))?;
                return refuse(409, "store_not_empty");
            }
            Ok(Filled::Same(facts)) => Ok(facts),
            Ok(Filled::BadBackup) => refuse(422, "bad_backup"),
            Ok(Filled::UnknownKey) => refuse(422, "unknown_key"),
            Err(fault) => {
                if let Fault::Broken(at) = fault {
                    log::failed("restore_failed", at);
                }
                refuse(503, "restore_failed")
            }
        };
        // Nothing writes to it any more. After more than an hour its row is gone, and comes back here
        // to be deleted with what was written since.
        let now = now();
        let delete_at: Option<String> = self.db.row(
            "INSERT INTO store (id, user_id, made_at, ready, delete_at)
             VALUES (?1->>'id', ?1->>'user', ?1->>'now', 0, ?1->>'now')
             ON CONFLICT (id) DO UPDATE SET fill_until = NULL RETURNING json_quote(delete_at)",
            json!({ "id": store_id, "user": user_id, "now": time(now) }),
        )?;
        let filled = match filled {
            Ok(_) if delete_at.is_none_or(|at| at <= time(now)) => refuse(404, "no_such_store"),
            filled => filled,
        };
        let facts = match filled {
            Ok(facts) => facts,
            Err(why) => {
                self.drop_store(store_id).await?;
                return Err(why);
            }
        };
        let owner = self.db.transaction(|| {
            let spare_until = now + SPARE_DAYS * DAY;
            self.db.run(
                "UPDATE store SET ready = 1, delete_at = ?1->>'end' WHERE id = ?1->>'id'",
                json!({ "end": time(spare_until), "id": store_id }),
            )?;
            if !as_copy {
                return Ok(user_id.to_owned());
            }
            let copy = new_id();
            let ids = json!({ "copy": copy, "store": store_id, "user": user_id });
            self.db.run(
                "UPDATE store SET user_id = ?1->>'copy', delete_at = NULL WHERE id = ?1->>'store'",
                ids.clone(),
            )?;
            self.db.run(
                "INSERT INTO user (id, store_id, copy_of)
                 VALUES (?1->>'copy', ?1->>'store', ?1->>'user')",
                ids,
            )?;
            self.delete_user_at(&copy, spare_until)?;
            Ok(copy)
        })?;
        Ok(with_facts(
            json!({ "user_id": owner, "store_id": store_id }),
            &facts,
        ))
    }

    fn switch_store(&self, user: &str, store_id: &str, replaces: Option<&str>) -> Outcome<Value> {
        let ids = json!({ "user_id": user, "store_id": store_id, "replaces": replaces });
        self.trace("switch_store", ids)?;
        let store = self.find_store(store_id)?;
        if !store.is_some_and(|store| store.ready != 0 && store.user_id == user) {
            return refuse(404, "no_such_store");
        }
        // Nobody who deleted everything has a store in use.
        let current = self.user(user)?.map(|user| user.store_id);
        if current.as_deref() != replaces || Some(store_id) == replaces {
            let why = json!({ "error": "not_the_current_store", "store_id": current });
            return Err(Fault::Refused(409, why));
        }
        let delete_at = replaces.map(|_| time(now() + SPARE_DAYS * DAY));
        let ids = json!({ "user": user, "store": store_id, "old": replaces, "end": delete_at });
        self.db.transaction(|| {
            self.db.run(
                "INSERT INTO user (id, store_id) VALUES (?1->>'user', ?1->>'store')
                 ON CONFLICT (id) DO UPDATE SET store_id = excluded.store_id, backup_at = NULL",
                ids.clone(),
            )?;
            let keep = "UPDATE store SET delete_at = NULL WHERE id = ?1->>'store'";
            self.db.run(keep, ids.clone())?;
            // Someone who had deleted everything is back, so their backups stay.
            let stay = "DELETE FROM user_deletion WHERE user_id = ?1->>'user'";
            self.db.run(stay, ids.clone())?;
            let spare = "UPDATE store SET delete_at = ?1->>'end' WHERE id = ?1->>'old'";
            self.db.run(spare, ids)
        })?;
        Ok(json!({ "user_id": user, "store_id": store_id, "old_store_delete_at": delete_at }))
    }

    async fn delete_store(&self, store_id: &str) -> Outcome<Value> {
        self.trace("delete_store", json!({ "store_id": store_id }))?;
        let Some(store) = self.find_store(store_id)? else {
            return refuse(404, "no_such_store");
        };
        match self.user(&store.user_id)? {
            Some(user) if user.store_id == store_id => {
                if user.copy_of.is_none() {
                    return refuse(409, "is_the_current_store");
                }
                self.delete_account(&user.id).await?;
            }
            _ => self.drop_store(store_id).await?,
        }
        Ok(json!({ "deleted": self.find_store(store_id)?.is_none() }))
    }

    async fn status(&self) -> Outcome<Value> {
        self.trace("status", json!({}))?;
        let mut users: Vec<Value> = self.db.rows(
            "SELECT json_object('user_id', everyone.id, 'store_id', store_id, 'copy_of', copy_of,
               'delete_at', delete_at)
             FROM (SELECT id FROM user UNION SELECT user_id FROM user_deletion
                   UNION SELECT user_id FROM store) AS everyone
             LEFT JOIN user ON user.id = everyone.id
             LEFT JOIN user_deletion ON user_id = everyone.id ORDER BY everyone.id",
            Value::Null,
        )?;
        for user in &mut users {
            let id = user
                .get("user_id")
                .and_then(Value::as_str)
                .unwrap_or_default()
                .to_owned();
            let ids = json!({ "user": id });
            let stores: Vec<Value> = self.db.rows(
                "SELECT json_object('id', id, 'made_at', made_at, 'ready', ready,
                   'delete_at', delete_at) FROM store WHERE user_id = ?1->>'user'",
                ids.clone(),
            )?;
            let devices: Vec<Value> = self.db.rows(
                "SELECT json_object('id', id, 'client_id', client_id, 'name', name,
                   'added_at', added_at, 'used_at', used_at) FROM device WHERE user_id = ?1->>'user'",
                ids,
            )?;
            let linked = "SELECT id FROM person WHERE user_id = ?1->>'user'";
            let is_linked = self.db.some(linked, json!({ "user": id }))?;
            let mut backups = Vec::new();
            for backup in self.backups_of(&id).await? {
                let noted = backup.custom_metadata()?;
                let records = noted.get("records").and_then(|n| n.parse::<u64>().ok());
                backups.push(json!({
                    "backup": backup.key(),
                    "store_id": noted.get("store_id"),
                    "records": records,
                    "bytes": backup.size(),
                }));
            }
            if let Some(user) = user.as_object_mut() {
                user.insert("stores".into(), stores.into());
                user.insert("devices".into(), devices.into());
                user.insert("backups".into(), backups.into());
                user.insert("person_linked".into(), is_linked.into());
            }
        }
        let actions: Vec<Value> = self.db.rows(
            "SELECT json_object('at', at, 'action', action, 'ids_json', ids_json)
             FROM operator_action ORDER BY at DESC LIMIT 50",
            Value::Null,
        )?;
        Ok(json!({ "users": users, "actions": actions }))
    }

    // MARK: Every hour

    /// Safe to run twice, which can happen, or to stop halfway.
    async fn hourly(&self) -> Outcome {
        let old = |ms: i64| json!({ "old": time(now() - ms) });
        let guesses = "DELETE FROM wrong_guess WHERE since <= ?1->>'old'";
        self.db.run(guesses, old(WRONG_GUESS_WINDOW))?;
        let counts = "DELETE FROM claude_count WHERE since <= ?1->>'old'";
        self.db.run(counts, old(HOUR))?;
        self.db.run(
            "DELETE FROM notice WHERE at <= ?1->>'old'",
            old(NOTICE_DAYS * DAY),
        )?;
        self.delete_what_is_due().await?;
        let due = time(last_backup_hour(now()));
        let is_due = |at: &Option<String>| at.as_ref().is_none_or(|at| *at < due);
        let mut users = self.users_to_back_up()?;
        users.retain(|user| is_due(&user.backup_at));
        if !users.is_empty() || is_due(&self.db.word(BACKED_UP_AT)?) {
            self.back_up(users).await?;
        }
        Ok(())
    }

    async fn back_up(&self, users: Vec<User>) -> Outcome<Value> {
        let mut backups = Vec::new();
        let mut failed = 0;
        let mut was_switched = false;
        for User {
            id: user_id,
            store_id,
            ..
        } in users
        {
            match self.back_up_one(&user_id, &store_id).await {
                Ok(Some(backup)) => {
                    backups.push(backup);
                    if let Err(Fault::Broken(at)) = self.delete_old_backups(&user_id).await {
                        log::failed("old_backups_failed", at);
                    }
                }
                // Nothing is left to back up of someone who deleted everything.
                Ok(None) if matches!(self.user(&user_id), Ok(None)) => {}
                // The new store has no backup yet.
                Ok(None) => was_switched = true,
                Err(fault) => {
                    failed += 1;
                    if let Fault::Broken(at) = fault {
                        log::failed("backup_failed", at);
                    }
                }
            }
        }
        if failed == 0 && !was_switched {
            self.db.set_word(BACKED_UP_AT, &time(now()))?;
        }
        Ok(json!({ "backups": backups, "failed": failed }))
    }

    /// `None` if the store was deleted or switched while it ran.
    async fn back_up_one(&self, user_id: &str, store_id: &str) -> Outcome<Option<Value>> {
        let started = now();
        let key = format!("{user_id}/{}.sealed", stamp(started));
        let back_up = store::Call::BackUp {
            key: key.clone(),
            store_id: store_id.into(),
        };
        let facts: Option<store::BackedUp> =
            object::ask(store(&self.env, store_id), &back_up).await?;
        // If it was deleted, `Wipe` made sure that the backup is gone too, or never came.
        let user = match self.user(user_id)? {
            Some(user) if user.store_id == store_id => user,
            _ => return Ok(None),
        };
        let Some(facts) = facts else {
            return Err(Fault::Broken(Location::caller())); // the store in use has lost its data
        };
        self.note_backup(&user, facts.file.records)?;
        let ids = json!({ "user_id": user_id, "store_id": store_id });
        let mut line = with_facts(ids.clone(), &facts);
        let mut backup = ids;
        if let (Some(line), Some(backup)) = (line.as_object_mut(), backup.as_object_mut()) {
            line.insert("ms".into(), (now() - started).into());
            backup.insert("backup".into(), key.into());
        }
        log::log("backup", line);
        Ok(Some(with_facts(backup, &facts)))
    }

    fn note_backup(&self, user: &User, records: usize) -> Outcome {
        // Deleted records count too, so the number only drops if some were lost or an older copy is in
        // use.
        if let Some(before) = user.backup_records
            && records < before
        {
            let notice = json!({ "kind": "records_dropped", "from": before, "to": records });
            self.add_notice(&user.id, notice)?;
        }
        self.db.run(
            "UPDATE user SET backup_at = ?1->>'now', backup_records = ?1->>'records'
             WHERE id = ?1->>'id'",
            json!({ "now": time(now()), "records": records, "id": user.id }),
        )
    }

    /// Runs only after a new backup was saved, so if backups stop, the last ones stay.
    async fn delete_old_backups(&self, user_id: &str) -> Outcome {
        let oldest = format!("{user_id}/{}", stamp(now() - BACKUP_DAYS * DAY));
        let backups = self.backups_of(user_id).await?;
        let keys = backups
            .iter()
            .map(|backup| backup.key())
            .filter(|key| *key < oldest);
        self.delete_backups(keys.collect()).await
    }

    /// Deletes the stores and backups whose time has come. Safe to run twice or to stop halfway.
    async fn delete_what_is_due(&self) -> Outcome {
        // Read once. Who is due only a moment later waits for the next run, because the stores go first.
        let due = json!({ "now": time(now()) });
        let query = "SELECT json_quote(user_id) FROM user_deletion WHERE delete_at <= ?1->>'now'";
        let users: Vec<String> = self.db.rows(query, due)?;
        // An operator may have restored something since the user deleted everything. It goes too.
        for id in &users {
            self.forget(id)?;
        }

        let due = json!({ "now": time(now()) });
        let query = "SELECT json_quote(id) FROM store WHERE delete_at <= ?1->>'now'";
        for store_id in self.db.rows::<String>(query, due)? {
            // Asks again, because the operator can put it back in use while another one is deleted.
            let is_due = self.db.some(
                "UPDATE store SET ready = 0 WHERE id = ?1->>'id' AND delete_at <= ?1->>'now'
                 RETURNING id",
                json!({ "id": store_id, "now": time(now()) }),
            )?;
            if is_due {
                let done = self.wipe_store(&store_id).await;
                note("store_deleted", json!({ "store_id": store_id }), done);
            }
        }
        for user_id in users {
            // One of their stores could still be writing a backup, or a restore be filling it.
            if !self.has_store(&user_id)? {
                let done = self.delete_rest(&user_id).await;
                note("user_deleted", json!({ "user_id": user_id }), done);
            }
        }
        Ok(())
    }

    async fn wipe_store(&self, store_id: &str) -> Outcome {
        object::ask::<()>(store(&self.env, store_id), &store::Call::Wipe).await?;
        self.db.run(
            "DELETE FROM store WHERE id = ?1->>'id' AND coalesce(fill_until, '') <= ?1->>'now'",
            json!({ "id": store_id, "now": time(now()) }),
        )
    }

    async fn delete_rest(&self, user_id: &str) -> Outcome {
        let backups = self.backups_of(user_id).await?;
        self.delete_backups(backups.iter().map(|backup| backup.key()).collect())
            .await?;
        let done = "DELETE FROM user_deletion WHERE user_id = ?1->>'user'";
        self.db.run(done, json!({ "user": user_id }))
    }

    // MARK: Backups

    fn backups(&self) -> Outcome<Bucket> {
        Ok(self.env.bucket("BACKUPS")?)
    }

    async fn backups_of(&self, user_id: &str) -> Outcome<Vec<worker::Object>> {
        let bucket = self.backups()?;
        let mut backups = Vec::new();
        let mut cursor = None;
        loop {
            let list = bucket.list().prefix(format!("{user_id}/"));
            let list = list.include(vec![Include::CustomMetadata]);
            let page = match cursor {
                Some(cursor) => list.cursor(cursor).execute().await?,
                None => list.execute().await?,
            };
            backups.extend(page.objects());
            cursor = page.cursor();
            if !page.truncated() || cursor.is_none() {
                return Ok(backups);
            }
        }
    }

    async fn delete_backups(&self, keys: Vec<String>) -> Outcome {
        for keys in keys.chunks(1000) {
            self.backups()?.delete_multiple(keys.to_vec()).await?;
        }
        Ok(())
    }

    // MARK: Rows

    fn user(&self, id: &str) -> Outcome<Option<User>> {
        self.db
            .row(&format!("{USER} WHERE id = ?1->>'id'"), json!({ "id": id }))
    }

    fn users_to_back_up(&self) -> Outcome<Vec<User>> {
        self.db
            .rows(&format!("{USER} WHERE copy_of IS NULL"), Value::Null)
    }

    fn find_store(&self, id: &str) -> Outcome<Option<StoreRow>> {
        self.db.row(
            "SELECT json_object('user_id', user_id, 'ready', ready) FROM store WHERE id = ?1->>'id'",
            json!({ "id": id }),
        )
    }

    fn has_store(&self, user_id: &str) -> Outcome<bool> {
        let query = "SELECT id FROM store WHERE user_id = ?1->>'user'";
        self.db.some(query, json!({ "user": user_id }))
    }

    fn need_unregistered(&self, client_id: &str) -> Outcome {
        let query = "SELECT id FROM device WHERE client_id = ?1->>'client'";
        if self.db.some(query, json!({ "client": client_id }))? {
            return refuse(409, "already_registered");
        }
        Ok(())
    }

    /// With a date it is still to be filled, and goes then if that doesn't work out.
    fn add_store(&self, id: &str, user_id: &str, fill_until: Option<i64>) -> Outcome {
        self.db.run(
            "INSERT INTO store (id, user_id, made_at, ready, delete_at, fill_until)
             VALUES (?1->>'id', ?1->>'user', ?1->>'now', ?1->>'ready', ?1->>'end', ?1->>'end')",
            json!({
                "id": id, "user": user_id, "now": time(now()),
                "ready": i32::from(fill_until.is_none()), "end": fill_until.map(time),
            }),
        )
    }

    async fn drop_store(&self, id: &str) -> Outcome {
        self.db.run(
            "UPDATE store SET ready = 0, delete_at = ?1->>'now' WHERE id = ?1->>'id'",
            json!({ "now": time(now()), "id": id }),
        )?;
        self.delete_what_is_due().await
    }

    /// From here on nobody can reach any store of this user, or a copy of one.
    fn forget(&self, user_id: &str) -> Outcome {
        let ids = json!({ "user": user_id, "now": time(now()) });
        let copies = "SELECT id FROM user WHERE copy_of = ?1->>'user'";
        let all = format!("user_id IN (SELECT ?1->>'user' UNION {copies})");
        self.db.transaction(|| {
            for sql in [
                format!("DELETE FROM device WHERE {all}"),
                format!("DELETE FROM notice WHERE {all}"),
                format!("DELETE FROM person WHERE {all}"),
                format!("DELETE FROM claude WHERE {all}"),
                format!("DELETE FROM claude_count WHERE {all}"),
                format!("DELETE FROM user_deletion WHERE user_id IN ({copies})"),
                // Under the user's own ID, so the delete isn't done before the copies are gone too.
                format!(
                    "UPDATE store SET user_id = ?1->>'user', ready = 0, delete_at = ?1->>'now'
                     WHERE {all}"
                ),
                "DELETE FROM user WHERE id = ?1->>'user' OR copy_of = ?1->>'user'".into(),
            ] {
                self.db.run(&sql, ids.clone())?;
            }
            Ok(())
        })
    }

    fn delete_user_at(&self, user_id: &str, at: i64) -> Outcome {
        self.db.run(
            "INSERT OR REPLACE INTO user_deletion (user_id, delete_at)
             VALUES (?1->>'user', ?1->>'at')",
            json!({ "user": user_id, "at": time(at) }),
        )
    }

    /// Whether everything of this user goes now, backups included.
    fn is_being_deleted(&self, user_id: &str) -> Outcome<bool> {
        self.db.some(
            "SELECT user_id FROM user_deletion
             WHERE user_id = ?1->>'user' AND delete_at <= ?1->>'now'",
            json!({ "user": user_id, "now": time(now()) }),
        )
    }

    fn add_notice(&self, user_id: &str, content: Value) -> Outcome {
        self.db.run(
            "INSERT INTO notice (id, user_id, at, content_json)
             VALUES (?1->>'id', ?1->>'user', ?1->>'now', ?1->>'content')",
            json!({
                "id": new_id(), "user": user_id, "now": time(now()),
                "content": content.to_string(),
            }),
        )
    }

    fn trace(&self, action: &str, ids: Value) -> Outcome {
        self.db.run(
            "INSERT INTO operator_action (at, action, ids_json)
             VALUES (?1->>'now', ?1->>'action', ?1->>'ids')",
            json!({ "now": time(now()), "action": action, "ids": ids.to_string() }),
        )?;
        let mut line = json!({ "action": action });
        if let (Some(line), Value::Object(ids)) = (line.as_object_mut(), ids) {
            line.extend(ids);
        }
        log::log("operator", line);
        Ok(())
    }
}

/// Writes down how a delete went.
fn note(event: &str, ids: Value, done: Outcome) {
    match done {
        Ok(()) => log::log(event, ids),
        Err(Fault::Broken(at)) => log::failed(&format!("{event}_failed"), at),
        Err(Fault::Refused(..)) => {}
    }
}

fn with_facts(mut ids: Value, facts: &impl Serialize) -> Value {
    if let (Some(ids), Value::Object(facts)) = (ids.as_object_mut(), json!(facts)) {
        ids.extend(facts);
    }
    ids
}

/// The last time it was 08:00 UTC.
fn last_backup_hour(now: i64) -> i64 {
    (now - BACKUP_HOUR_UTC * HOUR).div_euclid(DAY) * DAY + BACKUP_HOUR_UTC * HOUR
}

pub fn now() -> i64 {
    js_sys::Date::now() as i64
}

fn time(ms: i64) -> String {
    moment::text(ms)
}

/// A time for a file name. Sorts by age.
fn stamp(ms: i64) -> String {
    time(ms).replace(['-', ':', '.'], "")
}
