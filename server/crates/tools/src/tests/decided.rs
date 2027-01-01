//! Somebody decided about every field of every record. A new kind, field or word fails here until it is in
//! `listed.rs`, open or closed.
use super::world::file;
use crate::{
    listed::LISTED,
    open::{
        Group::{self, SleepAndHeart},
        Open,
    },
};
use serde_json::{Map, Value};
use std::collections::{BTreeMap, BTreeSet};

struct Check {
    files: BTreeMap<String, Value>,
    problems: Vec<String>,
}

/// A schema and the file it is in.
type At<'a> = (&'a Value, &'a str);

fn names(object: Option<&Value>) -> BTreeSet<&str> {
    let object = object.and_then(Value::as_object);
    object
        .into_iter()
        .flat_map(Map::keys)
        .map(String::as_str)
        .collect()
}

fn words(open: &Open) -> Vec<&'static str> {
    match open {
        Open::Word(words) => words.to_vec(),
        Open::With(_, open) => words(open),
        Open::Either(all) => all.iter().flat_map(words).collect(),
        _ => panic!("only words can be one of several"),
    }
}

fn resolve<'a>(files: &'a BTreeMap<String, Value>, (schema, file): At<'a>) -> At<'a> {
    let Some(place) = schema.get("$ref").and_then(Value::as_str) else {
        return (schema, file);
    };
    let (other, name) = place.split_once("#/$defs/").unwrap();
    let file = if other.is_empty() { file } else { "common" };
    let (file, all) = files.get_key_value(file).unwrap();
    resolve(files, (&all["$defs"][name], file))
}

impl Check {
    fn compare(&mut self, path: &str, listed: BTreeSet<&str>, there: BTreeSet<&str>) {
        for name in there.difference(&listed) {
            self.problems
                .push(format!("{path}/{name} is new: open or closed?"));
        }
        for name in listed.difference(&there) {
            self.problems
                .push(format!("{path}/{name} is listed, but not in the schema"));
        }
    }

    fn walk(&mut self, open: &Open, at: At<'_>, path: &str, group: Option<Group>) {
        let files = self.files.clone();
        let is_ref = |name: &str| {
            let place = at.0.get("$ref").and_then(Value::as_str);
            place.is_some_and(|place| place.ends_with(name))
        };
        let (schema, file) = resolve(&files, at);
        let kind = schema.get("type").and_then(Value::as_str);
        let mut expect = |fits: bool| {
            if !fits {
                self.problems
                    .push(format!("{path} isn't what the list says"));
            }
        };
        match open {
            Open::Never => return,
            // The value of an answer can be anything, and only what is listed gets through.
            Open::Flag | Open::List(_) | Open::Fields(_) if is_ref("/any") => {}
            Open::With(group, open) => return self.walk(open, at, path, Some(*group)),
            Open::Day => expect(is_ref("/day")),
            Open::Moment => expect(is_ref("/moment")),
            Open::Typed => expect(is_ref("/text")),
            Open::Key => expect(is_ref("/id") || matches!(kind, Some("integer" | "boolean"))),
            Open::Number => expect(matches!(kind, Some("number" | "integer"))),
            Open::Flag => expect(kind == Some("boolean")),
            Open::Word(_) | Open::Either(_) => match schema.get("enum").and_then(Value::as_array) {
                Some(there) => {
                    let there = there.iter().filter_map(Value::as_str).collect();
                    self.compare(path, words(open).into_iter().collect(), there);
                }
                // The words of some fields belong to the rules, and a new one is closed until it is listed.
                None => expect(is_ref("/name")),
            },
            Open::List(open) => self.walk(open, (&schema["items"], file), path, group),
            Open::Fields(fields) => {
                let listed = fields.iter().map(|(name, _)| *name).collect();
                self.compare(path, listed, names(schema.get("properties")));
                for (name, open) in *fields {
                    if let Some(inside) = schema["properties"].get(name) {
                        self.walk(open, (inside, file), &format!("{path}/{name}"), group);
                    }
                }
            }
            Open::Tagged(tag, cases) => {
                let branches = schema.get("oneOf").and_then(Value::as_array);
                let of = |branch: &Value| {
                    branch["properties"][*tag]["const"]
                        .as_str()
                        .map(String::from)
                };
                if let Some(branches) = branches {
                    let there: Vec<_> = branches.iter().filter_map(of).collect();
                    let listed = cases.iter().map(|(name, _)| *name).collect();
                    self.compare(path, listed, there.iter().map(String::as_str).collect());
                }
                for (name, open) in *cases {
                    let mut whole = schema.clone();
                    let mut branches = branches.into_iter().flatten();
                    if let Some(branch) =
                        branches.find(|branch| of(branch).as_deref() == Some(name))
                    {
                        for (field, inside) in branch["properties"].as_object().unwrap() {
                            whole["properties"][field] = inside.clone();
                        }
                    }
                    self.walk(open, (&whole, file), &format!("{path}/{name}"), group);
                }
            }
            Open::Cases(_) => expect(false),
        }
        self.heart(path, group);
    }

