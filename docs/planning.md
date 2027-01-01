# Planning a week with Claude

Some people like to talk their week through: what they want, what is in the way, what went well. For them this is the main way to plan, and the app's own week is what they start from. For everybody else the app plans by itself, as before. Every example here is invented.

**Claude proposes, the app's rules check, the person decides.** Nothing that Claude writes changes a week or the watch before the person taps "Use it". A suggestion never changes a limit.

## From an idea to the wrist

1. **Ask.** "I'm away Thursday, and I'd like a hard run early in the week."
2. **Claude looks things up** with the [read-only tools](questions.md#the-tools): the week, the last runs and lifts, the goal, and what the person [shares](questions.md#what-the-person-shares).
3. **It writes one proposal:** a single change to the week that stands, this week or the next as a whole, or several weeks up to a race.
4. **The app checks every day** and shows the week with a word beside each day.
5. **Tap "Use it" or "Not now".** A day can be left out first.
6. **It lands on the watch** like any other plan, with the steps of each run.

## What a proposal can say

| It can | It can't |
| --- | --- |
| What each day holds: a kind from the [mix](recommendation.md#the-mix), with minutes or distance, or rest | Change a setting, a limit, the goal or the [level](recommendation.md#how-much-to-train) |
| The steps of a run, from the [kinds that the app knows](running.md#kinds-of-runs), such as 3 × 8 min threshold with 2 min easy. Only a quality run has hard ones, or the days around it would be judged as if it were easy | End or loosen anything about a sore spot or being ill |
| Which of the person's own lift workouts, and whether it is a short one. In it: another exercise for one, one left out, or fewer or more sets | Set a weight for a lift. The [lifting rules](recommendation.md#lifting) do that, also for a swapped exercise |
| One sentence for each day, and one for the week, shown as "Claude says" | Mark something as done, or change the past |

**Two tools write, and a proposal is all they can write:**

| Tool | For | Example |
| --- | --- | --- |
| `propose_changes` | A list of single changes to the week that stands, up to 20 | "Move the lift to Saturday, and swap squats for front squats" |
| `propose_week` | Whole days, for up to 16 weeks. The app takes none that is further ahead | "Plan next week, I'm away on Thursday" |

Two, because a small model fills in a flat list of one sort of thing reliably, and one tool for both would need a choice first. The changes are `move`, `swap_days`, `replace`, `add`, `easier`, `shorter`, `take_off`, `other_lift_workout`, `swap_exercise`, `leave_out_exercise` and `set_count`.

- **There is one proposal at a time.** Changes are added to the one that waits, if it was made from the same week, so "and Friday easier too" keeps the rest. A new `propose_week` takes its place. After 7 days without an answer it is deleted.
- **Both save days, not orders.** Whatever Claude asked for, what is saved is how each changed day would look, in the shape that "Paste a plan" reads too. So there is one check and one page for both.
- **It names what it was made from:** the days as Claude saw them, and a short `version` of them. If the week is another one by then, the tool refuses it and Claude has to look again. If it changes later, while the proposal waits, the app can see that and says so. It never puts it on another week without a word.
- **A lighter workout stays lighter.** If the app has a lift lighter than usual, the tools say so, and a proposal that moves it, changes it or plans that day anew keeps the mark (`is_light`), also in several steps. Claude can't set it or take it off. A lift that Claude puts on another day is a new one, without the mark. The app's check decides whether it may be a full one.
- **"Easier"** makes an easy run of a quality run, with the same length, and a short lift of a lift. **"Shorter"** needs a length that is smaller. A race can't be changed, and nothing can be added to a day on which something was done.
- **Exercises** are only ones that the app knows, or the person's own by [the neutral names](questions.md#what-never-goes-out) that the tools give them.
- **Neither can accept a proposal.** Their answer to Claude says that nothing has changed, and that the person has to confirm it in the app. What is asked for beyond the fields, such as a weight, a limit or "done", is refused as a whole, with the reason.
- **What became of it** is in the answer of `week` later: that it waits, "not now", or for each day whether it was used, changed or refused by the rules. The reason is only there if its group is shared. Otherwise every day that the app changed has the same sentence about a limit that isn't shared. If sleep and pain are both shared, there is no such sentence. Undo isn't an answer, so a used one may have been undone since: `week` says so to Claude, and that the plan in it is what counts.

## What the check says

The rules that pick a workout check each day of the proposal in order, as if the days before it had been done. So the distance of Saturday's run counts what Tuesday adds.

| Beside the day | When |
| --- | --- |
| **Fits** | Every rule holds |
| **Fits, but** | It is more than the app would advise, such as a hard run on tired legs or a week far over the usual load. It can be used as it is, as with [any other choice](recommendation.md#override) |
| **Made smaller** | It is over a limit that protects a sore spot or limits distance. The app shows its own version for that day, and only that one can be used |
| **Not possible** | No run of any kind is allowed, or the app doesn't know what the line means. The day stays open, and the app says what is missing |

- **One line beside the day says why.** If several rules apply, each gets its own line before "Use it". If one day of a move is impossible, the other day names it.
- **It is checked again each morning.** The words of a plan never take the place of that. A plan is made for days that nobody knows yet. If recovery is low or something hurts, today gets easier or free as always, with the reason. The rest of the week keeps its shape as far as the rules allow.
- **Accepting never makes a limit wider,** also not later that week.
- **What isn't known counts as the careful answer,** as everywhere.
- **The usual week stays what it was.** A week from Claude holds for its own days. The mix in Settings doesn't change.
- **A day that was missed** is handled by [the same rule](recommendation.md#a-missed-day). The app doesn't ask Claude by itself.

### What is used

**Only in debug builds with invented data.** "Look" on Today and Plan opens a suggestion. One or two changes show before and after. For more, the week shows the reasons under each workout. Tap a piece or its word for the details. After "Use it", Undo is on the updated week and on Plan. The app waits for you to agree to [the newest list of what is sent](architecture.md#between-phone-and-server) before showing suggestions. Otherwise your answer would never reach the server.

A day without a word can't be used. `SuggestionFlow` in `apple/AppLogic` is all that the page reads and calls. It asks [the check](#how-far-the-check-is) through `SuggestionCheck` for a word and its reasons for every day from today to the Sunday of the last week that would change. Where Claude gave no length, or no steps for a hard run, the check gets the ones that the app would use.

To try it in the simulator, use `-demo strength -suggestion week`, or replace `week` with `today`, `change`, `changed` or `older`. Only this demo supplies invented words, in a separate temporary plan. `real` is the same week with the real check. Wednesday shows why the app ruled out an easy run with hard parts. In `changed`, tap "Use it" to see what happens when a second proposal arrives.

- **Each day is on its own.** A tap leaves one out, and it keeps what the app has. The two days of a move go together. Each time the words are asked for again, because they hold only for exactly these days.
- **"Use it" asks once more.** If a word, a day or the plan has changed, nothing is used. "Show the new one" takes the person back to the first day before "Use it" comes back. The same happens if a new suggestion arrives or a day they chose gets a new reason while they are looking. A week that passes the check is saved in one step, or nothing is saved.
- **The week is the one that Claude saw, or nothing can be used.** The page says "Your week changed since Claude looked." Only days still to come are compared. If the app had planned nothing yet for one of them when Claude looked, there is nothing to compare it with, and the page is told so (`hasUnseenDays`). A length may be off by a tenth, because the app works it out anew each morning.
- **A day that can't be used, whatever its word:** one that is over, today after a workout, the day of a race, a lift workout that the app doesn't have, a run at race pace, and an easy or long run with hard steps. Changes to single exercises can't be used yet either.

**It is then the person's own choice.** Each day is saved as an [override](recommendation.md#override) of that day, with the workouts beside it and the rules that its word named. So it is in the sync, in a copy and on the watch like any choice, and none of Claude's words are.

- **The week is held to it** as with ["Keep my days"](recommendation.md#a-missed-day): the days that were taken, and the others as they stood at the tap. **So something missed in such a week doesn't move to another day.** The next week is the app's own again.
- **Each pick asks every rule first,** and then puts in the lengths and steps that were taken, as far as the limits of the day go: those with the taken week, and those of the app's own week. A stop, being ill and the other rules about the body leave only their own version. It is never longer if that alone would make today a day to take it easy.
- **What a word warned of doesn't change the day again,** if it was a rest day, hours between workouts or little time. What is about how somebody is that day, such as being tired, counts anew each morning, unless they used the suggestion on that day. Every rule that is against the day is asked, not only the one that the app names: seven days in a row, accepted on Wednesday, don't hide a bad night on Friday. And the rule has to have the same reason: whoever accepted a hard run on legs that are tired from Thursday's lift hasn't accepted one after a hard ride on Thursday.
- **Next Monday, on a Sunday,** is in no week yet, and is shown as taken only if no rule about the body is on and no sore spot rules that kind out.
- **A later choice by hand comes on top,** and so does a move. "Back to the app's pick" is offered on a day that was taken against a rule, and then gives what the rules would rather have.
- **Not good yet:** if a rule that the word didn't name takes a hard run away on its morning, the app may plan a rest day and give only the reason for that, not that the run was taken away.
- **Undo** puts back exactly what stood before. It is there until one of the days is over, or something was done or changed since. The suggestion doesn't come back.
- **Two phones that use the same one** before they hear of each other never get a mix of both: the first one counts. If one used it and the other said "Not now", it was used.

### How far the check is

**The check of a day is built in the [Rust core](architecture.md#the-rust-core)** (`WeekCheck`), all but the smaller version. On the phone `RustWeekCheck` in `apple/RustRules` asks it, with [what the phone can tell it](#what-the-phone-tells-it). It takes days as data, wherever they come from, and gives each day from today on its word, with the reasons as values.

**Each day is asked of the daily rules themselves, as on its own morning,** with the days before it done as planned. So there is no second version of a rule that could be looser, and a new rule for the day holds here by itself. Only the rules between days (W1 to W7), how far the week goes in all, and what a plan means in kilometers and minutes are its own.

**What nobody can know yet is asked twice:** once with the best answers (being ill has passed tomorrow, and no sore spot hurts any more) and once with none.

| Word | When |
| --- | --- |
| **Fits** | It is inside every limit of that morning with both, and breaks no rule between days |
| **Fits, but** | Only advice is against it: a rule of the week, easy days after being ill or a race, a run in the week before one or in its place, a week well over the usual one, longer than they have time for on that weekday, or this morning's caution. **Or only silence is against it, and that is never fine.** If all it needs is that the check-ins of a sore spot say that nothing hurts, that is the reason. Everything else is ["not known"](#what-is-not-known) |
| **Not possible** | Even with the best answers it is outside what a person can't go past by choosing something else: sore spots, the distance cap, a break, an emergency sign, race week and the time they have today. Or nobody knows how far the run goes, or there is a race on that day |
| No word | It is a race, or the day isn't clear: its workout or its length is missing, it is longer than a day or 1,000 km, or nobody can read it |

**The words hold only for the whole plan, as it was asked.** Without Thursday's easy run, Saturday's long one may be too much of its week, or the first one after a break. So:

- **Ask again after each tap,** with the days as they will really be: what was taken, what stays as it was, and what the app puts on an open day.
- **Ask once more before saving.** Only those words count.
- **Ask again after a day that was missed or went another way,** for the same reason.
- **Leave out what is done today.** The log has it already, so in the plan it would count twice.
- **Ask the daily rules every morning,** also about a day that fit. The words hold for good nights, and as long as nobody gets ill or sore. Only the rules of that morning know.
- **Ask for every day from today to a Sunday.** One that is missing counts as one that nobody knows.

What it does with a plan:

- **"Made smaller" comes later.** Until then such a day is not possible, with what it is over.
- **A day that isn't possible stays open.** For the days after it nothing is done on it, so a run that is too long makes no room for a longer one. If several runs are too long only for their week, the longest one is left out first, and the others are looked at again.
- **After a day that isn't clear** the next day counts it as a hard one with a lift, and no training in the 6 days after it just "fits". After a break, and for how long a run may be before it is a long one, such a day counts for a month. So does a run that was saved without a distance.
- **A day that hasn't synced** makes the days after it "not known" too. Where someone qualified set how many runs 7 days may have, it counts as one of them, so a run can be not possible until it has synced.
- **The nights to come** aren't known either, but they make no day "not known": that would be every day. Each later morning is asked as one before the night is in, when [the plan stands](recommendation.md#missing-data-and-the-first-weeks). A bad night makes the day easier when it comes.
- **With a sore spot that still hurts a little,** most days from a week on only need good check-ins: one a week keeps it `managed`, and without any it is `watch`. "Good" is that nothing hurts. If it still hurts a little then, the rules of that morning may allow less.
- **How far a run goes** follows from the person's own usual pace. **Without one, a run in minutes has no distance and is not possible.** Hard parts count as further than easy ones, and further still if a recent result says so. A hard run in minutes needs its steps.
- **How long it takes** follows from the same pace. Without one, a run on a day with a limit on time is "not known".
- **A run is long by how far it goes,** whatever the plan calls it: at least 80% of the longest and 1.2 times the usual one.
- **A week more than `week_step` over the usual one** never just "fits". That is the 10%, or 1.5 km if that is more, that the app's own weeks may grow by. Nor does a day on which this week's running or load is so far over the usual that it is [a caution point](recommendation.md#caution-points), and on Relaxed a week over the usual load. Without a usual week it is "not known".
- **A race counts for the days around it,** the one they train for and one that is only in the plan: light lifts and then none before it, and easy days after it. Without its distance it counts as a marathon. **Another run on its day isn't possible,** nor is a long run in the 7 days before it. Where someone qualified set how many runs 7 days may have, the race is one of them. A run that leaves none for it "fits, but", because [a person can choose it all the same](recommendation.md#after-seeing-someone).
- **A lift** says nothing about how heavy it is. On a day that allows only a light one, or spares a sore spot, the app sees to it and says so: "fits, but". It counts as leg lifting, also a short one. Without minutes it takes what time is left.
- **A walk is rest,** unless it is longer than 90 minutes. It may stand beside anything.
- **A share of the week** is taken of the week that is asked about, from Monday to Sunday, with what was done and without what isn't possible. With one or two runs in it, it is taken of the usual week before the joint was sore, if that is more, [as in the app's own weeks](recommendation.md#pain-and-injuries).

**What is still missing:**

| Part | There is | Only in Swift | Until then |
| --- | --- | --- | --- |
| **The smaller version** | `gate::today::pass` makes one run shorter or refuses it, and `gate::week::pass` does it for the rest of the week. Both are proved. Rounding down is there | Which shorter session to take, with its steps (`RunLengths`, `QualitySession.sizes`), and walking breaks | Not possible |
| **How much shorter runs are [before a race](recommendation.md#building-up),** and the weeks that a race plan makes | | The race plan | In the 7 days before it a run "fits, but", with race week as the reason. From 14 days before a half and 21 before a marathon it is "not known". Earlier, only the usual week counts |
| **How much of the week is hard** | Whether hard runs are far enough apart | | **Nothing says so.** A plan can hold more hard minutes than the [20% of the week](recommendation.md#building-up) that they should stay under |
| **How much less than planned,** while a sore spot asks for 80% of it | | What the app itself would have planned | "Fits, but" |
| **Whether walking breaks come often enough** | Whether there are any | The steps of each week | With some "fits, but", without any not possible |
| **A ride in kilometers** | | | It has no minutes and so no load: "not known" |
| **Which hard session is due** | Whether hard runs are due at all | `HardSession.fewestRuns` | |
| **What a person's choice changes for one kind,** such as a light lift on a day without one | | `Decision.byHand` | |
| **What is in a lift** | Whether it may be, light or not, and what to spare | Its exercises, and a short one | |

- **What a level makes of the week comes from outside:** how many days of training a week has at most, and whether a day may have two workouts.
- **The gate has no way in yet.** What turns the log into its input is only in a test (`rules/tests/support/gate.rs`).

#### What is not known

**The reason says what is missing,** and what the person can do about it if they can (`Unknown` in `week.rs`, with its line in `Reasons.swift`):

| Not known | When | Group |
| --- | --- | --- |
| **What a day will hold** | It has no plan yet, or none that is clear, and it is one of the 6 days before, or of that week where a limit is a share of it. In a week that the app hasn't planned yet, that is every day that the suggestion leaves out or that the app can't take | With a sore spot or an illness |
| **What was done on a day** | It hasn't synced | The same |
| **How far a run went** | It was saved without a distance | The same |
| **How short runs have to be near a race** | From 14 days before a half and 21 before a marathon, or if the race is in the same week | The same |
| **When they will be well again** | They are sick, and the day only fits if it passes | Always |
| **What is usual for them** | Too little of their training is known, or there was too little | None |
| **How long it takes** | Without a usual pace, on a day with a limit on time | None |
| **How long a ride takes** | It is given in kilometers | None |

- **Several days of one kind are one line.** A single one is named: "Wednesday has no clear plan yet, and this depends on it."
- **Beside a clear reason,** a day without a plan, a run without a distance, the usual week and the ride's time aren't said. They add nothing there, and the word stays "fits, but". They are said all the same with a sore spot, an illness or after a break, because a limit may rest on them, and beside "it fits if nothing hurts", which would promise too much alone.

### What the phone tells it

**The same that the daily rules get in Swift,** with today's answers in it, and without what was taken from a suggestion before. Without a past that is long enough, or while a sore spot may still come from the server, no day has a word. If the core gives no answer, neither.

**What the phone knows and the core has no word for gets the careful answer:**

| The phone knows | The check |
| --- | --- |
| **A lift is a light or a short one** | It counts as a full one |
| **The user wants rides instead of runs for now** | Each run "fits, but", and the line says so |
| **Somebody wants only one run a week,** and a week has more. What is done counts, and a day that nobody knows counts as a run | The careful start asks for two a week, as for everybody else |
| **A run is dated tomorrow,** because the person flew west after it | It counts from tomorrow on. The app's own pick doesn't know of it before that either |
| **A rest day is open,** because another day was missed or recovery is very good | It isn't one of their days: "fits, but" |
| **The plan to a race is on hold** for a sore spot | The race still counts for the days around it |
| **A run has a time and a distance** | The distance counts, as in the run that the app would make. For a ride, a walk or a lift the time does |
| **A part of a run has no length,** or ends at a tap | The day isn't clear, so it has no word |
| **A short run that nobody planned** | It counts as one of the week's runs |

- **The time of a weekday is advice.** Nobody can tell the app yet that today has less.
- **Each reason has a line, the daily rule behind it, and the group that it is [shared](questions.md) with** (`Reasons.swift` in `apple/RustRules`). One from pain, being ill, sleep or the heart names its group, also if it is only part of why. If it is from two groups, the more private one is named. With a sore spot, so do the distance cap and [what isn't known](#what-is-not-known) about days and runs.
- **Only a reason that is a daily rule has the rule.** It is kept with the day, so [that rule doesn't change the day again](#what-is-used). "Right before a race" and "too few rest days in that week" have none: whoever was told of the race knew nothing of a hard ride on the day before.
- **"It fits if nothing hurts on all the mornings until then"** is the line when only check-ins are missing.
- **The test that matters** (`MorningTests`): invented people of 13 kinds on a real database get random plans. Each day that fits is then put to Swift's own daily rules on its morning, with the days before it done, and none may be forbidden there. So it also finds a value that got lost on the way.

## Three ways to it

| | How | Needs | Step |
| --- | --- | --- | --- |
| **Copy and paste** | "Plan with Claude" puts the last weeks and how to answer into one text, to share with the Claude app. The answer is copied back with "Paste a plan" | **No server and no key** | 58 |
| **Inside our app** | The same talk on a page of ours. The tools run on the phone, and the phone calls Claude with the person's own key | No server. The person's key, the rules in Rust on the phone, and [the page that asks](questions.md#the-page-that-asks) | 59 |
| **From the Claude app, by itself** | A connector (MCP) with the same tools. The proposal is in our app the next time it has a connection | **The server, live** with real data, so OK 4 and OK 5 | 60 |

### Copy and paste

**Pasting has no screen: the owner chose the [connector](#from-the-claude-app) (2026-12-31).**

**The first half is built, but not shown yet:** the page that asks and the text, only in debug builds with invented data. Of "Paste a plan" [the reader](#what-the-reader-reads) is built, in the Rust core. No app uses it yet.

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
- **Built with invented data only** are [the route](architecture.md#claude), the tools, the proposal and its screens, [what using it does](#what-is-used), and the phone's side of the yes. All of it is off in release builds, and no server is live. The app still needs the check.
- **Off until the person says yes on their phone.** That is [a yes of its own](questions.md#a-new-yes-for-the-connector), because then the server answers whenever Claude asks.
- **The check runs on the phone,** so Claude can't say at once whether a week fits. `week` tells it later what was used and what the app changed.
- **Cutting it off** is one switch in our app, and one in Claude's settings.

## Text from outside

A pasted text and a proposal are data. They can only become the fields above. What Claude writes about its reason in a proposal is cut at 200 characters before it is saved, and never said back to it. A sentence in them is shown as text, never as a link or with its Markdown, and never as the app's own words, because it can be written to sound like them: all of it beside a draft, and at most 200 characters on a day. If it speaks of pain or illness, the app's own state still counts, and its line stands above it.
