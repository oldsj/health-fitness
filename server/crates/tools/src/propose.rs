//! The only thing that Claude can write: one proposal, for the person to look at in the app.
//!
//! **It has no way to do more.** There is no field to accept it, to mark something as done, to change a limit, a
//! stop or a setting, or to set a weight, and a day that is over can't be in it. The rules of the app check it on the
//! phone, and then the person decides. See docs/planning.md.
mod change;
mod plan;
mod says;

use crate::{
    Group, LIMIT, Shared,
    answer::{Answer, Part},
    day::Day,
    exercises::Exercises,
    input::{self, Field, Input, Takes, Wrong},
    read::{Reader, Records},
    rest::Rest,
    routine::Routine,
};
use plan::{Block, Days, Distance, Length, ON_A_DAY, Planning, Step, Workout, one_of};
use serde_json::{Map, Value, json};

/// A proposal is a record of this kind, and there is never more than one, because it always has this ID.
pub const KIND: &str = "proposal";
pub const ID: &str = "c1a0de00-0000-4000-8000-000000000001";
/// What became of a proposal. Its ID is the proposal's own.
pub const ANSWER_KIND: &str = "proposal_answer";
/// So long it waits for the person.
pub const WAITS_DAYS: i64 = 7;

/// The weeks that a proposal can have, with this one.
const WEEKS: i64 = 16;
const MOST_CHANGES: usize = 20;
const MOST_WORKOUTS: usize = WEEKS as usize * 7 * ON_A_DAY;
const MOST_STEPS: usize = 20;

/// A tool that writes a proposal.
pub struct Proposer {
    pub name: &'static str,
    /// For Claude: what it is for, and how to fill it in.
    pub about: &'static str,
    list: List,
}

/// What a proposal is made of.
#[derive(Clone, Copy, PartialEq)]
enum List {
    Workouts,
    Changes,
}

/// The two ways to propose.
///
/// They are two because a small model fills in a flat list of one sort of thing well, and a choice between two sorts
/// badly. Both write the same proposal.
pub const PROPOSERS: &[Proposer] = &[
    Proposer {
        name: "propose_changes",
        about: "Propose changes to single days or lifts of the plan: move a workout, swap two days, make one easier or \
            shorter, take one off, swap an exercise. Use it for \"move the lift to Saturday\", \"swap squats for front \
            squats\" or \"make Friday easier\". Call `week` first, and `lift_workouts` before you change an exercise. \
            One thing the person asks for is one entry in `changes`, and they count in order. If a proposal waits \
            already, these are added to it. NOTHING CHANGES until the person confirms it in the Training app, so never \
            say that it is done: say that it waits in Training. The app's own safety rules check it there, and may \
            make a day smaller or refuse it. You can't set a weight, change a limit, end a stop for pain or illness, \
            mark a workout as done, or change a day that is over. Don't try, and say so if they ask.",
        list: List::Changes,
    },
    Proposer {
        name: "propose_week",
        about: "Propose whole days: the rest of this week, next week, or up to 16 weeks. Use it for \"plan my week\". \
            For a change to the plan that is there, use `propose_changes`. Call `week` first. Each entry in `workouts` \
            is one workout on one day, two at most on a day, and `rest` is a day off. A day that you leave out stays \
            as the app has it. It takes the place of a proposal that waits. NOTHING CHANGES until the person confirms \
            it in the Training app, so never say that it is done: say that it waits in Training. The app's own safety \
            rules check it there, and may make a day smaller or refuse it. You can't set a weight or a pace, change a \
            limit, end a stop for pain or illness, mark a workout as done, or plan a day that is over. Don't try, and \
            say so if they ask.",
        list: List::Workouts,
    },
];

/// Why a proposal wasn't taken, for Claude. It is made of our own words, and quotes nothing that was sent.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Refusal(String);

impl Refusal {
    pub fn text(&self) -> &str {
        &self.0
    }

