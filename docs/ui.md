# UI design

How the iPhone and Apple Watch apps look, read and behave. "The app" is a placeholder name.

The pictures are in [mockups/index.html](mockups/index.html). Open it in a browser, best on a phone. It needs no server and loads nothing from outside. The runner, dates and numbers there are invented and tell one story, so they agree from screen to screen. The watch lift and the watch run can be tapped through.

[mockups/round-2.html](mockups/round-2.html) shows [the wall](#the-wall), with a week you can rearrange, and four more release 1 screens: Change today, a day that's getting worse, "I saw someone" and settings.

[recommendation.md](recommendation.md) owns the rules and [architecture.md](architecture.md) the data. If this page disagrees with them, they win. [food-and-weight.md](food-and-weight.md) says what the food piece of the week means, and [records.md](records.md#where-it-shows) what the screens about bests and progress say. Filming a jump and bar speed are in [measuring.md](measuring.md), not drawn yet. [plan.md](plan.md) owns the order of work.

**Contents:** [Principles](#principles) · [Navigation](#navigation) · [Releases](#which-release) · [Phone](#phone-screens) · [The wall](#the-wall) · [Sore spots](#sore-spots) · [Something feels wrong](#something-feels-wrong) · [Watch](#watch-screens) · [Watch lift logger](#watch-lift-logger) · [Taps](#taps-for-the-key-jobs) · [Look](#the-look) · [Accessibility](#accessibility) · [Missing data](#empty-missing-and-stale-data) · [Settled during design](#settled-during-design)

## Principles

1. **One answer, one reason.** The first thing on every surface is today's workout, then one plain sentence. Everything else is below it.
2. **The picture is the workout.** Every session is drawn from its own data. Nothing is decoration only, except the scenes on easy, long and rest days.
3. **Color says what kind of day it is, never good or bad.** Red appears only for "stop and see someone" and emergencies.
4. **In the gym, one tap.** The button for what usually happens next is the biggest thing on the watch, always in the same place.
5. **Say what counts.** A skip, an early finish and a missed set are different things, and the screen says which one it is.
6. **Firm about few things.** A sore spot isn't an alarm. The few signs that matter get a clear stop, said once.
7. **Missing is not zero.** Say what isn't there, and what the app did without it.

### Words

- Short, plain, second person. Lead with what happens today, then why.
- Numbers come with what they mean: "9.5 mi, usually 12.5", not "0.76".
- Leave out internal names: ACWR, RMSSD, caution points, `managed`. Say "running, last 7 days", "heart rate variability", "caution signs", "managed well".
- Never "failed", "streak", "overtrained" or "injury". A missed set is "missed 1 rep". A sore spot is "left knee".
- The app never names an injury or says what is wrong. It says what the user reported and what happens next.

| State in the rules | What the user reads |
| --- | --- |
| `watch` | Being watched. "New, being watched" the first time |
| `managed` | Managed well |
| `worse` | Getting worse |
| `stop` | Stop and see someone |
| `resolved` | Settled |

| Recovery score | Label |
| --- | --- |
| 55 and up | Ready |
| 35 to 54 | Low |
| Under 35 | Very low |

## Navigation

**Phone:** five tabs, added as their release ships. A tab with nothing in it yet is hidden, not grayed out.

| Tab | Holds | From release |
| --- | --- | --- |
| Today | The pick, why, how you feel, change today, this week's strip | 1 |
| Body | Sore spots, then recovery, running and lifting load | 1 |
| Plan | The week, the month and [the wall](#the-wall), with the goal on top | 2 |
| Lift | Workouts, exercises, gym setup, import | 3 |
| History | [Progress](records.md#where-it-shows), then runs and lifts as wall, list and calendar | 2 for Progress, 3 for the rest |

Settings open from the ⋯ button on Today. A running lift takes over the whole phone screen, with no tab bar. Leaving it shows a small bar above the tabs that brings it back.

**Watch:** one vertical list of pages, turned with the Crown: today's pick, its steps, how you feel, sore spots, change today. Opening the app always lands on the pick. During a lift it lands on the current set. While a run is out in Apple's app, it lands on "Out on your run".

## Which release

| Release | Phone | Watch |
| --- | --- | --- |
| **1**, first wrist version (step 7) | Today without a score, Change today, sore spots, visits, "Something feels wrong", setup, settings | Pick, steps, Start, feel, sore spot check-in, "Something feels wrong", lift day without sets |
| **1**, after steps 8 to 10 | Recovery, load, sore spot charts | Score in the reason, complication, Smart Stack |
| **2** | The week as a row, rearranging it, month, the wall with or without a goal, "too tight", road to race day, Progress with bests | "Move to tomorrow", the brick laid after a run, the week's row on a rest day |
| **3** | Workouts, exercise settings, live lift, History with its wall, charts, import | The lift logger, Always On for lifts, the brick laid after a lift |

Only Today and the check-in must follow this page closely in step 7. The other screens may be plain system lists at first.

There is no wall in release 1. Today's strip of seven small shapes stays as it is in every release.

## Phone screens

### Setup

**Purpose:** get to a week that is the user's own, in a few taps. Nothing assumes that they run.

1. **"What do you want in your week?"** Five [starting mixes](recommendation.md#the-mix), each with its week as small shapes and one line: Get moving, Strength, A bit of both, Riding, Running. None is chosen in advance. A bit of both asks "Runs or rides?"
2. **"Your week":** one line for each kind, with − and +. Zero is a normal answer.
3. **When:** the days and the time on them, days a week, and what to do on days off.
4. **Only what this week needs.** With runs: the heart rate limit, and "What was your longest run this month?" with "I haven't run". With a long run: its day. With rides or walks: how long. With lifts: "Do your lift days always train legs?" Without lifts, one line: "Two short lifts a week are worth it for anyone. You can add them any time."
5. **The first week,** laid out on its days. What doesn't fit is said there: "Five workouts on three days. This week leaves out a walk and a ride."

From release 2, the first page also has "Training for a race?".

### Today

**Purpose:** answer "what workout should I do today?" in two seconds.

From top to bottom:

1. **Color field:** date, name of the workout, one or two lines of what, and its shape. The shape of a run marks the easy parts with minutes.
2. **The reason,** one sentence from the engine.
3. **What to do now.** Run: "Ready on your watch. Open the app there and tap Start." The phone can't start a run, so it shows no Start button. Ride or walk: "Start it in the Workout app. It shows up here by itself." Lift from release 3: a Start button.
4. **How do you feel?** Fine, Tired, Ill. Below it, always: [Something feels wrong](#something-feels-wrong).
5. **What went into this:** recovery, sleep, the week so far, sore spots. With runs in it, the last 7 days of running. Each row opens its detail.
6. **What would change it:** up to two lines.
7. **This week:** seven small shapes, today marked.
8. **Change today.**

| State | What differs |
| --- | --- |
| Quality day | The shape shows each hard part |
| Easy, because of caution signs | The reason names them. "What changed" says where the dropped session went. The signs are listed with their values |
| Long run | Says how it compares with the last one, and shows today's limit |
| First runs | "Run 1 minute, walk 2, seven times." The reason says which week of the start it is |
| Ride or walk | The minutes, and for a ride the heart rate limit |
| Rest | "Nothing to do. A walk is fine.", then tomorrow |
| Lift, releases 1 and 2 | "Lift", the user's own minutes, "as usual" or "light". If the rules send `avoid` or `go_easy`, that line comes before the reason. "Log it in StrongLifts. It shows up here by itself." Afterwards one question: "Did you train legs?" |
| Lift, release 3 | Each exercise with its weight and why, and "Time you have" with the cuts shown before the start |
| Getting worse | No run. The reason says which spot, with the user's own numbers. See [below](#a-day-thats-getting-worse) |
| Stop | No run anywhere, and no ride unless a visit allows it. A red sign, the reason and "I saw someone" |
| Emergency | Only the [stop screen](#something-feels-wrong) |
| Done | "Done for today", what was done, and tomorrow's pick |
| Race day | The race, its shape and the race plan. A poor night is shown but changes nothing |

**The log card** is there only for someone who turned on an [optional log](food-and-weight.md#optional-logs). From 6 PM it sits under "What went into this": "How was today?", with Good, Okay and Rough. After a tap it becomes one line, "Today: Good", with Protein and Drinks below it if they are on, and "Say more". Tapping an answer again changes it. An answered card, an unanswered one and no card look equally calm: no color for an answer, no count, no reminder.

**Change today** opens a sheet: Easier, up to two swaps, Something else, Not today. One tap each, no reason asked. With a `stop` there is no run in the list, and none under Something else.

- Each line has the small shape, the name and one line of what: "2.5 mi, about 27 min".
- After a tap the sheet says what happens to the rest of the week: "The easy run moves to tomorrow and quality to Thursday." It has Undo and Done.
- **Harder** is under Something else, as "Harder than today's pick". The first tap shows the reason for today's pick. The buttons are "Keep the easy run" and "Do the quality run". It isn't shown again that day.
- **With a `stop`** the sheet starts with why: "No runs until someone has looked at your knee and you've recorded it here." It names what the user does. Without runs in the week it says "No rides", or "No lifts that load your knee". It ends with "I saw someone". A lift says to skip anything that works the area.

#### A day that's getting worse

Today shows the lift or rest that the rules pick, and in this order:

1. "Your left knee is getting worse, so there's no run today." Below it, the numbers: "It reached 5 on Sunday's run, over your limit of 4, and it was still at 3 this morning."
2. **What brings running back:** "Two mornings in a row at 2 or less", with the earliest day. Then "one short easy run", with its longest distance.
3. How do you feel?, with "Something feels wrong" below it as always.
4. **What changed:** the runs that are off this week, and that they aren't made up later.
5. **See someone:** after two weeks like this, and sooner for any of the stop signs, which are listed in words. A painful calf that's swollen, warm or red is "the same day".

Without runs in the week, the same page is about what they do: "so today's lift leaves it alone". Part 2 says when normal lifts or rides are back.

It isn't red. Red is for `stop`.

### Settings

From ⋯ on Today. It holds what setup asked, the user's data, and nothing the app can work out by itself.

| Group | Rows |
| --- | --- |
| Your week | How many runs, rides, lifts and walks, days you can train, time on those days, long run day, two workouts in a day, "Ride instead of running for now" |
| Lifting | Time for a lift, "Lift days always train legs" |
| Easy runs and rides | Heart rate limit, with where it comes from. Length of a ride or walk. Units |
| Optional logs | The day, with Protein and Drinks. The week's food question. Keep my words. All off at first, each with "Never show this" |
| Your data | What the app found, Apple Health access, save a copy, bring in a copy |
| About | How today's workout is picked, days left on this test version |

Rows for a kind that isn't in the week are hidden. A change to the week shows the days left, laid out again, before it's saved. A kind that's new says how it starts: "The first runs are 20 minutes, mostly walking."

"Save a copy" says that sore spots, check-ins and answers are only on this phone, and when the last copy was made. The last line is "This is a training aid, not medical advice." There is no setting for pain limits: only a [visit](#stop-and-see-someone) changes them.

### Body

**Purpose:** what the app knows about recovery and load, never mixed into one number.

- **Recovery:** the score with its word, a sentence, 14 nights as dots with the Low band shaded, then the two parts, each on a track with the user's usual range. Sleep sits below with "Counted on its own, not in the score".
- **Running:** miles a week as bars, this week's plan hatched. Rows for the last 7 days, the usual week, the longest run in 30 days and the most to run today, with why when it isn't obvious. Hidden for someone with no run in 28 days and none planned.
- **Lifting:** hard sets for legs, push and pull in the last 7 days, with a dashed line at the aim of 4. From release 3.
- **Sore spots:** open ones with their state, and "Something else is sore".

### Plan

Three views, Week, Month and Wall, picked at the top. All three draw the plan as [the wall](#the-wall).

**The week.** From top to bottom:

1. "17 miles and two lifts. Easy run today." Or "Three lifts and a walk. Rest today."
2. **The row,** full width, Monday to Sunday, with today marked. A strip of last week's row shows below it and of next week's above, so it sits in the wall.
3. **Seven lines,** one per day: date, name, distance or minutes, and Done, Today or Changed. A line opens Move, Skip and Change. If something was dropped or changed, a sentence says what and why.
4. **Rearrange.**
5. **Goal:** the race, "Row 7 of 16" and the verdict. Without one: "Training for a race? Add it".

**Rearrange.** The week's seven pieces as a puzzle. Days that are over don't move.

- **Drag** a brick onto another day, and the two days trade places. The sentence at the top answers while the finger is still down.
- **It fits:** a check and what else moves. "That fits. Rest moves to Thursday."
- **It doesn't:** a lock and the rule in plain words, with both workouts and the day named. "Lift B would be on Thursday, the day after Lift A. Lifts need a day between them." The day is hatched, and the brick goes back when let go. No red, no shake, no buzz.
- **Without dragging:** tap a brick. A list shows every day left. Days that fit say what else moves, and the others show the lock and the reason. Tap one.
- "Put back" returns to the plan as it was. "Done" keeps the week.
- A move that is allowed but goes against a wish, such as the long run on a Friday, says so and goes through.
- Moving a workout never changes how much there is. Skip and Change do that, from the day's line.

| Rule | What it says |
| --- | --- |
| W1 | "Hard runs need a day between them." |
| W2 | "That lift works your legs, and the long run needs them fresh." |
| W3 | "Lifts need a day between them." |
| W4 | "No lift on the long run day." |
| W5 | "That would be seven days without rest." |
| W6 | "Leg lifting stops two days before the race." |
| W7 | "You keep Mondays free." |

In release 2 the app can't see what is in a lift, so every lift counts as leg lifting. Fewer moves fit, and both lifts are called "Lift".

**When a sore day changes the week.** The same row twice, Before and Now, with the reason first: "Your knee was at 3 on Sunday's run. Hard runs wait until it stays at 2 or less." Then "What's different" and "What stays". The changed brick has the cut corner. This opens from the line that says the week changed.

**The month.** Five rows of the wall, with the week that has today framed. A tap on a row shows what was in it below, such as miles, the longest run and lifts.

**Setting a goal.** One page: race, date, just finish or a target time, and what it adds to the week, with − and +: "A 5K adds two easy runs. They take the place of two walks until the race." "Check the date" gives the verdict. If the target is quicker than the prediction, the row says so and blocks nothing.

**The date is too tight.**

1. The title says so: "June 27 is too soon for this one".
2. One sentence with the number behind it.
3. The wall that a safe build-up needs, with a line at race day. The rows that don't fit stick out above it, dashed. Below it, the longest run by race week and the one that's needed.
4. What holds it back, for example a sore knee slowing growth to 5% a week.
5. The ways on, each with its own verdict: a shorter race that day, a later date (first "thin", first "on track"), the same day but just finishing, go ahead anyway.

The best option is chosen already, and the button names it: "Use the 10K". "Go ahead anyway" states the risk there, once. Verdicts are a word with an icon: On track (check), Thin, Too tight, Best effort, On hold.

**The road to race day.** The [wall](#the-wall) with the race on top. Its detail screen has miles a week as bars, lighter weeks pale, race week last. Then the target against today's prediction, and when the app checks again.

### Lift

**Workouts.** A and B as tabs, the shape of the whole workout, exercises that can be dragged, hard sets for each muscle group, and which workout is next and why.

**Exercise settings.** Straight, Top set or Ramp, drawn as blocks at their real proportions. Then sets, reps, back-off drop, step, what happens after three misses, rests, and swaps for a sore spot. The swap list leaves out exercises that load the same area.

**A lift in progress.** Every set of every exercise is a block, and the blocks are the buttons.

- Tap a block to log it. Tap again to take off a rep. Hold for weight, notes and delete.
- Logged blocks are yellow, the next one has a dark outline, warm-ups are narrower.
- The rest bar at the bottom drains, names the next set and has "Go now".
- When the watch runs the lift, the phone follows it, and taps on either count.

**One exercise over time.** A sentence first ("Your top set went from 155 to 180 lb since mid-December"), then Top weight, Est. max or Volume, then [bests](records.md#lifts) and sessions. An estimated max says which set it came from, and stands apart from what was lifted.

**Import.** What was found, what needs a decision, what will be added, and the starting weights, all editable. Nothing is saved before "Add 46 lifts". It says that short sets aren't marked as missed, because the file can't tell. Undo removes the whole batch.

### History

**Progress** comes first: a few cards with the best, how it changed and the next mark. [records.md](records.md#where-it-shows) has the content. Its look isn't drawn yet.

Below it, three views, picked at the top. **Wall** is the first: the weeks already done, newest at the top, one row a week with its date.

- **Tap a brick** to open the workout. It grows into the picture Today showed that morning, with what was done below: time, heart rate and the sore spot for a run, sets and weights for a lift. If it was changed, one line says from what and why.
- **Tap a date** for that week as seven lines. Each opens its workout.
- **A workout that wasn't done** opens too: "Easy run, not done. Nothing moved, and nothing is owed." It has "I did it, but it isn't here", for a workout that didn't arrive.

**List** groups runs and lifts by week with totals. **Calendar** has one shape a day, and two small ones for two sessions. Filters in both: All, and one for each kind they have done. Planned days are pale.

## The wall

> **Direction chosen after round 3** ([mock-ups](mockups/fit/index.html)). The week is a few big, plain pieces that lock together: soft 3D blocks on the phone, flat pieces on the watch. Last night's recovery shapes today's opening, and [food](food-and-weight.md#the-food-piece) is the base they stand on. The outlines of the pieces are still being refined, and Month and the race view will get simpler. Where this section describes rectangular bricks with a drawing inside, the new pieces win. What the wall means, its states and what it must not do still hold.
>
> The phone draws the blocks with Apple's own graphics, never a web view. PixiJS and Three.js are for mock-ups only.

A picture of the training weeks, on Plan and History. Each week is a row, each workout is a brick, and a race is the top of the wall. It shows what the plan and the records already say. It has no rules, points or rewards of its own.

### How it's built

| Part | What it means |
| --- | --- |
| **Brick** | One workout: a full rectangle in the color of its day, with the workout's shape inside. Today's big picture is the same brick close up |
| **Width of a brick** | Its share of that week's minutes |
| **Height of a row** | The week's minutes. So a brick's area is its time, a full week is a tall row, and the longest workout is the widest brick |
| **Rest** | The mortar: a wide joint. It counts as done from that morning, with nothing to tap |
| **Lifts** | The cornerstones. On Month, Wall and History they hold the two ends of the row. Lift A is one tall block and two lower ones, Lift B three equal ones |
| **Race** | A bar across the top, with the name and date. The only part that isn't to scale |
| **Kinds of day** | Six: strength, easy cardio (an easy run or a ride), hard cardio (quality), long cardio (the long run), a walk, and rest. A ride and an easy run share a shape, and the words say which it is |

- **Two orders.** The week, the puzzle and the watch go Monday to Sunday, because days matter there. Month, Wall and History put the lifts at the ends and lay every second row the other way round, so the upright joints don't line up. That makes it read as a wall and not as a table.
- **Every row is as wide as every other.** A light week is a lower row, never a shorter one.
- **Sizes on a phone:** the week's row about 125 pt high. Month about 45 pt a row. A 16-week wall about 25 pt a row, with none under 11 pt, so it fits one screen with its title. A longer wall scrolls and opens at this week.
- With one lift in a week, that lift has one end. With none, the other workouts fill the row. A week of one kind, such as three lifts, is a full row like any other.

### States

Each one differs in form, not only in color.

| State | Looks like | Rule |
| --- | --- | --- |
| Planned | Outline, with a pale shape inside | |
| Done | Solid | |
| Changed | One corner cut off | Only when the kind of workout changed, by the app or by the user. Another day or another distance leaves no mark |
| Not done | A dotted upright joint. No hole | The row closes up and is a little lower. Nothing falls, turns gray or has to be filled later |
| Rest | Plain mortar when it's over, a thin upright line before that | |
| Extra | A brick like any other | It makes its row fuller, not taller. Rows are never higher than the week as first planned |
| This week | A frame around the row, and "Now" | |
| Doesn't fit | Dashed rows above the race day line | Only on "too tight" |

### What it must not do

- No reward for a full row, no count of rows in a row, no "perfect week". A small mark on a workout with a [new best](records.md#where-it-shows) is a note about that workout, and nothing looks missing without one.
- No sound, color or word that makes a week look bad. A quiet week is a low row, and planned lighter weeks look exactly the same.
- No warning on the wall. Sore spots, limits and verdicts have their own words and places.
- No gap that asks to be filled, and no empty slot after today that isn't planned.

### With a goal, and without

**With a race:** the whole outline shows from the first day, and fills from the bottom. When the plan is laid out again, the rows above this week are redrawn, and the rows below never change. After the race the top bar fills too, and the wall stays in History.

**Too tight:** the rows that a safe build-up needs are drawn as they are, and the ones past race day stick out above the line: "A safe build-up needs 20 rows. There's room for 16."

**No goal:** the last twelve rows, this week and the next one. No top and no empty space above it. "Your wall", and nothing that says a race is missing.

**A goal on hold** (a sore spot at `stop`): the rows already laid stay, the bar on top says "On hold", and no outlines are drawn until running is back.

**Before the app:** workouts from Health have no plan behind them, so they are solid and nothing is shown as changed or not done.

## Sore spots

These follow [Pain and injuries](recommendation.md#pain-and-injuries). Two things matter most here: every sign can be told apart, and the usual answer stays quick.

### The check-in

Three answers on one page: worst during the last session, this morning, and "Any of these?". The scales are 11 buttons, so each number is one tap.

**"Any of these?" always lists the signs in words, above the buttons,** so that None is an honest answer:

> Limping, swelling, a warm or red calf, giving way, locking, numbness, a pop, or sore to walk or hop on.

**None** and **Yes, something** follow. None is one tap and ends the questions. Nothing is chosen in advance. Yes opens these choices, and more than one can be picked:

| Group | Choice | Leads to |
| --- | --- | --- |
| Limping | Only when I run or train | `worse` |
| | When I walk too | `stop` |
| | Can't put weight on it | `stop` |
| Swollen, warm or red | A little swelling | `worse` |
| | A lot, or it came on fast | `stop` |
| | One calf sore, and swollen, warm or red | `stop`, "Get this checked today" |
| Sore to walk or hop | Walking hurts, no limp | `worse` |
| | Dull ache when I hop | `worse` |
| Something sudden | Gave way or locked | `stop` |
| | A pop, with sudden pain | `stop` |
| | Numb or tingling | `stop` |

- **Shin, foot, hip and groin:** the four [bone questions](#opening-a-sore-spot) take the place of "Sore to walk or hop" as the first group, and the sentence starts with "One sore spot on the bone, pain at rest or at night". "Dull ache when I hop" stays. Any yes to a bone question is a `stop`.
- **For a calf,** the calf choice comes first.
- The choices never show what they lead to, so nobody picks the milder one to keep a run.
- A 7 or more on either scale is a `stop`, whatever the signs.
- Each sign is saved under its own name in `signs_json`.

The result shows at once, before Save: "Fine to run as planned", "Easy only", "No run today" or the stop screen.

### Stop and see someone

A red sign, "Stop running for now" (without runs in the week: "Stop and see someone"), and the reason in the user's own answer: "You're limping when you walk." Then:

- what still works: lifts that don't load the area, and what is skipped without counting as a miss
- "I saw someone", which opens the visit form
- "Change this check-in", for a mis-tap

For the calf signs the title is "Get this checked today" and the text says to call a doctor now. For a possible bone injury the title is "See someone before you run".

**I saw someone:** one page.

1. When, who (doctor, physio or other, never a name), and how sore it was that day.
2. **What did they say?** OK to run, OK with limits, or No running. "With limits" opens the limits: longest run, runs a week, most pain on a run, until when, no hard runs, no hills, exercises to skip. "No running" asks for an end date, and without one it lasts until another visit is recorded. It also asks "Is riding OK?"
3. **What they looked at:** the open signs, ticked. Each says what a tick does. "A little swelling: stays quiet for 28 days, unless the pain reaches 4." Signs that are never kept quiet say "Still means stop if it comes back."
4. What it is, optional.

The next screen says what changed: "Running is back, in steps." Then what is allowed from today, the dates when that can change, and the signs that still mean stop. It ends with "The app can't check a visit. It goes by what you enter."

### Opening a sore spot

From Body, or from "Something feels wrong". Two short pages.

**Page 1.** Area and side. "Is it new?": Yes, new or Had it a while. "Any of these?" as above. Then the bone questions:

- **Shin, foot, hip, groin:** a page of its own, "Could it be the bone?", with four Yes or No rows and one "No to all four" button. If walking hurts, the hopping row goes away.
- **Everywhere else:** one question, "Is it one sore spot on the bone?"

Any stop sign or bone yes ends the questions and goes to the stop screen. If all are no, one more question picks the limits, for example "Is it the heel or arch, worst with the first steps?" **Not sure** is always offered and always fine: "You get the careful limits for now."

**Page 2, only for "Had it a while".** How long, better, steady or worse, usual pain on recent runs, rides or lifts, usual pain the next morning. Then the result, in this order:

1. The decision: "Keep running, held steady for a week."
2. Why: "You ran three times in each of the last two weeks, and it settles by morning."
3. The next 7 days in numbers: all runs together, longest run, hard runs.
4. What comes after: three check-ins let it grow again.

If the answers and the run history disagree, it opens as "being watched" and says which part didn't match.

For soreness spread along the shin, the result also says that health services are more careful than the app, and offers "No running until it's pain-free".

### One sore spot over time

The state in one sentence, two dot strips with the limit as a dashed line (worst during each run, the morning after), what is allowed now, what would change it, and the history of states. The six-week suggestion is one line here and one message, and blocks nothing.

## Something feels wrong

The only way to report an emergency sign (R0), so it has to be easy to find without being alarming.

**Where it is**

| Place | Taps to the stop screen |
| --- | --- |
| Phone, Today: a line under "How do you feel?" | 2 |
| Watch, Today: last choice of "How do you feel?" | 2 |
| Phone, during a lift: a line under the last exercise | 2 |
| Watch, during a lift: in the ⋯ menu | 3 |
| Watch, during a run: open our app, which lands on "Out on your run" | 2 |

Apple's Workout app has the screen during a run, so our app can't put a button there. The user reaches ours with the complication, the Smart Stack or the Crown.

**What's wrong?** Emergency signs first, then the everyday ones:

| Phone | Watch, no scrolling |
| --- | --- |
| Chest pain or pressure | Chest pain, fainted or very short of breath |
| Fainted | (same button) |
| Very short of breath | (same button) |
| Back pain with numb, weak or tingling legs. *Or numb between the legs, or new bladder or bowel trouble* | Back pain with numb or weak legs, with the same small text |
| A sore spot | A sore spot |
| Just ill | Just ill |

**The stop screen.** "Stop now. Call 911 or your local emergency number. Tell someone near you." One red button calls 911. Where 911 isn't the number, the button is left out and the words stay, so the app never dials a wrong one. There is no "are you sure" before it, because the screen itself does nothing but show the words. The system asks before a call, as usual.

- Rest timers and haptics stop. Logged sets are saved, and the lift is paused.
- No run or lift is offered on either device, the complication included. "It has passed" closes this screen but doesn't bring training back.
- After "It has passed": "No more today. Talk to a doctor before you train again, even if you feel fine now." Today then shows no workout, only "A doctor says I can train". After that, one easy day comes first.

**A sore spot.** On Today it opens the check-in, or a new issue. On the watch a new spot can't be described, so running is off for today: "Describe it on your phone when you can." During a lift: "Stop front squat. Carry on with the rest?" It isn't a miss, and the check-in comes in the evening.

**Just ill** sets the feel to Ill.

## Watch screens

| Screen | Content | Main button |
| --- | --- | --- |
| Today, run | Name, one line of what, the shape, the reason | Start |
| Today, ride or walk | Name, minutes, heart rate limit for a ride, the reason, "Start it in Workout" | None |
| Today, rest | "Rest", the reason, tomorrow. From release 2 the week's row, with today's rest in place | None |
| Today, lift, releases 1 and 2 | "Lift", minutes, the reason, what to avoid, where to log | None |
| Steps | Each part with its effort or heart rate limit. Repeats are one block: "6 times" | None |
| How do you feel? | Fine, Tired, Ill, Something feels wrong | None |
| Out on your run | "The Workout app has it." | Something feels wrong |
| Run done | Distance and time, how the hard parts went. From release 2 the week's row, with [this brick laid](#a-brick-is-laid), and one line if it was a [new best](records.md#where-it-shows) | Check the knee, or Done |
| Check-in: number | One question, the number, − and + | Next |
| Check-in: signs | The sentence of signs, None, Yes | None |
| Check-in: choices | Four groups, then two or three choices each | None |

**The check-in on the watch** uses the same signs, words and results as the phone. After a run it asks the worst during it, and in the morning how it is now. Yes opens the four groups, then that group's choices, each on one screen. A `stop` answer goes straight to the result. Any other answer asks "Anything else?", because more than one can be true. For the four bone areas the first group is "On the bone".

**The run hand-off.** Start opens the run in Apple's Workout app. Depending on test S1, Apple's app may need a second tap. When the run is saved, our app matches it to the plan and asks about open sore spots. If S1 fails, the pick shows the distance and heart rate limit with "Start an outdoor run in Workout".

### A brick is laid

On the "Run done" screen and the lift summary, the week's row sits across the middle and the new brick drops into its place in about 0.6 seconds, with one short haptic. It adds no screen, no tap and no wait: the button works from the start. It happens once per workout. A workout that arrives later, from the phone or Health, is simply there.

**A rest day has no such moment.** The piece is already in place when the user wakes up, and there is no haptic. A buzz for doing nothing would ask people to look at the watch on the one day they don't need it.

### Controls

| Control | Use |
| --- | --- |
| **Digital Crown** | Turns pages. It changes a number only on a screen that is about that number (check-in, change weight), or after the reps were tapped. A small bar by the Crown shows when it's live. One click per rep, point or weight step |
| **Double Tap** | Always the main button: log the set, go now, done. Never used for None or for anything in "Something feels wrong" |
| **Action button** (Ultra) | Starts today's lift, then logs sets |
| **Haptics** | One short pattern when a set is logged, one longer one when rest ends, one when the app moves on by itself, one short one when a brick is laid. None for ordinary taps |
| **Always On** | See below |

### Complication and Smart Stack

- **Small:** the shape only. **Large:** name, one line of what, and the shape. A stop shows the octagon sign and "No run". A rest day shows the flat bar and "Rest".
- Never yesterday's pick. If there is none for today: "Open to see today".
- The Smart Stack card adds the first part of the reason and moves up in the morning and at the user's usual training time.
- Tapping either opens the pick.

## Watch lift logger

It must be at least as quick as StrongLifts. The [speed table](architecture.md#speed-requirements) is the test. Tap through it in the mock-ups.

**The set.** From the top: ⋯ and Undo, exercise and which set, a row of blocks for all its sets, the weight with a ± button, plates a side, last time, and the big button: "✓ 5 reps". One tap logs the set with the planned reps and starts the rest. Warm-ups work the same way, with no rest after them.

**Rest.** The color drains from the screen as time runs out, so it can be read without reading. Below the clock: the next set, its plates, and last time. With [bar speed](measuring.md#bar-speed) turned on, one line with the last set's speed. At the bottom:

- **Left:** the reps just logged. Each tap takes one off, for a missed set. The first tap also gives the Crown to that number.
- **Right:** Go now.

The next set comes back by itself when rest ends.

**Three details that prevent mistakes**

1. For about 1.5 seconds after a set is logged, the whole bottom of the screen counts as the reps button. A quick extra tap can then never land on Go now.
2. Undo stays at the top left from the moment a set is logged.
3. After an exercise's last set there is no rest. Without a rest screen there would be nowhere to correct the reps, so a short **changeover** screen shows the reps button, next time's weight and the next exercise. It moves on by itself after about 8 seconds, or with Next.

**Missed reps.** The rest grows to 5 minutes, and a missed top set shows the lighter back-off weight at once: "Back-offs drop to 155".

**Change weight.** Tap the weight, turn the Crown or tap − and +, Done. A drawing shows the plates. If the top set changes, "Back-offs follow: 170".

**Skip or finish.** ⋯ opens: Skip (or Stop) this exercise, Do another first, Something feels wrong, Finish the lift. Skipping takes two taps. A reason can be given afterwards, on a screen that goes away after about 6 seconds. "Sore" opens a check-in. Finish says what it counts as: "8 of 12 sets done. That counts as a full lift. Nothing counts as missed."

**Summary.** Sets, minutes, the week's row with [this brick laid](#a-brick-is-laid), next time's weight for each exercise, and one line if there was a [new best](records.md#where-it-shows).

**Always On.** Same places, thinner and dimmer, no filled areas and no buttons drawn: exercise, weight, reps and plates, or the clock and the next set. The clock is system timer text. Raising the wrist or a tap brings the full screen back, and that tap doesn't log anything.

**Not saved.** If the store refuses a set, the button doesn't turn into rest. It says "Not saved. Tap again", with a long haptic. The confirming haptic comes only after the set is on disk.

## Taps for the key jobs

| Job | Taps |
| --- | --- |
| See today's workout and why | 0 from the complication, 1 to open |
| Start a run | 1 in our app, perhaps 1 more in Apple's (S1) |
| Start a lift | 1 |
| Log a set as planned | 1, or Double Tap, or the Action button |
| Whole Lift A, all 12 sets and 11 warm-ups | 24, with Start. Without warm-ups, 13 |
| Missed 2 reps | 2 more |
| Go before the rest is over | 1 |
| Change the weight | 2 and the Crown |
| Undo | 1 |
| Skip an exercise | 2 |
| Finish early | 3 |
| Move a workout to another day | Rearrange, one drag, Done. Without dragging: 4 taps |
| Check-in on the watch, nothing special | 2 and the Crown |
| Check-in on the watch with one sign | 4 for a stop sign, 5 for any other, and the Crown |
| Check-in on the phone, nothing special | 4 |
| Report an emergency sign | 2, or 3 in a lift on the watch |

## The look

### Three directions

| Direction | Idea | Why or why not |
| --- | --- | --- |
| **Effort shapes** (chosen) | Each workout is a flat silhouette: width is time, height is effort | The picture carries information, works at every size from a complication to a full screen, joins runs and lifts in one system, and still reads without color |
| Trail signs | Signposts, blazes and condensed letters on green | Friendly outdoors but odd in a gym, and the symbols have to be learned |
| Race number | A big number on a bib | Bold for races and intervals, but the big number says little on easy and rest days |

The last section of the mock-ups shows the two we passed on. The look is our own and takes nothing from StrongLifts' design.

### Shapes

- **Run:** each step is as wide as its minutes and as high as its effort out of 10. On one screen, all shapes share a scale.
- **Lift:** one block per set. Height is the weight against that exercise's heaviest set, raised to the power 1.7 so that back-off sets look different. Warm-ups are narrower and paler.
- **Rest:** a thin flat bar.
- **Small versions** are fixed drawings, one per kind of day. The five differ in outline, not only color.
- **Bricks** are these shapes inside a full rectangle. See [the wall](#how-its-built). A lift brick uses a fixed drawing with three blocks, because twelve real sets look like a barcode at that size.

### Color

One flat color per kind of day. No gradients, no shadows inside the app.

| | Easy | Quality | Long | Lift | Rest |
| --- | --- | --- | --- | --- | --- |
| Field, light | `#7CD3B4` | `#FF9470` | `#8FBCF7` | `#FFCE45` | `#DDE2E6` |
| Shape on it, light | `#0E5A45` | `#7D260C` | `#173F86` | `#644600` | `#4A545C` |
| Chart mark, light | `#12876A` | `#D8481F` | `#2F6FD0` | `#D9A000` | `#87939C` |
| Field, dark | `#0B3B2E` | `#55200C` | `#122E60` | `#463300` | `#23292E` |
| Shape on it, dark and watch | `#5CCBA6` | `#FF8558` | `#7FB1F5` | `#FFCB3A` | `#A9B4BC` |
| Chart mark, dark | `#14A07F` | `#D8481F` | `#4C8AE8` | `#C49300` | `#7D8992` |

| | Text | Second text | Background | Quiet fill | Line | Stop |
| --- | --- | --- | --- | --- | --- | --- |
| Light | `#14181C` | `#55606A` | `#FFFFFF` | `#F0F2F4` | `#DCE1E5` | `#B3261E` |
| Dark | `#F2F5F7` | `#A7B2BB` | `#0E1114` | `#1B2025` | `#2C343B` | `#FF8A80` |

- Buttons are the text color, not a day's color. On the watch, the main button takes the day's color.
- The chart marks were checked against each other for color blindness in both modes. The light lift yellow has low contrast on white (2.3 to 1), so a lift mark always has a label or a list beside it.
- The watch is always dark, with a black background.

### Type

The system font throughout, with Dynamic Type styles.

| Use | Style |
| --- | --- |
| Name of the workout, screen titles, the big number on the watch | Heavy, expanded width (`.fontWidth(.expanded)`), tight spacing |
| The reason | Title 3, semibold |
| Rows and text | Body |
| Second lines | Subheadline |

Numbers that change use fixed-width digits. Titles may wrap to two lines. Nothing is in capitals.

### Spacing and shape

- Phone: 22 pt side margins, 30 pt above a heading, 8 pt below. Rows at least 52 pt high.
- Rounded full-width buttons, 52 pt. Set blocks have a 9 pt radius.
- No cards inside cards. Groups are separated by space and thin lines. A quiet fill marks only a note or a control.
- Watch: 12 pt side margins. Main button at least 50 pt high, 64 pt for logging a set. Bottom corners follow the screen's curve.

### Charts

- One axis, never two. A sentence above says what the chart shows.
- Bars at most 24 pt wide, from zero. Weight and score charts may start above zero, because they use dots and lines.
- Dots have a thin ring in the background color. Reference lines are dashed and named at their end.
- Text is in the text colors, never a mark's color.
- No red and green zones. The only band is a gray one for "Low".
- Planned is hatched in charts and an outline on [the wall](#states), a lighter week is pale, a missed top set is a × at the weight tried and not joined to the line, a light day is an open circle left out of the line.
- A tap shows the value. The same values are always in a list on the screen.

### Pictures

Flat scenes on easy, long and rest days, where the shape alone says little. Never on a quality or lift day. They darken in dark mode and are hidden from VoiceOver. Without them the drawn fallback shows, so nothing depends on them. They are bundled with the app, never downloaded. The front squat drawing is a style sample only: exercise pictures aren't in the plan.

### Motion

The log button settles in 0.2 seconds, and the rest color drains steadily. A [brick is laid](#a-brick-is-laid) after a workout, pieces slide when the week is rearranged, and a brick in History grows into its workout. Nothing else moves. With Reduce Motion the drain goes down in 10 steps, the button only changes color, the brick fades in where it belongs, and pieces and screens change at once.

## Accessibility

- **Dynamic Type:** everything grows, up to the largest accessibility size. From the first accessibility size, rows with a value on the right stack it below, chips go one per line, and the 0 to 10 scale becomes a stepper. The color field grows with its text and the shape stays the same height.
- **Watch text size:** the name, the weight and the main button always stay on screen. Plates and last time move below the fold first.
- **VoiceOver, shapes:** a shape reads as a sentence: "Quality run, 42 minutes: 10 easy, 6 times 2 hard and 2 easy, 10 easy." A lift block reads "Front squat, top set, 185 pounds, 5 reps, not done", with actions for log, one fewer rep and change weight.
- **VoiceOver, the wall:** see [below](#voiceover-on-the-wall).
- **VoiceOver, watch lift:** focus lands on the main button after each change. The rest clock speaks at 60, 30 and 10 seconds, not every second.
- **Charts** use Audio Graphs, and the list below holds the same values.
- **Color is never the only signal.** Kinds of day differ by outline and name, verdicts and states by word and icon, planned and done by hatching in charts and by outline on the wall.
- **Contrast** at least 4.5 to 1 for text in both modes. Higher with Increase Contrast.
- **Touch targets** at least 44 pt on the phone. Two exceptions. In Rearrange the narrowest brick is 40 pt wide and 156 pt high. In History a brick can be smaller, so the date beside each row opens the same workouts as full-height lines. On the watch, 40 pt high, except the small top buttons, which get a larger touch area than their drawing.
- **Timed screens** (changeover, skip reasons) wait for the user when VoiceOver, Switch Control or AssistiveTouch is on.
- **Haptics and sound:** end of rest is a haptic, a screen change and, if turned on, a sound.

### VoiceOver on the wall

Rows come first and bricks second, so nobody has to swipe through 80 bricks.

| Where | What it says |
| --- | --- |
| The wall | "The wall to the 10K. 16 rows, six laid." |
| A row | "Week of April 12, lighter week. 12 miles, 2 lifts. All done." |
| A row with a change | "Week of March 29. 15.25 miles, 2 lifts. All done. One run was changed." |
| A row with a workout not done | "Week of March 22. … 1 run not done, and the row closed up." |
| A brick (Week, History) | "Easy run, Tuesday, March 30. 4.5 miles, 50 minutes. Done. It was going to be a quality run." |
| A planned brick | "Long run, Sunday, April 25. 7.25 miles, 81 minutes. Planned." |
| Too tight | "A safe build-up to the half marathon has 20 rows. The day comes after 16, so four rows don't fit." |
| A brick laid, on the watch | "Quality run done. 4.75 miles in 49:50." The row adds "Two of five workouts done this week." |

- On Month and Wall each row is one element. Its action "Show days" opens the week as lines.
- **Rearranging:** each brick has one action per day that fits, "Move to Saturday". Double-tap opens the list, which also has the days that don't fit and why. The answer is spoken after the move: "That fits. Rest moves to Thursday."
- **Larger text:** at the accessibility sizes the bricks keep their size. The lines below grow, and they hold everything the picture says. Rearrange then opens as the list.
- Voice Control and Switch Control use the list too.

## Empty, missing and stale data

| Situation | What shows |
| --- | --- |
| Before any Health access | "Hello", why Health is needed, "Choose all data, not only the last 30 days", one button. Then what comes when: a pick today, a score after 14 nights, and with runs, running load after 28 days |
| No permission, or nothing found | "No data found. Check permissions." with a link. The app can't tell the two apart, so it doesn't guess |
| Last night not in yet | The planned workout, "Waiting for last night's sleep. This may change once." Recovery: "Not here yet" |
| The pick changed after the wait | One line saying what changed. Never more than once, and never after the workout started |
| No sleep recorded | "No sleep recorded last night." The pick uses how the user feels. Never yesterday's score |
| Log question not answered | Nothing. The card goes away at noon, and [food under the week](food-and-weight.md#what-holds-up-the-week) stays plain |
| Watch missed part of the night | "Your watch didn't record the whole night." No hours asleep. The score shows if there is one |
| Fewer than 14 nights | "9 of 14 nights" in place of the score |
| Fewer than 28 days of runs | No weekly comparison. One question, only if the week has a run: "What was your longest run this month?" |
| A kind that isn't in the week | Nothing. No empty chart, no zero, no question, and no hint to add it |
| Watch hasn't heard from the phone for 3 days | "Last update Monday" under the reason |
| More than 7 days | "Open the app on your phone." Only easy, light or rest |
| Runs or lifts may be missing | "Runs and lifts: yesterday, 6 PM. Did you train since?" |
| No sore spots | "Nothing sore" and the button. No empty chart |
| No goal | The week, the month and [the wall without a top](#with-a-goal-and-without). They are complete, not waiting for a goal |
| First week with the app | The workouts found in Health as solid rows, then this week. If nothing was found, this week's row alone |
| No lifts yet, with lifts in the week | "Build your first workout" and "Bring in StrongLifts history" |
| No bests yet | "Your first results show up here by themselves." No empty cards, and no list of distances to fill |
| One point in a chart | The value as text. A chart needs three |

## Settled during design

These came up while drawing the screens. Points 1 to 3 are now in recommendation.md.

| # | Point | Answer |
| --- | --- | --- |
| 1 | After an emergency sign "has passed" | No training until the user confirms a doctor says it's OK, then an easy day first |
| 2 | "Just finish" on the same day | Its own option with its own verdict, when a target time was set |
| 3 | Rounding for miles | Down to the nearest quarter mile, for runs and limits |
| 4 | A dull spread ache when hopping, in a bone area | Still `worse`. Both hop questions are asked |
| 5 | A new sore spot on the watch | Inside "Something feels wrong", so there is one place to look |
| 6 | Double Tap on the rest screen means "Go now", so a second pinch right after logging would skip the rest | Ignored for the same 1.5 seconds |
| 7 | Shapes with uneven tops don't stack | The brick is the full rectangle, and the shape is drawn inside it |
| 8 | A minute could have the same width in every week | No. Rows would end in different places, and a light week would look broken off. Minutes set the height instead |
| 9 | A workout that wasn't done could leave a hole | No. It looks like damage, and it would stay for good |
| 10 | A tight date could show as rows that grow too fast | No. 6.5% a week looks the same as 5%. Rows that don't fit under the race day line can be seen at once |
| 11 | Rest days could get a "brick laid" moment | No. The piece is in place from the morning |

**Open: the outlines of the pieces, and their order on Month, Wall and History.** The mock-ups show both, side by side. Lifts at the corners is what this page describes. Monday to Sunday matches the week screen, but the same workouts stack into colored columns, and it reads as a table.

**About the mock-up numbers.** Planned minutes for a run use 10.5 to 11.2 minutes a mile, by kind of run. Lift A shows 42 minutes, the invented user's own average. The default formula gives 52. Rest runs 20 times faster in the tap-through. Nothing on the page can place a call.
