# Vectors

Invented cases, as JSON, that the Swift tests and the server's tests both read. This is the only folder that may hold a `.csv`, a route or another export, and those are invented too.

Never make a case from someone's real training, injury or goal, even with the numbers changed.

## pain.json

The pain examples P1 to P30 of [recommendation.md](../docs/recommendation.md#pain-states), one story for each sore spot. `PainStory` in `packages/Core/Sources/Vectors` reads the file, for the tests and for the invented mode of the apps.

Days are numbers counted from the day the spot was opened, which is day 0, so a story can start on any date. A field that is left out was not said or not checked. Names of areas, signs, tissues and states are the ones in `packages/Core/Sources/Core/Pain/PainTypes.swift`.

| Field | Holds |
| --- | --- |
| `id`, `title` | The example. `P3a` and `P3b` are the two halves of P3 |
| `issue` | `area`; `answer` to the tissue question (`yes`, `no`, `fleshy`, or left out for not sure); `signs` at opening; `strained_days_ago` |
| `issue.had` | Only if they already had it: for how many `days`, `trend`, usual pain `during` and by `morning`, and `session_days`, the days with a run (or a lift, for an arm) last week and the week before. `lift_days` is the same for lifts, for a spot in the back, hips or legs |
| `issue.before` | Running just before: `usual_week_km`, `has_run_in_90_days`, `two_week_average_km`, `longest_km` |
| `check_ins` | One in the morning of `day`: pain `during` yesterday's `session` (`run` unless it says `lift` or `ride`), pain this `morning`, and `signs`. With `every` and `until` it repeats every so many days, through `until` |
| `visits` | At noon of `day`: `result` (`ok`, or `no_running` with or without `until_day` and `riding_ok`), `pain` that day, `max_pain` and `longest_run_km` they allowed, `no_speed`, `tissue` they named, and the `signs` they looked at |
| `expect` | What must be true on `day`, from what is known by then: `state`, and where it matters `needs_check_in`, `speed` allowed, weekly `growth` allowed, `max_run_km`, `max_week_km`, `ride` (`planned`, `optional`, `none`), and how many times it has said "worth having someone look at it" (`suggestions`) |

`format` goes up when a change would break a reader.

## days.json

The day examples 1 to 24 of [recommendation.md](../docs/recommendation.md#days): what is known one morning, and the pick and week it must give. `DayStory` in `packages/Core/Sources/Vectors` reads the file. To see the picks, all or by ID:

```
cd packages/Core
swift run pick ../../vectors/days.json 2 13a
```

| Field | Holds |
| --- | --- |
| `id`, `title`, `today` | The example and its date. `8a` to `8c` are versions of example 8 |
| `settings` | `mix` (the Running mix if left out), `free` weekdays, the ones with room for `two`, `unit`. Weekdays count from 1, Monday |
| `goal` | What a race or a wish asks of this week: `intent` (`finish` or `target`), `week_km`, `long_km` |
| `race` | Instead of `goal`: `km`, `weeks` (it is on the Sunday of the last of them, this week included), `target_seconds` if it isn't just to finish, `set_days_ago`, `risk_accepted`. The week follows from it |
| `history` | How many `weeks` like `week` came before this one, and single sessions on top in `also`. The rest of the 90 days had nothing. `known_days` is for a new watch: the days before today that anything is known of. `stated_longest_km` is what the user said |
| A session | `kind`, `weekday` or `days_ago`, `km` or `minutes`. A run with 0 `km` was saved without a distance. A second run on a day is hours after the first. A run or a walk can have an `effort`, and be `unplanned`: a run that nobody named, or a walk that the week didn't have. Lifts come from another app, with the legs question unanswered |
| `plan` | The week as the app had saved it, Monday to Sunday |
| `so_far` | This week's finished sessions |
| `others` | Workouts of [other sports](../docs/recommendation.md#other-sports), by `days_ago`, with `minutes` and `effort`. Without `effort`, nobody rated it |
| `night`, `feel` | Last night against the usual, and the answer this morning. `hours_before` are the nights before it, the latest first. Without `usual_hours` the usual sleep isn't known yet, so sleep is no part of the score |
| `spots` | Open sore spots: how many days ago each was opened, and a story as in `pain.json` |
| `new_sore_spot` | A sore spot was reported this morning and isn't described yet |
| `emergency` | An emergency sign `days_ago`, and a doctor's OK `cleared_days_ago`, or one for easy training only, `easy_only_days_ago`. Without either there was none |
| `sick` | Sick from `days_ago` on, and the day that it had passed, `passed_days_ago` |
| `choice` | What the user picked by hand |
| `expect` | What must come out: `pick`, and where it matters `km`, `minutes`, `light`, `reason`, `rule`, `score`, and the `verdict` of a race. `week` is Monday to Sunday, done or planned, with two on a day joined by `+`. `week_minutes` is by weekday. `change_today` is all of Change today in its order: the swaps, the user's `own`, then everything else, with `km`, `light`, the `rule` of its line, and `most_km` for a run without a plan that says one. `left_out` has the kinds that are missing, by the rule that says why. `safety` has the lines about what to watch for |

## weeks.json

The same week at [each level](../docs/recommendation.md#one-week-at-each-level), morning by morning, as the app goes through it: a pick, then what was done, then the next day. `WeekStory` in `packages/Core/Sources/Vectors` reads the file.

| Field | Holds |
| --- | --- |
| `start`, `rest_days`, `rest_activity` | The Monday, the usual rest days (1 is Monday) and what the user likes to do on a day off. The mix is the Running mix |
| `history` | The `weeks` before, each like `week`, and in the last of them `also`. A lift has its work `sets`, and `leg_sets` for the hard ones for the legs. `usual_load` is what the last three of these weeks come to on average |
| `scores` | The recovery score of each morning, the same for every week |
| `weeks` | `level`, what the user has `liked` and `only_needed`, seven `days`, and the `load` of all that was done |
| A day | The `pick`; `light` or the `sets` of a lift; the `offer` on top, if there is one; the `reason` where it matters; and what was `done` |

## picks.json

What the app saves as the `output` of a pick, for examples 2, 4, 5, 6, 9, 10, 12a, 13c, 18a and 18c of `days.json`: `DayStory.inputs().decide()` as `JSONEncoder` writes it, with sorted keys. `own` is example 16b after the user chose the first of `yourOwn`, a run without a plan after a match. `missed` is `Diary.pick()` in `MissedDaysTests.swift`: a usual rest day after a Saturday that was missed, with "Keep my days". `level` is Sunday of the first week in `weeks.json`, and `needed` Tuesday of the last one. The server's tests read it, to see that every field was looked at before anything of it can go into an answer ([questions.md](../docs/questions.md)). If `Recommendation` changes, encode the same examples again.

## questions.json

For the server's tests of the [questions](../docs/questions.md): `asked` and `refused` have a tool and what it is sent. The others are single records, by the test that needs them.

## records.json

Records that fit their schema, for the tests of `packages/Store` and of the server, so that both refuse and merge the same.

| List | Each case holds |
| --- | --- |
| `refused` | A `record` that breaks a rule its schema can't express, and `at`, the place that the server names |
| `merged` | Two versions of one record, `a` and `b`, and what they become in either order: `merged` |
| `added` | A `saved` record of a kind that is only added, the `other` version that comes in, and which one `stays` |

## two-starts.json

Lifts that were started on the phone and the watch, which hadn't heard of each other: their records, and the day, the times and the work sets of each. The app and the server's tools both read them, and come to [the same lift](../docs/architecture.md#one-lift-with-two-starts). They are made by chance. `NEW_FIXTURES=1 swift test --package-path apple/AppLogic --filter makeLiftsWithTwoStarts` writes them again, for a change that is meant to read a lift in another way.

## proposal.json

The body of one `proposal`, for the tests of `packages/Store`: a lift that moves to another day and stays light, a hard run with its steps, a day off, and what it was made from.

## stronglifts.csv

A file as StrongLifts might export it, with everything that can go wrong in one: six sets, an exercise that is there twice, a time that is only a word, a row with a comma too many, a date that doesn't exist and one to come, reps as a word, a bench press without a weight, a set of 0 reps, a row without sets, and a column that nobody knows. [learnings.md](../docs/learnings.md#stronglifts-history) says what must come of each.

## store/

`store/` has a pair for each version of the phone's database: the database as SQL, and the export the app must read from it. Never change a pair whose version has shipped. `NEW_FIXTURES=1 make store` adds the pair for a new version.