    fn at(self, list: &'static str, place: usize) -> Refusal {
        Refusal(format!("{list}[{place}]: {}", self.0))
    }
}
impl From<Wrong> for Refusal {
    fn from(wrong: Wrong) -> Refusal {
        Refusal(wrong.0.into())
    }
}
fn no<T>(why: &'static str) -> Result<T, Refusal> {
    Err(Refusal(why.into()))
}

/// A proposal that can be saved.
pub struct Made {
    /// The body of its record.
    pub body: Value,
    /// For Claude.
    pub answer: Value,
}

/// What only the caller knows about a new proposal.
pub struct Stamp<'a> {
    /// A new ID, never used before.
    pub id: &'a str,
    /// As in a record.
    pub now: &'a str,
}

/// Who is asked: everything that a proposal is checked against.
struct World {
    today: Day,
    rest: Rest,
    standing: Days,
    routine: Routine,
    exercises: Exercises,
}

const KINDS: &[&str] = &[
    "answer",
    "exercise",
    "lift_event",
    "pick",
    "pick_start",
    "routine_version",
    "run_session",
    "workout",
];

const VERSION: &str = "The `version` that `week` gave you for this week. It shows that you saw the plan as it is now.";
const STALE: &str = "`week_version` isn't the version of the plan as it is now. Something changed, or you haven't \
    looked yet. Call `week`, see whether your proposal still makes sense, and send it again with its `version`.";
const SAYS: &str = "One short sentence for the person about why, at most 200 characters. It is shown as \"Claude \
    says\", and it changes nothing. Put nothing in it about their health.";

impl Proposer {
    /// What it takes, as the JSON schema of an object.
    pub fn takes(&self) -> Value {
        let (name, fields, most, about) = match self.list {
            List::Workouts => {
                let about = "One entry for each workout, or for a day off.";
                ("workouts", WORKOUT, MOST_WORKOUTS, about)
            }
            List::Changes => {
                let about = "One entry for each thing that changes, in order.";
                ("changes", change::FIELDS, MOST_CHANGES, about)
            }
        };
        let mut items = input::schema(fields);
        let has_steps = items.get_mut("properties").and_then(Value::as_object_mut);
        if let Some(properties) = has_steps {
            let about = "Only for a run that has parts, instead of a length: the parts in order. Only a quality run \
                has hard ones. \
                \"15 min easy, 3 x 8 min threshold with 2 min easy, 10 min easy\" has three.";
            let steps = json!({
                "type": "array", "minItems": 1, "maxItems": MOST_STEPS, "description": about,
                "items": input::schema(STEP),
            });
            properties.insert("steps".into(), steps);
        }
        let mut properties = Map::new();
        properties.insert(
            "week_version".into(),
            json!({ "type": "string", "description": VERSION }),
        );
        properties.insert(
            name.into(),
            json!({ "type": "array", "minItems": 1, "maxItems": most, "description": about, "items": items }),
        );
        properties.insert(
            "why".into(),
            json!({ "type": "string", "maxLength": says::MOST, "description": SAYS }),
        );
        if self.list == List::Changes {
            let about = "`true` to forget the changes that wait already and begin again from the plan of the app.";
            let start_over = json!({ "type": "boolean", "description": about });
            properties.insert("start_over".into(), start_over);
        }
        json!({
            "type": "object",
            "properties": properties,
            "required": ["week_version", name],
            "additionalProperties": false,
        })
    }

