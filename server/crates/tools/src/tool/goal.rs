//! The race that the person trains for.
use crate::{
    Asked, LIMIT, Tool, Wrong,
    answer::{Answer, Part, Time, Units},
    input::Period,
    open::Group::PainAndIllness,
    picks::Picks,
};

pub(crate) const TOOL: Tool = Tool {
    name: "goal",
    about: "The race the person trains for: distance, day, target time, and what the app last said about it. The verdict \
        is the app's own, from the day in `as_of`. Report it and don't work out another. There may be no race, which \
        is fine.",
    kinds: &["goal", "pick", "pick_start", "profile"],
    groups: &[PainAndIllness],
    needs: None,
    takes: &[],
    tell,
};

/// How far back what the app said still counts. After that it says itself that it is too old.
const DAYS: i64 = 7;

fn tell(asked: &Asked<'_>) -> Result<Answer, Wrong> {
    let reader = &asked.reader;
    let units = Units::read(reader);
    let mut head = Part::new();
    let goals = reader.all("goal");
    let active = goals
        .iter()
        .filter(|goal| goal.body.word("state") == Some("active"));
    let Some(goal) = active.max_by(|a, b| a.made.cmp(&b.made)) else {
        head.set("race", "none is set");
        return Ok(Answer::new(head));
    };
    let goal = &goal.body;
    let (km, day) = (goal.number("km"), goal.day("race_day"));
    head.maybe("race", km.and_then(name));
    units.put(&mut head, km);
    head.maybe("day", day);
    let left = day.map(|day| day.since(asked.today));
    head.maybe("days_left", left.filter(|left| *left >= 0));
    match goal.number("target_seconds") {
        Some(seconds) => head.set("target_time", Time { seconds }),
        None => head.set("target_time", "none, just to finish"),
    };
    head.maybe("set_on", goal.day("set_on"));

    let picks = Picks::read(
        reader,
        Period {
            from: asked.today.plus(-DAYS),
            to: asked.today,
        },
    );
    let latest = picks.latest(asked.today);
    let said = latest.and_then(|pick| Some((pick.day, pick.at("goal")?)));
    // Only if that was about this race.
    let said = said.filter(|(_, said)| said.day("day") == day && said.number("km") == km);
    if let Some((as_of, said)) = said {
        let mut app = Part::new();
        app.set("as_of", as_of);
        app.maybe("verdict", said.word("verdict").map(verdict));
        app.maybe(
            "best_effort",
            said.flag("isBestEffort")
                .filter(|is_best_effort| *is_best_effort),
        );
        app.maybe("this_week_is_for", said.word("phase"));
        if said.word("verdict").is_none() {
            app.set("limit", LIMIT);
        }
        head.set("the_app_said", app);
    }
    Ok(Answer::new(head))
}

fn verdict(word: &'static str) -> &'static str {
    match word {
        "on_track" => "on track",
        "too_tight" => "too tight",
        "on_hold" => "on hold because of a sore spot",
        other => other,
    }
}

fn name(km: f64) -> Option<&'static str> {
    let names = [
        (5.0, "5K"),
        (10.0, "10K"),
        (21.0975, "half marathon"),
        (42.195, "marathon"),
    ];
    let mut names = names.into_iter();
    names
        .find(|(of, _)| (of - km).abs() < 0.05)
        .map(|(_, name)| name)
}
