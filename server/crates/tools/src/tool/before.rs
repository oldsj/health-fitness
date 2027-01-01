//! What came before a set of runs or lifts, next to the usual.
use super::{
    lifts::{self, Times},
    nights::{MEASURES, Nights},
    runs,
};
use crate::{
    Asked, Tool, Wrong,
    answer::{Answer, Average, Cases, Part, Units},
    day::Day,
    exercises::Exercises,
    input::{FROM, Field, Period, TO, Takes},
    lifting,
    open::Group::{PainAndIllness, SleepAndHeart},
    training::{self, Done, Workouts},
};
use std::collections::{BTreeMap, BTreeSet};

pub(crate) const TOOL: Tool = Tool {
    name: "before",
    about: "What came before some runs or lifts, next to the usual: sleep, heart rate, distance in the 7 days before, \
        training the day before, and how the person felt. Use it for \"how did I sleep before my best runs?\", with \
        `sort` and, for runs of about the same length, `at_least`. `usual` is the average of the whole time asked \
        about. Say how many cases it rests on, and with `few_cases` draw no conclusion. Something that came before \
        isn't a cause.",
    kinds: &[
        "answer",
        "daily_metric",
        "day_feel",
        "exercise",
        "lift_event",
        "pick",
        "profile",
        "run_session",
        "workout",
    ],
    groups: &[SleepAndHeart, PainAndIllness],
    needs: None,
    takes: &[
        Field {
            name: "of",
            about: "runs or lifts.",
            takes: Takes::Word(&["runs", "lifts"]),
            is_needed: true,
        },
        Field {
            name: "sort",
            about: "Which ones to look at: newest (if left out), fastest or longest for runs, heaviest for an exercise.",
            takes: Takes::Word(&["newest", "fastest", "longest", "heaviest"]),
            is_needed: false,
        },
        runs::KIND,
        runs::AT_LEAST,
        lifts::EXERCISE,
        FROM,
        TO,
        Field {
            name: "count",
            about: "How many runs or lifts, from 1 to 10. 5 if left out.",
            takes: Takes::Whole(1, 10),
            is_needed: false,
        },
        Field {
            name: "nights",
            about: "How many nights before each one, from 1 to 7. 1 if left out.",
            takes: Takes::Whole(1, 7),
            is_needed: false,
        },
    ],
    tell,
};

/// With fewer than this it is chance.
const FEW: usize = 5;
/// A usual look back.
const TIME: i64 = 182;

/// One run or lift to look at.
struct Case {
    day: Day,
    said: Part,
}