    /// The kinds of records it needs, besides `KIND` and `ANSWER_KIND`.
    pub fn kinds(&self) -> &'static [&'static str] {
        KINDS
    }

    /// Makes a proposal out of what Claude sent, or says why it can't be one. It writes nothing itself.
    pub fn make(
        &self,
        records: &dyn Records,
        today: Day,
        shared: Shared,
        stamp: &Stamp<'_>,
        sent: &Value,
    ) -> Result<Made, Refusal> {
        let Some(sent) = sent.as_object() else {
            return no("Send an object.");
        };
        allowed(sent)?;
        let (list, starts_over) = match self.list {
            List::Workouts => ("workouts", None),
            List::Changes => ("changes", Some("start_over")),
        };
        let known = ["week_version", "why", list].into_iter().chain(starts_over);
        let known: Vec<_> = known.collect();
        if !sent.keys().all(|name| known.contains(&name.as_str())) {
            return no("There is a field that this doesn't take.");
        }
        let reader = Reader::new(records, shared, KINDS);
        let rest = Rest::read(&reader, today);
        let version = Value::from(rest.version_text());
        if sent.get("week_version") != Some(&version) {
            return no(STALE);
        }
        let says = match sent.get("why") {
            None => None,
            Some(Value::String(why)) => Some(says::tidy(why)).filter(|says| !says.text.is_empty()),
            Some(_) => return no(SAYS),
        };
        let starts_over = match starts_over.and_then(|name| sent.get(name)) {
            None => self.list == List::Workouts,
            Some(Value::Bool(flag)) => *flag,
            Some(_) => return no("`start_over` is true or false."),
        };
        let Some(items) = sent.get(list).and_then(Value::as_array) else {
            return no("The list of what you propose is missing.");
        };
        let most = match self.list {
            List::Workouts => MOST_WORKOUTS,
            List::Changes => MOST_CHANGES,
        };
        if items.is_empty() || items.len() > most {
            return no("The list of what you propose is empty or too long.");
        }

        let world = World {
            today,
            standing: Days::standing(&rest),
            routine: Routine::read(&reader),
            exercises: Exercises::with_known(&reader),
            rest,
        };
        let waiting = Last::read(records, today).filter(Last::waits);
        let base = waiting.as_ref().filter(|_| !starts_over);
        let base = base.filter(|waiting| waiting.version == world.rest.version_text());
        let mut days = match self.list {
            List::Workouts => Days::default(),
            List::Changes => {
                let standing = world.standing.clone();
                base.map(|waiting| standing.clone().with(&waiting.days))
                    .unwrap_or(standing)
            }
        };
        for (place, item) in items.iter().enumerate() {
            let done = match self.list {
                List::Workouts => world.plan(&mut days, item),
                List::Changes => world.change(&mut days, item),
            };
            done.map_err(|refusal| refusal.at(list, place))?;
        }
        if self.list == List::Changes {
            days = days.new_ones(&world.standing);
        }
        if days.0.is_empty() {
            return no(
                "This leaves everything as it is in the app, so there is nothing to propose.",
            );
        }

        let was_cut = says.as_ref().is_some_and(|says| says.was_cut);
        let says = says.map(|says| says.text);
        let says = says.or_else(|| base.and_then(|waiting| waiting.says.clone()));
        let mut body = json!({
            "proposal_id": stamp.id,
            "made_at": stamp.now,
            "made_on": today.text(),
            "from": "claude",
            "made_from": world.rest.saved(),
            "weeks": days.save(),
        });
        if let (Some(says), Some(body)) = (says, body.as_object_mut()) {
            body.insert("says".into(), says.into());
        }

        let mut head = Part::new();
        head.set("status", WAITS);
        if waiting.is_some() {
            let added =
                "These changes were added to the proposal that waited. `days` has all of it.";
            let replaced =
                "An older proposal waited. This one took its place, and nothing of it is left.";
            let what = if base.is_some() { added } else { replaced };
            head.set("the_one_before", what);
        }
        let mut lifts = days.0.values().flat_map(|day| &day.workouts);
        if lifts.any(|it| !it.exercises.is_empty() && it.lift.is_none()) {
            head.set("about_exercises", WHICH_LIFT);
        }
        head.maybe("why_was_cut_at_200_characters", was_cut.then_some(true));
        let days = days.say(&world.routine, &world.exercises);
        let most = days.len();
        let answer = Answer::new(head).list("days", days, most).fit();
        Ok(Made { body, answer })
    }
}

