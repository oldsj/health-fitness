//! A store's records as they lie in its database, where nobody can read them without our keys. The
//! table has only what SQL needs: the version, a keyed hash that finds a kind and ID again, and whether it is a
//! reading from Apple Health.
//!
//! A version that was replaced or deleted moves to a table of its own, and stays for 90 days, unless
//! `keeps_versions` says that its kind has no use for it. One of a reading from Apple Health is gone at once.
use crate::{
    directory::now,
    fault::{Fault, Outcome},
    runtime::{self, from_hex, hex},
    seal::Keys,
};
use records::{Record, is_reading, keeps_versions, moment::DAY_MS};
use std::{cell::Cell, panic::Location};
use worker::{Env, SqlStorage, SqlStorageValue, State, Storage};

// `version` counts up over the whole store. It is the cursor too: each change gets the next one.
//
// The index has only what isn't a reading, so that a new phone gets a sore spot without a look at years of steps, and
// a reading costs no more to write.
const TABLES: &str = "
  CREATE TABLE IF NOT EXISTS record (
    version INTEGER PRIMARY KEY, name BLOB NOT NULL UNIQUE, sealed BLOB NOT NULL,
    is_reading INTEGER NOT NULL);
  CREATE INDEX IF NOT EXISTS others ON record (version) WHERE is_reading = 0;
  CREATE TABLE IF NOT EXISTS kept (
    version INTEGER PRIMARY KEY, last_day INTEGER NOT NULL, sealed BLOB NOT NULL)";

/// How many whole days a replaced version is kept. It goes when the day after them starts, in UTC.
pub const KEPT_DAYS: i64 = 90;

/// Which keys have sealed something here: their names, with a space between them.
const KEYS: &str = "keys";

/// About how much one step of `use_newest_key` holds in memory.
const STEP_BYTES: usize = 8 * 1024 * 1024;

pub struct Rows {
    storage: Storage,
    sql: SqlStorage,
    /// The name of the newest key, and whether `KEYS` has it already.
    newest: String,
    is_noted: Cell<bool>,
    keys: Keys,
    names: Keys,
}

/// A record in its row.
pub struct Row {
    pub version: i64,
    pub kind: String,
    pub id: String,
    /// When this store got it, or 0 if it came from a backup.
    pub came_at: i64,
    /// The record as text, see `Record::text`.
    pub text: String,
}

/// A version that isn't the record's own any more.
pub struct Kept {
    pub row: Row,
    pub replaced_at: i64,
    last_day: i64,
}

impl Row {
    fn new(version: i64, came_at: i64, record: &Record) -> Self {
        Self {
            version,
            kind: record.kind.clone(),
            id: record.id.clone(),
            came_at,
            text: record.text(),
        }
    }

    #[track_caller]
    pub fn record(&self) -> Outcome<Record> {
        records::read_line(&self.text).ok_or(Fault::Broken(Location::caller()))
    }

    /// What is sealed. The kind and ID are also in the record, but reading that takes long.
    fn contents(&self) -> String {
        let Self {
            kind,
            id,
            came_at,
            text,
            ..
        } = self;
        format!("{came_at} {kind} {id}\n{text}")
    }

    fn read(version: i64, contents: &str) -> Option<Self> {
        let (head, text) = contents.split_once('\n')?;
        let mut head = head.splitn(3, ' ');
        Some(Self {
            version,
            came_at: head.next()?.parse().ok()?,
            kind: head.next()?.into(),
            id: head.next()?.into(),
            text: text.into(),
        })
    }
}

/// A row opens only under its own version and name, so no two can be swapped.
fn place(version: i64, name: &[u8]) -> String {
    format!("record {version} {}", hex(name))
}

fn kept_place(version: i64, last_day: i64) -> String {
    format!("kept {version} {last_day}")
}

fn today() -> i64 {
    now().div_euclid(DAY_MS)
}

fn kind_and_id(kind: &str, id: &str) -> String {
    format!("{kind} {id}")
}

pub fn create_tables(sql: &SqlStorage) -> Outcome {
    sql.exec(TABLES, None)?;
    Ok(())
}

/// Removes the versions whose time is up. This needs no key.
pub fn remove_expired(sql: &SqlStorage) -> Outcome {
    let delete = "DELETE FROM kept WHERE last_day < ?";
    sql.exec(delete, vec![today().into()])?;
    Ok(())
}

impl Rows {
    /// Fails if a key is missing that this store has used. Without it a record would seem not to be
    /// there, and come in a second time.
    ///
    /// The keys are the store's own, not the user's. A store always knows its own ID, also while a
    /// restore fills it, when a copy has no user yet, and nothing changes when a user switches.
    #[track_caller]
    pub fn of(state: &State, env: &Env) -> Outcome<Self> {
        let at = Location::caller();
        let keys = Keys::of(env)?;
        let storage = state.storage();
        let used = runtime::word(&storage, KEYS)?.unwrap_or_default();
        if used
            .split_whitespace()
            .any(|name| keys.names().all(|ours| ours != name))
        {
            return Err(Fault::Broken(at));
        }
        let newest = keys.names().next().ok_or(Fault::Broken(at))?;
        let store = state.id().to_string();
        Ok(Self {
            sql: storage.sql(),
            storage,
            is_noted: Cell::new(used.split_whitespace().any(|name| name == newest)),
            newest,
            keys: keys.only_for(&format!("records of {store}")),
            names: keys.only_for(&format!("names in {store}")),
        })
    }

