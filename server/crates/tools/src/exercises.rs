//! What an exercise is called in an answer. The person can rename any exercise and make their own, so a name in a
//! record is something they typed. An answer has our own name for the exercises that come with the app, by their
//! fixed IDs, and "own exercise 2" for the others, with what it is like.
use crate::{
    answer::{Part, Said},
    lifting::About,
    open::{Key, Typed},
    read::{Found, Reader},
};

/// The numbers and names in `Exercises.swift` in apple/AppLogic. A number never changes there.
const KNOWN: &[(u32, &str)] = &[
    (1, "Squat"),
    (2, "Front squat"),
    (3, "Deadlift"),
    (4, "Romanian deadlift"),
    (5, "Hip thrust"),
    (6, "Goblet squat"),
    (7, "Split squat"),
    (8, "Lunge"),
    (9, "Dumbbell Romanian deadlift"),
    (10, "Leg press"),
    (11, "Leg extension"),
    (12, "Leg curl"),
    (13, "Calf raise"),
    (20, "Bench press"),
    (21, "Incline bench press"),
    (22, "Overhead press"),
    (23, "Dumbbell bench press"),
    (24, "Dumbbell shoulder press"),
    (25, "Chest press machine"),
    (26, "Dip"),
    (27, "Lateral raise"),
    (28, "Triceps pushdown"),
    (29, "Push-up"),
    (40, "Barbell row"),
    (41, "Dumbbell row"),
    (42, "Pull-up"),
    (43, "Chin-up"),
    (44, "Lat pulldown"),
    (45, "Seated row"),
    (46, "Biceps curl"),
    (47, "Face pull"),
    (48, "Barbell curl"),
    (60, "Plank"),
    (61, "Hanging knee raise"),
    (62, "Back extension"),
];

#[derive(Clone, Copy, PartialEq, Eq, PartialOrd, Ord)]
pub(crate) enum Label {
    Known(&'static str),
    /// One that the person made, by its place among them.
    Own(usize),
    Deleted,
}

impl Label {
    pub fn text(self) -> String {
        match self {
            Label::Known(name) => name.into(),
            Label::Own(number) => format!("own exercise {number}"),
            Label::Deleted => "a deleted exercise".into(),
        }
    }
}

impl From<Label> for Said {
    fn from(label: Label) -> Said {
        match label {
            Label::Known(name) => name.into(),
            Label::Own(number) => Said::numbered("own exercise", number),
            Label::Deleted => "a deleted exercise".into(),
        }
    }
}

pub(crate) struct Exercises {
    all: Vec<(Key, Label, Option<Typed>)>,
    /// The person doesn't want to be offered these anymore.
    archived: Vec<Key>,
}

/// What the person means by a name.
pub(crate) enum Meant {
    One(Key),
    OneOf(Vec<Label>),
    /// None of these.
    Nothing(Vec<Label>),
}

fn known_id(number: u32) -> String {
    format!("11f7ca7a-0000-4000-8000-{number:012}")
}

fn known(id: &Key) -> Option<&'static str> {
    let mut known = KNOWN.iter();
    let found = known.find(|(number, _)| id.is(&known_id(*number)));
    found.map(|(_, name)| *name)
}

impl Exercises {
    pub fn read(reader: &Reader<'_>) -> Exercises {
        let mut saved = reader.all("exercise");
        saved.sort_by(|a, b| a.id.cmp(&b.id));
        let is_archived = |found: &&Found| found.body.flag("archived") == Some(true);
        let archived = saved.iter().filter(is_archived);
        let archived = archived.map(|found| found.id.clone()).collect();
        let mut own = 0;
        let mut taken: Vec<_> = saved.iter().filter_map(|found| known(&found.id)).collect();
        let exercises = saved.into_iter().map(|found| {
            let typed = found.body.typed("name").cloned();
            // Someone's own "Squat" is called that too, unless there is one already.
            let same = KNOWN.iter().map(|(_, name)| *name).find(|name| {
                typed.as_ref().is_some_and(|typed| typed.is(name)) && !taken.contains(name)
            });
            let label = if let Some(name) = known(&found.id) {
                Label::Known(name)
            } else if let Some(name) = same {
                taken.push(name);
                Label::Known(name)
            } else {
                own += 1;
                Label::Own(own)
            };
            (found.id, label, typed)
        });
        Exercises {
            all: exercises.collect(),
            archived,
        }
    }

    /// Also those that the app knows and the person hasn't used yet.
    pub fn with_known(reader: &Reader<'_>) -> Exercises {
        let mut exercises = Exercises::read(reader);
        for (number, name) in KNOWN {
            let label = Label::Known(name);
            if !exercises.all.iter().any(|(_, taken, _)| *taken == label) {
                exercises
                    .all
                    .push((Key::saved(&known_id(*number)), label, None));
            }
        }
        exercises
    }

    /// The ones that can be offered.
    pub fn offered(&self) -> impl Iterator<Item = (&Key, Label)> {
        let all = self.all.iter().map(|(id, label, _)| (id, *label));
        all.filter(|(id, _)| self.can_be_offered(id))
    }

    pub fn can_be_offered(&self, exercise: &Key) -> bool {
        !self.archived.contains(exercise)
    }

    pub fn label(&self, exercise: &Key) -> Label {
        let mut saved = self.all.iter();
        let saved = saved
            .find(|(id, ..)| id == exercise)
            .map(|(_, label, _)| *label);
        saved
            .or(known(exercise).map(Label::Known))
            .unwrap_or(Label::Deleted)
    }

    pub fn find(&self, name: &str) -> Meant {
        let name = name.to_lowercase();
        let named = |fits: &dyn Fn(&str) -> bool| -> Vec<_> {
            let all = self.all.iter();
            all.filter(|(_, label, _)| fits(&label.text().to_lowercase()))
                .collect()
        };
        let mut found = named(&|label| label == name);
        if found.is_empty() {
            // A typed name counts only as a whole, so that nobody can feel their way to one.
            let is_typed =
                |typed: &Option<Typed>| typed.as_ref().is_some_and(|typed| typed.is(&name));
            found = self
                .all
                .iter()
                .filter(|(.., typed)| is_typed(typed))
                .collect();
        }
        if found.is_empty() {
            found = named(&|label| label.contains(&name));
        }
        if found.is_empty() {
            // "Squats" and "back squat" mean the squat. Of two that fit, the longer one says more.
            found = named(&|label| name.contains(label));
            found.sort_by_key(|(_, label, _)| std::cmp::Reverse(label.text().len()));
            found.truncate(1);
        }
        match found.as_slice() {
            [] => Meant::Nothing(self.all.iter().map(|(_, label, _)| *label).collect()),
            [(id, ..)] => Meant::One(id.clone()),
            several => Meant::OneOf(several.iter().map(|(_, label, _)| *label).collect()),
        }
    }
}

/// What it is, for one that we have no name for.
pub(crate) fn describe(part: &mut Part, label: Label, about: &About) {
    part.set("exercise", label)
        .maybe("equipment", about.equipment);
    if !matches!(label, Label::Known(_)) && !about.muscles.is_empty() {
        part.set("muscles", about.muscles.clone());
    }
}