    /// Whatever is named after sleep or the heart belongs to that group.
    fn heart(&mut self, path: &str, group: Option<Group>) {
        let name = path.rsplit('/').next().unwrap_or_default().to_lowercase();
        let is_heart = name.split('_').any(|part| part == "hr" || part == "hrv")
            || ["heart", "sleep", "recovery"]
                .iter()
                .any(|word| name.contains(word));
        if is_heart && group != Some(SleepAndHeart) {
            self.problems.push(format!("{path} needs its group"));
        }
    }

    /// The same for what is only there as an example: the output of a pick, which has no schema.
    fn example(&mut self, open: &Open, value: &Value, path: &str, group: Option<Group>) {
        match (open, value) {
            (Open::Never, _) => {}
            (Open::With(group, open), _) => self.example(open, value, path, Some(*group)),
            (Open::Fields(named) | Open::Cases(named), Value::Object(fields)) => {
                for (name, inside) in fields {
                    let path = format!("{path}/{name}");
                    let Some((_, open)) = named.iter().find(|(listed, _)| listed == name) else {
                        self.problems
                            .push(format!("{path} is new: open or closed?"));
                        continue;
                    };
                    self.example(open, inside, &path, group);
                }
            }
            (Open::List(open), Value::Array(items)) => {
                for item in items {
                    self.example(open, item, path, group);
                }
            }
            (Open::Word(_) | Open::Either(_), Value::String(word)) => {
                if !words(open).contains(&word.as_str()) {
                    self.problems
                        .push(format!("{path}: {word} is new: open or closed?"));
                }
                self.heart(path, group);
            }
            (Open::Number, Value::Number(_)) | (Open::Flag, Value::Bool(_)) => {
                self.heart(path, group)
            }
            (Open::Day | Open::Key, Value::String(_)) => {}
            _ => self
                .problems
                .push(format!("{path} isn't what the list says")),
        }
    }
}

#[test]
fn everything_in_the_schemas_was_decided() {
    let folder = concat!(env!("CARGO_MANIFEST_DIR"), "/../../../schemas/kinds");
    let mut files = BTreeMap::from([("common".to_string(), file("schemas/common.json"))]);
    for entry in std::fs::read_dir(folder).unwrap() {
        let name = entry.unwrap().file_name().into_string().unwrap();
        files.insert(
            name.replace(".json", ""),
            file(&format!("schemas/kinds/{name}")),
        );
    }
    let kinds: BTreeSet<_> = files
        .keys()
        .filter_map(|name| Some(name.split_once('.')?.0))
        .collect();
    let mut check = Check {
        files: files.clone(),
        problems: Vec::new(),
    };
    check.compare(
        "schemas",
        LISTED.iter().map(|(kind, _)| *kind).collect(),
        kinds.clone(),
    );
    for (kind, open) in LISTED {
        // The newest version has every field.
        let versions = files
            .iter()
            .filter(|(name, _)| name.split_once('.').is_some_and(|(of, _)| of == *kind));
        let (name, schema) = versions.last().unwrap();
        if *kind != "pick" {
            check.walk(open, (schema, name), kind, None);
        } else if let Open::Fields(fields) = open {
            let listed = fields.iter().map(|(name, _)| *name).collect();
            check.compare(kind, listed, names(schema.get("properties")));
        }
    }
    let picks = file("vectors/picks.json");
    let (_, open) = LISTED.iter().find(|(kind, _)| *kind == "pick").unwrap();
    for pick in picks["picks"].as_array().unwrap() {
        let whole = serde_json::json!({"output": pick["output"]});
        check.example(open, &whole, "pick", None);
    }
    assert_eq!(check.problems, Vec::<String>::new());
}