fn tell(asked: &Asked<'_>) -> Result<Answer, Wrong> {
    let (input, reader) = (&asked.input, &asked.reader);
    let period = Period::read(input, asked.today, TIME)?;
    let units = Units::read(reader);
    let count = input.whole("count").unwrap_or(5) as usize;
    let nights_before = input.whole("nights").unwrap_or(1);
    let sort = input.word("sort").unwrap_or("newest");
    let are_runs = input.word("of") == Some("runs");

    let lifts = lifting::lifts(reader);
    let mut head = Part::new();
    let cases = if are_runs {
        if sort == "heaviest" || input.text("exercise").is_some() {
            return Err(Wrong("`heaviest` and `exercise` are for lifts."));
        }
        let mut chosen = runs::choose(asked, period, sort, units);
        head.count("not_compared", chosen.not_compared);
        chosen.runs.truncate(count);
        training::name_runs(reader, chosen.runs.iter_mut());
        let cases = chosen.runs.iter().map(|run| Case {
            day: run.day,
            said: runs::said(run, units),
        });
        cases.collect()
    } else {
        if input.word("kind").is_some() || input.number("at_least").is_some() {
            return Err(Wrong("`kind` and `at_least` are for runs."));
        }
        if sort == "fastest" || sort == "longest" {
            return Err(Wrong("`fastest` and `longest` are for runs."));
        }
        let exercises = Exercises::read(reader);
        match lifts::named(input, &exercises) {
            Err(answer) => return Ok(answer),
            Ok(None) if sort == "heaviest" => {
                return Err(Wrong("`heaviest` needs an `exercise`."));
            }
            Ok(None) => {
                let days = lifts.iter().rev().map(|lift| lift.day);
                let mut days: Vec<_> = days.filter(|day| period.has(*day)).collect();
                days.dedup();
                let cases = days.into_iter().take(count).map(|day| {
                    let mut said = Part::new();
                    said.set("day", day);
                    Case { day, said }
                });
                cases.collect()
            }
            Ok(Some((id, label))) => {
                head.set("exercise", label);
                let times = Times::of(&lifts, &id, |day| period.has(day));
                let mut by_day: BTreeMap<Day, Vec<_>> = BTreeMap::new();
                for mark in times.marks() {
                    by_day.entry(mark.day).or_default().push(mark);
                }
                let mut best: Vec<_> = by_day.values().filter_map(lifts::best).collect();
                best.reverse();
                if sort == "heaviest" {
                    best.sort_by(|a, b| b.order(a));
                }
                let cases = best.iter().take(count).map(|mark| Case {
                    day: mark.day,
                    said: mark.said(),
                });
                cases.collect()
            }
        }
    };
    let cases: Vec<Case> = cases;

    head.period(period).set("sort", sort);
    head.set(
        "based_on",
        Cases {
            count: cases.len(),
            one: if are_runs { "run" } else { "lift" },
            more: if are_runs { "runs" } else { "lifts" },
        },
    );
    if cases.len() < FEW {
        head.set("few_cases", true);
    }
    if cases.is_empty() {
        return Ok(Answer::new(head));
    }

    // Sleep and heart rate. A night has the day of waking up, so the night before a run has the day of the run.
    let nights = asked.shares_sleep().then(|| Nights::read(reader));
    let of_case = |day: Day| (0..nights_before).map(move |back| day.plus(-back));
    if let Some(nights) = &nights {
        let before: BTreeSet<_> = cases.iter().flat_map(|case| of_case(case.day)).collect();
        for measure in MEASURES {
            let average = nights.average(before.iter().copied(), measure);
            let usual = nights.average(period.days(), measure);
            if usual.known > 0 || average.known > 0 || measure.1 == "hours_asleep" {
                head.set(measure.1, compared(average, usual, "nights"));
            }
        }
    }

    // Training.
    let all = Workouts::read(reader).all(reader, &lifts);
    let load = Load::new(&all);
    let before = Average::of(cases.iter().map(|case| load.week_before(case.day)));
    let known = || period.days().filter(|day| load.knows(*day));
    let usual = Average::of(known().map(|day| load.week_before(day)));
    let name = units.name("km_in_7_days_before", "mi_in_7_days_before");
    let distance = |average: Average| average.map(|km| units.distance(km));
    head.set(name, compared(distance(before), distance(usual), "days"));
    let share = |yes: Option<bool>| yes.map(|yes| if yes { 100.0 } else { 0.0 });
    let before = Average::of(
        cases
            .iter()
            .map(|case| share(load.trained_before(case.day))),
    );
    let usual = Average::of(known().map(|day| share(load.trained_before(day))));
    head.set(
        "percent_that_trained_the_day_before",
        compared(before, usual, "days"),
    );

    let feels = reader.all("day_feel").into_iter().filter_map(|found| {
        Some((
            found.body.day("day")?,
            found.body.at("feel")?.word("value")?,
        ))
    });
    let feels: BTreeMap<_, _> = feels.collect();
    let felt = |word| {
        cases
            .iter()
            .filter(|case| feels.get(&case.day) == Some(&word))
            .count()
    };
    // Without the group there is nothing to count, also not how often nobody said anything.
    if asked.shares_feelings() {
        let mut said = Part::new();
        let known = [
            ("fine", felt("fine")),
            ("tired", felt("tired")),
            ("ill", felt("ill")),
        ];
        for (word, times) in known {
            said.count(word, times);
        }
        said.count(
            "not_known",
            cases.len() - known.iter().map(|(_, times)| times).sum::<usize>(),
        );
        head.set("felt_that_day", said);
    }

    let rows = cases.into_iter().map(|case| {
        let Case { day, said: mut row } = case;
        if let Some(nights) = &nights {
            let night = nights.over(of_case(day));
            if night.is_empty() {
                row.set("nights_before", "missing");
            } else {
                row.set("nights_before", night);
            }
        }
        row.maybe(name, load.week_before(day).map(|km| units.distance(km)));
        row.maybe("trained_the_day_before", load.trained_before(day));
        row.maybe("felt", feels.get(&day).copied());
        row
    });
    let rows = rows.collect();
    Ok(Answer::new(head).list("list", rows, count))
}

/// An average before the chosen ones and the usual one, each with what it rests on.
fn compared(before: Average, usual: Average, of: &'static str) -> Part {
    let mut part = Part::new();
    part.maybe("before", before.value())
        .maybe("usual", usual.value());
    part.set(of, before.known).count("missing", before.missing);
    part.set("usual_rests_on", usual.known);
    if before.known < FEW {
        part.set("few_cases", true);
    }
    part
}

/// Training before a day.
struct Load<'a> {
    all: &'a [Done],
    /// The days of the first and the last workout that was recorded. Between them, a day without one was a day
    /// off. Outside them nobody knows.
    known: Option<(Day, Day)>,
}

impl<'a> Load<'a> {
    fn new(all: &'a [Done]) -> Load<'a> {
        let mut days = all
            .iter()
            .filter(|done| done.is_recorded)
            .map(|done| done.day);
        let first = days.next();
        let known = first.map(|first| (first, days.next_back().unwrap_or(first)));
        Load { all, known }
    }

    /// Whether the training up to the day before it is known.
    fn knows(&self, day: Day) -> bool {
        let before = day.plus(-1);
        self.known
            .is_some_and(|(first, last)| (first..=last).contains(&before))
    }

    fn trained_before(&self, day: Day) -> Option<bool> {
        let before = day.plus(-1);
        let trained = || {
            self.all
                .iter()
                .any(|done| done.day == before && done.what != "walk")
        };
        self.knows(day).then(trained)
    }

    /// The km of the runs in the 7 days before it. `None` if one of them has no distance.
    fn week_before(&self, day: Day) -> Option<f64> {
        let (first, _) = self.known.filter(|_| self.knows(day))?;
        let week = day.plus(-7)..day;
        if week.start < first {
            return None;
        }
        let runs = self
            .all
            .iter()
            .filter(|done| done.what == "run" && week.contains(&done.day));
        runs.map(|run| run.km).sum()
    }
}