/// Said with every proposal that waits.
const WAITS: &str = "It waits in the Training app. Nothing has changed yet, and nothing will until the person opens \
    Training, looks at it and confirms it there. The app checks it first and may change or refuse a day.";
const WHICH_LIFT: &str = "The app picks which lift workout is due. A change to an exercise counts only if that \
    workout has the exercise.";

/// Names that somebody could try, with what to tell the person instead.
const CLOSED: &[(&[&str], &str)] = &[
    (
        &["weight", "weights", "kg", "lb", "lbs", "load", "percent"],
        "A proposal has no weights. The lifting rules of the app set them, also for a swapped exercise.",
    ),
    (
        &["pace", "speed", "heart_rate"],
        "A proposal has no paces. The app takes them from the person's own runs.",
    ),
    (
        &[
            "accept",
            "accepted",
            "apply",
            "confirm",
            "confirmed",
            "status",
            "done",
            "completed",
        ],
        "Only the person can accept a proposal or finish a workout, in the Training app.",
    ),
    (
        &[
            "limit",
            "limits",
            "stop",
            "sick",
            "ill",
            "pain",
            "sore_spot",
            "override",
            "force",
        ],
        "Nothing here can change a limit, or a stop for pain or illness. The person looks at those in the Training app.",
    ),
];

/// Refuses a name that stands for something a proposal can never do.
fn allowed(sent: &Map<String, Value>) -> Result<(), Refusal> {
    for (names, why) in CLOSED {
        if sent.keys().any(|name| names.contains(&name.as_str())) {
            return no(why);
        }
    }
    Ok(())
}

// MARK: One workout

const KIND_WORDS: &[&str] = &[
    "easy run",
    "quality run",
    "long run",
    "ride",
    "walk",
    "lift",
];
const KIND_WORDS_AND_REST: &[&str] = &[
    "easy run",
    "quality run",
    "long run",
    "ride",
    "walk",
    "lift",
    "rest",
];
const SESSION_WORDS: &[&str] = &[
    "quick",
    "steady",
    "short repeats",
    "pyramid",
    "threshold",
    "long repeats",
    "race pace",
];

macro_rules! field {
    ($name:literal, $takes:expr, $about:expr) => {
        Field {
            name: $name,
            about: $about,
            takes: $takes,
            is_needed: false,
        }
    };
    (needed $name:literal, $takes:expr, $about:expr) => {
        Field {
            name: $name,
            about: $about,
            takes: $takes,
            is_needed: true,
        }
    };
}
use field;

const SESSION: Field = field!(
    "session",
    Takes::Word(SESSION_WORDS),
    "Only for a quality run: which sort."
);
const MINUTES: Field = field!(
    "minutes",
    Takes::Number(1440.0),
    "How long, in minutes. A run, ride or walk has either `minutes`, `km` or `miles`."
);
const KM: Field = field!("km", Takes::Number(300.0), "How far, in kilometers.");
const MILES: Field = field!("miles", Takes::Number(186.0), "How far, in miles.");
const LIFT_WORKOUT: Field = field!(
    "lift_workout",
    Takes::Text(100),
    "Only for a lift: which of the person's own, such as \"lift workout 2\" from `lift_workouts`. Leave it out and \
     the app takes the one that is due."
);

const WORKOUT: &[Field] = &[
    field!(needed "day", Takes::Day, "The date, such as 2026-03-04. Today or later."),
    field!(needed "kind", Takes::Word(KIND_WORDS_AND_REST), "What kind of workout, or `rest` for a day off."),
    SESSION,
    MINUTES,
    KM,
    MILES,
    LIFT_WORKOUT,
    field!(
        "short",
        Takes::Flag,
        "Only for a lift: `true` for the app's short version of it."
    ),
];