    /// Every row is sealed here. The first one with a new key also notes that key, in the same
    /// transaction. If that is undone, so is this, and whoever began it doesn't use these `Rows` again.
    fn seal(&self, place: &str, contents: &str) -> Outcome<Vec<u8>> {
        if !self.is_noted.get() {
            let used = runtime::word(&self.storage, KEYS)?.unwrap_or_default();
            let used = format!("{} {used}", self.newest);
            runtime::set_word(&self.storage, KEYS, used.trim_end())?;
            self.is_noted.set(true);
        }
        self.keys.seal(place, contents.as_bytes())
    }

    fn select(
        &self,
        rest: &str,
        values: Vec<SqlStorageValue>,
    ) -> Outcome<impl Iterator<Item = Outcome<Row>>> {
        let query = format!("SELECT record.version, name, sealed FROM {rest}");
        let rows = self.sql.exec(&query, values)?.raw();
        Ok(rows.map(|row| self.open(row?)))
    }

    fn open(&self, row: Vec<SqlStorageValue>) -> Outcome<Row> {
        use SqlStorageValue::{Blob, Integer};
        let Ok([Integer(version), Blob(name), Blob(sealed)]) = <[_; 3]>::try_from(row) else {
            return Err(Fault::Broken(Location::caller()));
        };
        let contents = self.keys.open(&place(version, &name), &sealed)?;
        let contents = str::from_utf8(&contents).unwrap_or_default();
        Row::read(version, contents).ok_or(Fault::Broken(Location::caller()))
    }

    /// The versions that were replaced or deleted, or only one of them.
    pub fn kept(&self, version: Option<i64>) -> Outcome<impl Iterator<Item = Outcome<Kept>>> {
        self.select_kept("AND version = coalesce(?, version)", version.into())
    }

    fn select_kept(
        &self,
        rest: &str,
        value: SqlStorageValue,
    ) -> Outcome<impl Iterator<Item = Outcome<Kept>>> {
        let query =
            format!("SELECT version, last_day, sealed FROM kept WHERE last_day >= ? {rest}");
        let rows = self.sql.exec(&query, vec![today().into(), value])?.raw();
        Ok(rows.map(|row| self.open_kept(row?)))
    }

    fn open_kept(&self, row: Vec<SqlStorageValue>) -> Outcome<Kept> {
        use SqlStorageValue::{Blob, Integer};
        let Ok([Integer(version), Integer(last_day), Blob(sealed)]) = <[_; 3]>::try_from(row)
        else {
            return Err(Fault::Broken(Location::caller()));
        };
        let contents = self.keys.open(&kept_place(version, last_day), &sealed)?;
        let contents = str::from_utf8(&contents).unwrap_or_default();
        let kept = contents.split_once(' ').and_then(|(at, contents)| {
            Some(Kept {
                row: Row::read(version, contents)?,
                replaced_at: at.parse().ok()?,
                last_day,
            })
        });
        kept.ok_or(Fault::Broken(Location::caller()))
    }

    fn seal_kept(&self, kept: &Kept) -> Outcome<Vec<u8>> {
        let contents = format!("{} {}", kept.replaced_at, kept.row.contents());
        let place = kept_place(kept.row.version, kept.last_day);
        self.seal(&place, &contents)
    }

    /// How many versions are kept, and how many bytes they take.
    pub fn kept_size(&self) -> Outcome<(i64, i64)> {
        let query = "SELECT count(*), coalesce(sum(length(sealed)), 0) FROM kept";
        let row = self.sql.exec(query, None)?.raw().next().transpose()?;
        match row.as_deref() {
            Some(
                [
                    SqlStorageValue::Integer(count),
                    SqlStorageValue::Integer(bytes),
                ],
            ) => Ok((*count, *bytes)),
            _ => Err(Fault::Broken(Location::caller())),
        }
    }

    pub fn find(&self, kind: &str, id: &str) -> Outcome<Option<Row>> {
        for name in self.names.stand_ins(&kind_and_id(kind, id)) {
            let mut rows = self.select("record WHERE name = ?", vec![name.into()])?;
            if let Some(row) = rows.next().transpose()? {
                return Ok(Some(row));
            }
        }
        Ok(None)
    }

    /// Those that are newer than a version, in the order they came.
    pub fn since(
        &self,
        version: i64,
        with_readings: bool,
    ) -> Outcome<impl Iterator<Item = Outcome<Row>>> {
        let rest = if with_readings {
            "record WHERE version > ? ORDER BY version"
        } else {
            "record WHERE version > ? AND is_reading = 0 ORDER BY version"
        };
        self.select(rest, vec![version.into()])
    }

