# Planning a week with Claude

Some people like to talk their week through: what they want, what is in the way, what went well. For them this is the main way to plan, and the app's own week is what they start from. For everybody else the app plans by itself, as before. Every example here is invented.

**Claude proposes, the app's rules check, the person decides.** Nothing that Claude writes changes a week, a limit or the watch before the person taps "Use this week".

## From an idea to the wrist

1. **Ask.** "I'm away Thursday, and I'd like a hard run early in the week."
2. **Claude looks things up** with the [read-only tools](questions.md#the-tools): the week, the last runs and lifts, the goal, and what the person [shares](questions.md#what-the-person-shares).
3. **It writes one proposal:** a single change to the week that stands, this week or the next as a whole, or several weeks up to a race.
4. **The app checks every day** and shows the week with a word beside each day.
5. **One tap: "Use this week".** Or "Not now", or change a day first.
6. **It lands on the watch** like any other plan, with the steps of each run.

## What a proposal can say

| It can | It can't |
| --- | --- |
| What each day holds: a kind from the [mix](recommendation.md#the-mix), with minutes or distance, or rest | Change a setting, a limit, the goal or the [level](recommendation.md#how-much-to-train) |
| The steps of a run, from the [kinds that the app knows](running.md#kinds-of-runs), such as 3 × 8 min threshold with 2 min easy | End or loosen anything about a sore spot or being ill |
| Which of the person's own lift workouts, and whether it is a short one. In it: another exercise for one, one left out, or fewer or more sets | Set a weight for a lift. The [lifting rules](recommendation.md#lifting) do that, also for a swapped exercise |
| One sentence for each day, and one for the week, shown as "Claude says" | Mark something as done, or change the past |

**Two tools write, and a proposal is all they can write:**

| Tool | For | Example |
| --- | --- | --- |
| `propose_changes` | A list of single changes to the week that stands, up to 20 | "Move the lift to Saturday, and swap squats for front squats" |
| `propose_week` | Whole days, for up to 16 weeks | "Plan next week, I'm away on Thursday" |

Two, because a small model fills in a flat list of one sort of thing reliably, and one tool for both would need a choice first. The changes are `move`, `swap_days`, `replace`, `add`, `easier`, `shorter`, `take_off`, `other_lift_workout`, `swap_exercise`, `leave_out_exercise` and `set_count`.

- **There is one proposal at a time.** Changes are added to the one that waits, if it was made from the same week, so "and Friday easier too" keeps the rest. A new `propose_week` takes its place. After 7 days without an answer it is deleted.
- **Both save days, not orders.** Whatever Claude asked for, what is saved is how each changed day would look, in the shape that "Paste a plan" reads too. So there is one check and one page for both.
- **It names what it was made from:** the days as Claude saw them, and a short `version` of them. If the week is another one by then, the tool refuses it and Claude has to look again. If it changes later, while the proposal waits, the app can see that and says so. It never puts it on another week without a word.
- **A lighter workout stays lighter.** If the app has a lift lighter than usual, the tools say so, and a proposal that moves it, changes it or plans that day anew keeps the mark (`is_light`), also in several steps. Claude can't set it or take it off. A lift that Claude puts on another day is a new one, without the mark. The app's check decides whether it may be a full one.
- **"Easier"** makes an easy run of a quality run, with the same length, and a short lift of a lift. **"Shorter"** needs a length that is smaller. A race can't be changed, and nothing can be added to a day on which something was done.
- **Exercises** are only ones that the app knows, or the person's own by [the neutral names](questions.md#what-never-goes-out) that the tools give them.
- **Neither can accept a proposal.** Their answer to Claude says that nothing has changed, and that the person has to confirm it in the app. What is asked for beyond the fields, such as a weight, a limit or "done", is refused as a whole, with the reason.
- **What became of it** is in the answer of `week` later: that it waits, "not now", or for each day whether it was used, changed or refused by the rules. The reason is only there if its group is shared. Otherwise every day that the app changed has the same sentence about a limit that isn't shared. If sleep and pain are both shared, there is no such sentence.

## What the check says

The rules that pick a workout check each day of the proposal in order, as if the days before it had been done. So the distance of Saturday's run counts what Tuesday adds.

| Beside the day | When |
| --- | --- |
| **Fits** | Every rule holds |
| **Fits, but** | It is more than the app would advise, such as a hard run on tired legs or a week far over the usual load. One line says why. It can be used as it is, as with [any other choice](recommendation.md#override) |
| **Made smaller** | It is over a limit that protects a sore spot or limits distance. The app shows its own version for that day, and only that one can be used |
| **Not possible** | No run of any kind is allowed, or the app doesn't know what the line means. The day stays open, and the app says what is missing |

- **It is checked again each morning.** A plan is made for days that nobody knows yet. If recovery is low or something hurts, today gets easier or free as always, with the reason. The rest of the week keeps its shape as far as the rules allow.
- **Accepting never makes a limit wider,** also not later that week.
- **What isn't known counts as the careful answer,** as everywhere.
- **The usual week stays what it was.** A week from Claude holds for its own days. The mix in Settings doesn't change.
- **A day that was missed** is handled by [the same rule](recommendation.md#a-missed-day). The app doesn't ask Claude by itself.

### How far the check is

Not built. This is what it can start from in the [Rust core](architecture.md#the-rust-core), and what is only in Swift today.

**How the four words could follow from the rules:**

| Word | From |
| --- | --- |
| **Fits** | The workout is inside `DailyRules.limits` for that day and breaks no rule of the week |
| **Fits, but** | It is outside `limits` and inside `by_hand`, which is what a person can't go past by choosing something else. The reason is in `fired` |
| **Made smaller** | It is outside `by_hand`, by its kind, its distance or its walking breaks, and `by_hand` still leaves some run |
| **Not possible** | `by_hand` leaves no run at all, or the reader left the day open. For a ride, a walk or a lift: `by_hand` rules it out |

| Part | In `rules` or `gate` | Only in Swift |
| --- | --- | --- |
| **Today** | `DailyRules::new`, with all of R0 to R14 and what is missing. `Limits::allows` for one workout | What a person's choice changes for one kind, such as a light lift on a day without one (`Decision.byHand`). The recovery score, which Rust gets ready-made |
| **A later day** | `DaysAhead::limits`: the distance cap, what is left of a week, the easy days and the first run after being ill, the days after a race, and race week. **It gives the number of runs in 7 days, a day between runs and shares of the week, but doesn't count them** | Counting those: they are rules between days, below |
| **"As if the days before had been done"** | `DaysAhead::add`, with the load of the workout and whether it is hard on the legs | |
| **How far a run with steps goes** | The person's usual pace, private to the crate | The sum over the steps with a hard pace (`QualitySession.runKm`), and the paces (`RunPaces`). Until a run in minutes has a distance, no cap can hold it |
| **Rules between days** (W1 to W7: hard runs and lifts apart, rest days, free days) | Only the ones a sore spot sets | `WeekLayout.brokenRules`, which already checks a week that is given |
| **A week far over the usual load** | The ratio for today, from `planned_km` and `planned_load` | The same for a later day, now that a planned workout has a load |
| **The smaller version** | `gate::today::pass` makes one run shorter or refuses it, and `gate::week::pass` does it for the rest of the week. Both are proved. Rounding down is there | Which shorter session to take, with its steps (`RunLengths`, `QualitySession.sizes`), and walking breaks |
| **Which hard session is due** | | `HardSession.fewestRuns` |
| **A lift** | Whether it may be, light or not, and what to spare | What is in a workout, and a short one |
| **The line that says why** | The reasons, as values | The words (`Reasons.swift`, `Words.swift`) |

- **The gate has no way in yet.** What turns the log into its input is only in a test (`rules/tests/support/gate.rs`).
- **An order that works:** the limits of a later day and a planned workout in the log, which are done. Then how far steps go, then the rules between days, then the four words. No later day may say "Fits" before the rules between days are there. The smaller version comes last. Until then such a day can say "Not possible" and stay open, which is the careful answer.
- **To settle before that:** what a day gets when the plan gives no length, and what a race in a plan means when it isn't the one in the app.

## Three ways to it

| | How | Needs | Step |
| --- | --- | --- | --- |
| **Copy and paste** | "Plan with Claude" puts the last weeks and how to answer into one text, to share with the Claude app. The answer is copied back with "Paste a plan" | **No server and no key** | 58 |
| **Inside our app** | The same talk on a page of ours. The tools run on the phone, and the phone calls Claude with the person's own key | No server. The person's key, the rules in Rust on the phone, and [the page that asks](questions.md#the-page-that-asks) | 59 |
| **From the Claude app, by itself** | A connector (MCP) with the same tools. The proposal is in our app the next time it has a connection | **The server, live** with real data, so OK 4 and OK 5 | 60 |

### Copy and paste

**The first half is built, but not shown yet:** the page that asks and the text, only in debug builds with invented data. Of "Paste a plan" [the reader](#what-the-reader-reads) is built, in the Rust core. No app uses it yet. [The check](#how-far-the-check-is) comes next.

- **"Plan with Claude"** is on the Plan tab once the person turned Claude on, on [the page that asks](questions.md#the-page-that-asks). It shows the whole text before anything is shared. It holds the last 28 days, what is planned for the rest of this week, the race, days that aren't free, the groups that are switched on, and how to answer. The same rules decide [what never goes out](questions.md#what-never-goes-out).
- **What isn't known is said,** and so is which groups aren't shared. If one of them had a part in today's pick, the text says only that a limit may be on.
- **A lift is just "lift" in our format.** The names of the workouts are typed, so they don't go out. A person who writes "lift A" gets a draft, and the reader knows the name.
- **"Paste a plan"** is there for everybody, because it sends nothing.
- **Nothing around the plan:** the text asks Claude to say what it wants to say first, and then to write the plan in a block of its own to copy, in our format. If a day depends on something, Claude is to ask first.

### Our format

```text
Week of 2026-03-02
Mon 2026-03-02 rest
Tue 2026-03-03 run threshold: 15 min easy, 3 x 8 min threshold / 2 min easy, 10 min easy
Wed 2026-03-04 lift
Thu 2026-03-05 rest
Fri 2026-03-06 run easy 40 min + lift
Sat 2026-03-07 ride 60 min
Sun 2026-03-08 run long 12 km
```

**A pasted day is ready only if the whole text is written like this, letter for letter.** One word more, wherever it stands and also if it is only a greeting, makes all of it a draft.

- **The week:** "Week of" and the full date of its Monday. Up to 16 weeks, in order.
- **A day:** three letters, the full date and one workout, or two with ` + ` between them, such as `run easy 6 km + lift`. Two at most, no rest beside another, and not the same kind twice: two runs are a draft. Each date once, in order and inside its week. A day may be missing, and then the plan says nothing about it.
- **A workout:** `rest`, `lift`, or `run easy`, `run long`, `ride` or `walk` with how much of it. A lift may have its minutes.
- **A hard run:** `run threshold:` and its steps, with a comma between them. A step is a length with `easy` or `threshold`, or repeats such as `3 x 8 min threshold / 2 min easy`. With a single step and no repeats, such as `run threshold: 20 min threshold`, it is a draft.
- **A length:** `40 min`, `90 s`, `12 km`, `7.5 km`, `400 m` or `8 mi`, each in only one way: "90 min", not "1 h 30 min", and "8 km", not "8.0 km".
- **Around it** only empty lines, the edges of a block and the marks of a chat for a list or bold.

The reader doesn't check this word by word. It writes again what it read, and the text has to be the same (`core/crates/plan/src/format.rs`). So nothing that it passed over or misread can get through.

**What the format can't say,** so that a plan with one of these is a draft:

- three workouts on one day, or two of a kind
- a race
- a hard run other than threshold, or a threshold run without its steps
- a run with walking breaks
- a warm-up or cool-down by that name (it is "easy")
- which of the person's lift workouts, or a short one

### A plan that somebody already has

Any text can be pasted: from a chat, a book or a message. **Unless it is in [our format](#our-format), it is a draft.** The app fills in the days, kinds, lengths and repeats that it can read, without any AI. No day is ready: **the person confirms each one, with the whole pasted text beside it.** A wrong guess then costs a tap and never becomes a plan. "Plan with Claude" can also take such a text along and give it back in our format.

Up to 16 weeks can be pasted at once. They are accepted together and checked together, and each week is checked again when it begins, with what was really done until then.

### What the reader reads

`core/crates/plan` gets the text, today's date and the names of the person's own lift workouts. It gives back weeks with days, and whether all of it `is_draft`.

**In a draft it doesn't interpret what stands around the workouts.** Remarks, notes, totals and conditions change nothing and aren't reported one by one. The person sees them in the text. If the workout itself isn't clear, the day has none, and the person picks one.

| | Read | Left open |
| --- | --- | --- |
| **Kinds** | rest, easy, long, threshold, steady, quick, intervals, race pace, ride, lift, walk, race | "run" or "5 km" alone. "Tempo" and "zone 2", which mean different things to different people. Any other sport |
| **Lengths** | 5k, 5 km, 3 miles, 40 min, 40', 1h30, 400 m | 8-10 km, "20 m" (minutes?), a number alone |
| **Steps** | 3 x 8 min threshold / 2 min easy, 3 x (1 min run / 2 min walk), warm-up and cool-down, one on each line | "3 x 8 min threshold, 10 min easy": between the repeats, or after them? "Threshold 20 min": all of it, or the hard part? Steps that don't add up to the length beside them |
| **Days** | Mon, Monday, "Tue and Thu", "Mon-Wed". Two workouts with a plus. Bullets and bold from a chat | Sat/Sun: one or both? A third workout, or two of a kind |
| **Tables** | One day in the first column, also with its date in the second, and one workout in the others: "Day, Workout, Distance, Notes" | Days or weeks side by side, "Plan" beside "Done", two workouts in a row |
| **Emoji** | 🏃 🚴 🚶 💪 😴 🏔️, if they agree with the words. 🎉 and 👍 say nothing | Any other, and signs such as • → ≥ |
| **Dates** | 2026-03-02, March 2, 2 March. 3/2 if only one way to read it fits the weekday. Without a year, the nearest one | A day that doesn't exist, a "week of" that isn't a Monday, a weekday that isn't on its date |

- **A length that the text doesn't say is missing,** and so is the easy part between repeats. The reader adds nothing.
- **A day that is over** is marked as past, and nothing of it can be used.
- **The same day twice** keeps both, and the person picks one. If both say the same, it is one.
- **Weeks without a date** get one only if every week has a number and the numbers go up. They count from the weeks that have a date, or else from the week that the person picks. "Week 3" then comes two weeks after "Week 1". A single week without a number begins in the week that the person picks. **The picked week never takes the place of a date that the text has:** with "Starts on March 9" or "Week of March 4" (a Wednesday), the days stay without one.
- **A day that may be in another week has no date:** below a title such as "Race week" or "Option B", below a line that names a week, or when a weekday goes back, as in a week that begins on Sunday.
- **A list under a title of its own,** such as "If you have extra time", isn't part of the day above it.
- **A pace** isn't used, because the app has [its own](running.md#paces-from-your-own-runs). The reader says that there was one. A lift with exercises, sets or weights stays open.
- **The text of "Plan with Claude" itself** isn't read as a plan. After it, only the answer is, and what stood before it is left out. A pasted talk is always a draft.
- **At most** 16 weeks from this one on, 1,000 lines and 64 KB. More weeks are left out and counted. A longer text isn't read at all.

### From the Claude app

- **Signing in:** Cloudflare Access can [do the whole sign-in](https://developers.cloudflare.com/cloudflare-one/access-controls/applications/http-apps/managed-oauth/) between Claude and the server, so there is none of our own. The server checks the token of Access, and its own code only decides whose records it opens. To be tried with invented data first.
- **The connector is added once on claude.ai,** and [works on the phone and the computer from then on](https://claude.com/docs/connectors/getting-started). Claude Code has it too, if it is signed in to the same account.
- **Built, with invented data only:** [the route](architecture.md#claude), the tools and the proposal. Nothing of it is in an app yet, and no server is live. What is missing is the page with the check, the proposal's place on the phone, and the page that asks.
- **Off until the person says yes on their phone.** That is [a yes of its own](questions.md#a-new-yes-for-the-connector), because then the server answers whenever Claude asks.
- **The check runs on the phone,** so Claude can't say at once whether a week fits. `week` tells it later what was used and what the app changed.
- **Cutting it off** is one switch in our app, and one in Claude's settings.

## Text from outside

A pasted text and a proposal are data. They can only become the fields above. What Claude writes about its reason in a proposal is cut at 200 characters before it is saved, and never said back to it. A sentence in them is shown as text, never as a link and never as the app's own words: all of it beside a draft, and at most 200 characters on a day. If it speaks of pain or illness, the app's own state still counts, and its line stands above it.