const STEP: &[Field] = &[
    field!(
        "times",
        Takes::Whole(1, 99),
        "How often, for repeats. Once if left out."
    ),
    field!(
        needed "effort",
        Takes::Word(EFFORT_WORDS),
        "How hard this part is."
    ),
    field!(
        "minutes",
        Takes::Number(1440.0),
        "How long, in minutes. A part has either this, `meters` or `miles`."
    ),
    field!("meters", Takes::Number(300_000.0), "How far, in meters."),
    field!("miles", Takes::Number(186.0), "How far, in miles."),
    field!(
        "then",
        Takes::Word(&["easy", "walk"]),
        "Only with `times`: what comes between the repeats."
    ),
    field!(
        "then_minutes",
        Takes::Number(1440.0),
        "How long that is, in minutes."
    ),
    field!(
        "then_meters",
        Takes::Number(300_000.0),
        "Or how far, in meters."
    ),
];
const EFFORT_WORDS: &[&str] = &[
    "warm-up",
    "easy",
    "walk",
    "run",
    "quick",
    "steady",
    "threshold",
    "race pace",
    "hard",
    "cool-down",
];

const HARD_PART: &str = "Only a quality run has parts that are quick, steady, threshold, race pace or hard. Make it a \
    `quality run`, or give it a length instead of those `steps`.";
const ONE_LENGTH: &str =
    "Say how long or how far with one of `minutes`, `km` or `miles`, and not with two.";

/// The name in a record for a word of ours.
fn kind(word: &str) -> &'static str {
    match word {
        "easy run" => "run_easy",
        "quality run" => "run_quality",
        "long run" => "run_long",
        "ride" => "ride",
        "walk" => "walk",
        "lift" => "lift",
        _ => "rest",
    }
}

/// Reads one object of a list. `steps` is apart from the rest, because it is a list itself.
fn read(fields: &'static [Field], item: &Value) -> Result<(Input, Vec<Block>), Refusal> {
    let Some(item) = item.as_object() else {
        return no("Each entry is an object.");
    };
    allowed(item)?;
    let mut item = item.clone();
    let steps = match item.shift_remove("steps") {
        None => Vec::new(),
        Some(Value::Array(steps)) if (1..=MOST_STEPS).contains(&steps.len()) => {
            let steps = steps.iter().enumerate();
            let steps = steps.map(|(place, step)| {
                let step = read_step(step);
                step.map_err(|refusal| refusal.at("steps", place))
            });
            steps.collect::<Result<_, _>>()?
        }
        Some(_) => return no("`steps` is a list of 1 to 20 parts."),
    };
    Ok((input::read(fields, &Value::Object(item))?, steps))
}

fn seconds(minutes: f64) -> i64 {
    (minutes * 60.0).round().max(1.0) as i64
}
fn meters(meters: f64) -> Distance {
    Distance::Meters(meters.round().max(1.0) as i64)
}
fn miles(miles: f64) -> Distance {
    Distance::ThousandthsOfAMile((miles * 1000.0).round().max(1.0) as i64)
}

fn read_step(step: &Value) -> Result<Block, Refusal> {
    if let Some(step) = step.as_object() {
        allowed(step)?;
    }
    let input = input::read(STEP, step)?;
    let effort = |word: &str| one_of(plan::EFFORTS, &word.replace([' ', '-'], "_"));
    let length = |time: &str, far: &str, far_miles: &str| {
        let time = input.number(time).map(|it| Length::Seconds(seconds(it)));
        let far = input.number(far).map(|it| Length::Far(meters(it)));
        let far_miles = input.number(far_miles).map(|it| Length::Far(miles(it)));
        let mut lengths = [time, far, far_miles].into_iter().flatten();
        lengths.next().filter(|_| lengths.next().is_none())
    };
    let (Some(first), Some(of_first)) = (
        input.word("effort").and_then(effort),
        length("minutes", "meters", "miles"),
    ) else {
        return no("Say how long this part is, with one of `minutes`, `meters` or `miles`.");
    };
    let mut steps = vec![Step {
        effort: first,
        length: of_first,
    }];
    let times = input.whole("times").unwrap_or(1);
    let then = input.word("then").and_then(effort);
    let of_then = length("then_minutes", "then_meters", "");
    match (then, of_then) {
        (Some(effort), Some(length)) if times > 1 => steps.push(Step { effort, length }),
        (None, None) if !input.has("then_minutes") && !input.has("then_meters") => {}
        _ => {
            return no(
                "What comes between repeats needs `times`, `then`, and one of `then_minutes` or `then_meters`.",
            );
        }
    }
    Ok(Block { times, steps })
}

