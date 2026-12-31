# Planning a week with Claude

Some people like to talk their week through: what they want, what is in the way, what went well. For them this is the main way to plan, and the app's own week is what they start from. For everybody else the app plans by itself, as before. Every example here is invented.

**Claude proposes, the app's rules check, the person decides.** Nothing that Claude writes changes a week, a limit or the watch before the person taps "Use this week".

## From an idea to the wrist

1. **Ask.** "I'm away Thursday, and I'd like a hard run early in the week."
2. **Claude looks things up** with the [read-only tools](questions.md#the-tools): the week, the last runs and lifts, the goal, and what the person [shares](questions.md#what-the-person-shares).
3. **It writes one proposal** for this week or the next, or for several weeks up to a race.
4. **The app checks every day** and shows the week with a word beside each day.
5. **One tap: "Use this week".** Or "Not now", or change a day first.
6. **It lands on the watch** like any other plan, with the steps of each run.

## What a proposal can say

| It can | It can't |
| --- | --- |
| What each day holds: a kind from the [mix](recommendation.md#the-mix), with minutes or distance, or rest | Change a setting, a limit, the goal or the [level](recommendation.md#how-much-to-train) |
| The steps of a run, from the [kinds that the app knows](running.md#kinds-of-runs), such as 3 × 8 min threshold with 2 min easy | End or loosen anything about a sore spot or being ill |
| Which of the person's own lift workouts, and whether it is a short one | Set a weight for a lift. The [lifting rules](recommendation.md#lifting) do that |
| One sentence for each day, and one for the week, shown as "Claude says" | Mark something as done, or change the past |

**`propose_week` is the only tool that writes,** and a proposal is all it can write. There is one at a time: a new one takes the place of the one that waits. After 7 days without an answer it is gone. It has no way to accept its own proposal, and its answer to Claude says only that the person has to look at it.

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
| **A later day** | `DailyRules.later`. The distance cap, what is left of a week and the days after a race are there too, but private to the crate | Putting them together for one date, with the easy days and the first run after being ill, and race week (`WeekPlanner.limits(on:)`) |
| **"As if the days before had been done"** | `DayLog::add` takes workouts that were done | Making one out of a planned workout, with its load and whether it is hard on the legs (`DayLog.add(planned:)`) |
| **How far a run with steps goes** | The person's usual pace, private to the crate | The sum over the steps with a hard pace (`QualitySession.runKm`), and the paces (`RunPaces`). Until a run in minutes has a distance, no cap can hold it |
| **Rules between days** (W1 to W7: hard runs and lifts apart, rest days, free days) | Only the ones a sore spot sets | `WeekLayout.brokenRules`, which already checks a week that is given |
| **A week far over the usual load** | The ratio for today, from `planned_km` and `planned_load` | The load of a planned workout, and the same for a later day |
| **The smaller version** | `gate::today::pass` makes one run shorter or refuses it, and `gate::week::pass` does it for the rest of the week. Both are proved. Rounding down is there | Which shorter session to take, with its steps (`RunLengths`, `QualitySession.sizes`), and walking breaks |
| **Which hard session is due** | | `HardSession.fewestRuns` |
| **A lift** | Whether it may be, light or not, and what to spare | What is in a workout, and a short one |
| **The line that says why** | The reasons, as values | The words (`Reasons.swift`, `Words.swift`) |

- **The gate has no way in yet.** What turns the log into its input is only in a test (`rules/tests/support/gate.rs`).
- **An order that works:** the limits of a later day, then a planned workout in the log, then how far steps go, then the rules between days, then the four words. The smaller version comes last. Until then such a day can say "Not possible" and stay open, which is the careful answer.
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
- **A lift is just "lift" in the text's own example.** The names of the workouts are typed, so they don't go out. The reader knows them, so a person can write "lift A" as below.
- **"Paste a plan"** is there for everybody, because it sends nothing.
- **Little around the plan:** the text asks for two sentences at most, without tips and conditions. If a day depends on something, Claude is to ask first. Everything around the days has to be read before the plan can be used, and a condition opens all of it.
- **The format is plain lines** that a person can read and write too:

```text
Week of 2026-03-02
Mon rest
Tue run threshold: 15 min easy, 3 x 8 min threshold / 2 min easy, 10 min easy
Wed lift A short
Thu rest
Fri run easy 40 min
Sat ride 60 min
Sun run long 12 km
```

### A plan that somebody already has

Any text can be pasted: from a chat, a book or a message. The app reads the days, kinds, lengths and repeats that it is sure of, without any AI. **What it isn't sure of it doesn't guess.** The line stays beside the day, and the person picks the kind with a tap. For a text that is too free for that, "Plan with Claude" can take it along and give it back in the lines above.

Up to 16 weeks can be pasted at once. They are accepted together and checked together, and each week is checked again when it begins, with what was really done until then.

### What the reader reads

`core/crates/plan` gets the text, today's date and the names of the person's own lift workouts. It gives back weeks with days, and one list of everything that the person has to read.

**Every piece of the text ends up in one of four places,** and nothing is passed over:

1. **A day,** if its line and the steps below it are understood to the last word.
2. **An open day,** if its line has nothing but the day, a workout and how much of it, and only the workout isn't clear: "Tue tempo 30 min", "Tue easy 8-10 km". Its words are on that day in full, where the person picks the workout. The other days don't wait for it.
3. **Known and dropped:** the title of a week, a greeting or an offer from a short list that has to match word for word, or a total with only its label and length ("Weekly total: 28 km").
4. **`to_read`:** everything else, word for word and once, also the line of a day with any other word in it, a row of a table and a lone sign such as ❌. First what leaves days open, then the rest, both in the order of the text.

**The screen shows `to_read` in full right above "Use this week",** for all weeks together, because they are accepted together. **Nothing can be used without it:** while there is something to read, no day is ready by itself.

**One word that it doesn't know leaves the day open,** because it could change what the others mean. The line stays beside the day, for the person to choose.

| | Read | Left open |
| --- | --- | --- |
| **Kinds** | rest, easy, long, threshold, steady, quick, intervals, race pace, ride, lift, walk, race | "run" or "5 km" alone. "Tempo" and "zone 2", which mean different things to different people. Any other sport |
| **Lengths** | 5k, 5 km, 3 miles, 40 min, 40', 1h30, 400 m | 8-10 km, "20 m" (minutes?), a number alone |
| **Steps** | 3 x 8 min threshold / 2 min easy, 3 x (1 min run / 2 min walk), warm-up and cool-down, one on each line | "3 x 8 min threshold, 10 min easy": between the repeats, or after them? "Threshold 20 min": all of it, or the hard part? Steps that don't add up to the length beside them |
| **Days** | Mon, Monday, "Tue and Thu", "Mon-Wed". Two workouts with a plus. Bullets and bold from a chat | Sat/Sun: one or both? A third workout, or two of a kind |
| **Tables** | One day in the first column, also with its date in the second, and one workout in the others: "Day, Workout, Distance, Notes" | Days, weeks or sports side by side, "Plan" beside "Done", two workouts in a row, a column that it doesn't know |
| **Emoji** | 🏃 🚴 🚶 💪 😴 🏔️, if they agree with the words. 🎉 and 👍 say nothing | Any other, and signs such as • → ≥ |
| **Dates** | 2026-03-02, March 2, 2 March. 3/2 if only one way to read it fits the weekday. Without a year, the nearest one | A day that doesn't exist, a "week of" that isn't a Monday, a weekday that isn't on its date |

- **A length that the text doesn't say is missing,** and so is the easy part between repeats. The reader adds nothing.
- **A day that is over** is marked as past, and nothing of it can be used.
- **"Or" between two days** opens every day.
- **The same day twice** keeps both, and the person picks one. If both say the same, it is one.
- **Weeks without a date** get one only if every week has a number and the numbers go up. They count from the weeks that have a date, or else from the week that the person picks. "Week 3" then comes two weeks after "Week 1". A single week without a number begins in the week that the person picks. **The picked week never takes the place of a date that the text has:** with "Starts on March 9" or "Week of March 4" (a Wednesday), the days stay without one.
- **A day that may be in another week has no date:** below a title such as "Race week" or "Option B", below a sentence that names a week, or when a weekday goes back, as in a week that begins on Sunday.
- **A week that is there twice** keeps only the days that are in both. The others stay open.
- **A remark beside a workout** leaves its day filled in only if every word in it is on a short list, or names a kind or an effort that fits every workout of that day: "keep it relaxed" beside an easy run, not beside a hard one. Otherwise the day is open and its whole line is in `to_read`.
- **Words of an order, a change, a condition or a stop** ("skip", "swap", "instead", "if", "half", "later", "bike", "week off", ❌) open days. In the line of a day, that is the day and each one that the line names. With a line of their own, also right below a day or in the title of a week, it is every day of the plan, because nobody can tell which one is meant.
- **Any other sentence,** also in another language, opens nothing but has to be read. The reader doesn't interpret it.
- **A line of a day that isn't a day of the week,** such as "Tuesday and Thursday cancelled" above or below it, opens the days it names.
- **Too much text:** with more than 10 sentences or 2,000 characters to read, every day is open, because nobody reads that before a tap. The plan says that this is why, and all of the text is still there.
- **A list under a title of its own,** such as "If you have extra time", isn't part of the day above it.
- **A pace** isn't used, because the app has [its own](running.md#paces-from-your-own-runs). The reader says that there was one. A lift with exercises, sets or weights stays open.
- **The text of "Plan with Claude" itself** isn't read as a plan. After it, only the answer is, and what stood before it is left out. Only that, and weeks after the sixteenth, aren't shown.
- **At most** 16 weeks from this one on, 1,000 lines and 64 KB. More weeks are left out and counted. A longer text isn't read at all.

### From the Claude app

- **Signing in:** Cloudflare Access can [do the whole sign-in](https://developers.cloudflare.com/cloudflare-one/access-controls/applications/http-apps/managed-oauth/) between Claude and the server, so there is none of our own. The server checks the token of Access, and its own code only decides whose records it opens. To be tried with invented data first.
- **The connector is added once on claude.ai.** It should then work on the phone too. That is a test, because the pages we found don't agree on it.
- **The check runs on the phone,** so Claude can't say at once whether a week fits. `week` tells it later what was used and what the app changed.
- **Cutting it off** is one switch in our app, and one in Claude's settings.

## Text from outside

A pasted text and a proposal are data. They can only become the fields above. A sentence in them is shown as text, never as a link and never as the app's own words, with at most 200 characters beside a day, and in full when the person has to read it before using a week. If it speaks of pain or illness, the app's own state still counts, and its line stands above it.
