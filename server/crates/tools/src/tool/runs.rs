//! Runs of a time, or the fastest or longest of them.
use crate::{
    Asked, Tool, Wrong,
    answer::{Answer, Part, Time, Units},
    input::{FROM, Field, Period, TO, Takes},
    open::Group::{PainAndIllness, SleepAndHeart},
    training::{self, Run, Workouts},
};

pub(crate) const TOOL: Tool = Tool {
    name: "runs",
    about: "Runs in a time: day, distance, time, average pace, kind and effort. `fastest` goes by the average pace of the \
        whole run without its pauses, so compare runs of about the same length with `at_least`. It isn't a record: the \
        app's best times over a distance aren't here. What isn't known about a run is left out.",
    kinds: RUN_KINDS,
    groups: &[SleepAndHeart, PainAndIllness],
    needs: None,
    takes: &[
        FROM,
        TO,
        SORT,
        KIND,
        AT_LEAST,
        Field {
            name: "count",
            about: "How many runs to list, from 1 to 30. 10 if left out.",
            takes: Takes::Whole(1, 30),
            is_needed: false,
        },
    ],
    tell,
};

pub(crate) const RUN_KINDS: &[&str] = &["answer", "pick", "profile", "run_session", "workout"];

const SORT: Field = Field {
    name: "sort",
    about: "newest, fastest or longest first. newest if left out.",
    takes: Takes::Word(&["newest", "fastest", "longest"]),
    is_needed: false,
};
pub(crate) const KIND: Field = Field {
    name: "kind",
    about: "Only this kind of run: easy, quality, long or race. A run whose kind isn't known is then left out.",
    takes: Takes::Word(&["easy", "quality", "long", "race"]),
    is_needed: false,
};
pub(crate) const AT_LEAST: Field = Field {
    name: "at_least",
    about: "Only runs of at least this distance, in the unit that the person uses.",
    takes: Takes::Number(1000.0),
    is_needed: false,
};

/// Seconds a km. Anything faster is an error of the watch, as in docs/records.md.
const FASTEST: f64 = 130.0;

/// The runs that a question is about, in the order it asks for.
pub(super) struct Chosen {
    pub runs: Vec<Run>,
    /// For `fastest`: on a treadmill, without a distance, or faster than anybody runs.
    pub not_compared: usize,
}

pub(super) fn choose(asked: &Asked<'_>, period: Period, sort: &str, units: Units) -> Chosen {
    let reader = &asked.reader;
    let mut runs = Workouts::read(reader).runs(reader);
    runs.retain(|run| period.has(run.day));
    let kind = asked.input.word("kind");
    // Each kind costs opening a pick, so before that only when it matters.
    if kind.is_some() {
        training::name_runs(reader, runs.iter_mut());
        runs.retain(|run| run.kind == kind);
    }
    if let Some(least) = asked.input.number("at_least") {
        runs.retain(|run| run.km.is_some_and(|km| km >= units.km(least) - 0.005));
    }
    runs.reverse();
    let all = runs.len();
    match sort {
        "fastest" => {
            runs.retain(|run| {
                run.is_indoor != Some(true) && pace(run).is_some_and(|pace| pace >= FASTEST)
            });
            runs.sort_by(|a, b| {
                pace(a)
                    .unwrap_or(f64::MAX)
                    .total_cmp(&pace(b).unwrap_or(f64::MAX))
            });
        }
        "longest" => {
            runs.retain(|run| run.km.is_some());
            runs.sort_by(|a, b| b.km.unwrap_or(0.0).total_cmp(&a.km.unwrap_or(0.0)));
        }
        _ => {}
    }
    Chosen {
        not_compared: all - runs.len(),
        runs,
    }
}

/// Seconds a km.
fn pace(run: &Run) -> Option<f64> {
    let km = run.km.filter(|km| *km > 0.0)?;
    Some(run.seconds / km)
}

pub(super) fn said(run: &Run, units: Units) -> Part {
    let mut part = Part::new();
    part.set("day", run.day);
    units.put(&mut part, run.km);
    let seconds = run.seconds;
    part.set("time", Time { seconds });
    units.put_pace(&mut part, seconds, run.km);
    part.maybe("kind", run.kind)
        .maybe("effort_of_10", run.effort);
    part.maybe("average_heart_rate", run.heart_rate.map(f64::round));
    part.maybe("on_a_treadmill", run.is_indoor.filter(|indoor| *indoor));
    part.maybe("ended", run.ended);
    part
}

fn tell(asked: &Asked<'_>) -> Result<Answer, Wrong> {
    let period = Period::read(&asked.input, asked.today, 28)?;
    let units = Units::read(&asked.reader);
    let sort = asked.input.word("sort").unwrap_or("newest");
    let count = asked.input.whole("count").unwrap_or(10) as usize;
    let mut chosen = choose(asked, period, sort, units);

    let mut head = Part::new();
    head.period(period).set("sort", sort);
    let runs = &chosen.runs;
    head.set("runs", runs.len() + chosen.not_compared);
    head.count("not_compared", chosen.not_compared);
    let km = runs.iter().filter_map(|run| run.km);
    let km = Some(km.sum::<f64>()).filter(|km| *km > 0.0);
    let total = km.map(|km| units.distance(km));
    head.maybe(units.name("total_km", "total_mi"), total);
    let without = runs.iter().filter(|run| run.km.is_none()).count();
    head.count("without_a_distance", without);

    training::name_runs(&asked.reader, chosen.runs.iter_mut().take(count));
    let list = chosen.runs.iter().map(|run| said(run, units)).collect();
    Ok(Answer::new(head).list("list", list, count))
}