/// How long or how far, if one of them is there.
fn length(input: &Input) -> Result<Option<Length>, Refusal> {
    let time = input.number("minutes");
    let time = time.map(|it| Length::Seconds(seconds(it)));
    let far = input.number("km").map(|km| meters(km * 1000.0));
    let far = far.map(Length::Far);
    let far_miles = input.number("miles").map(|it| Length::Far(miles(it)));
    let mut lengths = [time, far, far_miles].into_iter().flatten();
    let first = lengths.next();
    if lengths.next().is_some() {
        return no(ONE_LENGTH);
    }
    Ok(first)
}

impl Workout {
    fn set_length(&mut self, length: Option<Length>) {
        (self.seconds, self.distance) = match length {
            Some(Length::Seconds(seconds)) => (Some(seconds), None),
            Some(Length::Far(distance)) => (None, Some(distance)),
            None => (None, None),
        };
    }
}

impl World {
    /// A workout of this kind from its fields, which have the same names in both tools. `old` is what it takes the
    /// place of. Another kind of run is as long as the one before if nobody says how long.
    fn workout(
        &self,
        kind: &'static str,
        input: &Input,
        steps: Vec<Block>,
        old: Option<&Workout>,
    ) -> Result<Workout, Refusal> {
        let is_short = input.is_on("short");
        let is_run = kind.starts_with("run");
        let mut workout = Workout::new(kind);
        let length = length(input)?;
        if input.has("session") && kind != "run_quality" {
            return no("Only a quality run has a `session`.");
        }
        if kind == "lift" {
            if length.is_some() || !steps.is_empty() {
                return no(
                    "A lift has no length and no steps. `lift_workout` says which one it is.",
                );
            }
            workout.is_short = is_short;
            workout.lift = self.lift(input)?;
            return Ok(workout);
        }
        if input.has("lift_workout") || is_short {
            return no("Only a lift has a `lift_workout` or a short version.");
        }
        if !steps.is_empty() && !is_run {
            return no("Only a run has `steps`.");
        }
        let old = old.filter(|old| is_run && old.kind.starts_with("run"));
        let old = old.filter(|_| length.is_none() && steps.is_empty());
        if length.is_some() != steps.is_empty() && old.is_none() {
            let one = "Say how long or how far with `minutes`, `km` or `miles`, or give a run its `steps`: one of \
                these, and not two.";
            return no(one);
        }
        let session = input.word("session").map(|word| word.replace(' ', "_"));
        workout.session = session.and_then(|session| one_of(plan::SESSIONS, &session));
        workout.set_length(length);
        workout.steps = steps;
        if let Some(old) = old {
            (workout.seconds, workout.distance) = (old.seconds, old.distance);
            workout.steps.clone_from(&old.steps);
        }
        // The rules would take it for easy running, also on the day after.
        if kind != "run_quality" && workout.steps.iter().any(Block::is_hard) {
            return no(HARD_PART);
        }
        Ok(workout)
    }

    /// Which of the person's lift workouts is meant, if the field is there.
    fn lift(&self, input: &Input) -> Result<Option<crate::open::Key>, Refusal> {
        let Some(name) = input.text("lift_workout") else {
            return Ok(None);
        };
        match self.routine.find(name) {
            Some(workout) => Ok(Some(workout.id.clone())),
            None => no("There is no such lift workout. `lift_workouts` has their names."),
        }
    }

