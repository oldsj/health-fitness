//! An object's own SQLite database, with exact values in and out.
use crate::{
    fault::{Fault, Outcome},
    runtime,
};
use serde::de::DeserializeOwned;
use serde_json::Value;
use std::panic::Location;
use worker::{SqlStorageValue, Storage};

pub struct Database {
    storage: Storage,
}

impl Database {
    pub fn new(storage: Storage) -> Self {
        Self { storage }
    }

    /// Runs one statement. The values go in as one JSON object, and SQL reads them by name:
    /// `?1->>'user_id'`. Each row comes out as one JSON text: `SELECT json_object('id', id)`. Both ways
    /// a whole number stays exact. A number on its own passes through floating point, which changes it
    /// above 2^53 without a word.
    #[track_caller]
    pub fn rows<T: DeserializeOwned>(&self, sql: &str, values: Value) -> Outcome<Vec<T>> {
        let at = Location::caller(); // the log names the statement's own place
        let rows = self.texts(sql, &values).map_err(|_| Fault::Broken(at))?;
        let rows = rows.iter().map(|row| serde_json::from_str(row));
        rows.collect::<Result<_, _>>()
            .map_err(|_| Fault::Broken(at))
    }

    /// The only row, or the first one.
    #[track_caller]
    pub fn row<T: DeserializeOwned>(&self, sql: &str, values: Value) -> Outcome<Option<T>> {
        Ok(self.rows(sql, values)?.into_iter().next())
    }

    /// Runs one statement, and says whether it gave a row.
    #[track_caller]
    pub fn some(&self, sql: &str, values: Value) -> Outcome<bool> {
        let at = Location::caller();
        let rows = self.texts(sql, &values).map_err(|_| Fault::Broken(at))?;
        Ok(!rows.is_empty())
    }

    #[track_caller]
    pub fn run(&self, sql: &str, values: Value) -> Outcome {
        self.some(sql, values).map(|_| ())
    }

    fn texts(&self, sql: &str, values: &Value) -> worker::Result<Vec<String>> {
        let values = (!values.is_null()).then(|| vec![values.to_string().into()]);
        let mut texts = Vec::new();
        for row in self.storage.sql().exec(sql, values)?.raw() {
            texts.extend(row?.into_iter().map(|value| match value {
                SqlStorageValue::String(text) => text,
                _ => String::new(), // for `some`, which only counts
            }));
        }
        Ok(texts)
    }

    /// All of the work or none of it.
    #[track_caller]
    pub fn transaction<T>(&self, work: impl FnOnce() -> Outcome<T>) -> Outcome<T> {
        runtime::transaction(&self.storage, work)
    }

    /// A word that is kept beside the tables.
    #[track_caller]
    pub fn word(&self, key: &str) -> Outcome<Option<String>> {
        runtime::word(&self.storage, key).map_err(Fault::from)
    }

    #[track_caller]
    pub fn set_word(&self, key: &str, value: &str) -> Outcome {
        runtime::set_word(&self.storage, key, value).map_err(Fault::from)
    }
}
