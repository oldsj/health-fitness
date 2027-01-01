# Questions

"How did I sleep before my best runs?" "What's left this week?" "Why am I resting today?" Claude can only answer that if it can look things up. `server/crates/tools` is the one table of what it can look up, for Claude inside the app and for an MCP server.

**Who can ask:** Claude's own apps, at [an address of the server](architecture.md#claude), once the person signed in there and [said yes on their phone](#a-new-yes-for-the-connector). It is built and was tried with invented data. No server is live.

**What there is on the phone** is [the page that asks](#the-page-that-asks) and the text of ["Plan with Claude"](planning.md#copy-and-paste), only in the test copy with invented data. That text is written in Swift, in `ClaudeText.swift` of `apple/AppLogic`, because the tools here are part of the server. It keeps to the same groups and to [the same list of what never goes out](#what-never-goes-out).

## Rules decide, tools report

- The picks are made on the devices. A tool says what was picked and why, from what the app saved. It never works out a pick, a limit or the state of a sore spot, and it never suggests one.
- A tool in this table can't write. It gets a way to read one person's records and gives back an answer. Two more, [`propose_changes` and `propose_week`](planning.md#what-a-proposal-can-say), write a proposal, which does nothing until the person accepts it in the app.
- **A pick can be older than what the person said since.** Then a tool doesn't pass on its workouts. See [Whether a pick still stands](#whether-a-pick-still-stands).
- **Unknown is not zero.** A missing night, distance or check-in is left out of an average and counted as missing. An average says how many nights or days it rests on. With fewer than five, `before` says `few_cases`. Only a workout that Health or our own recorder has says from when to when days are known. A lift that was logged or came from a file says nothing about the days around it.
- An answer is JSON of at most 6 KB, about at most a year. What was cut from a list is counted in `left_out`. A unit is in the name of its field, distances are in the unit of the person's profile, and weights are as they were entered.

## The tools

| Tool | What it answers |
| --- | --- |
| `today` | What the app picked for a day, why, and what was done |
| `week` | Each day of a week: planned, moved, done, and what is left. With the `version` that a proposal has to name, and what became of the last proposal |
| `runs` | The runs of a time, or the fastest or longest: distance, time, pace, kind, effort |
| `lifts` | One exercise or all: the first time, the latest, the heaviest, and how often |
| `lift_workouts` | The person's own lift workouts with their exercises and sets, when each was last done, and which other exercises could go in |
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
| `pain_and_illness` | Sore spots, check-ins, visits, warning signs, and how the person feels: fine, tired or ill. And reasons that come from them |
| `weight_and_food` | Weight, food and the daily log. No such record exists yet, so it opens nothing, and the server takes no yes to it. It comes with the data and a new list |

For Claude's own apps, the switches are on the server beside the yes, and each question is answered by what they say at that moment.

An answer names the closed groups it would have used in `not_shared`. If a closed group had a part in a pick, `today` and `goal` say only: "A limit that isn't shared here is on, or may be. The app has the reason." A new reason sounds the same until it is listed, and so does a day with little time, because the page doesn't name when somebody is free. What became of a proposal says it for each day that the app changed, unless the reason is from a group that is open, or both groups on the page are.

## The page that asks

**Built, but not shown yet.** It is only in debug builds with invented data. A release build has no page, no row in Settings and no way to turn it on, because no screen shows a suggestion yet. The owner decides when it goes on their phone. They asked for "an AI opt-in page for onboarding, nothing obtrusive".

- **One calm page at the end of the opening,** after "This week" and before Today. It never holds up the pick, the past coming in, or a screen about pain: if a sore spot or a warning sign waits, the page is left out.
- **It says three things in plain words,** and only what the app does now:
  - **What it does:** "Claude is an AI. It can suggest a week of training when you ask. That changes nothing in this app."
  - **What it reads:** "Your workouts and lifts of the last 4 weeks, this week's plan, your race and the days you aren't free. Never your name, your routes or anything you typed as text."
  - **Who gets it:** "Anthropic, the company that makes Claude. The app sends nothing by itself. It shows you the whole text, and you share it with the Claude app."
- **Later, with a new yes:** answers to questions about the training, and what the reps on video show.
- **Off until the person says yes there.** Two buttons of the same size and look: "Not now" and "Turn on". Nothing is filled in, and no second "are you sure".
- **"Not now" is final.** The page doesn't come back by itself, and no badge, card or notification brings it up. Someone who set the app up before the page existed, or left the opening at the page, finds it in Settings only.
- **The groups above stay off after "Turn on",** each with its own switch on the page, under "Share this too". Without them Claude sees workouts, plans and lifts. There are two switches now. The one for weight and food comes with its data, and with a new yes, because the list is longer then.
- **Settings has the same page,** with one switch that turns all of it off, the groups too. From then on no text is written. What the person shared before isn't taken back, and the page says so. Once the app itself calls Claude, a question that is waiting is dropped too, and the page says what was sent, and when. Now the app can't know that, because the person shares the text themselves.
- **The yes belongs to the person and to this list.** `ClaudeItem` in `ClaudeChoice.swift` has everything that may go out and who gets it, and the yes is saved with it. If the list changes, the switch is off again until a new yes in Settings. Nothing can write a text without a `ClaudePermission`, and only a yes to the list of today makes one. A new field needs a new case there, or the page would promise too little.
- **The choice counts for this phone.** It is in the app's own file beside the database, and in no sync, export or copy. After a copy is brought into a new install, it is off.
- **The app works fully without it.** The pick, its reason, the limits, recording and the numbers from a video never need Claude, and no screen has a hole where it would be.

This page is where the yes to real data is given. Until it is shown, Claude gets invented data only.

### A new yes for the connector

With the text above, the person sees all of it and shares it themselves. With [the connector](planning.md#from-the-claude-app), the server answers by itself whenever Claude asks. The connector has its own page under Settings, Claude, and needs a separate yes. It starts off for everyone. **The page uses `ClaudeAccess` in `apple/AppLogic` and is only in debug builds with invented data.**

In the simulator, try `-demo strength -suggestion off`. Replace `off` with `needsNewList` to open the new list under "Your server", `failedOff` to try turning Claude off again, or `both` to see the warnings for two connections. The other examples are `on`, `offline`, `notKnown`, `noServer`, `notLinked`, `olderList`, `needsUpdate`, `stillOn`, `needsKey`, `elsewhere`, `alsoOn` and `server`.

- **What it does:** "In the Claude app you can ask about your training and have it suggest changes. A suggestion waits here until you use it."
- **What it reads:** "When you ask Claude something, it can look up your workouts and how hard they were, your lifts and lift workouts, your plan and your race, also older ones. Never your name, your routes or anything you typed as text."
- **Who gets it:** "Anthropic, the company that makes Claude. Your server answers whenever Claude asks, also while this app is closed."
- **The same switches** for sleep and heart, and for pain and illness, off at first.
- **After "Turn on":** since when it is on, when Claude last asked, and one switch that turns it off.
- **Turning it off stops access on this server.** If an earlier connection may still be on, its warning stays. What Claude read before stays in the chats until the person deletes them in the Claude app.
- **If turning it off fails,** the page says "Claude is still on" and gives the reason. "Try again" asks the server to turn Claude off again.

How the yes works:

- **The phone tells the server** (`PUT /v1/claude`), with the number of the list that the page showed, the groups that are on, and the `since` that the server gave it last. Only a registered phone can. The operator can't, and neither can Claude.
- **A yes counts only for what the person saw.** If it was changed or switched off in the meantime, by another phone or an earlier try, the server refuses it, and the page looks again. Switching it off always counts.
- **It belongs to the person who is linked.** If the operator links somebody else, or nobody, it is off until a new yes.
- **The server looks at it with every message.** Without a yes no record is opened, and Claude hears only that it is switched off, and where to switch it on. Turning it off counts from the next message.
- **It counts for one list.** `LIST` in `server/crates/tools` is its number. Whoever lets more out than the page said has to raise it, and then all are off until a new yes. No test checks that yet. A phone that shows an older page is refused.
- **It isn't a record.** It is in no sync, export or backup, so restoring a backup never switches it on again. Deleting the account deletes it.
- **If the server can't be reached,** the page has to say that it is still on, and never show it as off before the server has answered. If it was off, or a yes was sent and its answer got lost, the page says that it doesn't know. It shows as on only after the server said so.
- **"Stop sending" turns it off too.** Sending stops at the tap, whatever the server does, and right after that the phone tells the server that Claude is off. It always does, also if Claude was off when it last looked, because another phone can have turned it on since. Only then is the key forgotten. Without an answer the page and "Your server" say "Claude may still be on", why the last try didn't work, and "Try again". The app also tries once by itself each time it starts. Until then the key stays, for nothing else.
- **If this phone can't turn it off any more,** because the key is gone, or the server doesn't take it, they say what helps: removing the connector in the Claude app, or pasting the key again. "I removed it" ends that line.
- **Another server, or other data on the same one, has a yes of its own.** The app keeps what each last said. If Claude may still be on at an earlier one, the page says so above everything else, until that one has answered or the person says that they removed the connector. The key for one address is never sent to another.
- **There is no yes to a page that nobody saw.** "Turn on" needs a `QuestionAboutClaude`, which only a fresh answer of the server gives, and only once the person is linked. Before the server has said whose data it has, the phone doesn't ask about Claude: a new key can be somebody else's. Nor before the person said yes to [the newest list of what is sent](architecture.md#between-phone-and-server): answers to Claude are on it.
- **The words and the number of the list stand together** in `ClaudeAccessPage`. An app with another list than the server can't ask for a yes, and can still switch it off.

## Whether a pick still stands

A stop sign can be reported after a run was picked, or even started. "You have a run today" would then be wrong, and worse than admitting that a limit exists. So before `today`, `week`, `goal` and `sore_spots` go by the latest pick, `server/crates/tools/src/standing.rs` checks that it was made knowing all that the person said. That a pick was started doesn't help it: the one that knows most counts, as in [the pick to show](architecture.md#health-pain-and-feel).

- **What was said on the device that made the pick:** the pick's `input_counter` and its own time can't be earlier.
- **What was said on the other device:** the counter can't tell, because it also goes up for other things while a stop sign is still on its way. So the last pick of that other device has to have known it. The pick must have every limit of that one, at least as strict, and on the same day no workout that the other one doesn't have.
- **Yesterday's pick** still says what is left this week if there is none for today and it had no sore spot or illness. `left_as_of` has its day.
- **Whatever isn't sure doesn't stand,** such as a time that can't be read, or something from the watch without a pick of the watch after it. So an answer sometimes says "not known here" about a pick that is fine, until the app is opened.
- **It looks back seven days.** What a device said earlier counts as known.

If the pick doesn't stand, `picked` and `left` are "not known here", and no reason, plan or move from today on is given. What was done stays. With `pain_and_illness` on, `reported_since` says that something was reported or changed after the pick, and that the app decides. With it off, there is only the sentence about a limit from above.

**What a closed group may change in an answer:** only this. It can turn what was picked into "not known here", with that one sentence. The check looks at all that a person can tell the app, a new goal or a moved workout too, and the sentence is the same for all of it. So it tells that there is something, and never what.

## What never goes out

- Notes and anything else that somebody typed. That includes names of exercises, because every exercise can be renamed. The ones that come with the app go by our own name for them, and the person's own are "own exercise 1", with equipment and muscles. Asking by the typed name does find them. The person's lift workouts are "lift workout 1" and so on, for the same reason.
- IDs, and the names of devices and apps.
- Clock times and the time zone. An answer has days.
- The app's own sentences, its other choices and its caps. A sentence can name anything, and a cap without the other limits could sound like leave to do more.
- The rest of a pick, and what it was made from.

**The list says what may go out, not what may not.** `server/crates/tools/src/listed.rs` has every field of every record, open or closed, and a tool sees nothing else. An ID or a typed name can be compared there, but not said. A test compares the list with `schemas/` and with the picks in `vectors/picks.json`, so it fails for a new field until somebody decides. Another asks every question with each set of switches, with and without what is closed, and the answers have to be the same.

## For the caller

`TOOLS` is the table. Each `Tool` has a `name`, an `about` for Claude, `takes()` for the JSON schema of its input, `kinds(shared)` for the records it needs, and `answer(records, today, shared, sent)`.

- `records` is a `Records`: one person's records that aren't deleted, a kind at a time. Open only the kinds that are asked for. If one can't be opened, refuse the question, because an answer without it would look whole.
- `Records::edits` is asked for what was said in the last days, to see whether a pick still stands. It has kinds that `kinds(shared)` leaves out because their group is closed, and deleted records too. Only times and devices are read from them.
- `today` is the date where the person is. Records hold their own days, so no time zone is needed.
- `sent` can be anything. Input that is wrong, or that a tool doesn't take, is refused with a `Wrong`, which quotes nothing of it.

`PROPOSERS` in `propose.rs` is the table of the two that write. `make` takes the same, and a new ID with the time. It gives back the `body` of the `proposal` record to save, and the answer. It saves nothing itself, and a refusal has a text for Claude that quotes nothing either.
