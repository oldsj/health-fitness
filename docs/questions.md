# Questions

"How did I sleep before my best runs?" "What's left this week?" "Why am I resting today?" Claude can only answer that if it can look things up. `server/crates/tools` is the one table of what it can look up, for Claude inside the app and for an MCP server.

**Nothing calls it yet.** There is no route, no MCP server and no Claude in the app, so no answer leaves the server. Before one does, [SECURITY.md](SECURITY.md) has to say who gets it and how the person agreed.

## Rules decide, tools report

- The picks are made on the devices. A tool says what was picked and why, from what the app saved. It never works out a pick, a limit or the state of a sore spot, and it never suggests one.
- A tool can't write. It gets a way to read one person's records and gives back an answer.
- **Unknown is not zero.** A missing night, distance or check-in is left out of an average and counted as missing. An average says how many nights or days it rests on. With fewer than five, `before` says `few_cases`.
- An answer is JSON of at most 6 KB, about at most a year. What was cut from a list is counted in `left_out`. A unit is in the name of its field, distances are in the unit of the person's profile, and weights are as they were entered.

## The tools

| Tool | What it answers |
| --- | --- |
| `today` | What the app picked for a day, why, and what was done |
| `week` | Each day of a week: planned, moved, done, and what is left |
| `runs` | The runs of a time, or the fastest or longest: distance, time, pace, kind, effort |
| `lifts` | One exercise or all: the first time, the latest, the heaviest, and how often |
| `nights` | Hours asleep, sleeping heart rate and heart rate variability, with each night for up to 14 days |
| `before` | What came before some runs or lifts, next to the usual: nights, distance, training the day before, how they felt |
| `sore_spots` | Where, since when, the last check-ins and visits, and the state the app last gave it |
| `goal` | The race, its day and target, and what the app last said about it |

What they can't answer yet:

- **A best time over a distance.** `fastest` is the average pace of a whole run. The bests of [records.md](records.md) aren't in a record.
- **The kind of some runs.** It comes from Health's copy of the run, from "that was a race", or from the pick it was started from. Otherwise it is left out. The app also guesses from the plan, which a tool doesn't.
- **Lifts from other apps** have no sets. They are counted as `other_lifts_without_sets`. In our own, what was skipped, dropped or noted isn't said, and only finished lifts count.
- **The next weight,** which only the app works out.

## What the person shares

Each group has a switch, and all are off unless the caller turns them on:

| Group | What is in it |
| --- | --- |
| `sleep_and_heart` | Nights, heart rates, the recovery score, and reasons that come from them |
| `pain_and_illness` | Sore spots, check-ins, visits, being ill, warning signs, and reasons that come from them |
| `weight_and_food` | Nothing. Weight, food and the daily log [never reach the server](food-and-weight.md#privacy), and assistants never get them. The name is kept so that nobody uses it for something else |

An answer names the closed groups it would have used in `not_shared`. If a closed group had a part in a pick, `today` and `goal` say only that a limit is on and the app has the reason. A new reason sounds the same until it is listed.

## What never goes out

- Notes and anything else that somebody typed. That includes names of exercises, because every exercise can be renamed. The ones that come with the app go by our own name for them, and the person's own are "own exercise 1", with equipment and muscles. Asking by the typed name does find them.
- IDs, and the names of devices and apps.
- Clock times and the time zone. An answer has days.
- The app's own sentences, its other choices and its caps. A sentence can name anything, and a cap without the other limits could sound like leave to do more.
- The rest of a pick, and what it was made from.

**The list says what may go out, not what may not.** `server/crates/tools/src/listed.rs` has every field of every record, open or closed, and a tool sees nothing else. An ID or a typed name can be compared there, but not said. A test compares the list with `schemas/` and with the picks in `vectors/picks.json`, so it fails for a new field until somebody decides. Another asks every question with each set of switches, with and without what is closed, and the answers have to be the same.

## For the caller

`TOOLS` is the table. Each `Tool` has a `name`, an `about` for Claude, `takes()` for the JSON schema of its input, `kinds(shared)` for the records it needs, and `answer(records, today, shared, sent)`.

- `records` is a `Records`: one person's records that aren't deleted, a kind at a time. Open only the kinds that are asked for. If one can't be opened, refuse the question, because an answer without it would look whole.
- `today` is the date where the person is. Records hold their own days, so no time zone is needed.
- `sent` can be anything. Input that is wrong, or that a tool doesn't take, is refused with a `Wrong`, which quotes nothing of it.