    /// Those below a version, or all of them, without the readings from Apple Health. Nobody who asks has a use
    /// for these: they have no history, and Claude gets none. So they stay closed.
    pub fn newest_first(&self, below: Option<i64>) -> Outcome<impl Iterator<Item = Outcome<Row>>> {
        let rest = "record WHERE version < coalesce(?, version + 1) AND is_reading = 0
                    ORDER BY version DESC";
        self.select(rest, vec![below.into()])
    }

    /// Exactly these versions, in this order. Fails if one is gone.
    pub fn exactly(&self, versions: &[i64]) -> Outcome<impl Iterator<Item = Outcome<Row>>> {
        let wanted = serde_json::to_string(versions)?;
        // A cross join keeps the order of the list. A sort would take all of them into memory.
        let rest = "json_each(?) AS wanted CROSS JOIN record ON record.version = wanted.value";
        let mut found = self.select(rest, vec![wanted.into()])?;
        Ok(versions.iter().map(move |version| match found.next() {
            Some(Ok(row)) if row.version == *version => Ok(row),
            Some(Err(fault)) => Err(fault),
            _ => Err(Fault::Broken(Location::caller())),
        }))
    }

    pub fn last_version(&self) -> Outcome<i64> {
        let query = "SELECT coalesce(max(version), 0) FROM record";
        match self
            .sql
            .exec(query, None)?
            .raw()
            .next()
            .transpose()?
            .as_deref()
        {
            Some([SqlStorageValue::Integer(version)]) => Ok(*version),
            _ => Err(Fault::Broken(Location::caller())),
        }
    }

    /// Writes a record under the next version, in the place of `old`, which is kept if its kind says so.
    pub fn put(&self, record: &Record, old: Option<Row>) -> Outcome<i64> {
        let version = self.last_version()? + 1;
        if let Some(row) = &old {
            self.delete(row.version)?;
        }
        if let Some(row) = old.filter(|row| keeps_versions(&row.kind)) {
            let kept = Kept {
                row,
                replaced_at: now(),
                last_day: today() + KEPT_DAYS,
            };
            self.sql.exec(
                "INSERT INTO kept (version, last_day, sealed) VALUES (?, ?, ?)",
                vec![
                    kept.row.version.into(),
                    kept.last_day.into(),
                    self.seal_kept(&kept)?.into(),
                ],
            )?;
        }
        self.insert(&Row::new(version, now(), record))?;
        Ok(version)
    }

    /// Writes a record from a backup. There is no other version of it.
    pub fn restore(&self, version: i64, record: &Record) -> Outcome {
        self.insert(&Row::new(version, 0, record))
    }

    fn insert(&self, row: &Row) -> Outcome {
        let wanted = kind_and_id(&row.kind, &row.id);
        let name = self.names.stand_ins(&wanted).next().unwrap_or_default();
        let place = place(row.version, &name);
        let sealed = self.seal(&place, &row.contents())?;
        self.sql.exec(
            "INSERT INTO record (version, name, sealed, is_reading) VALUES (?, ?, ?, ?)",
            vec![
                row.version.into(),
                name.into(),
                sealed.into(),
                i64::from(is_reading(&row.kind)).into(),
            ],
        )?;
        Ok(())
    }

    fn delete(&self, version: i64) -> Outcome {
        let delete = "DELETE FROM record WHERE version = ?";
        self.sql.exec(delete, vec![version.into()])?;
        Ok(())
    }

    /// Takes some of what an older key has sealed and seals it with the newest. `true` if nothing is
    /// left, and then this store needs only that key.
    pub fn use_newest_key(&self) -> Outcome<bool> {
        let used = runtime::word(&self.storage, KEYS)?.unwrap_or_default();
        if used.is_empty() || used == self.newest {
            return Ok(true);
        }
        let name = || SqlStorageValue::from(from_hex(&self.newest));
        runtime::transaction(&self.storage, || {
            let mut bytes = 0;
            let mut has_room = |row: Option<&Row>| {
                let had = bytes < STEP_BYTES;
                bytes += row.map_or(0, |row| row.text.len());
                had
            };
            let rows = self.select("record WHERE substr(sealed, 1, 4) != ?", vec![name()])?;
            let rows = rows.take_while(|row| has_room(row.as_ref().ok()));
            let rows = rows.collect::<Outcome<Vec<_>>>()?;
            let kept = self.select_kept("AND substr(sealed, 1, 4) != ?", name())?;
            let kept = kept.take_while(|kept| has_room(kept.as_ref().ok().map(|kept| &kept.row)));
            let kept = kept.collect::<Outcome<Vec<_>>>()?;
            for row in &rows {
                self.delete(row.version)?;
                self.insert(row)?;
            }
            for kept in &kept {
                self.sql.exec(
                    "UPDATE kept SET sealed = ? WHERE version = ?",
                    vec![self.seal_kept(kept)?.into(), kept.row.version.into()],
                )?;
            }
            let is_done = rows.is_empty() && kept.is_empty();
            if is_done {
                runtime::set_word(&self.storage, KEYS, &self.newest)?;
            }
            Ok(is_done)
        })
    }
}