    /// A day that can still be planned.
    fn is_open(&self, day: Day) -> Result<(), Refusal> {
        if day < self.today {
            return no("That day is over. A proposal is for today and later.");
        }
        if day.since(self.rest.start) >= WEEKS * 7 {
            return no("That is too far ahead: at most 16 weeks, with this one.");
        }
        Ok(())
    }

    /// Whether the app has one of this kind on that day that is lighter than usual. A new one in its place
    /// stays light, however it got there.
    fn is_light(&self, day: Day, kind: &str) -> bool {
        let standing = self.standing.0.get(&day);
        standing.is_some_and(|it| it.workouts.iter().any(|it| it.kind == kind && it.is_light))
    }

    /// One entry of `propose_week`.
    fn plan(&self, days: &mut Days, item: &Value) -> Result<(), Refusal> {
        let (input, steps) = read(WORKOUT, item)?;
        let (Some(day), Some(word)) = (input.day("day"), input.word("kind")) else {
            return no("Each entry has a `day` and a `kind`.");
        };
        self.is_open(day)?;
        let standing = self.standing.0.get(&day);
        if standing.is_some_and(|it| it.workouts.iter().any(|it| it.kind == "race")) {
            return no(RACE);
        }
        if standing.is_some_and(|it| it.is_done) {
            return no(DONE);
        }
        let is_new = !days.0.contains_key(&day);
        let planning = days.0.entry(day).or_default();
        let kind = kind(word);
        if kind == "rest" {
            let has_more = ["session", "minutes", "km", "miles", "lift_workout", "short"];
            if has_more.iter().any(|name| input.has(name)) || !steps.is_empty() {
                return no("A day off has nothing but its `day`.");
            }
            return if is_new { Ok(()) } else { no(REST_AND_MORE) };
        }
        if !is_new && planning.workouts.is_empty() {
            return no(REST_AND_MORE);
        }
        let mut workout = self.workout(kind, &input, steps, None)?;
        workout.is_light = self.is_light(day, kind);
        put(planning, workout)
    }
}

const REST_AND_MORE: &str = "That day is there twice, and one of them is a day off.";
const DONE: &str = "Something was done on that day already, so nothing is planned on it anymore.";
const RACE: &str =
    "There is a race on that day. It stays: the person changes a race in the Training app.";

/// Adds a workout to a day, if there is room.
fn put(planning: &mut Planning, workout: Workout) -> Result<(), Refusal> {
    if planning.is_done {
        return no(DONE);
    }
    has_room(planning, workout.kind)?;
    planning.workouts.push(workout);
    Ok(())
}

fn has_room(planning: &Planning, kind: &str) -> Result<(), Refusal> {
    if planning.workouts.len() >= ON_A_DAY {
        return no("A day has two workouts at most.");
    }
    if planning.workouts.iter().any(|it| it.kind == kind) {
        return no("There is a workout of that kind on that day already.");
    }
    Ok(())
}

// MARK: The last one

/// The last proposal, for as long as it counts.
pub(crate) struct Last {
    /// The days that aren't over.
    days: Days,
    version: String,
    says: Option<String>,
    answer: Option<Answered>,
}

