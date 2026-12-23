# UI design

How the iPhone and Apple Watch apps look, read and behave. "The app" is a placeholder name.

The pictures are in [mockups/index.html](mockups/index.html). Open it in a browser, best on a phone. It needs no server and loads nothing from outside. The runner, dates and numbers there are invented and tell one story, so they agree from screen to screen. The watch lift and the watch run can be tapped through.

[recommendation.md](recommendation.md) owns the rules and [architecture.md](architecture.md) the data. If this page disagrees with them, they win. [plan.md](plan.md) owns the order of work.

**Contents:** [Principles](#principles) · [Navigation](#navigation) · [Releases](#which-release) · [Phone](#phone-screens) · [Sore spots](#sore-spots) · [Something feels wrong](#something-feels-wrong) · [Watch](#watch-screens) · [Watch lift logger](#watch-lift-logger) · [Taps](#taps-for-the-key-jobs) · [Look](#the-look) · [Accessibility](#accessibility) · [Missing data](#empty-missing-and-stale-data) · [Settled during design](#settled-during-design)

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
| Plan | The week, the goal, the build-up | 2 |
| Lift | Workouts, exercises, gym setup, import | 3 |
| History | Runs and lifts, as list and calendar | 3 |

Settings open from the ⋯ button on Today. A running lift takes over the whole phone screen, with no tab bar. Leaving it shows a small bar above the tabs that brings it back.

**Watch:** one vertical list of pages, turned with the Crown: today's pick, its steps, how you feel, sore spots, change today. Opening the app always lands on the pick. During a lift it lands on the current set. While a run is out in Apple's app, it lands on "Out on your run".

## Which release

| Release | Phone | Watch |
| --- | --- | --- |
| **1**, first wrist version (step 7) | Today without a score, sore spots, visits, "Something feels wrong", setup | Pick, steps, Start, feel, sore spot check-in, "Something feels wrong", lift day without sets |
| **1**, after steps 8 to 10 | Recovery, load, sore spot charts | Score in the reason, complication, Smart Stack |
| **2** | Week plan, goal, "too tight", road to race day | "Move to tomorrow" |
| **3** | Workouts, exercise settings, live lift, history, charts, import | The lift logger, Always On for lifts |

Only Today and the check-in must follow this page closely in step 7. The other screens may be plain system lists at first.

## Phone screens

### Today

**Purpose:** answer "what workout should I do today?" in two seconds.

From top to bottom:

1. **Color field:** date, name of the workout, one or two lines of what, and its shape. The shape of a run marks the easy parts with minutes.
2. **The reason,** one sentence from the engine.
3. **What to do now.** Run: "Ready on your watch. Open the app there and tap Start." The phone can't start a run, so it shows no Start button. Lift from release 3: a Start button.
4. **How do you feel?** Fine, Tired, Ill. Below it, always: [Something feels wrong](#something-feels-wrong).
5. **What went into this:** recovery, sleep, last 7 days, sore spots. Each row opens its detail.
6. **What would change it:** up to two lines.
7. **This week:** seven small shapes, today marked.
8. **Change today.**

| State | What differs |
| --- | --- |
| Quality day | The shape shows each hard part |
| Easy, because of caution signs | The reason names them. "What changed" says where the dropped session went. The signs are listed with their values |
| Long run | Says how it compares with the last one, and shows today's limit |
| Rest | "Nothing to do. A walk is fine.", then tomorrow |
| Lift, releases 1 and 2 | "Lift", the user's own minutes, "as usual" or "light". If the rules send `avoid` or `go_easy`, that line comes before the reason. "Log it in StrongLifts. It shows up here by itself." Afterwards one question: "Did you train legs?" |
| Lift, release 3 | Each exercise with its weight and why, and "Time you have" with the cuts shown before the start |
| Getting worse | No run. The reason says which spot, and what brings running back |
| Stop | No run anywhere. A red sign, the reason and "I saw someone" |
| Emergency | Only the [stop screen](#something-feels-wrong) |
| Done | "Done for today", what was done, and tomorrow's pick |
| Race day | The race, its shape and the race plan. A poor night is shown but changes nothing |

**Change today** opens a sheet: Easier, up to two swaps, Something else, Not today. One tap each, no reason asked. Harder is under Something else and shows its reason once. With a `stop` there is no run in the list.

### Body

**Purpose:** what the app knows about recovery and load, never mixed into one number.

- **Recovery:** the score with its word, a sentence, 14 nights as dots with the Low band shaded, then the two parts, each on a track with the user's usual range. Sleep sits below with "Counted on its own, not in the score".
- **Running:** miles a week as bars, this week's plan hatched. Rows for the last 7 days, the usual week, the longest run in 30 days and the most to run today, with why when it isn't obvious.
- **Lifting:** hard sets for legs, push and pull in the last 7 days, with a dashed line at the aim of 4. From release 3.
- **Sore spots:** open ones with their state, and "Something else is sore".

### Plan

**The week.** Seven rows, all shapes on one time scale, so a 70-minute run is twice as wide as a 35-minute one. Today is marked. A row opens Move, Skip and Change. A locked note says how many lifts are protected. If something was dropped, a line says what and why.

**Setting a goal.** One page: race, date, just finish or a target time, lifts to protect, days to train. "Check the date" gives the verdict. If the target is quicker than the prediction, the row says so and blocks nothing.

**The date is too tight.**

1. The title says so: "June 27 is too soon for this one".
2. One sentence with the number behind it.
3. Four bars: longest now, longest by race week, needed, the race.
4. What holds it back, for example a sore knee slowing growth to 5% a week.
5. The ways on, each with its own verdict: a shorter race that day, a later date (first "thin", first "on track"), the same day but just finishing, go ahead anyway.

The best option is chosen already, and the button names it: "Use the 10K". "Go ahead anyway" states the risk there, once. Verdicts are a word with an icon: On track (check), Thin, Too tight, Best effort, On hold.

**The road to race day.** Miles a week as bars, lighter weeks pale, race week last. Then the target against today's prediction, and when the app checks again.

### Lift

**Workouts.** A and B as tabs, the shape of the whole workout, exercises that can be dragged, hard sets for each muscle group, and which workout is next and why.

**Exercise settings.** Straight, Top set or Ramp, drawn as blocks at their real proportions. Then sets, reps, back-off drop, step, what happens after three misses, rests, and swaps for a sore spot. The swap list leaves out exercises that load the same area.

**A lift in progress.** Every set of every exercise is a block, and the blocks are the buttons.

- Tap a block to log it. Tap again to take off a rep. Hold for weight, notes and delete.
- Logged blocks are yellow, the next one has a dark outline, warm-ups are narrower.
- The rest bar at the bottom drains, names the next set and has "Go now".
- When the watch runs the lift, the phone follows it, and taps on either count.

**One exercise over time.** A sentence first ("Your top set went from 155 to 180 lb since mid-December"), then Top weight, Est. max or Volume, then bests and sessions. An estimated max says which set it came from.

**Import.** What was found, what needs a decision, what will be added, and the starting weights, all editable. Nothing is saved before "Add 46 lifts". It says that short sets aren't marked as missed, because the file can't tell. Undo removes the whole batch.

### History

Runs and lifts in one list, grouped by week with totals, or a calendar with one shape a day. Two sessions on a day show two small shapes. Filters: All, Runs, Lifts. Planned days are pale.

## Sore spots

These follow [Pain and injuries](recommendation.md#pain-and-injuries). Two things matter most here: every sign can be told apart, and the usual answer stays quick.

### The check-in

Three answers on one page: worst during the last session, this morning, and "Any of these?". The scales are 11 buttons, so each number is one tap.

**"Any of these?" always lists the signs in words, above the buttons,** so that None is an honest answer:

> Limping, swelling, a warm or red calf, giving way, locking, numbness, a pop, or sore to walk or hop on.

**None** and **Yes, something** follow. None is one tap and ends the questions. Nothing is chosen in advance. Yes opens these choices, and more than one can be picked:

| Group | Choice | Leads to |
| --- | --- | --- |
| Limping | Only when I run | `worse` |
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

A red sign, "Stop running for now", and the reason in the user's own answer: "You're limping when you walk." Then:

- what still works: lifts that don't load the area, and what is skipped without counting as a miss
- "I saw someone", which opens the visit form
- "Change this check-in", for a mis-tap

For the calf signs the title is "Get this checked today" and the text says to call a doctor now. For a possible bone injury the title is "See someone before you run".

**I saw someone:** date, who (doctor, physio, other, never a name), pain that day, the result, optional limits, and the signs they looked at, ticked. The next screen says what changed and until when.

### Opening a sore spot

From Body, or from "Something feels wrong". Two short pages.

**Page 1.** Area and side. "Is it new?": Yes, new or Had it a while. "Any of these?" as above. Then the bone questions:

- **Shin, foot, hip, groin:** a page of its own, "Could it be the bone?", with four Yes or No rows and one "No to all four" button. If walking hurts, the hopping row goes away.
- **Everywhere else:** one question, "Is it one sore spot on the bone?"

Any stop sign or bone yes ends the questions and goes to the stop screen. If all are no, one more question picks the limits, for example "Is it the heel or arch, worst with the first steps?" **Not sure** is always offered and always fine: "You get the careful limits for now."

**Page 2, only for "Had it a while".** How long, better, steady or worse, usual pain on recent runs, usual pain the next morning. Then the result, in this order:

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
| Today, rest | "Rest", the reason, tomorrow | None |
| Today, lift, releases 1 and 2 | "Lift", minutes, the reason, what to avoid, where to log | None |
| Steps | Each part with its effort or heart rate limit. Repeats are one block: "6 times" | None |
| How do you feel? | Fine, Tired, Ill, Something feels wrong | None |
| Out on your run | "The Workout app has it." | Something feels wrong |
| Run done | Distance and time, how the hard parts went | Check the knee, or Done |
| Check-in: number | One question, the number, − and + | Next |
| Check-in: signs | The sentence of signs, None, Yes | None |
| Check-in: choices | Four groups, then two or three choices each | None |

**The check-in on the watch** uses the same signs, words and results as the phone. After a run it asks the worst during it, and in the morning how it is now. Yes opens the four groups, then that group's choices, each on one screen. A `stop` answer goes straight to the result. Any other answer asks "Anything else?", because more than one can be true. For the four bone areas the first group is "On the bone".

**The run hand-off.** Start opens the run in Apple's Workout app. Depending on test S1, Apple's app may need a second tap. When the run is saved, our app matches it to the plan and asks about open sore spots. If S1 fails, the pick shows the distance and heart rate limit with "Start an outdoor run in Workout".

### Controls

| Control | Use |
| --- | --- |
| **Digital Crown** | Turns pages. It changes a number only on a screen that is about that number (check-in, change weight), or after the reps were tapped. A small bar by the Crown shows when it's live. One click per rep, point or weight step |
| **Double Tap** | Always the main button: log the set, go now, done. Never used for None or for anything in "Something feels wrong" |
| **Action button** (Ultra) | Starts today's lift, then logs sets |
| **Haptics** | One short pattern when a set is logged, one longer one when rest ends, one when the app moves on by itself. None for ordinary taps |
| **Always On** | See below |

### Complication and Smart Stack

- **Small:** the shape only. **Large:** name, one line of what, and the shape. A stop shows the octagon sign and "No run". A rest day shows the flat bar and "Rest".
- Never yesterday's pick. If there is none for today: "Open to see today".
- The Smart Stack card adds the first part of the reason and moves up in the morning and at the user's usual training time.
- Tapping either opens the pick.

## Watch lift logger

It must be at least as quick as StrongLifts. The [speed table](architecture.md#speed-requirements) is the test. Tap through it in the mock-ups.

**The set.** From the top: ⋯ and Undo, exercise and which set, a row of blocks for all its sets, the weight with a ± button, plates a side, last time, and the big button: "✓ 5 reps". One tap logs the set with the planned reps and starts the rest. Warm-ups work the same way, with no rest after them.

**Rest.** The color drains from the screen as time runs out, so it can be read without reading. Below the clock: the next set, its plates, and last time. At the bottom:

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

**Summary.** Sets, minutes and next time's weight for each exercise.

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
- Planned is hatched, a lighter week is pale, a missed top set is a × at the weight tried and not joined to the line, a light day is an open circle left out of the line.
- A tap shows the value. The same values are always in a list on the screen.

### Pictures

Flat scenes on easy, long and rest days, where the shape alone says little. Never on a quality or lift day. They darken in dark mode and are hidden from VoiceOver. Without them the drawn fallback shows, so nothing depends on them. They are bundled with the app, never downloaded. The front squat drawing is a style sample only: exercise pictures aren't in the plan.

### Motion

The log button settles in 0.2 seconds, and the rest color drains steadily. Nothing else moves. With Reduce Motion the drain goes down in 10 steps and the button only changes color.

## Accessibility

- **Dynamic Type:** everything grows, up to the largest accessibility size. From the first accessibility size, rows with a value on the right stack it below, chips go one per line, and the 0 to 10 scale becomes a stepper. The color field grows with its text and the shape stays the same height.
- **Watch text size:** the name, the weight and the main button always stay on screen. Plates and last time move below the fold first.
- **VoiceOver, shapes:** a shape reads as a sentence: "Quality run, 42 minutes: 10 easy, 6 times 2 hard and 2 easy, 10 easy." A lift block reads "Front squat, top set, 185 pounds, 5 reps, not done", with actions for log, one fewer rep and change weight.
- **VoiceOver, watch lift:** focus lands on the main button after each change. The rest clock speaks at 60, 30 and 10 seconds, not every second.
- **Charts** use Audio Graphs, and the list below holds the same values.
- **Color is never the only signal.** Kinds of day differ by outline and name, verdicts and states by word and icon, planned and done by hatching.
- **Contrast** at least 4.5 to 1 for text in both modes. Higher with Increase Contrast.
- **Touch targets** at least 44 pt on the phone. On the watch, 40 pt high, except the small top buttons, which get a larger touch area than their drawing.
- **Timed screens** (changeover, skip reasons) wait for the user when VoiceOver, Switch Control or AssistiveTouch is on.
- **Haptics and sound:** end of rest is a haptic, a screen change and, if turned on, a sound.

## Empty, missing and stale data

| Situation | What shows |
| --- | --- |
| Before any Health access | "Hello", why Health is needed, "Choose all data, not only the last 30 days", one button. Then what comes when: a pick today, a score after 14 nights, load after 28 days |
| No permission, or nothing found | "No data found. Check permissions." with a link. The app can't tell the two apart, so it doesn't guess |
| Last night not in yet | The planned workout, "Waiting for last night's sleep. This may change once." Recovery: "Not here yet" |
| The pick changed after the wait | One line saying what changed. Never more than once, and never after the workout started |
| No sleep recorded | "No sleep recorded last night." The pick uses how the user feels. Never yesterday's score |
| Fewer than 14 nights | "9 of 14 nights" in place of the score |
| Fewer than 28 days of runs | No weekly comparison. One question: "What was your longest run this month?" |
| Watch hasn't heard from the phone for 3 days | "Last update Monday" under the reason |
| More than 7 days | "Open the app on your phone." Only easy, light or rest |
| Runs or lifts may be missing | "Runs and lifts: yesterday, 6 PM. Did you train since?" |
| No sore spots | "Nothing sore" and the button. No empty chart |
| No goal | The week still shows. "No goal. Add one when you like." |
| No lifts yet | "Build your first workout" and "Bring in StrongLifts history" |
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

**About the mock-up numbers.** Lift A shows 42 minutes, the invented user's own average. The default formula gives 52. Rest runs 20 times faster in the tap-through. Nothing on the page can place a call.
