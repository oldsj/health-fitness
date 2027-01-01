//! Reads the examples. A field that nobody asked for fails the test, so nothing that Swift or a story
//! says is passed over without a word.
#![allow(dead_code, reason = "each test uses its own part")]
pub mod gate;
pub mod saved;
pub mod week;

use std::cell::RefCell;
use std::collections::{BTreeMap, BTreeSet};

use rules::pain::{BodyArea, PainSign, PainState, Tissue};
use rules::{Day, RideLimit};
use serde_json::{Map, Value};

pub struct Object<'a> {
    fields: &'a Map<String, Value>,
    left: RefCell<BTreeSet<&'a str>>,
}

impl<'a> Object<'a> {
    pub fn new(value: &'a Value) -> Object<'a> {
        let fields = value
            .as_object()
            .unwrap_or_else(|| panic!("not an object: {value}"));
        let left = RefCell::new(fields.keys().map(String::as_str).collect());
        Object { fields, left }
    }

    /// `None` when the field isn't there.
    pub fn maybe<T>(&self, name: &str, read: impl Fn(&'a Value) -> T) -> Option<T> {
        self.left.borrow_mut().remove(name);
        self.fields.get(name).filter(|it| !it.is_null()).map(read)
    }

    pub fn get<T>(&self, name: &str, read: impl Fn(&'a Value) -> T) -> T {
        let value = self.maybe(name, read);
        value.unwrap_or_else(|| panic!("no {name} in {:?}", self.fields.keys()))
    }

    /// What the rules here have no use for.
    pub fn skip(&self, names: &[&'a str]) {
        names.iter().for_each(|name| {
            self.left.borrow_mut().remove(name);
        });
    }
}

impl Drop for Object<'_> {
    fn drop(&mut self) {
        let left = self.left.borrow();
        assert!(
            std::thread::panicking() || left.is_empty(),
            "nobody read {left:?}"
        );
    }
}

pub fn text(value: &Value) -> String {
    value
        .as_str()
        .unwrap_or_else(|| panic!("not a text: {value}"))
        .into()
}

pub fn int(value: &Value) -> i64 {
    value
        .as_i64()
        .unwrap_or_else(|| panic!("not a whole number: {value}"))
}

pub fn number(value: &Value) -> f64 {
    value
        .as_f64()
        .unwrap_or_else(|| panic!("not a number: {value}"))
}

pub fn yes(value: &Value) -> bool {
    value
        .as_bool()
        .unwrap_or_else(|| panic!("not yes or no: {value}"))
}

pub fn day(value: &Value) -> Day {
    Day::parse(&text(value)).unwrap_or_else(|| panic!("not a date: {value}"))
}

pub fn list<T>(read: impl Fn(&Value) -> T) -> impl Fn(&Value) -> Vec<T> {
    move |value| value.as_array().unwrap().iter().map(&read).collect()
}

pub fn by_name<K: Ord, T>(
    key: impl Fn(&Value) -> K,
    read: impl Fn(&Value) -> T,
) -> impl Fn(&Value) -> BTreeMap<K, T> {
    move |value| {
        let fields = value.as_object().unwrap().iter();
        fields
            .map(|(name, value)| (key(&Value::from(name.as_str())), read(value)))
            .collect()
    }
}

/// One of the words that Swift saves for an enum.
pub fn word<T: Copy>(value: &Value, words: &[(&str, T)]) -> T {
    let word = value.as_str().unwrap_or_default();
    let found = words.iter().find(|(name, _)| *name == word);
    found.unwrap_or_else(|| panic!("unknown word: {value}")).1
}

pub fn area(value: &Value) -> BodyArea {
    let words = [
        ("foot", BodyArea::Foot),
        ("back_of_heel", BodyArea::BackOfHeel),
        ("ankle", BodyArea::Ankle),
        ("shin", BodyArea::Shin),
        ("calf", BodyArea::Calf),
        ("knee", BodyArea::Knee),
        ("front_of_thigh", BodyArea::FrontOfThigh),
        ("back_of_thigh", BodyArea::BackOfThigh),
        ("hip", BodyArea::Hip),
        ("groin", BodyArea::Groin),
        ("buttock", BodyArea::Buttock),
        ("lower_back", BodyArea::LowerBack),
        ("upper_back", BodyArea::UpperBack),
        ("shoulder", BodyArea::Shoulder),
        ("elbow", BodyArea::Elbow),
        ("wrist", BodyArea::Wrist),
    ];
    word(value, &words)
}

pub fn tissue(value: &Value) -> Tissue {
    let words = [
        ("tendon", Tissue::Tendon),
        ("joint", Tissue::Joint),
        ("muscle", Tissue::Muscle),
        ("bone_edge", Tissue::BoneEdge),
        ("bone_stress", Tissue::BoneStress),
    ];
    word(value, &words)
}

pub fn sign(value: &Value) -> PainSign {
    let words = [
        ("cant_bear_weight", PainSign::CantBearWeight),
        ("limp_walking", PainSign::LimpWalking),
        ("gave_way", PainSign::GaveWay),
        ("numbness", PainSign::Numbness),
        ("pop", PainSign::Pop),
        ("big_swelling", PainSign::BigSwelling),
        ("clot_signs", PainSign::ClotSigns),
        ("severe_pain", PainSign::SeverePain),
        ("one_spot_on_bone", PainSign::OneSpotOnBone),
        ("pain_at_rest", PainSign::PainAtRest),
        ("walking_hurts", PainSign::WalkingHurts),
        ("sharp_hop", PainSign::SharpHop),
        ("limp_running", PainSign::LimpRunning),
        ("swelling", PainSign::Swelling),
        ("dull_hop", PainSign::DullHop),
    ];
    word(value, &words)
}

pub fn state(value: &Value) -> PainState {
    let words = [
        ("resolved", PainState::Resolved),
        ("managed", PainState::Managed),
        ("watch", PainState::Watch),
        ("worse", PainState::Worse),
        ("stop", PainState::Stop),
    ];
    word(value, &words)
}

pub fn ride(value: &Value) -> RideLimit {
    let words = [
        ("planned", RideLimit::Planned),
        ("optional", RideLimit::Optional),
        ("none", RideLimit::None),
    ];
    word(value, &words)
}
