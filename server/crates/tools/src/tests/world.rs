//! Invented records, and a way to ask about them.
use crate::{Day, Group, Records, Row, Shared, TOOLS, Tool, Wrong};
use serde_json::{Value, json};

pub const DEVICE: &str = "0c0c0c0c-0000-4000-8000-00000000d0d0";
pub const ALL: Shared = Shared {
    sleep_and_heart: true,
    pain_and_illness: true,
    weight_and_food: true,
};

#[derive(Clone, Default)]
pub struct World(pub Vec<Record>);

#[derive(Clone)]
pub struct Record {
    pub kind: String,
    pub id: String,
    pub edited_at: String,
    pub body: Value,
}

pub fn id(number: usize) -> String {
    format!("0c0c0c0c-0000-4000-8000-{number:012}")
}

impl World {
    pub fn add(&mut self, kind: &str, id: String, body: Value) {
        // Later than all of its days, the way a real one is.
        let edited_at = format!("2026-04-01T06:00:00.{:03}Z", self.0.len() % 1000);
        self.0.push(Record {
            kind: kind.into(),
            id,
            edited_at,
            body,
        });
    }

    /// Some of the records in `vectors/questions.json`.
    pub fn add_saved(&mut self, which: &str) {
        let saved = file("vectors/questions.json");
        for record in saved[which].as_array().unwrap() {
            let text = |name: &str| record[name].as_str().unwrap();
            self.add(text("kind"), text("id").into(), record["body"].clone());
        }
    }

    pub fn run(&mut self, number: usize, day: &str, km: f64, minutes: f64) {
        let body = json!({
            "type": "run", "day": day, "counts": true, "indoor": false, "km": km, "active_min": minutes,
            "started_at": format!("{day}T06:00:00.000Z"), "ended_at": format!("{day}T07:00:00.000Z"),
            "run_class": "easy", "avg_hr": 143, "effort": 4, "effort_source": "user",
        });
        self.add("workout", id(number), body);
    }

    pub fn night(&mut self, number: usize, day: &str, minutes: Option<f64>) {
        let mut body = json!({"day": day});
        if let Some(minutes) = minutes {
            body["asleep_min"] = json!(minutes);
        }
        self.add("daily_metric", id(number), body);
    }

    pub fn ask_as(
        &self,
        shared: Shared,
        tool: &str,
        today: &str,
        input: Value,
    ) -> Result<Value, Wrong> {
        let tool = TOOLS.iter().find(|one| one.name == tool).unwrap();
        tool.answer(
            &Asked {
                world: self,
                tool,
                shared,
            },
            Day::parse(today).unwrap(),
            shared,
            &input,
        )
    }

    pub fn ask(&self, tool: &str, today: &str, input: Value) -> Value {
        self.ask_as(ALL, tool, today, input).unwrap()
    }
}

/// Fails if a tool opens a kind that it doesn't name.
struct Asked<'a> {
    world: &'a World,
    tool: &'a Tool,
    shared: Shared,
}

impl Asked<'_> {
    fn of(&self, kind: &str) -> impl Iterator<Item = (&Record, String)> {
        assert!(
            self.tool.kinds(self.shared).contains(&kind),
            "{} opens {kind}",
            self.tool.name
        );
        let of_kind = self
            .world
            .0
            .iter()
            .filter(move |record| record.kind == kind);
        of_kind.map(|record| (record, record.body.to_string()))
    }
}

fn row<'a>(record: &'a Record, body: &'a str) -> Row<'a> {
    Row {
        id: &record.id,
        edited_at: &record.edited_at,
        device_id: DEVICE,
        body,
    }
}

impl Records for Asked<'_> {
    fn each(&self, kind: &str, since: Option<&str>, take: &mut dyn FnMut(Row<'_>)) {
        for (record, body) in self.of(kind) {
            if since.is_none_or(|since| record.edited_at.as_str() >= since) {
                take(row(record, &body));
            }
        }
    }

    fn one(&self, kind: &str, id: &str, take: &mut dyn FnMut(Row<'_>)) {
        for (record, body) in self.of(kind).filter(|(record, _)| record.id == id) {
            take(row(record, &body));
        }
    }
}

/// Every way that the switches can be.
pub fn every_way() -> impl Iterator<Item = Shared> {
    (0..1 << Group::ALL.len()).map(|bits| Shared {
        sleep_and_heart: bits & 1 != 0,
        pain_and_illness: bits & 2 != 0,
        weight_and_food: bits & 4 != 0,
    })
}

pub fn file(name: &str) -> Value {
    let root = concat!(env!("CARGO_MANIFEST_DIR"), "/../../../");
    serde_json::from_str(&std::fs::read_to_string(format!("{root}{name}")).unwrap()).unwrap()
}

/// Some of the questions in `vectors/questions.json`: the tool and what it is sent.
pub fn questions(which: &str) -> Vec<(String, Value)> {
    let saved = file("vectors/questions.json");
    let questions = saved[which].as_array().unwrap().iter();
    let questions =
        questions.map(|question| (question[0].as_str().unwrap().into(), question[1].clone()));
    questions.collect()
}

/// What the app saved for one of the examples in `vectors/days.json`.
pub fn output(example: &str) -> Value {
    let picks = file("vectors/picks.json");
    let mut picks = picks["picks"].as_array().unwrap().iter();
    picks.find(|pick| pick["id"] == example).unwrap()["output"].clone()
}

pub fn pick(output: Value, counter: u32) -> Value {
    json!({
        "day": output["day"], "kind": output["pick"]["kind"], "output": output,
        "has_last_night": true, "input_counter": counter,
    })
}

/// The records of the phone's own test, with every kind there is.
pub fn exported() -> World {
    let export = file("vectors/store/export-5.json");
    let records = export["records"].as_array().unwrap().iter().map(|record| {
        let text = |name: &str| record[name].as_str().unwrap().to_string();
        Record {
            kind: text("kind"),
            id: text("id"),
            edited_at: text("edited_at"),
            body: record["body"].clone(),
        }
    });
    World(records.collect())
}
