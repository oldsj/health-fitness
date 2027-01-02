# UI design

How the iPhone and Apple Watch apps look, read and behave. It is called "Training" under its icon.

The pictures are in [mockups/index.html](mockups/index.html). Open it in a browser, best on a phone. It needs no server and loads nothing from outside. The runner, dates and numbers there are invented and tell one story, so they agree from screen to screen. The watch lift and the watch run can be tapped through.

The [week](#the-honeycomb) is a jigsaw of seven pieces, drawn in `apple/Design`. The app is newer than the mock-ups and places the piece when the workout is saved. [mockups/round-2.html](mockups/round-2.html) is still right for four release 1 screens: Change today, a day that's getting worse, "I saw someone" and settings. For the first launch there are three ideas in [mockups/opening/index.html](mockups/opening/index.html). The owner picked **B**, "Your weeks fall into place", and [the opening](#the-opening) here is newer.

[recommendation.md](recommendation.md) owns the rules and [architecture.md](architecture.md) the data. If this page disagrees with them, they win. [food-and-weight.md](food-and-weight.md) has the food rules, and [records.md](records.md#where-it-shows) what the screens about bests and progress say. Filming a jump and measuring bar speed are in [measuring.md](measuring.md). How a run is recorded is in [running.md](running.md). [plan.md](plan.md) owns the order of work.

**Contents:** [Principles](#principles) · [Navigation](#navigation) · [Releases](#which-release) · [Phone](#phone-screens) · [The honeycomb](#the-honeycomb) · [Sore spots](#sore-spots) · [Something feels wrong](#something-feels-wrong) · [Watch](#watch-screens) · [Watch lift logger](#watch-lift-logger) · [Taps](#taps-for-the-key-jobs) · [Look](#the-look) · [Accessibility](#accessibility) · [Missing data](#empty-missing-and-stale-data) · [Settled during design](#settled-during-design)

## Principles

1. **One answer, one reason.** The first thing on every surface is today's workout, then one plain sentence. Everything else is below it.
2. **The picture is the plan.** A planned day is one cell with an icon. Inside a workout, its shape is drawn from its own data. Nothing is decoration only, except a few [scenes](#pictures).
3. **Color says what kind of day it is, never good or bad.** Red appears only for "stop and see someone" and emergencies.
4. **In the gym, one tap.** The button for what usually happens next is the biggest thing on the watch, always in the same place.
5. **Say what counts.** A skip, an early finish and a missed set are different things, and the screen says which one it is.
6. **Firm about few things.** A sore spot isn't an alarm. The few signs that matter get a clear stop, said once.
7. **Missing is not zero.** Say what isn't there, and what the app did without it.

### One app on two devices

These hold for every screen and every new feature:

- **The phone and the watch are one app.** Whatever works on one is there on the other too. What only one can measure or show well, such as the motion of the wrist or a long list, appears on the other as its result.
- **Nothing asks which device is used.** The user starts, logs and ends a workout on whichever is at hand, also changing in the middle, and nothing is lost or missing because of it.
- **Nothing that the user does ever needs a Mac.** Not setting up, not getting data in or out, and not fixing something.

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
| Today | The pick and why, how you feel before training, the week and changes | 1 |
| Body | Seven readings, recovery, running and sore spots | 1 |
| Plan | [The week and past weeks](#the-honeycomb), with the goal on top | 2 |
| Lift | Workouts, exercises, gym setup, import | 3 |
| History | [Progress](records.md#where-it-shows), then runs and lifts as list and calendar | 2 for Progress, 3 for the rest |

Settings open from the ⋯ button on Today. Today and Lift both open the phone view of the workout. The standard Back button returns to the tab that opened a workout. On an open iPhone Duo, the week and its details sit side by side. Closing it keeps the selected day and the current page.

**On the watch**, turn the Crown to move from today's pick through its steps, how you feel, sore spots, Change today and This week. The app opens on the pick. During a lift it opens on the current set, and during a run on [the run](#during-a-run). While a run is out in Apple's app, it opens on "Out on your run".

## Which release

| Release | Phone | Watch |
| --- | --- | --- |
| **1**, first wrist version (step 7) | Today without a score, Change today, sore spots, visits, "Something feels wrong", [the opening](#the-opening), settings | Pick, steps, Start, feel, sore spot check-in, "Something feels wrong", lift day without sets |
| **1**, after steps 44 and 45 | | [The run itself](#during-a-run), recorded by our app |
| **1**, after steps 8 to 10 | Recovery, load, sore spot charts | Score in the reason, complication, Smart Stack |
| **2** | The Plan tab: the week, rearranging it, past weeks, "too tight", road to race day | "Move to tomorrow", the week's cells after a workout and on a rest day |
| **3** | Workouts, exercise settings, live lift, History, charts, import | The lift logger, Always On for lifts, the piece that goes in after a lift |

Only Today and the check-in must follow this page closely in step 7. The other screens may be plain system lists at first.

Past weeks come in release 2. Release 1 shows this week, on Today.

## Phone screens

### The opening

**Purpose:** from the first launch to Today with one tap of ours, and something of the user's own on the way. No forms. Nothing assumes that they run.

1. **The first page:** a week with only its icons and one piece about to go in, "Start with your history", "Your recent workouts and sleep help pick your daily workout." and one button, "Use Apple Health". It doesn't promise a pick for today, because nobody knows yet whether there is enough for one. One small line below the button: "Next you can add lifts from StrongLifts, or a copy saved by this app." Above the button, not a question: "Heart or kidney disease, or pregnant? Ask your doctor before you train. This is not medical advice."
2. **Apple's own question** about Health. Our sentence in it asks for all recorded data, not only the last 30 days, because that is where the user chooses. It also says to scroll to the end, because the button to go on comes after more than 150 rows.
3. **"Your weeks":** each of the last four weeks snaps together from its seven pieces as it comes in, the newest first, beside "Last week" and "3 runs · 2 lifts · 14 mi". Below them: "Bringing in your newest weeks first". It goes on as soon as there is a pick, or once the last 90 days are read. At the bottom, from the start and on "This week" too: "Go to Today", which waits until the 90 days are in, and "Add another source".
4. **"This week"** snaps together the same way, large, with today's workout and its reason below it. After about 3 seconds Today opens. Sleep is read last, and a poor night can change the pick, so "Your weeks" stays until the nights count, for 3 seconds at most. What "This week" says doesn't change while it is on screen.
5. **Today,** with a pick, or [waiting for the past](#waiting-for-the-past). If the nights take longer, a small line says "Your last nights are still coming in", also on "This week".

**The weeks are only a picture:**

- **Nothing in it is guessed.** Only whole weeks are drawn. A day that nobody knows isn't a day of rest, so a week with one stays out, and so does every week before it.
- **Little or nothing in Health:** there is nothing to snap together. "Looking in Apple Health" says what is here so far, "5 nights of sleep", "8 days of history", and Today opens without "This week". The same words come up if reading takes longer than a moment.
- **It holds nothing up.** Once the 90 days that the rules look at are in, a tap anywhere goes to Today, and closing the app does too: from then on every launch opens on Today. While a sore spot or an emergency sign waits for the user, "This week" is left out. If Health can't be read: "Try again", and "Go on without it". If nothing comes in for 20 seconds: "Apple Health is taking long. The app keeps reading.", with "Go on without it". Today doesn't wait longer for it either. If the end can't be saved: "This can't be saved right now.", with "Try again" and "Go on anyway".
- **"Add another source"** opens a page over it with StrongLifts and "A copy saved by this app", each with a mark once it is in, while Apple Health goes on coming in. Someone without anything in Health finds it there too. Whoever opened it goes on to Today with a tap, not by itself.
- **Everything older** comes in after that, for as long as it takes. One quiet line on Today and in Settings says "Reading older history: back to March 2021", and goes away when it is done. Nothing waits for it.
- **Reduce Motion** shows each picture finished. VoiceOver hears one sentence for each, and it waits for a tap.

**One page about AI** comes between "This week" and Today: ["Plan with Claude?"](questions.md#the-page-that-asks), with "Not now" and "Turn on" beside each other, or one above the other with very large text. It comes once, is easy to skip, and is left out while a sore spot or a warning sign waits. Settings has the same page under "Plan with Claude". Once it is on, the Plan tab has "Plan with Claude" below the week, which shows [the whole text](planning.md#copy-and-paste) with "Share this text". **All of this is built, but not shown yet:** it is only in debug builds with invented data.

Closing the app before the past is in loses nothing. The next launch goes on where it stopped, without the first page. Someone who set the app up in an older version doesn't see any of it.

**The week starts as a guess** from [the usual week](recommendation.md#the-usual-week-from-the-past), and follows what the user does. Nobody is asked to keep to it. Settings says so: "From your last 8 weeks. It follows what you do, until you change something here." If the past shows no usual week, there is no guess, and no pick from the app's own idea of one. As soon as it is the only thing missing, Today asks "What do you want in your week?", with the five [starting mixes](recommendation.md#the-mix). None is chosen in advance. A bit of both asks "Runs or rides?"

#### Later questions

The app asks only what a limit follows from, below today's workout, one question at a time. Nothing waits for an answer: until there is one, the careful side holds.

1. **"Was your 13 mi run on Sun, Apr 5 a race?"** Yes, No or "It isn't right", which makes its distance unknown, for a run that is [much longer than any other](recommendation.md#race-day), with "The most to run follows from it." It is asked in any week, and without one too.
2. **"What was your longest run this month?"**, with "I haven't run", only if the known days go back less than 30 days. Its answer stays on Today, with "Change", for as long as it counts, because the most to run follows from it. Above 45 km the app asks once more: "85 km, is that right?"

None is asked while the last 90 days are still coming in, or while a sore spot, a stop, "Did you train legs today?" or a rest day that a missed one opened waits for the user.

**What the app plans with is never a question.** On the day that the week from the past is new or changes, one quiet line without a button says it: "From your last weeks: about 3 runs and 2 lifts. This follows what you do." When the week has [two lifts](recommendation.md#the-usual-week-from-the-past) that the last weeks don't show: "From your last weeks: about 3 runs. Your week has 2 lifts until you change it." It is gone the next day. “Change your week” opens the same page as “Your week” in Settings. So are the days, the time on them, the day of the long run, whether lift days always train legs, the heart rate limit, the length of rides, walks and lifts, what to do on days off, and units.

### Today

**Purpose:** answer "what workout should I do today?" in two seconds.

From top to bottom:

1. **The day** shows the workout, weekday and length. Count a lift in sets, as in “Wednesday · 15 sets”. A lift known only to Apple Health says “Lift”. The time available can still be set in the workout options.
2. **The reason,** one sentence from the engine. Below it, what to do in a line: "6 times 2 minutes hard". Last night is one small line there too.
3. **Start,** for a run or a lift that isn't done: [the main button](#start-on-the-phone), in sight without scrolling. For a ride or a walk, the line is “Start it in the Workout app. It shows up here by itself.” While a lift goes on, the button is gone and “Lift in progress” leads to the live lift.
4. **Today’s lift,** each exercise in a line: “Bench press, 5 × 5 · 60 kg”. The row above them opens why these weights, and the options. At regular width they stand in the second column, with their blocks.
5. **[The week and today’s piece](#one-place-for-todays-piece).** Tap a day to see its details below the week, or beside it at regular width. Long notices have room to wrap and scroll in full.
6. **How do you feel?** Fine, Tired, Sick. The answers scroll with the workout. [Something feels wrong](#something-feels-wrong) has its own space at the bottom. Once the workout is done, the question goes away. What you did and tomorrow’s workout come first.
7. **What went into this:** recovery, sleep, the week so far, sore spots. With runs in it, the last 7 days of running. Each row opens its detail.
8. **What would change it:** up to two lines.
9. **This week** opens the picture and a list of the seven days. “Change your week” beside the picture opens the same editor as Settings.
10. **Change today,** a quiet button.

| State | What differs |
| --- | --- |
| Quality day | Below the reason, the [shape of the run](#shapes) shows each hard part |
| Easy, because of caution signs | The reason names them. "What changed" says where the dropped session went. The signs are listed with their values |
| Long run | Says how it compares with the last one, and shows today's limit |
| First runs | "Run 1 minute, walk 2, seven times." The reason says which week of the start it is |
| Ride or walk | The minutes, and for a ride the heart rate limit |
| Rest | "Nothing to do. A walk is fine.", tomorrow, then the week. Today is already in place. "A walk is fine" is left out when the rules don't allow one |
| Lift | “Lift”, its sets and any changes to the usual workout. Instructions for `avoid` or `go_easy` appear with the reason. If there are no workouts in this app, the full notice reads “Add your workouts under Lift to log it here or on your watch. From another app it shows up by itself.” A lift logged elsewhere can prompt “Did you train legs?” |
| Today’s lift | The weight of every set, with the warm-ups on a line of their own: “135 lb × 3, then 3 × 3 at 120 lb”. Below each exercise, “Sets” switches between all the same and a [top set, then lighter sets](recommendation.md#top-set-and-back-off-sets), with today’s weights for both. It is saved in the workout, so it also holds next time. Once the lift has begun, “Sets from next time” has the same choice and says that this lift stays as it is. “Weights and workout options” shows why, what fits in the time available and what was cut |
| Getting worse | No run. The reason says which spot, with the user's own numbers. See [below](#a-day-thats-getting-worse) |
| Stop | No run anywhere, and no ride unless a visit allows it. A red sign, the reason and "I saw someone" |
| Emergency | Only the [stop screen](#something-feels-wrong) |
| First day back after being sick | Below the reason, and first on the watch: "Stop with chest pain, a racing heart, dizziness or odd shortness of breath." After more than 7 days also "Ask a doctor before you train hard." There are never more than two such lines, the most serious first |
| Long run or race | Below the reason: "Hot? Go early and slow down. Dizzy, confused or staggering: stop, cool off, get help." It comes after the two lines for being just back, because there are never more than two |
| Possible blood clot | Rest, also once a workout is done: "This can be a blood clot. Call a doctor now. Short of breath or chest pain: call 911 or your local emergency number." Below it "No training until someone has looked at it.", then the sore spot and "I saw someone". On the watch the same line under "No training", without the day's piece, so that the number to call is on the first screen. It takes the place of a lift that is going on |
| Done | The workout, the word “Done” and tomorrow’s pick. No pre-workout question |
| Something on top, on [Aggressive](recommendation.md#how-much-to-train) | Below a lift, and after it: "If you like, an easy ride. 40 min, after the lift. It's no part of the plan." The watch has it as its last line. Skipping it is never mentioned |
| A lift with a barbell bench press or squat | At the first of each on the phone, and once before Start on the watch: "Alone? Set the safety bars to catch the bar." During the lift it is on the watch before the first set of each, and after a missed one |
| A lift with only what's needed | "Only what's needed: the same weights, fewer sets." If a main lift got weaker: "About 7% weaker than 6 weeks ago. One more set of it may help: add it during the lift." |
| Race day | The race, its shape and the race plan. Last night is not mentioned, because it changes nothing, except a heart rate far above normal: "Your heart rate was far above normal last night. If you feel sick or have a fever, don't race." |
| [Waiting for the past](#waiting-for-the-past) | No pick, no week and no Change today |

**The log card** comes [after release 1](plan.md#steps), and only for someone who turned on an [optional log](food-and-weight.md#optional-logs). From 6 PM it sits under "What went into this": "How was today?", with Good, Okay and Rough. After a tap it becomes one line, "Today: Good", with Protein and Drinks below it if they are on, and "Say more". Tapping an answer again changes it. An answered card, an unanswered one and no card look equally calm: no color for an answer, no count, no reminder.

#### Start on the phone

A lift [starts on the phone](#lift) or on the watch, and a run only on the watch. So for a run the button says “Start on your watch”, and below “Start lift” there is “Start on your watch only”. Either asks the system to open the app there. It never starts, records or saves a workout: the user reads the watch’s page and taps Start on it.

| What happened | The line below the button |
| --- | --- |
| Not tapped yet | “Opens Training there. Tap Start on the watch to begin.” |
| The watch app says that it is on screen | “Opened on your watch. Tap Start there.” |
| The same, but with a workout going on | “Your watch is busy with a workout.” |
| Nothing from the watch for 8 seconds, or the system says that it failed | “Your watch didn't answer. Open Training there and tap Start.” |

Apple doesn’t promise that the app comes to the front, so the phone says “Opened” only after the watch app itself has said so.

- **Without the app on the watch** there is no button: “Training isn't on your watch yet. Install Training from the Watch app on this iPhone.” Without a watch it says to pair one first. For a run both add that the Workout app works too.
- **Where the watch has no Start, the phone has none either:** an emergency, a possible blood clot, Sick, a sore spot that rules out runs, or a lift with nothing in it that is fine to do. `Known.start` in `AppLogic` decides it.
- What the watch buttons do is only in `apple/App/StartToday.swift`. “Start lift” is in `apple/App/Lift/LiftEntry.swift`.

#### Waiting for the past

Until the past is enough for a pick ([what opens when](recommendation.md#what-opens-when)), Today has everything else, in plain rows:

1. **Sore spots first,** if one waits for the user, as on any day: a stop with "I saw someone", a check-in, a new one to describe.
2. **"Record a workout":** "There isn't enough history to pick a workout yet. You can still record one." If only a week is missing, "What do you want in your week?" stands here ([the opening](#the-opening)).
3. **"Record a run":** the most to run today, "Up to 3 km", with "easy only", "with walking breaks" or "no hills" where that holds, and where it starts. Or "No run today" and why. On race day the race, with "no hills" too. When rest is the better choice, that sentence comes first, under "If you run all the same", and on the lift too.
4. **"Record a lift":** the next of the user's own workouts, as on a lift day, or how to add one. Without a week both a run and a lift are there.
5. **One question,** if there is one ([later questions](#later-questions)). Until the longest run is known it says "Runs stay easy until you say.", or "short and easy" while the most to run is the shortest there is.
6. **"Waiting for your history":** how far away things are, each with its progress and the nearest first: "9 more nights until your recovery score", "16 more days until your daily pick, 12 of 28 days so far".
7. **Why, and what helps.** Health gave no workouts of other apps, or the user shared only a part of it: "Read Apple Health again". All of it is here: "There is nothing older". The other one, and "Bring in StrongLifts history" for someone who may lift, are quiet buttons below it.
8. **What is here so far:** recovery, sleep, this week, running, sore spots.

"How do you feel?" and "Something feels wrong" stay at the bottom. "There is nothing older" asks once more and says what follows: the app picks workouts from today on, short and easy. Settings has a switch that takes it back.

On Plan, parts 6 and 7 stand in for the race and the week. If only a week is missing, it asks for one, as on Today. The last 30 mornings, what is still planned in the running chart, and the week in "Change your week" are left out too. Once there is a pick, "What went into this" ends with the next step, as long as there is one.

**Change today** opens a sheet: Easier, up to two swaps, Not today, then **Your own** and **Something else**. One tap each, no reason asked, nothing to confirm. With a `stop` there is no run in any of them. Once today is done it is called "Another workout".

- **Your own** starts with "Just run, as far as you like". On a day when no run is better it says "8 mi at most" in its place, or "No distance left today". Then up to three runs of the last two weeks, "Easy run, 6 km, about 36 min, like on Tuesday", the full quality run on a day that only has a light one, and a lift in full if the list has none or only a light one.
- **What is missing says why,** in a quiet line at the end: "No quality runs today. Your knee isn't ready for hard running yet." Without runs because of a new sore spot, "Describe the sore spot" is right below it. The watch says to do it on the phone.
- Each line has the icon, the name and one line of what: "2.5 mi, about 27 min".
- After a tap the sheet says what happens to the rest of the week, a line for each workout: "The quality run moves to Thursday." It has Undo and Done. Closing the sheet another way keeps the choice too. On the watch it also has Start, for a run or a lift, as long as today still is what the sheet says and no run is out. If today is different: "Today has changed. Look again before you start."
- If a rule is against it, or asks for walking breaks or no hills, one line under the name says so: "Legs may still be tired from yesterday." It never blocks the choice, and from then on it is today's reason.
- After a choice, the first line is "Back to the app's pick".
- **On the watch, Run and Lift are also on the first page,** below the pick and its Start: the one that isn't the pick, or both on a day of rest and once today is done. One tap saves it like a choice under Change today and starts it. If nothing comes of it, because of "Not now", "Drop it" or a closed question about Health, what was chosen before is back. The button says what starts: "Easy run, 3 mi, about 30 min", or "Lift A, 5 exercises". With advice against it, the reason is above it and the button says "Run anyway". What a stop, a possible blood clot, a doctor's limit, a sore spot that is getting worse or being sick rules out isn't there, and one line says why. Rides, walks and classes start in the Workout app.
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

### A finished run

Tap the run on Today, its piece in the week or its row on Plan. Two runs on one day are told apart by start time.
The page starts with what happened, distance, time and pace. A sore spot is named only when the check-in belongs to this run.

The shape uses time actually run for width and the kind of effort for height. Below it each part has its target and what happened, including skipped, added and cut short. Splits sit beside it at regular width. A run from the Workout app can have just totals, or also splits and heart rate from Apple Health. No empty sections or map.

### Settings

From ⋯ on Today. It holds everything about the user's week, their data, and nothing the app can work out by itself.

| Group | Rows |
| --- | --- |
| Your week | How many runs, rides, lifts and walks, days you can train, time on those days, "Keep it free" or "My usual rest day" for each of the others, "After a missed day": "Days can move" or "Keep my days", long run day, two workouts in a day, "Ride instead of running for now", "How much": Relaxed, Normal or Aggressive, and for each kind "I like this" or "Only what's needed" |
| Lifting | "When rest is over": Nothing, Tap, or Tap and sound. ["Bar speed from your watch"](#lift), off at first, with the space that it takes and one button that deletes all of it on both devices. Time for a lift, "Lift days always train legs" |
| Easy runs and rides | Heart rate limit, with where it comes from. Length of a ride or walk. Units |
| Optional logs | The day, with Protein and Drinks. The week's food question. Keep my words. All off at first, each with "Never show this" |
| Your data | Where your data comes from, what the app found, save a copy, share files for a spreadsheet |
| A copy every night | Choose a folder. Then its name, when the last copy was made, what went wrong if something did, another folder, and stop |
| Your server | Only in a build with [the address of one](architecture.md#between-phone-and-server). Before: a field for the key, and one button that says what goes where. After: when everything was last sent, how much still waits, that readings go up in parts while they do, when the last backup there finished, what went wrong with "Try again", and "Stop sending" |
| About | How today's workout is picked, days left on this test version |

Where the week comes from is said on top. In "Change your week" only what the user changes becomes their own: how many of each, the days and their times, the day of the long run, how long things take. The rest goes on following what they do. If their last weeks show more than the app plans by itself, it says so with one button: "Your last weeks show more: training on 6 days a week, and sometimes two workouts on one day. The app doesn't plan that by itself." and "Plan that much". While some part is their own, there is one more button, "Follow what I do". It makes all of those parts follow their last weeks again, saves what else they changed on the page, and asks nothing. Below it: "How many of each, your days and their times, your long run day and how long things take come from your last weeks again. A day that you closed can open if you train on it." It isn't there while the past shows no usual week. Rows for a kind that isn't in the week are hidden. A change to the week shows the days left, laid out again, before it's saved. A kind that's new says how it starts: "The first runs are 20 minutes, mostly walking."

**"How much"** is the first group, with [three choices](recommendation.md#how-much-to-train), each with one line: "Fewer days, and an easy day when recovery is low." "Your week as you set it below." "Fewer fixed days off. Your recovery score picks them, and easy extras are offered." Below: "This is about all your activity together, not how heavy you lift. Sore spots and distance limits stay the same." Choosing one shows the days left before it's saved, like any change to the week. Without recovery scores, Aggressive says: "There is no recovery score yet, so your days stay as on Normal until there is." With 14 to 27 nights: "Your recovery score needs 28 nights to go by, so your days stay as on Normal until then."

**"Your server"** never shows the key again, and never interrupts: no alert, and on Today at most the line below. It says in a sentence what is wrong and what helps, such as "This key belongs to someone else's data, so nothing was sent and nothing was taken from there." If the server didn't take something, it names what and says that it is still on this iPhone. After 2 days without everything sent, or without a backup there, a line says so. "Stop sending" forgets the key and keeps the data in both places. If Claude was on, [it is turned off too](questions.md#a-new-yes-for-the-connector), and if the server doesn't confirm that, a line here says that Claude may still be on, with "Try again".

If the first key on this iPhone leads to data that shares no lift or workout with what is here, in place of all that it asks: "Is what is on this server yours? It has somebody's training or readings, but no lift or workout from this iPhone. So this can be somebody else's key. Nothing was sent, and nothing was taken from there." The two answers are "It's mine. Bring them together" and "It isn't mine. Stop sending". Below: "It's yours if you used this app with this server before, on another iPhone or before you installed it again. Once the two are together, they can't be taken apart."

**While a phone where the app was installed less than a day ago, for the first time or again, still gets its sore spots, lifts and answers from the server,** Today suggests nothing and says why: "Today's workout comes after that, because a sore spot can rule one out." Everything else is there: what to watch for, "Record a workout" with the most to run, how the user feels, and "Something feels wrong". "Try again" asks the server at once. The watch says "No suggestion yet" and has its buttons for a run and a lift. It is over in a moment with a connection, and "Stop sending" is the way on without one. A phone that has had the app for longer keeps its workout, with one line: "Still getting sore spots and lifts from your server. Today can still change."

**If much is missing in Apple Health at once,** Today asks below the other questions, and waits until those about a race, the past or the week are answered. "Did you train legs yesterday?" can be open beside it. It is: "Keep readings that Apple Health doesn't have?", with how many, two of the kinds, the days they are from, and "If you didn't delete them yourself, keep them." The answers are "Keep" and "Delete". Delete asks once more. Until then nothing is deleted.

**"I like this" and "Only what's needed"** are one row for each kind in the week, below the numbers. For lifts it says what that means: at most two a week, with 6 sets each and the same weights, and a word when a main lift gets weaker.

**"Where your data comes from"** has every source in one place, at any time. Apple Health: when it was last read, how far back it goes, whether older history is still being read, what it reads with the number of days and since when, "Let the app read more" while there is something that Apple never asked about, and "Read Apple Health again". Then StrongLifts and "A copy saved by this app", and what came from each StrongLifts file, with Undo.

"Save a copy" says that sets and weights, sore spots, check-ins and answers aren't in Apple Health. "A copy every night" says when the last copy outside this phone was saved, or "None yet". Once the user's server has confirmed all lifts, "Your lifts have no second copy" is gone from Today. The reminder to save a file every two weeks stays. The [files for a spreadsheet](architecture.md#files-for-a-spreadsheet) go to the system's share sheet. The last line is "This is a training aid, not medical advice." There is no setting for pain limits: only a [visit](#stop-and-see-someone) changes them.

### Body

**Purpose:** what the app knows about recovery and load, never mixed into one number.

**One line each.** Breathing rate, VO₂ max, sleeping heart rate, heart rate variability, blood oxygen, wrist temperature and sleep have equal space. The small charts show 30 days, or 90 for VO₂ max. The shaded band shows the middle 80% of the previous 60 days once there are 14 readings. Missing days leave a gap in the daily charts. A dash means there’s no current reading. VO₂ max shows the latest estimate with its date.

Breathing and blood oxygen come from the daily averages already saved on the phone. Sleep and both heart readings come from the night that ended today. At regular width the link to Recovery, the running chart and sore spots sit beside the seven readings. The rest of the [metrics plan](metrics.md#what-comes-first) comes later.

- **Recovery:** the score with its word, a sentence, 14 nights as dots with the Low band shaded, then the three parts, HRV, sleeping heart rate and sleep, each on a track with the user's usual range. HRV is there twice, each with its own usual range: the one from beat to beat, which the score uses, and Apple's own, to compare with Health and other apps. With only one or two readings in the night it says so. Sleep shows last night and the three nights before it. "Night by night" lists the 14.
- **Running:** miles a week as bars, this week's plan hatched. Rows for the last 7 days, the usual week, the longest run in 30 days and the most to run today, with why when it isn't obvious. Hidden for someone with no run in 28 days and none planned.
- **Lifting:** hard sets for legs, push and pull in the last 7 days, with a dashed line at the aim of 4. From release 3.
- **Sore spots:** open ones with their state, and "Something else is sore".

### Plan

Two views, Week and Past weeks, picked at the top. Both use [the honeycomb](#the-honeycomb).

The goal and the week sit above the list of days, or beside it at regular width. Past weeks come later. A workout moves with the Move button beside its day, which opens the list described under Rearrange. A day with two shows the second one below the first, and Move takes both.

**The week.** From top to bottom:

1. "17 miles and two lifts. Easy run today." Or "Three lifts and a walk. Rest today."
2. **[The week's cells](#the-week),** with today open.
3. **A line for each cell:** date, name, distance, minutes or sets, and Done, Today, Changed or No workout. A line opens Move, Skip and Change. If something was dropped or changed, a sentence says what and why.
4. **Rearrange.**
5. **Goal:** the race, "Week 7 of 16" and the verdict. Without one: "Training for a race? Add it".

**Rearrange.** The week's cells as a puzzle. Days that are over don't move. The rules below hold, but how it looks in the honeycomb isn't drawn yet.

- **Drag** a piece onto another cell, and the two days trade places. The sentence at the top answers while the finger is still down.
- **It fits:** a check and what else moves. "That fits. Rest moves to Thursday."
- **It doesn't:** a lock and the rule in plain words, with both workouts and the day named. "Lift B would be on Thursday, too close to Lift A. Lifts need two days between them." The cell is hatched, and the piece goes back when let go. No red, no shake, no buzz.
- **Without dragging,** and to a day that has no cell: tap a piece. A list shows every day left. The cell then takes the name of the new day, and the shape of the week stays. Days that fit say what else moves, and the others show the lock and the reason. Tap one.
- "Put back" returns to the plan as it was. "Done" keeps the week.
- A move that is allowed but goes against a wish, such as the long run on a Friday, says so and goes through.
- Moving a workout never changes how much there is. Skip and Change do that, from the day's line.

| Rule | What it says |
| --- | --- |
| W1 | "Hard runs need a day between them." |
| W2 | "That lift works your legs, and the long run needs them fresh." |
| W3 | "Lifts need two days between them." |
| W4 | "No lift on the long run day." |
| W5 | "That would be seven days without rest." |
| W6 | "Leg lifting stops two days before the race." |
| W7 | "You keep Fridays free." |

In release 2 the app can't see what is in a lift, so every lift counts as leg lifting. Fewer moves fit, and both lifts are called "Lift".

**After a missed day.** One line in a box between today's words and the piece, so that it is in view without scrolling, with [the rule](recommendation.md#a-missed-day) in plain words and one tap for the other way:

| When | What it says | The tap |
| --- | --- | --- |
| Days can move | "You rested Saturday, so Tuesday is open." | "Keep Tuesday as a rest day" |
| The user kept it | "Tuesday stays a rest day." | "Open it again" |
| Keep my days, on the usual rest day, if there's room | "You rested Monday. If you like, today has room for an easy run." | "Add the easy run" |
| The same, when the missed day was last week | "You rested Saturday. If you like, have an easy run today and leave out this Friday's." | "Have the easy run today" |

Never "missed", "skipped" or "owed", here or anywhere else on Today, and nothing in red. The watch says the first line on the rest day itself, when it has a workout.

**When a sore day changes the week.** The same week twice, Before and Now, with the reason first: "Your knee was at 3 on Sunday's run. Hard runs wait until it stays at 2 or less." Then "What's different" and "What stays". The changed cell has the [two arrows](#states). This opens from the line that says the week changed.

**Setting a goal.** One page: race, date, just finish or a target time, and what it adds to the week, with − and +: "A 5K adds two easy runs. They take the place of two walks until the race." "Check the date" gives the verdict. If the target is quicker than the prediction, the row says so and blocks nothing.

**The date is too tight.**

1. The title says so: "June 27 is too soon for this one".
2. One sentence with the number behind it.
3. Weeks needed and weeks there are: "A safe build-up needs 20 weeks. There's room for 16." Below it, the longest run by race week and the one that's needed.
4. What holds it back, for example a sore knee slowing growth to 5% a week.
5. The ways on, each with its own verdict: a shorter race that day, a later date (first "thin", first "on track"), the same day but just finishing, go ahead anyway.

The best option is chosen already, and the button names it: "Use the 10K". "Go ahead anyway" states the risk there, once. Verdicts are a word with an icon: On track (check), Thin, Too tight, Best effort, On hold.

**The road to race day.** The column of [past weeks](#past-weeks) with the race on top. Its detail screen has miles a week as bars, lighter weeks pale, race week last. Then the target against today's prediction, and when the app checks again.

### Lift

**Workouts.** The workouts in the user's order, their gym, and past lifts until History has them. Drag the exercises into order on the workout page. Each has its sets and next weight. "Start with a simple A and B" makes two to begin from. The shape of the whole workout and hard sets for each muscle group come later. Today links to the workout, its sets and why it’s next.

**Your gym.** Pounds or kilograms, the bar, pairs of each plate, and dumbbells. The usual ones are filled in. A machine's weights and how much an assisted exercise can help belong to the exercise. A weight that can't be loaded says so while it's typed, with the nearest one that can. Add [ready-made sets](architecture.md#lifting) to the plates already there, or give a plate its weight, pairs, color and kind. Choose which kind to prefer when two loads use the same number of plates. The bar still takes the heaviest plates first.

**Exercise settings.** "All the same", "Top set, then lighter sets" or "Each heavier", later drawn as blocks at their real proportions. Then sets, reps, how much lighter the later sets are, step, what happens after three misses, rests, and swaps for a sore spot. The swap list leaves out exercises that load all the same areas, and says what each one spares.

**A lift in progress.** The phone shows the current exercise, reps, weight, last set and rest clock. Each work set has a block. Yellow means done, and an outline marks the next one. Sets are logged [on either device](architecture.md#one-lift-on-the-phone-and-the-watch), with or without a watch. Nobody has tried this on a real phone and watch yet: [S7](architecture.md#real-device-tests) is open, and so is what it [doesn't do yet](architecture.md#what-one-lift-on-both-doesnt-do-yet).

**Bar path and speed.** An optional extra: nothing in the plan, the load or a weight uses it. It is on a past lift with a barbell squat, bench press or clean. Overhead presses and hang cleans aren't offered, because the reader needs the bar to go down first or to start on the floor.

- **Which set.** The page shows the exercise, the set, its weight and reps, and the day. If the lift has only one set that isn't a warm-up, it is filled in. Otherwise the person chooses it first. One tap changes it, also beside the result.
- **Film a set or pick a video.** Picking asks for access to Photos, once, after the video is picked. Without it the page says why it is needed, with a button to Settings.
- **How to film a set** is three short pages with a drawing each: from the side, one plain background, the plate in view. They come once, before the first recording, can be skipped, and open again with a button, also when a video couldn't be used. While the phone is set up, one line says whether the app [sees the plate](measuring.md#what-makes-a-video-work), or what is in the way.
- **Working it out** shows progress and Cancel. A video that can't be used gets "No numbers from this video" and the reason, whatever it is.
- **The result.** A clean shows peak speed. A squat or bench press shows average speed on the way up. Tap a rep to play it with its speed. The line gets thicker as the bar moves faster. Reduce Motion shows the whole path at once. If the video has another number of reps than the lift, a line says so, and the lift stays as it is. Nothing is saved yet, and the page says that the numbers are gone when you leave it. "Rough" is always there.
- **Check the plate** shows one frame of the video with the circle that was followed and the path of the first rep. If the circle isn't on the rim, the numbers are wrong, and the page says so. The frame is hidden while the app isn't in front.
- **From the watch.** If the switch in Settings is on, the watch records how the wrist moves in every lift while it is worn and measures, whichever device starts the lift or logs a set. The past lift has a line for each squat, bench press and deadlift that it recorded. It says how fast the bar went up on average and how much slower the last rep was than the fastest, always with "Rough", or [why there is no number](measuring.md#with-the-watch). If the watch saw another number of reps, a line says so, and the lift stays as it is. If nothing came an hour after such a lift, one line says "No watch data for this lift".
- **Examples** are invented, marked as a demo, and only in debug builds.

Tap “Sideways ×4” for true proportions. The optional question about the lifter’s side comes after the result and only changes “toward” and “away”. “Rough” explains what can throw the measurement off, and what was missing for this video, such as the lean of the phone. Earlier sets of the same exercise share one scale. Until sets are saved, only the examples have them.

**A lift on the phone.** Today, Plan and Lift offer “Start lift”. “Start on your watch only” opens the app there. The first start asks once about a rest reminder.

- The next set has the largest numbers and a picture of the plates for one side. Tap the weight to choose one you can load or tap the reps for one fewer. The big button and the outlined block both log it. Warm-ups are narrower.
- Rest counts up beside the target. Tap that line to change the rest and reminder. “Next: Set 2 of 3” and “Start set 2” refer to the set ahead. “Last set: 5 done” opens a correction. After a warm-up only Undo is there.
- Tap the next open block of another exercise to do it first. A skipped exercise can be taken up again unless a sore spot rules it out. The other finished sets can be edited in Past lifts.
- “Out of step with your watch” appears when the two disagree for more than a few seconds. Being out of reach alone says nothing.
- **One set or two?** If the two hadn't heard of each other and the app can't tell, it asks in a rest, between exercises or at the end: “Set 3 was logged on both, 40 seconds apart.” Or, if they showed different sets: “Set 2 and set 3 were logged 5 seconds apart.”
  - It is below the button on the phone. On the watch it has a page of its own, with the rest on it, which goes away when the next set comes up. So it never covers the button that logs. Both answers are on a 40 mm watch without turning the Crown, which has “24 s” there.
  - It comes up after 2 seconds, so a tap that was on its way can't answer it.
  - Answered on one, it is gone on both. Until then two logs of the same set count as one, and logs of different sets as two. “One” keeps the first of two different sets, with its own weight and reps, and the other is next again after the rest.
  - Undo takes back one of the two taps. The set is still done by the other one, so the rest goes on, and the question is gone.
  - Taps within 15 seconds count as one set without a question. The summary says so: “Front squat: set 2 was tapped on both and counts once.” If it was two, Past lifts can change it.
  - The summary stays open until it is answered. If sets come in from the watch later that day, “Lift done” is above the tabs again, with the question in it.
- Finishing on the watch closes the lift on the phone too. “Something feels wrong” stays open until the user is done with it.
- Leave by the down arrow. A bar above the tabs returns to the current set, also after a restart. Finish shows the week and sets, with four choices for how hard it was. Done goes back to Today.

**One exercise over time.** A sentence first ("Your top set went from 155 to 180 lb since mid-December"), then Top weight, Est. max or Volume, then [bests](records.md#lifts) and sessions. An estimated max says which set it came from, and stands apart from what was lifted.

**Import.** What was found, what needs a decision, what will be added, and the starting weights, all editable. Nothing is saved before "Add 46 lifts". It says that short sets aren't marked as missed, because the file can't tell. Undo removes the whole batch.

### History

**Progress** comes first on the History tab. Each row shows the best, how it changed lately and the next mark when there is one. A lower result gets the same ink as any other. Easy runs and walks and rides say how it is now instead of a best. "All" shows the other cards. [Records](records.md#where-it-shows) has the rules.

Tap a card for a sentence, a line over time once there are three points, and the results with dates and sources. The open Duo keeps the cards on the left and the selected result on the right. Fold it to keep reading that result. "Pin to the top" puts that card first, and says once what the plan already does for it. For a lift, the line shows an estimate and names the set behind it. The rep bests below it are weights actually lifted.

The app finds bests on its own. "Add a result" is optional. Pick what you did, enter the result and tap Done. "More" has the day, race, method and a note. Edit or delete a typed result; "Delete" asks once more. An exercise done with the body can be with weight added, with help, or neither. For a time or set the app found, choose "Not a record" to leave it out without changing the workout.

**After a run or lift**, ask about a sore spot first if a check-in is due. Show at most one new best under the summary. On the phone, put "Save as a record" just below the line, on by default. The switch sets the answer even if you go back without tapping Done. Off means "Not a record" in Progress. The watch shows only the line.

For a time that looks too fast, show "Was it measured right?" instead, with neither answer chosen. It stays out of Progress bests until confirmed.

Old runs that don't say where they were are one question on top of Progress, with "Outside", "Treadmill" and no answer chosen. After a tap the box says what it did, with "Undo", until the page closes.

Below Progress are the last 6 workouts. In a debug build, `-invented runner -records YES` saves an invented history once, with a new best in a lift and a run and a mile that looks too fast. With `-recordYears 6` there are six years more. It goes through the same screens and the same database as a real one.

**Saved workouts** will sit below Progress. Pick List or Calendar at the top of that section. To open a workout from [Past weeks](#past-weeks) on Plan, tap a week, then a cell.

- **Any of them opens the workout,** with what was done: time, heart rate and the sore spot for a run, sets and weights for a lift. If it was changed, one line says from what and why.
- **A workout that wasn't done** opens too: "Easy run, no workout that day. Nothing moved." It has "I did it, but it isn't here", for a workout that didn't arrive.

**List** groups runs and lifts by week with totals. **Calendar** has one icon a day, and two small ones for two sessions. Filters in both: All, and one for each kind they have done. Planned days are pale.

## The honeycomb

The week as cells that fit together, on Today, Plan and the watch. It shows what the plan and the records already say. It has no rules, points or rewards of its own.

### The week

- **Seven equal pieces** fit together in rows of two, three and two. Read Monday through Sunday from left to right, starting at the top. A walk takes up as much room as a long run.
- **Round knobs** join the six-sided pieces. Only shared edges have knobs. A slim edge catches the light on the phone. Small weeks and the watch use the same cuts, flat.
- **On each piece** are the day, an icon and the amount if known. Lifts use sets. Other workouts use minutes. The color and icon tell the kind of workout. Food and sleep have no marks in the puzzle. Last night still has its own line on Today.
- **Two workouts** share one piece. It shows the next workout until both are done. Plan lists the second one below the first. When the day is done, the piece shows the first workout recorded.
- **Tap a day** to read a finished run, see its piece or change the plan. On Today the details open beside the week at regular width.

### States

Each one differs in form or words, not only in color.

| State | Looks like |
| --- | --- |
| Planned | Gray, with its icon |
| Today | One solid piece with the weekday in bold rests by its empty place until the workout is saved |
| Done | In its color, with a check until the week is over |
| Changed | Two small arrows beside the day, only when the kind of workout changed. Another day or distance leaves no mark |
| Skipped | A plain cell with only the day. Never a hole, and nothing to fill later |
| Rest | Gray before, in its color from that morning. A tap explains how to change the week. A day that turns into rest keeps its cell |

### One place for today's piece

Today and Plan show the same week. Look through today’s opening to the page behind it. There is no icon in the opening. On the outside, a broken line traces the missing edge. The loose piece turns a little toward the outside of the week. Thursday rests above Wednesday so the whole middle stays open.

Starting a workout leaves the piece where it is. During a lift, the set count comes from the lift in progress. A change puts the new workout on the piece. Rest is already in place that morning because there is nothing to finish. A skipped workout leaves a plain piece in place.

**When the workout is saved**, the piece turns straight and drops into its place. The neighbors move aside a little and settle back with one short haptic. It takes under a second. The week stays in view at the same size. With Reduce Motion the piece is already in.

### Past weeks

A column of small flat honeycombs, the newest on top, each with its date and what was done. Never a tower: weeks don't stand on each other. A tap opens a week, and then a day. Only finished weeks are here.

- **With a race,** its name and date are above the column. On a hold (a sore spot at `stop`), "On hold" takes the place of the date.
- **Without one,** nothing says that a goal is missing.
- **Too tight** isn't drawn. [Words and numbers](#plan) say it.
- **Weeks from before the app** are done days only. None is shown as changed or skipped.

### What it must not do

- No reward for a full week, no count of full weeks, no "perfect week", and nothing for training more than planned.
- No sound, color, shape or word that makes a week look bad, whatever the sleep or food was.
- No warning in the picture. Sore spots, limits and verdicts have their own words and places.
- Only a workout still ahead today leaves an opening. Nothing stays open to make up later.

### Still open

- **Three icons:** a deck chair for rest, a shoe on a road for the long run and a moon for sleep. The owner has seen them but not confirmed them. Rest is a day off training and never means sleep, so its icon has no moon, bed or Z.
- **Rearranging** in the honeycomb.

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
- "Change this check-in", for a mis-tap. It is there on the day of the check-in and the day after. Later only a visit ends a stop

For the calf signs the title is "Get this checked today", the text says to call a doctor now, and nothing else is allowed either: "No training of any kind until someone has looked at it and you've recorded it here." For a possible bone injury the title is "See someone before you run".

**I saw someone:** one page.

1. When, who (doctor, physio or other, never a name), and how sore it was that day.
2. **What did they say?** OK to run, OK with limits, or No running. "With limits" opens the limits: longest run, runs a week, most pain on a run, until when, no hard runs, no hills, exercises to skip. The ones about runs show while the week has runs or a race is set. Exercises are picked from the user's own, because the rules can't tell what a typed name means. Two with the same name also say what they are done with. One that was typed in an older version stays on the page as "Not skipped yet. Pick it from the list, then remove this." "No running" asks for an end date, and without one it lasts until another visit is recorded. It also asks "Is riding OK?"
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
| Phone, at the bottom of Today | 2 |
| Watch, Today: last choice of "How do you feel?" | 2 |
| Phone, during a lift: a line under the last exercise | 2 |
| Watch, during a lift: in the ⋯ menu | 3 |
| Watch, during a run: swipe right to the controls | 2 and a swipe |
| Watch, while Apple's Workout app has the run: open our app, which lands on "Out on your run" | 2 |

Apple's app has the screen during its runs, so our app can't put a button there. The user reaches ours with the complication, the Smart Stack or the Crown.

**What's wrong?** Emergency signs first, then the everyday ones:

| Phone | Watch, no scrolling |
| --- | --- |
| Chest pain or pressure | Chest pain, fainted or very short of breath. *Or almost fainted, a racing heart and dizzy, or pain in arm, jaw or neck with effort* |
| Pain in an arm, the jaw, neck or upper back with effort | (same button) |
| Fainted | (same button) |
| Almost fainted | (same button) |
| Very short of breath | (same button) |
| Racing heart with dizziness | (same button) |
| Back pain with numb, weak or tingling legs. *Or numb between the legs, or new bladder or bowel trouble* | Back pain with numb or weak legs, with the same small text |
| A sore spot | A sore spot |
| Just sick | Just sick |

**The stop screen.** "Stop now. Call 911 or your local emergency number. Tell someone near you." One red button calls 911. Where 911 isn't the number, the button is left out and the words stay, so the app never dials a wrong one. There is no "are you sure" before it, because the screen itself does nothing but show the words. The system asks before a call, as usual.

- Rest timers and haptics stop. Logged sets are saved, and the lift is paused. A run is ended and saved, without asking.
- No run or lift is offered on either device, the complication included. "It has passed" closes this screen but doesn't bring training back.
- After "It has passed": "No more today. Get this checked today, even if it has passed. Talk to a doctor before you train again." Today then shows no workout, only "A doctor says I can train". It asks "Did a doctor say that you can train again?", with "Yes, a doctor said so" and "Yes, but only easy for now". After that, one easy day comes first.
- After "only easy for now", Today on the phone has a card below the pick: "Only easy for now. Easy runs, light lifts and no race, until a doctor allows everything.", with "A doctor allows everything", which asks once more. The reason says it too, on both devices: "Your doctor said only easy for now, so today is easy."

**A sore spot.** On Today it opens the check-in, or a new issue. One in the wrist, elbow, shoulder or upper back has a line of its own, when it is added and on its page: "Comes with effort, goes with rest? It can be your heart. Call a doctor today." On the watch a new spot can't be described, so running is off for today: "Describe it on your phone when you can." During a run: "Stop running", with End the run or Keep recording. During a lift: "Stop front squat. Carry on with the rest?" It isn't a miss, and the check-in comes in the evening.

**Just sick** sets the feel to Sick.

## Watch screens

| Screen | Content | Main button |
| --- | --- | --- |
| Today, run | The piece beside the name and minutes, then the reason. What to do in it is on Steps | Start |
| Today, ride or walk | Name, minutes, heart rate limit for a ride, the reason, "Start it in Workout" | None |
| Today, in the last 7 days before a race | Also the countdown: "5 days to your 10K" | As that day |
| Today, race | "Race", the distance on Steps | Start |
| Today, [waiting for the past](#waiting-for-the-past) | "Waiting for your history", how far away the pick is, how far a run may go today or why there is none, and the user's next workout | Start a run. With a lift also "Start Lift A" |
| Today, rest | "Rest", the reason, tomorrow | None |
| Today, lift, before there are workouts in the app | "Lift", the reason, what to avoid, where to log | None |
| Today, lift | "Lift", sets, the reason, the workout with its exercises, and what is left out because of a sore spot | Start |
| This week | Seven flat pieces with icons. VoiceOver reads each day in order | None |
| Exercises, one page down from Today, lift | Each exercise with its sets, weight and plates | "Do B instead", for each other workout |
| During a lift | [The lift logger](#watch-lift-logger), in place of all pages | The set |
| Steps | Each part with its effort or heart rate limit. Repeats are one block: "6 times" | None |
| How do you feel? | Fine, Tired, Sick, Something feels wrong | None |
| The run | [One big number](#during-a-run), two smaller ones, and what is left | None. Controls are a swipe away |
| Out on your run | Only when Apple's app records it: "The Workout app has it." | Something feels wrong |
| Run done | Distance and time, how the hard parts went. [The piece goes in](#a-piece-goes-in), and one line if it was a [new best](records.md#where-it-shows) | Check the knee, or Done |
| Check-in: number | One question, the number, − and +. It starts without a number, with last time's below it, because a 0 that nobody gave would read as "no pain" | Next |
| Check-in: signs | The sentence of signs, None, Yes | None |
| Check-in: choices | Four groups, then two or three choices each | None |

**The check-in on the watch** uses the same signs, words and results as the phone. After a run it asks the worst during it, and in the morning how it is now. Yes opens the four groups, then that group's choices, each on one screen. A `stop` answer goes straight to the result. Any other answer asks "Anything else?", because more than one can be true. The answers are saved when the result shows, so nothing is lost if the wrist goes down. "Change my answers" corrects them. If signs were saved before, the question is "You said" with those signs, and the main button is "Still true". A sign goes only with "Not true", because it may be what stops the runs. Under "Something feels wrong" it asks about the run that is on, and otherwise whether it was this morning or after training. For the four bone areas the first group is "On the bone".

**The run hand-off,** only if the user doesn't let our app save to Health. Start opens the run in Apple's Workout app. Depending on test S1, Apple's app may need a second tap. When the run is saved, our app matches it to the plan and asks about open sore spots. If the Workout app doesn't take the run, the pick shows the distance and heart rate limit with "Start a run in Workout".

### During a run

Our own recorder, from step 44. Everything has to be read in one glance, moving, at arm's length.

**The big number is the one that this part is steered by.** The others are smaller, and the band at the bottom says what is left.

| Part | Label | Big number | Smaller | Band |
| --- | --- | --- | --- | --- |
| Easy, long | "Easy" | Heart rate, with "under 150" | Pace, distance | "1.6 mi left" |
| Hard part | "3 of 5" | Average pace of this part, with its range. By feel: the time left, with "8 of 10" | Heart rate, distance | "1:24 left" |
| Recovery | "Recovery" | Time left, with "Next: 4 of 5" | Heart rate, pace | "Easy" |
| Pacer | "5K in 30:00" | "0:06", with "ahead" or "behind" | Pace for the rest, pace now | "1.2 mi left" |
| After the planned end | "That's the run" | Distance | Time, pace | "0.6 mi to limit", in gray |

- **Size:** the digits of the big number are at least 6 mm high, and those of the smaller ones about 3 mm. On a 46 mm watch that is type of 92 pt for a heart rate, 66 pt for a pace and 30 pt for the rest. On a 40 mm: 73, 54 and 26. A small word under each says what it is.
- **The band** is a thick bar across the whole width, with what is left in words below it. It has the color of what is happening: the day's color in a hard or steady part, the easy green in a warm-up, recovery or cool-down. It empties as the part goes on, so it can be read without reading. No text lies on its edge.
- **A pace outside the range** gets one word, "Ease off" or "A bit quicker", in the place of the range. No red, and no buzz.
- **Nothing on it can be tapped,** so a sleeve or rain does no harm. A part that ends by a tap is the exception: the words become the button "Next", also with Double Tap.
- **Always On:** the same places, dimmer. The bar becomes a thin line, and times lose their seconds unless the system draws them.

**The other pages.** Swipe right for the controls, left for Apple's Now Playing. Turn the Crown for the steps: [the run's shape](#shapes) with where you are, then this part, the next and what follows.

**Controls.** Pause and End. With steps also Skip and, when [it fits](running.md#following-the-steps), One more. Below them, across the whole width: Something feels wrong. End asks once if the plan isn't done: "End here? 2.1 of 3.5 mi. It counts as what you ran."

**Without a pick** there is "Start a run" with how far it may go today, "easy only" and "no hills" where that holds, and the heart rate to stay under, or why no run is possible. On race day it is "Start your race". When something speaks against it, that sentence comes first and the button is a quiet "Start a run anyway", never the main one. Below it is "Start Lift A" with the next of the user's own workouts, in the same way. The check-in is there too. Nothing starts while something about a sore spot is still on its way from the phone.

**Before the start:** today's run, then Start. Below it "On a treadmill". Three seconds count down, and a tap skips them. If the day isn't what the screen said anymore when they are over, because the user is sick or a lower limit came in, no run begins and Today says "Today has changed. Look again before you start." The first time, one screen says what the watch is about to ask for and why, with Go on and Not now.

**Afterwards:** the piece goes in, then the sore spot, which can wait with Later, then for a hard run "How hard was it?" with four answers ([order](running.md#after-the-run)).

**Something feels wrong, during a run.** An emergency sign ends the run and shows the stop screen. Just sick ends it too: "Rest until it passes". A sore spot ends the steps at the first tap, and then asks where it is. Next comes "Stop running. Walk back only if that doesn't make it worse. If it does, get a ride.", with End the run and Keep recording. The number and the signs are asked for after the run.

The mock-up is [mockups/run/index.html](mockups/run/index.html), with the screen we passed on: the whole display as one color that drains. It is easier to catch from the corner of the eye. But its edge runs through the digits, and a bright screen costs battery.

### A piece goes in

On the "Run done" screen and the lift summary, the piece snaps into its place in under a second, with one short haptic. It is the flat version of [the phone's piece](#one-place-for-todays-piece), with its name and amount outside the piece. Reduce Motion shows it in place. The button works from the start. It happens once per workout. A workout that arrives later, from the phone or Health, is simply there.

**A rest day has no such moment.** The piece is already in place when the user wakes up, and there is no haptic. A buzz for doing nothing would ask people to look at the watch on the one day they don't need it.

### Controls

| Control | Use |
| --- | --- |
| **Digital Crown** | Turns pages. It changes a number only on a screen that is about that number (check-in, change weight), or after the reps were tapped. A small bar by the Crown shows when it's live. One click per rep, point or weight step |
| **Double Tap** | Always the main button: log the set, go now, done, and Next in a run's part that ends by a tap. Never used for None or for anything in "Something feels wrong" |
| **Action button** (Ultra) | Starts today's lift, then logs sets |
| **Haptics** | In a run: [five cues](running.md#cues). In a lift: one short pattern when a set is logged, one reminder when rest ends if that is [turned on](#rest-and-its-reminder), one when the changeover moves on by itself, one short one when a piece goes in. None for ordinary taps |
| **Always On** | See below |

### Complication and Smart Stack

- **Small:** the icon only. **Large:** name, one line of what, and the icon. A stop shows the octagon sign and "No run". A rest day shows its icon and "Rest".
- Never yesterday's pick. If there is none for today: "Open to see today".
- The Smart Stack card adds the first part of the reason and moves up in the morning and at the user's usual training time.
- Tapping either opens the pick.

## Watch lift logger

It must be at least as quick as StrongLifts. The [speed table](architecture.md#speed-requirements) is the test. Tap through it in the mock-ups.

**Before the first lift** Start explains once why the watch is about to ask for Health: to save the heart rate and the workout. Then, once and for good, "When your rest is over: Should your watch tell you?" with Tap, Tap and sound, and No ([more](#rest-and-its-reminder)). Somebody who has answered on the phone isn't asked. Every way to start a lift goes through these questions: the pick, "Do B instead", Lift under the pick, Change today and a workout of the user's own. None of them comes during a lift.

**Start** says what the workout takes, and when it was cut: "A, cut to 6 of 15 sets to fit 40 min", or "still over 40 min" if what is never cut takes longer. One page down are its exercises with the weight of every set, "135 lb × 3, then 3 × 3 at 120 lb", the warm-ups on a line of their own, and "Do B instead". That holds until the user asks for something else on the phone.

**When there is little room,** things are left out, never cut. At the normal text size no number is cut on the 40 mm watch, nothing hangs over the edge, and the main button is whole without a scroll. With very large text the page may scroll.

**The set.** From the top: ⋯ and Undo, exercise and which set, a row of blocks for all its sets, the weight with a ± button, plates a side with the [heart rate](#heart-rate-in-a-lift), one line if there is something to say, such as last time, and the big button: "✓ 5 reps". When a rest came before the set, its clock takes the place of the blocks. "Alone? Set the safety bars." shows only until the first set of the exercise is logged, because the page before Start says it too. One tap logs the set with the planned reps and starts the rest. Warm-ups work the same way. Only the last one has a rest after it.

**Rest.** It starts by itself with each logged set and counts up, with how long is planned: "Rest 1:32 of 3:00". It goes on counting when that is over. No color and no word about being late. Before a warm-up no rest is planned, so it is only "Rest 0:40". After 15 minutes it says "Long break" and stops counting. The rest of the screen is the next set already. In the color of the exercise: "Next: Set 2 of 3", the last line that may get smaller. Then the weight with its reps, "122.5 lb × 8", and the plates with the heart rate. If those two don't fit beside each other, the plates lose "a side". There are no blocks and no ±, but a tap on the weight still changes it while the rest goes on, and so does "Change the weight" in ⋯. With [bar speed](measuring.md#bar-speed) turned on, one line with the last set's speed. So nothing large on it is about the last set. At the bottom:

- **"Start set 1"** ends the rest. It logs nothing.
- **Above it, small: "Did 5 reps"**, or "Did 5", with − and +, for a missed set or one more. Not after a warm-up: nothing depends on its reps, and beside the next set they read as its plan.

When the planned rest is over, the big button takes their place without a word, and the clock goes on counting. So a set still costs one tap.

**Four details that prevent mistakes**

1. For about 1.5 seconds after a set is logged, "Start set" does nothing, so a quick extra tap can't end the rest.
2. Undo stays at the top left from the moment a set is logged.
3. After an exercise's last set there is no rest. Without a rest screen there would be nowhere to correct the reps, so a short **changeover** screen shows the last set with − and +, next time's weight on a line of its own and the next exercise. On a small watch it leaves out the plates first, then "+1 set". It moves on by itself after about 8 seconds, or with Next. After the last exercise it moves on to "All sets done", because the user may want to undo something.
4. For 0.6 seconds after any tap or new screen, nothing is logged, undone or finished. The buttons of the rest are where the big button comes.

**Missed reps.** The rest grows to 5 minutes, and a missed top set shows the new weight of the lighter sets at once, with "Lighter sets drop to 155" where there is room.

**Change weight.** Tap the weight, also the next one during the rest, turn the Crown or tap − and +, Done. If the wrist goes down before Done, the number is still there afterwards. A drawing shows the plates. If the top set changes, "Lighter sets follow: 170".

**One more set.** In ⋯, on the changeover as "+1 set", and after the last set. It has the weight and the rest of the last one. It is no part of the plan, so it can't be a miss, and it changes no weight once there is one. It isn't there for an exercise that a sore spot rules out.

**Skip or finish.** ⋯, also on the changeover, opens: Skip (or Stop) this exercise, Something feels wrong, One more set, Do another first, Finish the lift. Before a warm-up it also offers "Skip the warm-up". Skipping takes two taps. A reason can be given afterwards, on a screen that goes away after about 6 seconds: in use, no time, tired or sore. "Sore" opens "Something feels wrong". Undo on that screen takes back the skip. Later, "Do another first" also has what was skipped or stopped, but nothing that a sore spot rules out. Finish says what it counts as: "8 of 12 sets done. That counts as a full lift. Nothing counts as missed."

**The last set.** After its changeover comes "All sets done", with Finish the lift, Undo, and Take one up again if an exercise was skipped or stopped. The changeover has Finish too. Nothing reminds the user. A lift finished more than 10 minutes after its last set ends at that set, or with sets left more than an hour after it. One that nobody finishes [stays open until its day is over](#a-lift-with-long-breaks).

**Summary.** Sets, [the piece going in](#a-piece-goes-in), "How hard was it?" with the four answers of a hard run, next time's weight for each exercise, and one line if there was a [new best](records.md#where-it-shows).

**Always On.** Same places, thinner and dimmer, no filled areas and no buttons drawn: exercise, weight, reps and plates, and the rest with how long is planned. The rest is system timer text. Raising the wrist or a tap brings the full screen back, and that tap doesn't log anything. A stop, or being sick, shows here too, in place of the exercise and its weight.

**Not saved.** If the store refuses a set, the button doesn't turn into rest. It says "Not saved. Tap again", with a long haptic. The confirming haptic comes only after the set is on disk.

### Heart rate in a lift

The last beat stands small at the end of the line with the plates, on the set and during the rest. For the first minute without one there is a dash. When something is wrong, a crossed out heart is there, and "No heart rate" on the line below it, before anything else but "not saved". During a rest on the smallest watch there is only the heart. A tap on either says why, as far as the app can know, and what to do:

| What happened | What the page says |
| --- | --- |
| Nobody has asked yet, because the lift was started on the phone | The line is "Allow heart rate". The page has the question from before the first lift, with "Allow Health". It never opens by itself, and the big button logs all the while |
| The app may not save workouts | Without that the watch doesn't measure. Settings on the watch, then Health, Apps, and the app's name |
| The session couldn't start | It couldn't start to measure. "Try again" is there, and says that it ends a workout of another app |
| Another app started a workout | The watch measures for one at a time |
| The session ended, and the system didn't say why | The watch stopped measuring |
| It is on, but no beat came for a minute | Wear the watch tighter. Then both places in Settings: this app's access, and Privacy & Security, Health, Heart Rate for the whole watch |

Apple Health never says that reading was refused, so the app doesn't say it either. When nothing is being recorded, the text says that the sets are saved all the same. [When it tries again](architecture.md#how-it-works-on-the-watch).

### Rest and its reminder

A tap on the rest, or "Rest and reminder" in ⋯, opens a page with both:

- **How long,** for the exercise on the screen, in steps of 15 seconds. It holds from now on and next time. On the phone it is "Rest" in the exercise. [The usual ones](recommendation.md#lifting) are longer for heavy and fast lifts. After missed reps it is never less than the rest for that.
- **When it is over:** Nothing, Tap, or Tap and sound. Choosing one plays it. It holds for every lift, and is in the phone's Settings too. The later choice counts, wherever it was made.

There is one reminder for each rest, and nothing after it. It doesn't come when it would be more than 5 seconds late. "Tap" is three short taps, meant to be felt and not heard. "Tap and sound" is the watch's own haptic for a notification, and is quiet in Silent Mode.

With the wrist down the app can only play it while the watch records the lift. Without that, one notification, "Rest is over", takes its place, on the watch only. So the watch asks for notifications when somebody chooses a reminder, and never otherwise.

**A lift on the phone** has the same choice and the same rest, and a change on one device holds on both. Only one of them reminds: the one that the last set was logged on. The [phone](architecture.md#one-lift-on-the-phone-and-the-watch) asks for notifications only after a reminder is chosen and sends one notification for a locked phone. Without "sound" that notification is silent, so on a phone without a watch "Tap" may go unnoticed.

### A lift with long breaks

For someone who lifts at home and does other things in between. [Step 53](plan.md#53-lifting-at-your-own-pace) has built it, but for the split over the day.

- **A lift stays open** until the user finishes it or its day is over. No notification says that it is still open, and nothing asks. Opening the app goes straight back to the next set.
- **At the end of the day** it is saved as of its last set: with the first look at the watch on a later day, an hour or more after that set. So someone who lifts past midnight goes on. There is no summary the next morning. The phone does the same for a lift from the watch, 4 hours after the last set it knows of, so that tomorrow's pick knows of it while the watch is in a drawer. A set that comes in later is added.
- **Split over the day:** "Go on with this lift" adds sets to one that was finished today. It counts as one lift. Planned.
- **The watch's workout session ends** after an hour without a set, to save the battery, and starts again with the next set. The lift itself goes on. Apple Health has one workout for it: the one from after the break covers the whole lift and takes the place of the first.
- **The reminder at the end of a rest** is a [choice](#rest-and-its-reminder). A break has none of its own.
- **Rest since the last set** is worked out from the moment each set was logged, so it includes the set itself. The phone shows it beside the set in the history: "5 × 185 lb, after 3:10". Over 15 minutes it says "after a long break". A set that was filled in later has none, nor does the one after it, nor one from another app. Two sets logged within 15 seconds were done earlier, so neither has one.
- **The Lift tab on the phone** shows the lift that is going on: the last set that came in, and the rest since. Every set is sent as it is logged. Without a connection it stays at the last one it knows.
- **Rests and breaks count for nothing else:** no load, no weight, no pick.

## Taps for the key jobs

| Job | Taps |
| --- | --- |
| See today's workout and why | 0 from the complication, 1 to open |
| Start a run | 1. Until step 44 perhaps 1 more in Apple's app (S1). From the phone 1 there and 1 on the watch |
| Pause, skip a part or add a repeat | A swipe and 1 |
| End a run early | A swipe and 2 |
| Start a lift | 1. From the phone 1 there and 1 on the watch |
| Log a set as planned | 1, or Double Tap, or the Action button |
| Whole Lift A, all 12 sets and 11 warm-ups | 25, with Start and Finish. Without warm-ups, 14 |
| Missed 2 reps | 2 more |
| Go before the rest is over | 1 |
| Change the rest or its reminder | 2, and a third for each 15 seconds more |
| Change the weight | 2 and the Crown |
| Undo | 1 |
| Skip an exercise | 2 |
| Finish early | 3 |
| Move a workout to another day | Rearrange, one drag, Done. Without dragging: 4 taps |
| Check-in on the watch, nothing special | 2 and the Crown |
| Check-in on the watch with one sign | 4 for a stop sign, 5 for any other, and the Crown |
| Check-in on the phone, nothing special | 4 |
| Report an emergency sign | 2, or 3 in a lift on the watch. In a run a swipe comes first |

## The look

### Three directions

| Direction | Idea | Why or why not |
| --- | --- | --- |
| **Effort shapes** (chosen for the inside of a workout) | Each workout is a flat silhouette: width is time, height is effort | The picture carries information, joins runs and lifts in one system, and still reads without color. For whole days and weeks, [the honeycomb](#the-honeycomb) took its place |
| Trail signs | Signposts, blazes and condensed letters on green | Friendly outdoors but odd in a gym, and the symbols have to be learned |
| Race number | A big number on a bib | Bold for races and intervals, but the big number says little on easy and rest days |

The last section of the mock-ups shows the two we passed on. The look is our own and takes nothing from StrongLifts' design.

### Icons

Drawn for this app, in one style: objects, as solid dark shapes. Each has to read at 20 pt without its name. Never SF Symbols for a workout, sleep or food. They are fine for tabs, flags and other controls.

### Shapes

The inside of one workout, in Steps, the lift and its detail.

- **Run:** each step is as wide as its minutes and as high as its effort out of 10. On one screen, all shapes share a scale.
- **Lift:** one block per set. Height is the weight against that exercise's heaviest set, raised to the power 1.7 so that lighter sets look different. Warm-ups are narrower and paler.

### Color

One color per kind of day, the same in light and dark. Cells and pieces have soft depth on the phone: lighter tops, darker sides, one shadow. The watch is flat. Nothing else in the apps has gradients or shadows.

| | Lift | Easy run | Hard run | Long run | Ride | Walk | Rest |
| --- | --- | --- | --- | --- | --- | --- | --- |
| Cell | `#FFCA46` | `#60D6AD` | `#FF895D` | `#80B9FF` | `#50CED4` | `#BBA4FF` | `#BBCCE1` |
| Icon and text on it | `#583800` | `#094934` | `#722407` | `#103C79` | `#06454C` | `#40237A` | `#293F61` |
| Chart mark, light | `#D9A000` | `#12876A` | `#D8481F` | `#2F6FD0` | open | open | `#87939C` |
| Chart mark, dark | `#C49300` | `#14A07F` | `#D8481F` | `#4C8AE8` | open | open | `#7D8992` |

| | Planned | Icon and text on it | Skipped | Text on it |
| --- | --- | --- | --- | --- |
| Light | `#E0E6EB` | `#526271` | `#CBD3D8` | `#3C4B55` |
| Dark | `#394550` | `#D5DFE7` | `#55636E` | `#F3F6F8` |

| | Text | Second text | Background | Quiet fill | Line | Stop |
| --- | --- | --- | --- | --- | --- | --- |
| Light | `#171B20` | `#555F68` | `#FCFCFA` | `#F0F2F4` | `#DCE1E5` | `#B3261E` |
| Dark | `#F6F7FA` | `#ACB8C3` | `#101316` | `#1B2025` | `#2C343B` | `#FF8A80` |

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
- Watch: 12 pt side margins. Main button at least 50 pt high, 64 pt for logging a set. On the 40 mm watch 44 pt to start one or to go on to the next exercise, and 52 pt for logging while a line above it has something to say. Bottom corners follow the screen's curve.

### Charts

- One axis, never two. A sentence above says what the chart shows.
- Bars at most 24 pt wide, from zero. Weight and score charts may start above zero, because they use dots and lines.
- Dots have a thin ring in the background color. Reference lines are dashed and named at their end.
- Text is in the text colors, never a mark's color.
- No red and green zones. The only band is a gray one for "Low".
- Planned is hatched in charts, a lighter week is pale, a missed top set is a × at the weight tried and not joined to the line, a light day is an open circle left out of the line.
- A tap shows the value. The same values are always in a list on the screen.

### Pictures

Flat scenes inside an easy or long run and a rest day, where the shape alone says little. Never in a quality run or a lift. They darken in dark mode and are hidden from VoiceOver. Without them the drawn fallback shows, so nothing depends on them. They are bundled with the app, never downloaded. The front squat drawing is a style sample only: exercise pictures aren't in the plan.

### Motion

The log button settles in 0.2 seconds, and the rest only counts. A [piece goes in](#a-piece-goes-in) after a workout, and pieces slide when the week is rearranged. During a run only its numbers and the band change. Nothing else moves, and nothing is drawn again while it stands still. With Reduce Motion the drain goes down in 10 steps, the button only changes color, and pieces and screens change at once.

## Accessibility

- **Dynamic Type:** everything grows, up to the largest accessibility size. From the first accessibility size, rows with a value on the right stack it below, chips go one per line, and the 0 to 10 scale becomes a stepper. The [cells keep their size](#voiceover-and-large-text-in-the-honeycomb).
- **Watch text size:** the name, the weight and the main button always stay on screen. Plates and last time move below the fold first.
- **VoiceOver, shapes:** a shape reads as a sentence: "Quality run, 42 minutes: 10 easy, 6 times 2 hard and 2 easy, 10 easy." A lift block reads "Front squat, top set, 185 pounds, 5 reps, not done", with actions for log, one fewer rep and change weight.
- **The honeycomb:** see [below](#voiceover-and-large-text-in-the-honeycomb).
- **VoiceOver, watch lift:** focus lands on the main button after each change. The rest clock speaks at 60, 30 and 10 seconds, not every second.
- **Charts** use Audio Graphs, and the list below holds the same values.
- **Color is never the only signal.** Kinds of day differ by icon and name, verdicts and states by word and icon, planned and done by a check in the week and hatching in charts.
- **Contrast** at least 4.5 to 1 for text in both modes. Higher with Increase Contrast.
- **Touch targets** at least 44 pt on the phone, cells and past weeks included. On the watch, 40 pt high, except the small top buttons, which get a larger touch area than their drawing.
- **Timed screens** (changeover, skip reasons) wait for the user when VoiceOver, Switch Control or AssistiveTouch is on.
- **Haptics and sound:** end of rest is a screen change and, if turned on, a haptic, with a sound or without.

### VoiceOver and large text in the honeycomb

| Where | What it says |
| --- | --- |
| A cell | "Wednesday, hard run, 40 minutes, done" |
| Planned, and today | "Friday, long run, 70 minutes, planned". "Wednesday, hard run, 40 minutes, today" |
| Changed | "Wednesday, easy run, 20 minutes, instead of hard run, done" |
| Skipped | "Monday, walk, no workout" |
| Rest, from that morning | "Sunday, rest" |
| Today's place | The same as its cell |
| A past week | "Week of June 8. 2 lifts, 1 easy run, 1 skipped." A double-tap opens it, and then it reads each day |

- Cells are read in the order of the days, not by where they lie. Each is a button that opens its piece.
- **Rearranging:** each piece has one action per day that fits, "Move to Saturday". Double-tap opens the list, which also has the days that don't fit and why. The answer is spoken after the move: "That fits. Rest moves to Thursday."
- **Larger text:** the cells keep their size. At the accessibility sizes a cell shows only the day and the icon, larger, and the days are listed below in words. Rearrange then opens as the list.
- **Increase Contrast** makes text and icons on the cells darker, or lighter in dark mode, and the edges stronger.
- Voice Control and Switch Control use the lists too.

## Empty, missing and stale data

| Situation | What shows |
| --- | --- |
| Before any Health access | "Hello", why Health is needed, "Choose all data, not only the last 30 days", one button. Then what comes when: a pick today, a score after 14 nights, and with runs, running load after 28 days |
| No permission, or nothing found | "No data found. Check permissions." with a link. The app can't tell the two apart, so it doesn't guess |
| Set up before the app read more than workouts and sleep | Once, by itself, a page over Today: "Read more from Apple Health?", with "Continue" and "Not now". Not while something is being read, or a sore spot or a lift waits. Later it is in Settings ([asking](health.md#asking)) |
| Set up before the app read sleep | A card on Today and Body: "Last night can count too", what it reads and why, one button. Everything else stays as it was |
| The newest workouts are being read | "Reading your last workouts…" in place of the pick. Sore spots, check-ins, "How do you feel?" and "Something feels wrong" are there meanwhile |
| Last night not in yet | The planned workout, "Waiting for last night's sleep. This may change once." Recovery: "Not here yet" |
| The pick changed after the wait | One line saying what changed. Never more than once, and never after the workout started |
| No sleep recorded | "No sleep recorded last night." The pick uses how the user feels. Never yesterday's score |
| Log question not answered | Nothing. The card goes away at noon |
| Watch missed part of the night | "Your watch didn't record the whole night." No hours asleep. The score shows if there is one |
| Fewer than 14 nights | "9 of 14 nights" in place of the score |
| Sleep, but no HRV or heart rate | The score with "Partial", from sleep. "How do you feel?" comes first, because a quality run needs "Fine" |
| Fewer than 28 known days | [Waiting for the past](#waiting-for-the-past), on the phone and on the watch. Runs and lifts are recorded all the same |
| Fewer than 28 days of runs | No weekly comparison. One question, only if the week has a run: "What was your longest run this month?" "There is nothing older" doesn't answer it |
| A change of the week, or a race, that closes the pick | Before it is saved: "Your daily pick will wait for 28 more days: your lifts say nothing about runs, rides and walks." |
| A kind that isn't in the week | Nothing. No empty chart, no zero, no question, and no hint to add it |
| Watch hasn't heard from the phone for 3 days | "Last update Monday" under the reason |
| More than 7 days | "Open the app on your phone." Only easy, light or rest |
| Runs or lifts may be missing | "Runs and lifts: yesterday, 6 PM. Did you train since?" |
| No sore spots | "Nothing sore" and the button. No empty chart |
| No goal | The week and [past weeks](#past-weeks). They are complete, not waiting for a goal |
| First week with the app | This week. Past weeks say "Your first finished week goes here", or show the weeks found in Health |
| No lifts yet, with lifts in the week | "Build your first workout" and "Bring in StrongLifts history" |
| No bests yet | "Your first results show up here by themselves." No empty cards, and no list of distances to fill |
| One point in a chart | The value as text. A chart needs three |

## Settled during design

These came up while drawing the screens. Points 1 to 3 are now in recommendation.md.

| # | Point | Answer |
| --- | --- | --- |
| 1 | After an emergency sign "has passed" | No training until the user confirms a doctor says it's OK, then an easy day first. Only easy days while the doctor allows nothing more |
| 2 | "Just finish" on the same day | Its own option with its own verdict, when a target time was set |
| 3 | Rounding for miles | Down to the nearest quarter mile, for runs and limits |
| 4 | A dull spread ache when hopping, in a bone area | Still `worse`. Both hop questions are asked |
| 5 | A new sore spot on the watch | Inside "Something feels wrong", so there is one place to look |
| 6 | Double Tap on the rest screen means "Start set 1", so a second pinch right after logging would skip the rest | Ignored for the same 1.5 seconds |
| 7 | Days a week differ from person to person | Always [seven cells](#the-week). A day off is a rest cell, as whole as the others |
| 8 | A long day could have a larger cell | No. The cells would no longer fit, and a light week would look small |
| 9 | A workout that wasn't done could leave a hole | No. It looks like damage, and it would stay for good. It is a plain cell |
| 10 | Finished weeks could pile up as a tower | No. Only the top week can be read, and it looks as if it could fall. Past weeks are a column of small flat honeycombs |
| 11 | Rest days could get the moment when a piece goes in | No. The piece is in place from the morning |

**About the mock-up numbers.** Planned minutes for a run use 10.5 to 11.2 minutes a mile, by kind of run. Rest runs 20 times faster in the tap-through. Nothing on the page can place a call.