/// What became of it.
struct Answered {
    was_used: bool,
    /// What the app said about each day, and the group that the reason is from.
    days: Vec<(Day, &'static str, Option<Group>)>,
}

/// What the app says about a day, as in docs/planning.md.
const RESULTS: &[&str] = &[
    "fits",
    "fits_but",
    "made_smaller",
    "not_possible",
    "changed_by_hand",
];

/// The ones with a reason that the app has.
const BY_THE_APP: &[&str] = &["fits_but", "made_smaller", "not_possible"];

impl Last {
    /// `None` if there is none, or if it is too old.
    pub fn read(records: &dyn Records, today: Day) -> Option<Last> {
        let one = |kind: &str, id: &str| {
            let mut saved = None;
            records.one(kind, id, &mut |row| {
                saved = serde_json::from_str::<Value>(row.body).ok();
            });
            saved
        };
        let saved = one(KIND, ID)?;
        let text = |name: &str| saved.get(name).and_then(Value::as_str);
        if today.since(Day::parse(text("made_on")?)?) >= WAITS_DAYS {
            return None;
        }
        let mut days = Days::read(saved.get("weeks")?)?;
        days.0.retain(|day, _| *day >= today);
        let answer = one(ANSWER_KIND, text("proposal_id")?);
        Some(Last {
            days,
            version: saved.get("made_from")?.get("version")?.as_str()?.into(),
            says: text("says").map(Into::into),
            answer: answer.map(|answer| Answered::new(&answer)),
        })
    }

    fn waits(&self) -> bool {
        self.answer.is_none() && !self.days.0.is_empty()
    }

    /// For `week`: whether it waits, or what became of it. Why the app changed a day is said only as far as the
    /// person shares it.
    pub fn say(&self, routine: &Routine, exercises: &Exercises, shared: Shared) -> Part {
        let mut part = Part::new();
        let Some(answer) = &self.answer else {
            if self.days.0.is_empty() {
                part.set(
                    "status",
                    "It waited until its last day was over. Nothing of it was used.",
                );
            } else {
                part.set("status", WAITS);
                let days = self.days.say(routine, exercises);
                part.some_of("days", "days_left_out", days, IN_A_WEEK);
            }
            return part;
        };
        if !answer.was_used {
            part.set(
                "status",
                "The person looked at it and said \"Not now\". Nothing of it was used.",
            );
            return part;
        }
        part.set(
            "status",
            "The person confirmed it, and can have taken it back since. Only `planned` says what the week has now.",
        );
        // Then a reason has nothing to do with what isn't shared.
        let is_all_open = Group::ON_THE_PAGE.iter().all(|group| shared.has(*group));
        let days = answer.days.iter().map(|(day, result, group)| {
            let mut part = Part::new();
            part.set("day", *day);
            let said = match *result {
                "fits" => "used as proposed",
                "fits_but" => "used as proposed, though it is more than the app advises",
                "made_smaller" => "the app made it smaller",
                "changed_by_hand" => "the person changed it",
                _ => "not possible, so it wasn't used",
            };
            part.set("result", said);
            let because = match group.filter(|group| shared.has(*group)) {
                Some(Group::SleepAndHeart) => Some("sleep or recovery"),
                Some(Group::PainAndIllness) => Some("a sore spot or illness"),
                Some(Group::WeightAndFood) => Some("weight or food"),
                // The same whether it was a closed group or none, or it would say that there is something.
                None => (!is_all_open && BY_THE_APP.contains(result)).then_some(LIMIT),
            };
            part.maybe("because_of", because);
            part
        });
        part.some_of("days", "days_left_out", days.collect(), IN_A_WEEK);
        part
    }
}

/// The most bytes that the days of a proposal take in the answer of `week`, which has its own days to say too.
const IN_A_WEEK: usize = 1800;

impl Answered {
    fn new(saved: &Value) -> Answered {
        let days = saved.get("days").and_then(Value::as_array);
        let days = days.into_iter().flatten().filter_map(|day| {
            let text = |name: &str| day.get(name).and_then(Value::as_str);
            let mut groups = Group::ALL.into_iter();
            let group = groups.find(|group| text("group") == Some(group.name()));
            Some((
                Day::parse(text("day")?)?,
                one_of(RESULTS, text("result")?)?,
                group,
            ))
        });
        Answered {
            was_used: saved.get("answer").is_some_and(|answer| answer == "used"),
            days: days.collect(),
        }
    }
}
