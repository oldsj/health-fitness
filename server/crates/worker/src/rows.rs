//! A store's records as they lie in its database, where nobody can read them without our keys. The
//! table has only what SQL needs: the version, and a keyed hash that finds a kind and ID again.
use crate::{
    directory::now,
    fault::{Fault, Outcome},
    runtime::{self, from_hex, hex},
    seal::Keys,
};
use records::Record;
use std::panic::Location;
use worker::{Env, SqlStorage, SqlStorageValue, State, Storage};

// `version` counts up over the whole store. It is the cursor too: each change gets the next one.
const TABLES: &str = "
  CREATE TABLE IF NOT EXISTS record (
    version INTEGER PRIMARY KEY, name BLOB NOT NULL UNIQUE, sealed BLOB NOT NULL)";

/// Which keys have sealed something here: their names, with a space between them.
const KEYS: &str = "keys";

/// About how much one step of `use_newest_key` holds in memory.
const STEP_BYTES: usize = 8 * 1024 * 1024;

pub struct Rows {
    storage: Storage,
    sql: SqlStorage,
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
}

/// A row opens only under its own version and name, so no two can be swapped.
fn place(version: i64, name: &[u8]) -> String {
    format!("record {version} {}", hex(name))
}

fn kind_and_id(kind: &str, id: &str) -> String {
    format!("{kind} {id}")
}

pub fn create_tables(sql: &SqlStorage) -> Outcome {
    sql.exec(TABLES, None)?;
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
        if used.split_whitespace().all(|name| name != newest) {
            runtime::set_word(&storage, KEYS, format!("{newest} {used}").trim_end())?;
        }
        let store = state.id().to_string();
        Ok(Self {
            sql: storage.sql(),
            storage,
            keys: keys.only_for(&format!("records of {store}")),
            names: keys.only_for(&format!("names in {store}")),
        })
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
        let text = self.keys.open(&place(version, &name), &sealed)?;
        let row = String::from_utf8(text).ok().and_then(|text| {
            let (head, text) = text.split_once('\n')?;
            let mut head = head.splitn(3, ' ');
            Some(Row {
                version,
                came_at: head.next()?.parse().ok()?,
                kind: head.next()?.into(),
                id: head.next()?.into(),
                text: text.into(),
            })
        });
        row.ok_or(Fault::Broken(Location::caller()))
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
    pub fn since(&self, version: i64) -> Outcome<impl Iterator<Item = Outcome<Row>>> {
        let rest = "record WHERE version > ? ORDER BY version";
        self.select(rest, vec![version.into()])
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

    /// Writes a record under the next version, in the place of `old`.
    pub fn put(&self, record: &Record, old: Option<&Row>) -> Outcome<i64> {
        let version = self.last_version()? + 1;
        if let Some(old) = old {
            self.delete(old.version)?;
        }
        self.insert(&Row::new(version, now(), record))?;
        Ok(version)
    }

    /// Writes a record from a backup. There is no other version of it.
    pub fn restore(&self, version: i64, record: &Record) -> Outcome {
        self.insert(&Row::new(version, 0, record))
    }

    fn insert(&self, row: &Row) -> Outcome {
        let Row {
            version,
            kind,
            id,
            came_at,
            text,
        } = row;
        let wanted = kind_and_id(kind, id);
        let name = self.names.stand_ins(&wanted).next().unwrap_or_default();
        // The kind and ID are also in the record, but reading that takes long.
        let text = format!("{came_at} {kind} {id}\n{text}");
        let sealed = self.keys.seal(&place(*version, &name), text.as_bytes())?;
        self.sql.exec(
            "INSERT INTO record (version, name, sealed) VALUES (?, ?, ?)",
            vec![(*version).into(), name.into(), sealed.into()],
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
        let newest = self.keys.names().next().unwrap_or_default();
        if runtime::word(&self.storage, KEYS)?.as_ref() == Some(&newest) {
            return Ok(true);
        }
        runtime::transaction(&self.storage, || {
            let (mut old, mut bytes) = (Vec::new(), 0);
            let rest = "record WHERE substr(sealed, 1, 4) != ?";
            for row in self.select(rest, vec![from_hex(&newest).into()])? {
                let row = row?;
                bytes += row.text.len();
                old.push(row);
                if bytes > STEP_BYTES {
                    break;
                }
            }
            for row in &old {
                self.delete(row.version)?;
                self.insert(row)?;
            }
            if old.is_empty() {
                runtime::set_word(&self.storage, KEYS, &newest)?;
            }
            Ok(old.is_empty())
        })
    }
}
