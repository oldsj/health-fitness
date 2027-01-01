//! Invented records, and a way to ask about them.
use crate::{
    Day, Edit, Group, Records, Row, Shared, TOOLS, Tool, Wrong,
    propose::{self, Made, PROPOSERS, Refusal, Stamp},
};
use serde_json::{Value, json};

pub const DEVICE: &str = "0c0c0c0c-0000-4000-8000-00000000d0d0";
pub const WATCH: &str = "0c0c0c0c-0000-4000-8000-00000000d0d1";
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
    pub device: String,
    pub body: Value,
}

pub fn id(number: usize) -> String {
    format!("0c0c0c0c-0000-4000-8000-{number:012}")
}

impl World {
    pub fn add(&mut self, kind: &str, id: String, body: Value) {
        // Early on its own day.
        let days = ["day", "date", "opened_on", "set_on"].iter();
        let day = days.filter_map(|name| body[name].as_str()).next();
        let day = day.unwrap_or("2025-01-01");
        let edited_at = format!("{day}T05:00:00.{:03}Z", self.0.len() % 1000);
        self.0.push(Record {
            kind: kind.into(),
            id,
            edited_at,
            device: DEVICE.into(),
            body,
        });
    }

    /// Something the person said at a minute of a day, on a device.
    pub fn say(&mut self, kind: &str, day: &str, minute: i64, device: &str) {
        let number = 700 + self.0.len();
        self.add(kind, id(number), json!({}));
        let last = self.0.last_mut().unwrap();
        last.edited_at = clock(day, minute);
        last.device = device.into();
    }

    /// A pick that was made at a minute of its day, and knew what its device knew then.
    pub fn pick(&mut self, number: usize, output: Value, minute: i64, device: &str) {
        let day = output["day"].as_str().unwrap().to_string();
        let first = Day::parse("1970-01-01").unwrap();
        let days = Day::parse(&day).unwrap().since(first);
        let body = json!({
            "day": day, "kind": output["pick"]["kind"], "output": output, "has_last_night": true,
            "input_counter": (days * 1440 + minute) * 60_000,
        });
        self.add("pick", id(number), body);
        let last = self.0.last_mut().unwrap();
        last.edited_at = clock(&day, minute);
        last.device = device.into();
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

    /// Proposes something, and saves it as the server does.
    pub fn propose(&mut self, tool: &str, today: &str, sent: &Value) -> Result<Made, Refusal> {
        let proposer = PROPOSERS.iter().find(|one| one.name == tool).unwrap();
        let first = TOOLS
            .iter()
            .find(|one| one.name == "lift_workouts")
            .unwrap();
        let new = id(9000 + self.0.len());
        let stamp = Stamp {
            id: &new,
            now: &clock(today, 600),
        };
        let records = Asked {
            world: self,
            tool: first,
            shared: Shared::default(),
        };
        let records = Proposing(records, proposer.kinds());
        let day = Day::parse(today).unwrap();
        let made = proposer.make(&records, day, Shared::default(), &stamp, sent)?;
        self.0.retain(|record| record.kind != propose::KIND);
        self.add(propose::KIND, propose::ID.into(), made.body.clone());
        Ok(made)
    }

    pub fn ask(&self, tool: &str, today: &str, input: Value) -> Value {
        self.ask_as(ALL, tool, today, input).unwrap()
    }
}

/// Fails if a tool opens a kind that it doesn't name.
pub struct Asked<'a> {
    pub world: &'a World,
    pub tool: &'a Tool,
    pub shared: Shared,
}

impl Asked<'_> {
    fn of(&self, kind: &str) -> impl Iterator<Item = (&Record, String)> {
        // The caller always has the last proposal at hand.
        let is_proposal = [propose::KIND, propose::ANSWER_KIND].contains(&kind);
        assert!(
            is_proposal || self.tool.kinds(self.shared).contains(&kind),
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
        device_id: &record.device,
        body,
    }
}

impl Records for Asked<'_> {
    fn edits(&self, kind: &str, since: &str, take: &mut dyn FnMut(Edit<'_>)) {
        let records = self.world.0.iter().filter(|record| record.kind == kind);
        for record in records.filter(|record| record.edited_at.as_str() >= since) {
            take(Edit {
                edited_at: &record.edited_at,
                device_id: &record.device,
                body: Some(&record.body.to_string()),
            });
        }
    }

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

/// The same for a tool that proposes.
struct Proposing<'a>(Asked<'a>, &'static [&'static str]);

impl Proposing<'_> {
    fn is_named(&self, kind: &str) {
        let is_proposal = [propose::KIND, propose::ANSWER_KIND].contains(&kind);
        assert!(is_proposal || self.1.contains(&kind), "it opens {kind}");
    }
}

impl Records for Proposing<'_> {
    fn edits(&self, kind: &str, since: &str, take: &mut dyn FnMut(Edit<'_>)) {
        self.0.edits(kind, since, take);
    }

    fn each(&self, kind: &str, since: Option<&str>, take: &mut dyn FnMut(Row<'_>)) {
        self.is_named(kind);
        let records = self.0.world.0.iter().filter(|record| record.kind == kind);
        for record in records.filter(|it| since.is_none_or(|since| it.edited_at.as_str() >= since))
        {
            take(row(record, &record.body.to_string()));
        }
    }

    fn one(&self, kind: &str, id: &str, take: &mut dyn FnMut(Row<'_>)) {
        self.is_named(kind);
        let mut records = self.0.world.0.iter();
        if let Some(record) = records.find(|it| it.kind == kind && it.id == id) {
            take(row(record, &record.body.to_string()));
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

pub fn clock(day: &str, minute: i64) -> String {
    format!("{day}T{:02}:{:02}:00.000Z", minute / 60, minute % 60)
}

/// The records of the phone's own test, with every kind there is.
pub fn exported() -> World {
    let export = file("vectors/store/export-10.json");
    let records = export["records"].as_array().unwrap().iter().map(|record| {
        let text = |name: &str| record[name].as_str().unwrap().to_string();
        Record {
            kind: text("kind"),
            id: text("id"),
            // Before any pick in these tests, on the device that makes them.
            edited_at: "2026-03-01T05:00:00.000Z".into(),
            device: DEVICE.into(),
            body: record["body"].clone(),
        }
    });
    World(records.collect())
}
