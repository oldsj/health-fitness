# Architecture

Checked against public documentation on December 23, 2026 (iOS and watchOS 27.3, Xcode 27.3). The app requires iOS 27 and watchOS 27 or later. Every example value here is invented. **[Not confirmed]** marks a claim that Apple, Cloudflare or StrongLifts does not document clearly. **[S1]** to **[S11]** always mean the [real-device tests](#real-device-tests). Release numbers are those in [Releases](#releases).

It is called "Training" under its icon. See [Renaming](#repo-config-and-renaming).

Related docs: [recommendation.md](recommendation.md) defines the rules that pick a workout, plan toward a goal and suggest the next weight. [learnings.md](learnings.md) covers how to compute sleep nights, HRV and run efforts, and the pitfalls of the StrongLifts file. This doc defines where those rules run and what they can read and store.

## Recommendations

1. **The recommendation engine runs on the phone and the watch**, from one Swift package, in two steps. The phone turns history into baselines and load (`derive`). The watch or phone adds last night and the check-ins and picks (`decide`). The server does not run it.
2. **Runs use our own watch session too,** with the steps from the plan ([running.md](running.md), decided by the owner). Until step 44, and as the fallback after it, our watch app hands the run to Apple's Workout app with `openInWorkoutApp()`.
3. **Lifts use our own watch session** (`HKWorkoutSession` with `HKLiveWorkoutBuilder`) and our own set logger. Lifting is part of the app and replaces StrongLifts.
4. **Our store is the source of truth for sets, reps and weight.** HealthKit has no type for them. Apple Health gets the workout, heart rate, energy and effort.
5. **Every set is saved on the device before the screen confirms it.** Sync comes later and can only add to the log, never lose a set.
6. **The server is the home of the whole record** (decided by the owner): one Durable Object per user, [encrypted with our own key](#encryption-with-our-own-key), plus nightly copies in R2. The phone and the watch keep a working copy, so a workout, the pick and a pain stop never wait for signal. Apple Health is where numbers come from, not where they live. The server isn't live yet. Until it is, the phone has the only full record, and a file export covers what Health can't rebuild.
7. **The first wrist version is today's pick, a run that starts in Workout, and pain check-ins.** Our own run recorder comes right after it, then goals and the week plan, then lifting. Until the lift logger is ready, a lift day says so and the user keeps logging in StrongLifts.

## What runs where

```mermaid
flowchart LR
  subgraph Watch
    WH[(Health store<br/>about a week)] --> WE[Decide]
    WE --> WP[Today's pick]
    WP -->|run or lift| WL[Our session]
    WP -.->|run, as the fallback| WA[Apple Workout app]
    WL -->|parts, sets| WD[(App database)]
    WA --> WH
    WL -->|workout, heart rate, route| WH
  end
  subgraph Phone
    PH[(Health store<br/>full history)] --> PE[Derive, decide, planner]
    PE --> PD[(App database)]
  end
  WH <-->|Apple syncs| PH
  PD -->|day snapshot| WE
  WD <-->|lift log, check-ins, picks| PD
  PD <-->|sync| S[(Worker + Durable Object<br/>the whole record)]
  S -->|nightly| R[(R2 backup)]
```

| Part | Phone | Watch | Server |
|---|---|---|---|
| Read Apple Health | Yes, full history | Yes, about the last week | Never |
| The whole record | Working copy, and the only full one until the server is live | Working copy of what it needs | Its home |
| Baselines, training load | Computes them | Uses the phone's snapshot | Stores results |
| Today's pick | Yes | Yes, and usually first | Stores it |
| Goal plan, week by week | Computes it | Shows it | Stores it |
| Next lift weights | Yes | Yes | Stores the log they come from |
| Run a workout | Start and mirror | Primary | No |
| History, calendar, charts | Computed on the phone, works offline | Last time's numbers only | Later: web view |
| Backup, restore, export | Local file export, also without signal | No | Yes |

### Why the engine is on the devices

- **Apple Health can be read only on the devices.** A server engine could only see what the phone last uploaded.
- **The phone is often locked when the pick is needed.** HealthKit data can't be read while the phone is locked ([Apple Platform Security](https://support.apple.com/guide/security/protecting-access-to-users-health-data-sec88be9900f/web)). The watch is unlocked on the wrist and recorded last night's heart rate variability (HRV) and sleep itself.
- **It must work with no network.** Early morning, on a trail, or in a gym basement.
- **The rules are small and deterministic.** They need no server compute.

What this costs: rule changes ship as app updates, not server deploys. With one user on TestFlight that is acceptable.

### The Rust core

The owner decided that all rules move to one core in Rust, which the phone, the watch, the server and later Android share. It is in `core/`, [joined to Swift](#the-join-to-swift) with [UniFFI](https://mozilla.github.io/uniffi-rs/). **For now the apps pick and plan only with the Swift rules in `packages/Core`.** The one thing they ask the core about training is [the check of a week](planning.md#how-far-the-check-is), which Swift doesn't have. A rule goes over in three steps: it is written in Rust, both give the same answers until they never differ, and only then do the apps use the Rust one and the Swift one goes. Until that last step, a change to a rule that is in both goes into both, in the same pull request.

| In `core/crates/rules` | Still only in Swift |
|---|---|
| What a sore spot allows today (R2, R4 and R10): merging check-ins from two devices, which visits count, the state of each day with its cause, and the limits on runs, rides, walks and lifts that follow | |
| The training log (`DayLog`), made out of single workouts: joined parts of a run, possible races, days off and unknown days, the load of a day, the usual pace, distances that nobody can run, and adding what comes in later | Which workouts go into it (`Derived.swift`), and what of it is only for planning: how many of each kind, the usual easy run, hard sessions, and the usual week (`UsualWeek.swift`) |
| What the limits need of that log: the week, the usual week, the last run that felt fine, breaks and the way back, and what an issue keeps of the running before it (`RunningBefore`) | |
| Every rule for the day, R0 to R14, and old data (`DailyRules`): the strictest of them, what is left after a run today, what no choice of the user's lifts, what the next days start from, and what is missing. With it being ill, coming back after it and emergency signs (`WellbeingLog`), caution, the run-walk start, and what the three levels do to a morning with a low recovery score | The recovery score itself and its cautions (`RecoveryReport`), which Rust gets ready-made. What a level adds on a good day: opening a rest day, and offers (`LevelToday`) |
| Whether a week that is given fits (`WeekCheck`), with [a word for each day](planning.md#how-far-the-check-is). It asks `DailyRules` about each day as on its own morning, with the days before it counted in the log as planned. Its own are the rules between days and how far the week goes. Swift has nothing that does the same | Making a week: the limits of a day while its order is still open, which order costs least (`WeekLayout`), and how long its runs are (`RunLengths`) |
| How far a run with steps goes, from the usual pace and the last hard result (`Paces`). In Swift it is `QualitySession.runKm` and `RunPaces` | Which hard session is due, and the range of pace that it shows |
| The last check that a workout passes (`Limits.allows`), rounding a distance down, and whether a workout is longer or harder than the one planned before a missed day (`isMore`) | Holding a week after a missed day (`WeekHold`), planning a week, picking a workout, the plan for a race, and all of lifting |
| The settings that these rules use | The bounds that no saved setting may pass (`ConfigBounds.swift`). So the Rust rules may only get settings that Swift has checked |

- **Pure, and the compiler sees to it.** `crates/rules` has no dependencies, no unsafe code and no standard library (`no_std`), so there is no clock, file or network to reach. The day and every time come in as input.
- **The same numbers, to the last digit.** Distances and averages are 64-bit floating point in both, and some of them decide something. Both only add, subtract, multiply, divide and compare, in the same order, and every device rounds those alike. An average is a sum of whole numbers, divided once. The comparison allows no difference at all, but for one: how far a hard session goes needs a power, which the language doesn't have without its standard library. There Rust works it out by halving, and may differ from Swift in the 12th digit.
- **How both are compared:** `make core-rust` runs the [pain stories](../vectors/README.md#painjson) in Rust too. Then Swift tests write many invented cases with their answers to files, in the format that the app saves, and Rust has to give the same answers. The files are about 150 MB, so they are made each time and not committed.
  - 1,500 sore spots with three questions each: the status, limits and history. They have edits from two devices, signs taken back, corrected and future visits, unknown days, runs without a distance, breaks, and in half of the questions other settings.
  - 1,500 training logs out of single workouts, with more added later, and four questions each about the running before a day and a break. They have parts of a run that are just close enough to be one, runs saved twice, races that nobody named, and breaks one day around each rule.
  - About 3,300 days with all rules for each, once more when the length of the week is known, and for each of them workouts that pass the last check or don't. The [examples](../vectors/README.md#daysjson) and 240 invented people are the days as a pick sees them. The other 1,500 cases are at random, with no, one or two sore spots in either order and often in the same place, all three levels, other settings in 4 of 10, and runs, races, breaks and gaps that end on the day a rule does, or one day before or after it. How far a hard session goes has to be the same too. [`weeks.json`](../vectors/README.md#weeksjson) isn't in here: its reader doesn't give out what it asks.
- **The check of a week has a test of its own** (`tests/mornings.rs`), because there is nothing to compare it with. Invented people of 18 kinds, such as ill, just back, with a new or an old sore spot, or with a race soon, get random plans. Then the days go by, and the daily rules are asked again each morning with what was done so far: no day that fits may be one that they forbid. It takes about 3 seconds.
- **A field that is new in Swift fails the comparison** until Rust reads it or the test says why it doesn't need to.

- **Another crate that is only in Rust:** `crates/plan` [reads a pasted plan](planning.md#what-the-reader-reads). It depends on nothing, also not on `rules`, and no app uses it yet. Nothing in Swift does the same, so there is nothing to compare. One of its tests reads the example in `ClaudeText.swift`, so the format that the app asks for and the reader can't drift apart.

#### What is proved

`core/crates/gate` is a last gate that every run the app plans or offers would pass. **The app doesn't ask it yet.** It works out the limits again by itself, in whole meters, days and counts, and can only make a run shorter or refuse it. `make prove` has [Verus](https://github.com/verus-lang/verus) prove what it promises, for every input. Nothing in it is trusted or assumed. CI runs it on every pull request. The prover is a copy from the owner's app template: [`core/prover`](../core/prover/README.md).

| | Proved, in [`promises.rs`](../core/crates/gate/src/promises.rs) and in the `ensures` lines of each function | Not in it |
|---|---|---|
| Distance | No run is longer than what the rules allow today, nor more than one step past the longest known run of 30 days, or the smallest limit if that is more. What was run in a week and what is planned for the rest stay within one step past the usual week. Rounding only goes down. A race has no such limit, but it is refused if it is longer than someone qualified said | The share of the week that one run may be, the number of runs in a week, and days between runs |
| Load | Knowing the load never leaves more of a run than not knowing it, and more load never leaves more than less. There is no limit on load, and none is promised: a high one is one more sign to take it easy | A load that nobody knows adds no sign, as in the rules |
| Missing data | A missing run, one without a distance and an unknown day never leave more than if they were known. Without a known run in 30 days the smallest limit holds, and without an answer from the rules there is no run but a race. If nobody knows whether yesterday was hard, today is as if it had been. An unknown day of this week counts as at least a seventh of it, never as zero | A gap that the caller doesn't tell it about. An unknown day on which more than that seventh was run |
| Missed days | On a day that had a run, none gets longer or harder. The rest of the week never holds more than was still planned for it. A run that wasn't done may move to a day that was free, never two to the same one | Whether that day is a good one, and rides and lifts |

- **What no proof says:** that a rule is right for a body, that the app asks the gate, or that it tells it the truth. The code that turns the log into the gate's input is only in a test so far.
- **Kilometers become meters outside the proof** (`meters.rs`), because Verus doesn't calculate with fractions. Limits and earlier runs round down, planned runs and what counts against a limit round up. Normal tests check that.
- **The gate next to the Swift rules:** on every day of `make core-rust` it lets no run go further than Swift does. If nothing of the last 7 days is missing, its limit is the same to the meter. If something is, it is stricter than the app: the longest run of this week may be in the gap, so there is no step past the one before. A race exactly as long as its limit can be refused too, because a part of a meter rounds against it.

#### The join to Swift

`core/crates/phone` is the only crate that Swift sees, and the only one that goes into the app with dependencies. The [bar](measuring.md#one-version-for-the-mac-and-the-phone) goes through it, and [the check of a week](planning.md#how-far-the-check-is). Both are for the iPhone and its simulator, not for the watch.

- **Nothing generated is committed.** [`tools/apple/rust-core.sh`](../tools/apple/rust-core.sh) builds the crate as `RustCore.xcframework`, and UniFFI writes its Swift side. Both go into `apple/BarVideo`, where git ignores them.
- **XcodeGen runs that script** before it makes the project (`preGenCommand` in `project.yml`). So every build has them, also the one for TestFlight on GitHub. It takes under a minute the first time, and half a second when nothing changed. If it fails, no project is made.
- **It needs [rustup](https://rustup.rs),** which fetches the pinned Rust with its iPhone parts by itself.
- **A mistake in Rust never closes the app.** Each call catches a panic and turns it into an error. For a video the user sees a reason, and for a week no day has a word, so none can be used.
- **Every value of the rules crosses by its name.** `listed.rs` lists the fields of each type in `rules` once more, and `RulesValues.swift` in `apple/RustRules` fills them, both without a default. So a field that is new in Rust doesn't compile until somebody says where it comes from. One that is new in Swift fails `FieldsTests`, until it crosses or the test says what the core does without it. The same tests compare what arrives with what left, by name, for each invented person.
- **Frames aren't copied.** Rust reads the decoder's memory during the call, and keeps nothing of it.
- **No simulator on an Intel Mac.** The core isn't built for it, so `project.yml` leaves it out.

### The engine in two steps

The rules and the full contract are in [recommendation.md](recommendation.md#engine-contract). Both steps are pure functions:

```
derived        = derive(history, config)          phone
recommendation = decide(derived, today, config)   watch or phone
```

| | `derive` | `decide` |
|---|---|---|
| Input | 90 days of nights, runs and workouts, all logged lifts, open pain issues, goal, settings with [the mix](recommendation.md#the-mix) | `derived`, last night, today's feel, days and minutes available, overrides, and any run, lift or check-in since `as_of` |
| Runs | On the phone, after new Health data or an edit, and every evening | On the watch in the morning, on the phone when it opens |

Pain states, the next workout and the next weight are shared helpers that both steps call.

- **The evening run is enough for the morning.** Baselines leave out the day itself, so only last night is missing, and the watch adds that.
- **Day rows, not ready-made totals.** `decide` moves the windows on by itself when `derived` is a few days old.
- **Old data.** When `as_of` is more than 3 days back (`derived_ok_days`), confidence drops and the answer says so. Past 7 days (`derived_max_days`), only easy runs, easy rides, light lifts, walks or rest. Yesterday's pick is never shown as today's.
- **Time.** The clock and time zone are inputs, never read inside. A "day" is the user's local day, stored as a date plus a time zone.

The planner (goal verdicts and week targets) runs only on the phone. Laying out the rest of the week is part of `decide`.

#### What the day snapshot carries

The phone sends `derived` and the config to the watch as the **day snapshot**. Sizes are JSON, measured on invented data with 24 exercises, 4 workouts and 3 open pain issues.

| Part | Holds | Size |
|---|---|---|
| Stamp | `as_of`, time zone, engine version, config and its version, hash | 2 KB |
| Baselines | Mean, standard deviation and nights for RMSSD, SDNN, sleeping heart rate and hours asleep, the last 7 nights' HRV and sleep, the last 2 scores | 1 KB |
| Training | One row for each of the last 90 days that had any: km, longest run, race km, kinds, `hard_run`, `heavy_legs`, `load`, minutes of the longest ride, and the IDs of its sessions. Also the last feel, for the easy day after being ill | 18 KB |
| Pain | Each open issue as it was opened, with all its check-ins and visits. 90 days are about 21 KB for one issue, or 2 KB compressed | 62 KB |
| The past | How much of it the phone has, for [what opens when](recommendation.md#what-opens-when): the first known day, the nights so far and the first one, and where the user said that there is nothing older | 0.1 KB |
| Plan | This week as it was saved, moves by hand, and what a race asks of the week. The days ahead aren't sent, because `decide` lays them out | 2 KB |
| Lifting (from release 3) | Workouts and when each was last done, exercises with loaded areas and substitutes, tracks, last time's sets, usual set times, gyms with bars, plates, dumbbells and pins | 38 KB |

That is about 123 KB, or about 15 KB compressed. Real names and notes compress less well, so plan for 15 to 25 KB. Without lifting it is about 85 KB before compression.

The check-ins are sent whole, not shortened to the last weeks. A shortened copy was smaller, but it needed its own rules for what arrives late, and each of those was a way to lose a `stop`. Three issues that stay open for a year come to about 27 KB compressed by themselves.

Apple says a payload that is [too large](https://developer.apple.com/documentation/watchconnectivity/wcerror/code/payloadtoolarge) fails, but does not publish the limit **[Not confirmed]** **[S3]**. Send the snapshot compressed in the application context and cap it at 40 KB. Above that, or on that error, send the same bytes with `transferFile`.

### What the server is for

It is the home of the whole record: runs, lifts, nights, check-ins, sore spots, plans, and picks with their reasons. So everything is in one place, survives a lost phone, and can be asked about.

- **The rules still run on the devices.** What is logged is saved there first and sent when there is signal. The server never decides a workout and never ends a pain stop.
- **Today it isn't live,** and the phone sends it nothing. Until then the phone has the only full record, with a [file export](#before-the-server-ships).
- **The other readings from Apple Health** go there as [one value a day](#a-value-for-each-day), once the user said yes to a list that names them.
- **Weight, food answers and the daily log belong there too, but don't go there yet.** They aren't sent, as [food-and-weight.md](food-and-weight.md) says, until new guards for them are written and tested. The old guard is replaced then, not dropped. For weight, [step 62](plan.md#62-all-readings-on-the-users-own-server) has them.

| Release 3 | Later |
|---|---|
| Backup and restore to a new phone | Web view of history |
| Sync log for all app data | More users, each phone with [a sign-in of its own](#sign-in) |
| Export and delete | Notifications, coach sharing |
| Registering and revoking devices | Server-side engine, only if something needs it |

## Running a planned workout on the watch

### Runs

**Use our own session.** How it works is in [running.md](running.md). The owner decided it, because making and managing workouts for Apple's app by hand is what this app should end. Opening the run in the Workout app, from step 7, stays as the fallback.

| | WorkoutKit, opened from our watch app | WorkoutKit, scheduled from the phone | Our own session |
|---|---|---|---|
| Steps | Warm-up, repeated work and recovery blocks, cool-down. One goal per step: time, distance, energy or open | Same | Anything we build |
| Alerts | One per step: heart rate zone or range, pace, speed, cadence or power. Tempo by pace *and* heart rate is not possible | Same | Anything we build |
| Race support | `PacerWorkout` for distance and time, `SwimBikeRunWorkout` | Same | We build it |
| Live screens, GPS, splits, Always On | Apple's, proven | Apple's | We build and tune all of it |
| Link back to the plan | `HKWorkout.workoutPlan`, with our plan ID | Same | Our own ID in metadata |
| How it appears | Our app or complication, then Start | Listed at the top of the Workout app | Our app |
| Limits | None documented | 50 plans (read `maxAllowedScheduledWorkoutCount` at run time). Shows the previous and next 7 days ([WWDC23](https://developer.apple.com/videos/play/wwdc2023/10016/)) | One session at a time |
| Reliability | Does not depend on phone sync | Reports of plans not reaching the watch ([thread](https://developer.apple.com/forums/thread/767737)) **[Not confirmed]** for 27.x | Ours to prove |
| Build effort | Small | Small to medium | Large |

**For the fallback, open WorkoutKit from our watch app.** Scheduling runs ahead isn't planned anymore. [`openInWorkoutApp()`](https://developer.apple.com/documentation/workoutkit) exists only on watchOS. Apple's docs don't say whether it starts the run or opens a start screen, so a run takes one tap in our app and possibly a second in Workout **[S1]**.

**The lift session shares its code.** Starting, recovering and ending a session are written once, in `RunRecorder` (step 44), and used again by steps 18 and 20. What only a run needs is GPS, a smooth pace, step cues and battery life, and [S10](running.md#the-test-on-a-real-watch) tests those.

Details for the adapter to the Workout app:

- Keep runs in our own neutral `RunSpec` type and convert to `CustomWorkout` in one thin adapter. Name steps with `WorkoutStep.displayName`.
- The adapter is the `RunPlan` package in `apple/RunPlan`. It checks the run first and throws an error, because WorkoutKit stops the whole app when a goal is zero or a block repeats zero times (checked on macOS 27). A plain "stay under" limit becomes a range from 40 up, since there is no alert with only an upper end.
- Use heart rate **range** alerts with the engine's own limits. Zone alerts use the person's Health zones, which can change over time and may not match the engine's zone 2. The app can [read those zones](https://developer.apple.com/documentation/healthkit/accessing-workout-zone-data) and warn when they differ.
- WorkoutKit has had no documented additions since June 2024 ([updates](https://developer.apple.com/documentation/updates/workoutkit)).

#### Getting planned runs to the watch early

**Not planned anymore.** With our own recorder, any run of the week starts from our watch app, and a second copy in the Workout app could stay listed after a `stop`. The notes stay in case it's wanted after all.

`decide` lays out the week with the steps of every run, also on the watch, so the watch app can open any run left this week with the phone off. The scheduler is a second copy for people who start from the Workout app.

1. Schedule only runs, at most 7 days ahead, from the phone.
2. Give every issued plan a new UUID and keep a ledger row: plan UUID, planned session, content hash, date, state.
3. When the daily pick changes, remove the old plan and schedule the new one. The ledger still resolves the old UUID if the user runs it anyway.
4. `schedule` reports no error. Compare `scheduledWorkouts` with the ledger on each launch and after each change. If they differ, remove all of our plans and add them again.
5. The watch app always opens the current pick, whatever the scheduler shows.
6. When a pain issue goes to `stop`, remove every scheduled run at once. If the watch finds out first, its own app stops offering runs, but the Workout app may still list one until the phone is reached.

### Rides and walks

Our app shows the minutes, and for a ride the heart rate limit. The user starts it in the Workout app, as with any workout there, and it is matched by type and day. No plan is sent to WorkoutKit. That can follow the run adapter later, if someone misses it.

### Lifts

| | Our own session | WorkoutKit custom strength workout | Keep a separate lifting app |
|---|---|---|---|
| Log sets, reps, weight | Yes | No. Steps can be named, for example "Squat 3×5 at 100", but nothing records reps or load | Yes, but the app can't read them |
| Rest timer after each set | Yes | Only as fixed timed steps | Yes |
| Change weight mid-workout | Yes | No | Yes |
| Next weight from our rules | Yes | Only as text | No |
| Heart rate and energy | Yes, collected live | Yes | Workout only |
| Build effort | Large | Small | None |

**Use our own session.** WorkoutKit accepts strength workouts with time or open goals (checked by running it on macOS 27), but it can't log a set. Nothing new for strength appeared in the current HealthKit or WorkoutKit docs. Apple Fitness+ added a watch strength logger in 27.3, but [reports](https://9to5mac.com/2026/12/11/apple-fitness-plus-gym-strength-ios-27-3/) mention no developer API.

The watch runs [one workout session at a time](https://developer.apple.com/documentation/healthkit/hkworkoutsession). Starting another app's workout ends ours with `errorAnotherWorkoutSessionStarted`. If that happens, keep logging sets, [tell the user](ui.md#heart-rate-in-a-lift) that there is no heart rate, and save the workout at the end.

## The lift logger

### Speed requirements

StrongLifts is the baseline because it is quick: [one tap logs a set and starts the rest timer](https://support.stronglifts.com/article/196-apple-watch-log-set). Reviews on its [App Store page](https://apps.apple.com/us/app/stronglifts-5x5-workout-plan/id488580022) praise exactly that. Two critical ones describe the watch and phone losing or resetting sets, so not losing sets matters as much as speed.

| Action | Requirement |
|---|---|
| Set done as planned | 1 tap, or Double Tap, or the Action button. No scrolling, no confirmation |
| Missed reps | Quick extra taps, each taking off one rep, or one tap and the Digital Crown |
| Rest timer | Starts from the logging tap and counts up. It shows how long is planned. The button for the next set comes back by itself after that. Going early takes one tap |
| Change weight | Tap the weight, turn the Crown, tap Done. Applies to this and later open sets of the exercise |
| Undo | One action, always visible after a log. Any set can be edited until and after the finish |
| Next set | Shown during rest with weight per side of the bar and last time's numbers |
| Skip an exercise, or stop it early | 2 taps |
| Raise the wrist | The current set is already on screen |
| Response | The set is on disk before the confirming haptic, within 100 ms |

### Compared with StrongLifts

Sources are its [help pages](https://support.stronglifts.com/). Version 5.0 came out on December 17, 2026, after most of those pages were written, so details may have moved. Names, look and artwork are our own.

| StrongLifts feature | Ours | Why, if different |
|---|---|---|
| [One tap logs a set](https://support.stronglifts.com/article/196-apple-watch-log-set), more taps remove reps | Keep | |
| [Double Tap](https://support.stronglifts.com/article/196-apple-watch-log-set) to log | Keep | We add the Action button on Ultra |
| Hold to undo | Change | Add a visible Undo, since a hold is hard to discover |
| [Rest timer](https://support.stronglifts.com/article/197-apple-watch-rest-timer) starts by itself, per exercise, longer after a miss | Change | It counts up and is quiet. A tap or a sound at the end is a [choice](ui.md#rest-and-its-reminder), and so is the rest for each exercise, during the lift too |
| Rest screen closed by a tap | Change | Return to the set page when rest ends, so a set costs one tap |
| No rest between warm-up sets or after an exercise's last set | Keep | |
| [Warm-up sets](https://support.stronglifts.com/article/87-warmup) calculated from the work weight, not editable or kept in history | Change | Same default, but stored with a warm-up role, so workout length is right. Editing them comes later |
| [Plate calculator](https://support.stronglifts.com/article/210-apple-watch-plates) with own bar and plates | Keep | |
| [Change weight on the watch](https://support.stronglifts.com/article/195-apple-watch-change-weight) | Keep | |
| [Straight, top and back-off, and ramp sets](https://support.stronglifts.com/article/77-sets-reps) | Keep | Back-off weights also follow the actual top set |
| [Weight increases and deloads](https://support.stronglifts.com/article/71-progression) per exercise | Keep | Rules are in `recommendation.md` |
| Alternating workouts, [switch which is next](https://support.stronglifts.com/article/191-switch-workout) | Keep | Next is the one done longest ago, so a switch evens out by itself |
| [Fixed training days](https://support.stronglifts.com/article/181-schedule) | Change | The daily pick decides. In a full week the first lift is the last to go |
| [Skip by leaving sets unlogged](https://support.stronglifts.com/article/209-apple-watch-switch-exercise) | Change | Skipped, stopped early and forgotten mean different things to the rules |
| Exercises in any order | Keep | |
| [Watch works without the phone](https://support.stronglifts.com/article/198-apple-watch-without-iphone) | Keep | Our watch also works out the workout after this one, so it never waits for the phone |
| [Start on either device](https://support.stronglifts.com/article/194-apple-watch-start-finish-workout), follow on both | Keep | |
| [Ends after an hour without a set](https://support.stronglifts.com/article/63-log-workouts), resume later | Change | It stays open for the day, and only the measuring ends after an hour |
| [History list, calendar](https://support.stronglifts.com/article/72-history), [workout notes](https://support.stronglifts.com/article/176-notes) | Keep | We add notes per exercise |
| [Progress charts and estimated one-rep max](https://support.stronglifts.com/article/89-graphs) | Keep | No total of three lifts ([why](records.md#lifts)) |
| [Pounds and kilograms](https://support.stronglifts.com/article/172-weight-unit) | Change | Past weights keep the unit they were entered in |
| [Body weight log](https://support.stronglifts.com/article/175-body-weight) | Change | Read from Apple Health, no second log |
| Complications, Smart Stack, [widgets](https://support.stronglifts.com/article/186-widget) | Keep | They show today's pick, run or lift |
| [Live Activity](https://support.stronglifts.com/article/126-live-activities), log from a notification | Later | [What it needs](#a-live-activity-for-a-lift) |
| [CSV export](https://support.stronglifts.com/article/131-export) | Keep | |
| Built-in programs, exercise videos | Later | The user brings their own routine |
| Optional time budget | New | Not described in its help pages. The trimmed workout is shown before the start |

### How it works on the watch

- **Session.** Start `HKWorkoutSession` with `traditionalStrengthTraining`, indoor. `WorkoutSession` in `apple/RunRecorder` starts, recovers and ends it, for lifts and runs alike. Turn on the Workout processing background mode, and the Audio mode, which Apple's [guide](https://developer.apple.com/documentation/healthkit/running-workout-sessions) requires for haptics during a session.
- **When it couldn't start.** `RecordingTries` decides when to try again. No API says whether another app has a session, and starting ours ends it. So the next logged set tries again only if our app has stayed in front since. After that the user may have started another workout, and only their "Try again" does it. When Health was refused or the watch was locked, coming back to the front tries too, because that is what changes it. When the system ended our session, nothing tries again in that lift, also after a restart of the app. Each try looks for a session to recover first, one at a time, so there is never a second one or a second workout. The log has only the domain and code of an error.
- **Rest timer.** It counts up from the last logged set, whose time is saved, never from a countdown. So it is right after a crash or relaunch. Nothing about rests is stored: `LiftSession.rests` works them out from the times of the sets.
- **The rest that the user chose** is `rest_s` in the exercise. Only the phone writes exercises. So a change during a lift is an `answer` with the question `rest_seconds` and the value `{exercise, seconds}`. Both devices go by it as long as it is later than the exercise, and the phone then puts it there (`takeRestWishes`), next to whatever else has changed in it. A lift has a copy of its exercises from the start, so `LiftSession.rested` takes the chosen rests as well.
- **What happens at its end** is an `answer` too, with the question `rest_reminder` and the value `off`, `tap` or `sound`. The latest counts, from either device. A version that doesn't know it passes it on. For an older watch the day still has `tapsWhenRestIsOver`, and a yes from an older phone counts until there is an answer.
- **Haptics with the wrist down.** [`WKInterfaceDevice.play`](https://developer.apple.com/documentation/watchkit/wkinterfacedevice/play(_:)) works in the background only during an active workout session. Heart rate collection pauses while the haptic plays, so use one short pattern **[S5]**. Apple's [guidelines](https://developer.apple.com/design/human-interface-guidelines/playing-haptics) say that the watch plays its haptics together with a tone, and no API turns the tone off. "Tap" is three `.click`, 0.35 seconds apart, as the quietest there is. Apple doesn't say whether that one has a tone, so it is a guess until somebody has listened to it on a watch **[S5]**.
- **One reminder for each rest.** `RestAlarm` decides, for the lift's timer and for the notification alike. While a session records the lift, no notification is ever scheduled. Without one, `RestBell` schedules a single local notification for the end of the rest, which [appears only on the watch](https://developer.apple.com/documentation/watchos-apps/taking-advantage-of-notification-forwarding), and replaces or removes it with every change. If the app is in front at that moment it plays the haptic instead and the notification doesn't show.
- **Always On.** During a session our screen stays up with the wrist down, at a lower refresh rate, and buttons still work ([Apple](https://developer.apple.com/documentation/watchos-apps/designing-your-app-for-the-always-on-state)). Use system timer text, which keeps updating. Watches without Always On show the same screen on wrist raise.
- **Digital Crown.** [`digitalCrownRotation`](https://developer.apple.com/documentation/swiftui/view/digitalcrownrotation(detent:from:through:by:sensitivity:iscontinuous:ishapticfeedbackenabled:onchange:onidle:)) with one click per weight step or rep. It edits a number only after the user taps that number. Otherwise it changes pages, so a brushed Crown can't change a weight.
- **Double Tap.** Mark the main button with [`handGestureShortcut(.primaryAction)`](https://developer.apple.com/documentation/watchos-apps/enabling-double-tap). Each screen gets one primary action, and it must be visible. It needs Apple Watch Series 9, Ultra 2 or SE 3, or later.
- **Action button** (Ultra only). [`StartWorkoutIntent`](https://developer.apple.com/documentation/appintents/actionbuttonarticle) starts today's lift. While the session runs, a donated "Log set" intent becomes the button's next action **[S6]**.
- **Crash or relaunch.** The set log is already in the database. On launch, `handleActiveWorkoutRecovery()` and [`recoverActiveWorkoutSession`](https://developer.apple.com/documentation/healthkit/hkhealthstore/recoveractiveworkoutsession(completion:)) bring back the session. There is one for the whole app, so lifts and runs look one after the other, the lift first if one is under way. Each leaves the other's session alone, and neither starts one before the other has saved its own. If that fails, keep logging and save a plain workout with the right start and end times.
- **No phone.** The watch holds the routine, equipment, next weights and last time's numbers. After workout A it calculates B itself. The lift settings come with the day, because settings aren't sent as records.
- **A lift counts for the day from its finish,** from our own log. Once Health has its workout, the two are one by the lift session ID.
- **Something hurts during a lift.** `Known.ruledOut(in:)` names the exercises with sets left that a sore spot rules out by now, wherever it was reported. The watch offers nothing else until the user has stopped them.
- **Long breaks.** After 60 minutes without a set the session is saved and ends. The next set starts a new one, dated back to the start of the lift. Both have the lift's sync identifier, so Health replaces the first when the lift is finished. A lift that is still open when its day is over [is saved as of its last set](ui.md#a-lift-with-long-breaks).

### One lift on the phone and the watch

A lift can be started and logged on the phone, on the watch, or on both at once. `LiftFlow` in `apple/AppLogic` is what is on the screen and what each tap does, and both apps run that one. `LiftModel` on the watch and `PhoneLift` on the phone only add haptics, a timer and Apple Health. The [phone's screens](ui.md#lift) are in `apple/App/Lift`, with a bar above the tabs that returns to the current set.

**No set is lost, and none counts twice without a question,** because of five rules:

1. A tap names the set that it was shown for. The same set from the other device is the same set, whenever it arrives.
2. A tap is on disk before the screen follows. It looks at the lift as it is on disk, not as it was drawn.
3. When the other device changes the screen, a tap in the next 1.5 seconds does nothing here, because it was meant for the screen before. The same tap for the set that was shown before finds it done.
4. What was logged goes to the other device until it is confirmed, as [every record does](#what-still-has-to-be-sent).
5. Nothing is ever copied or taken back to bring the two together. What the lift is, is worked out from [everything that both know](#one-lift-with-two-starts).

| What happens | Result |
|---|---|
| The same set is tapped on both, at once or out of reach | One set |
| The same set is logged on both, 15 seconds or more apart | One set, and [the user is asked](ui.md#lift) whether it was two (`LiftFlow.loggedTwice`). Only they know. That is in a rest or at the end, never before a set |
| The sets of one come in after the other has finished | They count, and the phone asks that day, also once the summary was closed (`LiftFlow.openForQuestion`) |
| The button is tapped twice after the last set | The lift stays open. Where the log button was, Finish does nothing for 1.5 seconds |
| An emergency or a possible blood clot during a lift | Neither device reminds or goes on. The sets stay |
| Out of reach, one shows set 2 and the other still set 1. The user does one set and taps on both | One set, set 2, and no question if set 1 was logged on the first one before. Otherwise two sets and the question |
| A tap comes while the screen changes to the next set | Nothing. The next set is never logged unseen |
| One corrects the reps, the other logs the set as planned, in any order | The correction |
| One takes a set back that the other logged too, and hasn't heard of that | The set stays, because the other log says that it was done |
| Undo of a set that both logged, while nobody has said whether it was one | The last tap goes, and the set is still done by the other one. Undo again takes that back too |
| One takes a set back while the other logs the next one | Both happen |
| One changes the weight or the reps before a set | The other shows it. Nothing is logged by it |
| Both do that while apart | The later choice, by a number that goes up with each one, never by the clock |
| One taps "Start set 2" | The rest is over on both |
| One skips an exercise while the other logs a set of it | The set counts, and the exercise isn't skipped |
| One finishes while the other is out of reach and goes on | The lift is over on both once they meet, with every set in it |
| Start is tapped where a lift is under way | It joins that lift |
| Both start the same lift out of reach, also with plans that differ | [One lift](#one-lift-with-two-starts), without a question. The sets count as if there had been one start |
| Messages come late, twice, in another order or not at all | No difference, once all have arrived |
| An app is killed, at any moment | It opens with the same set or rest. What was tapped is there, and goes out again |
| The clocks differ | The order of events never uses a clock. A rest never starts in the future. Which logs are one set goes by corrected times |

Two lifts of *different* workouts, started out of reach, both stay.

**What goes between them.** The events of the lift go as they always did. What the user chooses before a set is no event: another exercise first, other reps, or no more rest. That is `NextUp`, in the same messages, and it ends with the next logged set. Each message also says how many records of the lift its sender has, and when it was sent.

**One set or two.** Nobody does two sets within 15 seconds, not even with the shortest rest. So two logs that close are one set, and all others that could be one are asked about (`LiftSession.loggedTwice` in `OneOrTwo.swift`):

| Two logs, one on each device, that hadn't heard of each other | Under 15 seconds apart | More |
|---|---|---|
| Of the same planned set | One | Count as one, and the user is asked |
| The same, but one of them counts as the next set by now, because of what else its device logged | Count as two, and the user is asked | Count as two, and the user is asked |
| Of the same planned set, and one of them is nearer to the log of another set on the other device | One with that other log | If that is under a minute away, the user is asked about that other set, which was logged on both. Otherwise about this one |
| Of different sets, each the only log of its set | Count as two, and the user is asked. Somebody may be catching up | Two |

**Known limits:**

- A second tap for the same set, 15 seconds or more later, on a device that already shows the next one: it is that next set, as the button said. To the app that looks just like two sets.
- Two real sets within 15 seconds, one tapped on each device, count as one. Nobody rests that little, but somebody may be catching up on taps. Logged on one device they are always two.
- If the clock of a device is set during a lift, the app may ask about two logs that it could have told apart, until the two have talked again.
- A watch app from before this, beside a new phone, shows a lift that was started on both as two until it is updated.

The clocks of a phone and its watch are nearly the same, but nobody promises that. Each message has the time that it was sent, by its sender's clock, and it can't arrive before that. So each one says how far the other clock is ahead at least, and what the other device found says how much it is at most (`Clocks`). A message each way that didn't have to wait gives that to a second. Until then no two logs are taken as one by their times, and the user is asked instead. Only the device that knows says so, in [a fact](#one-lift-with-two-starts), and reading a lift never looks at a clock again.

**In step** is `Store.inStep`. It asks what the other device has confirmed, not whether it can be reached. Out of reach with nothing new, both still show the same, and there is nothing to say. Something on its way for more than 8 seconds is worth a line on the screen: "apart", since when, and which of the two is behind.

**The channel** is WatchConnectivity, for a lift as for everything else:

| | WatchConnectivity | A mirrored workout session |
|---|---|---|
| Speed | `sendMessage` goes at once while the other app can be reached. During a workout session that is also with the wrist down | At once while the phone's app runs. Apple says that for one that is suspended [several minutes can pass](https://developer.apple.com/documentation/healthkit/hkworkoutsessiondelegate/workoutsession(_:didreceivedatafromremoteworkoutsession:)) |
| Delivery | `transferUserInfo` queues until it is delivered, in order, also when either app is closed | In order, with no promise for what is sent while they are apart |
| Wakes the other app | The watch wakes the phone's. The phone can't wake the watch's | Opens the phone's app once, when the mirroring starts |
| After a drop | Nothing to do | The session object is over, and the phone gets a new one |
| Needs | Nothing | A running session on the watch: access to Health, and no other app's workout |

Both together would send each set over two paths that both arrive, and a lift without access to Health would have only one of them. So mirroring isn't used. Its one advantage is that it may start a Live Activity from the background.

A watch app that isn't in front and records no workout can't be reached, so a set from the phone waits for it. The phone opens the watch's app with `startWatchApp(toHandle:)` when a lift starts, as [the button on the phone](ui.md#start-on-the-phone) does. If a lift from the phone is under way by then, the watch records it, and can be reached until the end. Apple [asks for that](https://developer.apple.com/documentation/healthkit/running-workout-sessions): a watch app that is opened during a workout from the phone "should automatically start a workout session". It does so once for each lift, because later the user may have another app's workout. Without one it only shows the day, and nothing starts before the user's tap. How fast all that is on real devices, and with a locked phone, is **[S7]**.

- **Documented:** it "[launches or wakes the companion watchOS app](https://developer.apple.com/documentation/healthkit/hkhealthstore/startwatchapp(with:completion:))", then the system calls the delegate's `handle(_:)`. That page says "[in the background](https://developer.apple.com/documentation/watchkit/wkapplicationdelegate/handle(_:)-1pfoc)". A session that starts while the app is in the background can fail with `errorBackgroundWorkoutSessionNotAllowed`.
- **Not documented [S11]:** whether the app comes to the front, which access the phone needs, what happens with the watch locked, off the wrist or out of reach, how soon the phone hears of a failure, and whether a session has to follow. So the watch app says itself when it is on screen, and the phone waits 8 seconds for that. The system's "done" counts for nothing, and its error only ends the wait. Without a paired watch the simulator gives `com.apple.healthkit` 550, a code that isn't in the documentation.
- **A recording that couldn't start in the background** is a normal case. It starts when the app comes to the front, or with the next set on the watch (`RecordingTries`). The lift never waits for it.

**The heart rate** is asked for by the phone every few seconds, while the lift is on its screen. The answer is a number, or why there is none. It is never queued and never saved.

**Access to Health** is asked on each device for itself: since watchOS 6 the watch shows [its own form](https://developer.apple.com/documentation/healthkit/hkhealthstore/requestauthorization(toshare:read:completion:)), and Apple doesn't say that an answer on the phone counts there. So the phone can't settle it before Start. A watch that was never asked shows the question in [the place of the heart rate](ui.md#heart-rate-in-a-lift), and the big button still logs.

**The rest** has the same start and the same end on both. The start is the last logged set, and the end comes from the [rest that the user chose](#how-it-works-on-the-watch), on either device.

**One device reminds** when a rest is over: the one that the last set was logged on, because the user is there. Both work that out from the same events (`LiftFlow.remindsHere`). While they are apart, each knows only its own sets, so both can remind only if the user logged on both. The phone's is a local notification, which goes away when the next set starts on the watch.

**The motion of the wrist** is an extra [for the speed of the bar](measuring.md#raw-motion-of-lifts), beside the lift and never in its way:

1. **The set comes first.** `LiftModel.lookAtMotion` runs after a tap is on disk, its haptic has played and it is on its way. It only hands over which lift goes on. The sensor and the files have [a queue of their own](../apple/WatchApp/WristMotion.swift), and nothing waits for it.
2. **An error ends the recording, and nothing else.** It goes to the log as a code. The next set tries again. With less than 200 MB free on the watch nothing is recorded, so that there is room for the sets.
3. **During the lift** the watch writes a file every 10 minutes, in a folder for the lift. The times in a file end after 71 minutes, and after a crash or a clock that was set back a new one begins.
4. **After it** each set is cut out by the time it was logged: from the set before it, at most 120 seconds back, to 3 seconds after. Not before the phone has said that it has no more sets (`InStep.together`), or after a day without a word from it. Only once all sets are written does the rest go. If the app stops in between, it happens again.
5. **To the phone** each goes as a file, under the ID of its set. The watch deletes it when the system says that it arrived. The same one twice is one.
6. **The switch and the deletion** go to the watch with the day, as one value (`MotionWish`). What was recorded up to the deletion goes, whenever it turns up.

#### What one lift on both doesn't do yet

Tried in simulators and in tests with random taps, clocks and messages. **Nobody has tried it on a real phone and watch yet [S7].** Known to be missing:

- **Two taps that the app can't tell from two sets, or from one:** the [known limits](#one-lift-on-the-phone-and-the-watch) of counting.
- **A question from yesterday is gone.** If the watch's sets come in 12 hours or more after the end, two logs of the same set count as one, and nobody asks. Past lifts can be edited.
- **A finish with warm-ups only, after two starts out of reach.** The device that finishes says that nothing is kept, and means it: its warm-ups are gone. The lift goes on with the sets of the other device, and is finished there. If both had the same start, nothing is lost. The question that the [table](#lift-log) has for a discard isn't on any screen yet.
- **Nothing on the locked phone** but the notification at the end of a rest: no [Live Activity](#a-live-activity-for-a-lift).
- **An older version of the app on the other device** shows its own start of a lift that was started on both, and has no question. It catches up with the update.
- **How long a set takes to the other device** isn't known, nor how fast the watch reads a long lift.

### What goes to Apple Health

A run is one `HKWorkout` too, with its route and parts: [from Start to saved](running.md#from-start-to-saved).

One `HKWorkout` per lift:

- type, start, end, heart rate and active energy;
- `HKMetadataKeySyncIdentifier` and `HKMetadataKeyExternalUUID` set to our lift session ID, so a retry can't create a second workout;
- an effort score if the user gives one, with the same four answers as [after a hard run](running.md#after-the-run), linked with [`relateWorkoutEffortSample`](https://developer.apple.com/documentation/healthkit/hkhealthstore/relateworkouteffortsample(_:with:activity:completion:)).

**Which device saves it.** The phone and the watch are two apps to Health. Apple doesn't say that a sync identifier holds between them, so each works out by itself whether it is the one:

1. The watch, if it recorded the lift or the lift was started there. It tells the phone as soon as it records.
2. Otherwise the phone, if the lift was started there: a plain workout with a start and an end. So the lift never waits for a watch that doesn't answer. If the watch said that it records and nothing has come a day after the end, the phone saves one too.
3. The watch's workout counts whenever there is one, because it has the heart rate. When it comes later, the phone deletes its own.

The phone doesn't run a workout session. `HKWorkoutSession` works on an iPhone since iOS 26, and would keep the app running in the background. But it has no heart rate without a strap or earbuds that measure it, and a plain workout says as much.

`LiftsToHealth` in `AppLogic` makes sure of the one workout. It looks for one with the lift's ID before it saves a plain one, and runs again at every start for the lifts of the last week. On a locked device nobody can tell whether it is there, so it waits. It also adds an effort that Health didn't take the first time, unless the workout has one from the user by now.

### A Live Activity for a lift

Not built. It would show the next set and the rest on the locked phone.

- **It needs** a widget extension: a target of its own, with its own App ID below the app's, and `NSSupportsLiveActivities` in the app. The owner has to let Xcode make that App ID and its profile once, with their account. If the extension reads the lift itself, the database also has to move to an app group, which is a change to real data. It can do without: the app hands it what to show.
- **Its button can log a set through the same path.** The system runs a `LiveActivityIntent` [in the app's process](https://developer.apple.com/documentation/widgetkit/adding-interactivity-to-widgets-and-live-activities), not in the extension, also in the background. So it can call `LiftFlow.log` for the set that it shows. The set is on disk before the screen changes, and a second tap is the same set. On a locked phone the button does nothing until Face ID has seen the user, so it saves opening the app, not a look at the phone.
- **It can only be started while the app is in front,** or by such an intent, or by a mirrored workout session. That is enough for a lift that starts on the phone. The system ends it after 8 hours.
- **The work** is small once the phone's screens are there: the target, one view in three sizes, two intents, and starting, updating and ending it in `PhoneLift`.

HealthKit has no type for sets, reps or weight lifted (searched the current docs index and the 27.3 SDK headers). Don't pack them into metadata: any app allowed to read workouts could see them, and our own store would still be needed to query them. Editing a set later doesn't touch Health unless the start or end time changes.

## HealthKit

### Types

| Use | Types |
|---|---|
| Read, for the pick | Workouts, heart rate, heartbeat series (for RMSSD), HRV (SDNN, the fallback), sleep analysis, walking and running distance, effort scores |
| Read, kept as one value a day | Pretty much everything else that an app may read. [health.md](health.md) lists it, and what is left out |
| Write | Workouts, workout routes, active energy, effort score |
| Location, not Health | While in use, only on the watch, only during a run ([where it goes](running.md#where-the-route-is-kept)) |

The phone asks for all of them at once, one time (decided by the owner). The watch asks only for workouts, heart rate, distance and effort. What the pick needs is checked apart from the rest: reading a type that the user was never asked about is an error, and a new kind on the list must not stop the nights.

### Behavior to design around

| Behavior | What we do |
|---|---|
| Read denial is invisible. A denied type looks empty | Show "no data found, check permissions" instead of "not allowed" |
| The permission sheet asks for [past 30 days or all data](https://developer.apple.com/documentation/healthkit/authorizing-access-to-health-data) | Ask the user to pick all, in our sentence on that sheet. Check `getEarliestAuthorizedSampleDate` and treat older days as unknown, not as zero training |
| Phone data is unreadable while locked | Do nothing and retry on unlock. The watch covers the morning |
| The watch keeps only recent data, about a week by [forum reports](https://developer.apple.com/forums/thread/732468) **[Not confirmed]**. `earliestPermittedSampleDate()` gives the real limit | Baselines come from the phone's snapshot |
| Background delivery is limited: hourly at best for many types, shared with app refresh on the watch, and [stops after three missed completions](https://developer.apple.com/documentation/healthkit/hkhealthstore/enablebackgrounddelivery(for:frequency:withcompletion:)) | Treat it as [a hint](#new-data-while-the-app-is-closed). Always refresh on open. On the watch, Apple promises up to four wake-ups an hour only to an app with a complication on the current watch face, so expect fewer before step 10 |
| Resting heart rate is revised during the day | Use sleeping heart rate from samples for the pick. Store the values used with it |
| Edited workouts arrive as a delete plus a new UUID | Use anchored queries and handle deletions |
| Steps, distance and energy overlap between phone and watch | Use `HKStatisticsCollectionQuery` for day totals, which merges sources. Developers report gaps in it on iOS 27 **[Not confirmed]**, so the engine's main inputs come from samples and workouts |

### New data while the app is closed

The day has to be right before anyone opens the app, on the watch too. So on the phone Health wakes the app when there is something new, and `HealthNews` in `apple/App` listens. The entitlement is `com.apple.developer.healthkit.background-delivery`. It does not work in the simulator.

- **What wakes it:** workouts and sleep at once, and SDNN and beats once an hour at most, because those come in all day long. Heart rate doesn't: it would wake the app every hour, and the pick needs only that of last night and of a workout, which come in with the others. What is late is read with the next news, on opening, or when the watch asks because last night is still missing. The queries start at every launch, before there is a screen. A kind that the user was never asked about is an error, and its query starts again after the question. After any other error, such as on a locked phone, the query stays, because Apple doesn't say that it ends. It is also replaced with a new one when the phone is unlocked, if the app still runs then, and at the next opening. The background never asks.
- **What it does:** the same read as on opening, without the values that only a screen shows, then a new pick, and the new day to the watch. News of several kinds at once is one read. What is left of its time goes to [everything older](#everything-older).
- **The phone is locked:** the read fails, and nothing changes. The day here and on the watch stays the one from the last read, with its date. The next news or the next opening tries again. Something that the user changed during that read, here or on the watch, still gives a new pick and goes to the watch.
- **Health always gets its answer,** at the latest after 20 seconds, also after an error or when Health says nothing. Otherwise it stops waking the app.
- **One read at a time.** News waits for a read that is going on. Opening the app doesn't wait: it cancels a read that the app began by itself and starts its own, because the phone may have been locked before. A read that is canceled saves nothing more.
- **A pick that nobody saw isn't kept.** It would count as a plan that wasn't followed.
- **What only a real phone shows:** whether a query goes on after an error on a locked phone, whether the news of a workout done with the phone locked comes again after unlocking, and how late the system wakes the app.

### Nights

`NightImport` in `AppLogic` brings nights in, for both devices. `SleepNight` in `Core` says what a night is.

- **The first time** it reads the last 80 nights, 10 at a time and newest first, and can stop at any point. No night counts before all of them are in, so the usual never comes from a few. The baseline needs 60 days, and the Body screen shows it for the last 14.
- **After that** it reads the nights that an anchored query names. Health doesn't say from when a deleted sample was, so after one all 80 are looked at, last night first. `madeFrom` remembers which sleep, beats and SDNN each night came from, and one that still has the same isn't read again. If that can't be told, it is.
- **Heart rate can arrive after the sleep,** and nothing names it. So one question says whether there is more of it: for 6 hours after last night or after it last changed here, all day while it is missing, and whenever the watch brings anything else. On a new day the newest nights are read again in any case.
- **Access that comes later** is no news to Health either. So last night is looked for each time while it isn't here or has no HRV.
- **What isn't there is left out** and named in `missing`: `asleep` if part of the night wasn't recorded, `hrv` and `sleeping_hr`. If Health shows no sleep at all, nothing is deleted here, because the permission may be gone.
- **A night that is gone from Health goes here too, but only if this phone read it.** One from the server or a copy stays, because this phone's Health may never have had it. After the app was installed again, its old nights count as such: one that the user then deletes in Health stays in the app. That is the safe side, because the delete would go to the server too.
- **The score isn't in `daily_metric`.** It depends on the 60 days before it, so it is worked out when it's needed. Each pick keeps the one it was made with.
- **An app that was set up before it read sleep** has to ask first: reading a type that the user was never asked about is an error. `statusForAuthorizationRequest` tells, and then Today shows a card with a button.

### Everything older

`OlderImport` in `AppLogic` reads what Health has from before that, on the phone only and beside everything else. Charts and records are made from it. The pick isn't: `Known` reads only the days that the rules look at, so years of history change no pick and make no morning slower.

**"Read Apple Health again"** goes on where the last time stopped. It starts over if the user now shares more, or if only our own workouts came: Health always gives an app those, also when it may read nothing else, and doesn't say when that changes. Then the newest 90 days begin on a later day, and `OlderImport` starts over from there too, or the days in between would be missing. What was known, and the pick with it, stays as it was until all 90 days are in again. `LocalState.older` remembers which start it goes on from, for workouts and for nights. Reading twice changes nothing.

- **It starts once the newest 90 days are in,** and the nights once the last 80 are. It reads 30 days of workouts, 10 nights or a part of the [day values](#a-value-for-each-day) at a time, newest first, back to the oldest one that Health has. The three go back side by side, so one line can say how far everything is: "Reading older history: back to March 2021".
- **After the user leaves the app** it goes on as a `BGContinuedProcessingTask` (`LongRead` in `apple/App`), with the system's own progress on the lock screen, where the user can stop it. iOS starts one only in the foreground and only for something the user just did, so that is after Apple's question or "Read Apple Health again". It is only more time: without it, everything goes on at the next opening and whenever Health wakes the app. We don't use `BGProcessingTask`. It runs when the phone lies unused, and then it is locked and Health can't be read.
- **A locked phone** is a pause. The part that was being read is read again later.
- **The best stretches of each run** come last, from `EffortImport`, for the [records](records.md#reading-runs). It reads the distance samples of one run at a time, newest first, and saves one `run_effort` row for each, also for a run without a good stretch. A run without a row is what is left to do, so it can stop anywhere. Only the runs of the last 3 days go before everything older, because iOS ends a `BGContinuedProcessingTask` that shows no progress. A row from an older `method_version` is made again. A run whose samples don't add up is looked at again whenever the user opens the app on its first 3 days, and later when `DayImport` sees that distances came in for its day, or after "Read Apple Health again". `DayImport` looks at distances once a day, so that chance can come a day later. When Health wakes the app, a run that was looked at before isn't read again without such news: each one costs two questions. `LocalState.efforts` remembers those, and how often a run couldn't be read. A copy has no row of its own, and a run that is deleted in Health takes its row with it.
- **Old workouts are read cheaply:** for one from before the days that the rules look at, the average heart rate is the one that Health has on the workout, if it has one. The day values are statistics that Health works out, never single samples.
- **It can stop anywhere.** Each part is saved together with its place in `LocalState.older`, and the next start goes on from there. Reading a part twice changes nothing.
- **`PastImport` runs all three,** and `PastFound` says at any time what is here: how much of each kind, the nights, the first day, the longest run of the last 30 days and the [usual week](recommendation.md#the-usual-week-from-the-past). The newest month is enough to show something, but not to say what is usual. That Health has nothing is known only at the end. None of it needs a setting of the user, so it runs before they are asked for one. For someone who is looking on, the newest month comes in week by week, and `pastWeeks` has the ones that are known as a whole. An import that stopped halfway knows nothing from after the day it began, so on a later day it has to get to the end first.
- **Which workout and night are the oldest** is asked once a day after everything is in.
- **Later changes:** a workout of any age that is changed or deleted in Health is noticed. One that was missed all the same goes after a full read, as said below. Its effort and its heart rate can come later without changing it, so the last 7 days are read again when an anchored query has a new effort, once more an hour or longer after that, because Health can tie it to its workout later, when the average heart rate of a workout from the last 24 hours is another one now, and once on every new day. An older night is only ever added, so a later change to one isn't.

**A workout that was deleted while the app couldn't hear of it** goes after such a full read, once every older workout is in too. Reading again shows only what is there, and an app that may read less, or a phone whose history is still on its way, looks the same as one where something was deleted. So `removeDeleted` in `HealthImport` asks Health for each workout by its ID, and removes one only if all of this holds. Otherwise it stays, and the next full read asks again:

- Another app saved it, and this phone wrote it into this database. What our app recorded, lifts from a file and typed results are never touched.
- Nothing that came from a copy or another phone is missing in Health here, and at least as many workouts are there as are missing.
- Asked a second time, Health shows an older workout of another app and still not this one. So the permission is there and goes back far enough. The oldest workout of all therefore always stays.
- No question failed. On a locked phone nothing goes, and the next read asks again.

### A value for each day

`DayImport` in `AppLogic` fills `health_day` on the phone from the list in [health.md](health.md). The metrics read it, and the list of what is here, "What it reads" in Settings. No rule does.

- **It comes after everything that the pick needs,** so more kinds make the first weeks no slower. First the last 90 days of every kind, then a year at a time, or 90 days for a kind with thousands of samples a day.
- **Changes** come from an anchored query for each kind once a day, and only the days that they touch are read again. The kinds in `HealthKind.shown`, which a screen shows, are asked about whenever the app is opened, at most every 15 minutes, and never while it is closed. Health doesn't say from which day a deleted sample was. So then the last 90 days are read again at once, and everything older once a week at most, because Health itself joins and deletes samples all the time.
- **A day is summed up in the time zone it was lived in** (`Progress.zones`). The app notes the day on which the phone was in another one, and reads each day in the zone of its time. Otherwise every trip would change nearly every total of all years, here and on the server.
- **The oldest day** of a kind is asked for only when something says that it may be another one: a change from before it, a deletion, a kind that is shared more, or Apple's question. Once a week it is asked for in any case, because Health doesn't say when the user allows a kind in its own settings.
- **The user shares more, or less:** Health says for each kind from which day on it is shared. If that day moves back or goes away, the kind starts over from the newest days, or the days in between would stay empty. Nothing from before it is ever deleted, because Health only shows those days as empty. Right after Apple's question nothing waits for the next day.
- **The user takes the access back:** Health then shows an app only what it saved itself, and doesn't say so. It looks as if everything older had been deleted. So the oldest day that Health had is remembered, and it moves later only when Health tells of a deletion. If Health shows less than that, nothing is read or deleted, and a deletion that still waits goes on waiting. Once Health shows it again, all of the kind is read again.
- **"Read Apple Health again"** reads every kind once more, beginning with today. What is here stays until its day is read. It also takes in what was held back because it had been [deleted on another phone](#a-value-for-each-day).
- **A kind that can't be read stops no other.** Units, sums and permissions that don't fit a type are errors that no Swift code can catch and that close the app, so each kind is checked against the type before it is asked for.
- **Each is a record for the user's own server,** one for each kind and day, with an ID made from both. So reading a day again, or on another phone, can't make a second one. `Writer.replaceHealthDays` compares what Health has with what is here, and only a day that differs is an edit. Sums of the same samples can differ in the last digits, so a difference of less than a billionth is none.
- **Deleted in Health** is deleted here and on the server, and the tombstone keeps an older copy from bringing it back. That counts only for a value that this phone's own Health had before (`in_health`). A new phone gets the days back from the server while its Health may still be empty, and an empty Health must not delete years.
- **Much missing at once is a question.** Reading only marks what is gone, and `settleHealthDays` decides once all of it was read. Up to 30 days go without a word. More than that, or all of three kinds, looks like a Health that was emptied, so all of it stays, here and there, until the user answers "Keep" or "Delete" on Today. Whatever goes missing while the question is open joins it. What they keep stays for good, and Health has no more say in it. A saved copy has these, because nothing else but the server would bring them back.
- **After the app was installed again,** nobody told it what was deleted meanwhile. So once, a week after sending began and when all of Health is in, what the server has and Health doesn't is asked about in the same way.
- **Only what is new in Health is an edit.** Two phones can have different Healths. When a value is changed or deleted on another phone, `health_said` keeps what this Health said, and as long as it says the same, nothing is written. So two phones that differ come to rest, and a deleted value never comes back by itself. Another value on that day is new, and so is one that comes after Health here lacked it.
- **Deleted before this phone knew it,** such as before the app was installed again: nobody keeps which value that was, because a hash of a number of steps can be guessed, and then it wouldn't be deleted. So the first value that Health here has on that day is held back, until it has another one. That is so too if Health lacked it at first and the user put it there later. "Read Apple Health again" brings it in.
- **The first time that a phone meets the server's data** it hasn't seen any of it, so its own dates say nothing. What was deleted there stays deleted. On the days before this phone began to send (`began_on`), the server's value stays, because the Health of a new phone fills up over some days and may never have everything. It counts from when Health here has had that same value once.
- **The same value on both sides is no edit.** The phone then takes the server's copy (`serverReading`). So a new install that has read Health before it hears of the server sends none of its years again.
- **A clock that is ahead** can bring a deleted value back. An edit always gets a later date than what it replaces, so whoever has seen the other one's edit is right. But if one phone changes a value while another deletes it, the later date counts, and a phone whose clock is a day ahead wins. It can't tell that its clock is wrong, so the other one can't be the only one to decide otherwise. Deleting it once more settles it.
- **Nowhere else.** They aren't in a saved copy, but for those that Health doesn't have and the user chose to keep, because Health has the others and years of them would be most of the file. The watch never gets them, and its database refuses them. No tool that answers questions has them, and no pick.
- **Body weight is no record.** It is in `weight_day`, a table on the phone only, with [what gives it away](health.md#what-gives-the-weight-away), alone or with another reading. `HealthDay.isWeight` is the list. The server refuses the same names. Both refuse any reading in kilograms too, in case a new kind is missing from the list.
- **How much it is:** 8 years with 40 values a day are about 117,000 records, 34 MB on the phone and 234 requests. At most 15,000 go up in a day, so the first time takes 8 days ([why](#cost)). On a Mac the update that made records of that many took about 2.5 seconds in a debug build, and the server backed them up and restored them in 15 seconds. **[Not confirmed]** on an iPhone and at Cloudflare.

### More than one source

Apple Health, a [StrongLifts file](#importing-stronglifts-history) and a copy saved by the app can come in any order, more than once, and while older months are still being read. The result is the same, with nothing counted twice and nothing lost. A test goes through the orders.

- **The same workout from two places:** `countingOnce` marks one that counts, after each part from Health and again after a copy, which can hold the same workouts from another phone under other IDs.
- **A lift from a file and its workout** are tied after the file, after each part from Health and after a copy, so whichever comes last finds the other.
- **A lift logged here and in StrongLifts** can be here twice, if the file came before a copy that has ours. Then only ours counts.
- **The same file or copy again** changes nothing: a lift's ID comes from what the file says, and records from a copy keep theirs.

### The guessed week

`Store.guessWeek` in `AppLogic` saves the usual week as the first settings, once all 90 days that the rules look at are in, and makes it anew after each read. It looks back from this Monday, so the result is the same all week, and it saves only a change. `Known.isPastRead` says whether they are. Until then the phone treats no day as known, makes no pick, keeps none and sends no day to the watch. The one exception is a week of only lifts, which [doesn't need Health](recommendation.md#what-opens-when).

- **It is marked.** `guess` in the saved settings names the parts that the user hasn't said: `mix`, `daysOff`, `time`, `longRunDay`, `lengths`. The engine doesn't look at it. `said` in it keeps the parts that the user changed in the settings, and `other` there stands for everything that the past says nothing about. A part in `said` is never followed again. `days` and `two` are what the past shows beyond the app's own 5 days with one workout each. They are for the settings to show, and never come into the week by themselves. `lifts` says that the week has more lifts than the past shows, because two stay. `changed` is the day on which the mix last changed. `eased` is the Monday of the last week on Relaxed or with rides instead of runs: the guess [keeps the mix and the days](recommendation.md#the-usual-week-from-the-past) while that is in the weeks it looks at, and the settings themselves have no real date until nothing is a guess.
- **It never wins.** As long as a part is a guess, the settings are saved with the date 1970. A day later once the user has said a part of it. Of two settings the later one counts, so one that the user made always does, also from an older copy that they bring in afterwards. Once nothing is a guess, both the settings and the profile get the real time, also if nothing in them changed: a yes is as new as a change.
- **A copy into a week that is partly a guess** takes the place of the guess only. `Store.bringIn` keeps what the user said on this phone, whatever the dates are, and saves it again on top of what came in.
- **Old answers are freed once.** Up to December 27, 2026 a yes to "Keep that?" put a part in `said`, or took the last mark away, just like a change by hand. Every version of the settings is kept, so `Reader.guessWithoutOldAnswers` looks for a change of the mix, the day of the long run or the lengths, and frees a part that never had one. The time on the days is in the profile, which has only its last version. So the time and the days off count as set by hand if that was after the questions were gone, if a day has less time than a new week gives it, or if a day is kept free and isn't a usual rest day. `oldAnswersChecked` in the settings says that it is done. A copy or a phone from before doesn't have it, so a week that comes in from there is looked at too. Only the phone does this.
- **No week, no plan.** Without a saved mix `AppLogic` plans with an empty one, never with the default of the rules. `Known.hasPlan` is false then, on both devices. `Known.needsWeek` says that only the week is missing.

### Duplicates and other apps

1. Keep every source workout with its UUID and the source app's bundle ID. Never store, log or send the source *name*, which often contains the owner's first name. The ID of Apple's Workout app ends in a code for the device, so only `com.apple.health` is kept.
2. Group workouts of matching type when they overlap by at least half of the shorter one. An app that doesn't name a run, a ride or a lift saves it as something else, so that is a copy too if at least half of it is in one of those, or in our own record of one that Health doesn't have. With a walk they have to be about the same: at least 80% of the longer one. A match can have a walk recorded in it.
3. Choose one to count: a run or lift that our app recorded first, then Apple's Workout app, then others.
4. Take heart rate from the raw samples in that time window, whichever app recorded the workout.
5. Count the group once, for training load and for what the week still owes.
6. A lift from a [StrongLifts file](#importing-stronglifts-history) belongs to the workout that StrongLifts saved to Health for it, and both count as one. If the lift is taken back or replaced, the workout is free for another one.
7. When everything is read again, for example after an update that reads more kinds, first apply what Health added and deleted since the last read. Otherwise a run that the user deleted or corrected there goes on counting. If Health's bookmark can't be read any more, such a run stays until the user leaves it out in the app. Nothing is deleted only because Health doesn't show it, because Health also shows less when the user takes access away.
8. Leave out any workout that has the metadata key `TestWorkout`. The test app puts it on every workout it saves.

**The day of a workout** comes from the time zone in it (`HKMetadataKeyTimeZone`), which our app puts on the runs and lifts it saves. One without gets the zone the device is in when it is first read, and keeps that day however far the user travels before it is read again.

An app can delete only the workouts it saved itself. A test run recorded by Apple's Workout app has no such key, so the user deletes it in Fitness, or marks it as left out in our app.

**The engine must work with only a Health strength workout.** Sets make it better, for example by showing that yesterday was heavy on the legs, but a strength workout of at least 20 minutes from another app still counts as one lift. The app asks once whether it trained legs.

A finished run links to its plan by `workoutPlan` ID, which is the ID of the pick it was started from, kept in `planned_session_id`. It has the kind of that pick for as long as it counts, which is 90 days. If there is none, match by type and day: the only run of a day in the last 14 days takes the kind that the pick had, if its distance is between 0.6 and 1.5 times the planned one. Otherwise its kind stays unknown, and it counts as hard unless its effort says no. The user can say that it was a race, or leave it out.

## Data model

Both devices use SQLite through [GRDB](https://github.com/groue/GRDB.swift). It gives plain SQL, explicit migrations and tests that run on a Mac without Xcode (checked: 7.12.1 builds and runs). SwiftData would hide the queries that charts and merging depend on.

The tables are in `packages/Store` (`Migrations.swift`, and `LiftTables.swift` for lifting). Each synced table also has three columns that the lists below leave out: `id`, `edited_at` (UTC, with milliseconds) and `device_id` (where it was last edited). Of two edits, the later one has the later `edited_at`, then the higher `device_id`. An edit always gets a time after the version it replaces, even if the clock was set back.

Before an upgrade the app keeps a copy of the database, and before that it asks the system for five times the database's size and 20 MB more. Without that room nothing is written, and the app says that the device is too full. It asks by reserving it in a file that is gone at once, because reading how much is free needs a reason in a [privacy manifest](#uploading-to-testflight).

- **IDs.** A UUID in lower case. Where only one row may exist, such as one check-in per issue and morning, the ID is a hash of those parts, so two devices write to the same row. An ID never spells out a body part, but a hash of a few known values can be guessed, so record IDs aren't logged either.
- **Nothing is saved that can't be read back.** `Store` refuses whole numbers past 2^53 − 1, infinity, NaN, and JSON more than 100 levels deep.
- **No foreign keys between records,** because they can arrive in any order, a check-in before its issue.
- **Deleted rows** leave their ID and time in `deleted_record`, so an older copy can't bring them back.
- **A column ending in `_json`** has the same name without the ending in the [record format](../schemas/README.md).
- **Upgrades.** Before a new version changes the database, `Store` writes a checked copy beside it, named `…-before-upgrade-from-<version>.sqlite`. Without a good copy it doesn't upgrade. Only the app does this: a widget or other extension that finds an older database gets an error and says "open the app". Copies are kept until the app deletes them, so "delete my data" has to include them.

### Settings, goals and plan

```sql
profile        (distance_unit, weight_unit, hr_ceiling, lifts_train_legs, week_pattern_json)
config         (version, values_json)                         -- a new row per change, latest edit counts
availability   (date, minutes, two_sessions_ok)               -- when a date differs from the pattern

-- release 2
goal           (set_on, race_day, km, target_seconds, mix_json, risk_json, state)
               -- no target_seconds: just finish     state: active | ended
               -- risk: shown_text, at

-- release 1
plan_week      (goal_id, week_start, revision, phase, target_km, long_km,
                quality_count, lift_min, session_ids_json)    -- one per week, from Monday
               -- phase: steady | build | cutback | taper | race | recover
planned_session(week_start, date, day_order, kind, light, minutes, spec_json, state,
                reason, moved_from, revision)
               -- kind: run_easy | run_quality | run_long | race | ride | lift | walk | rest
               -- state: planned | issued | started | done | dropped | missed
first_plan     (week_start, sessions_json)                    -- one per week, never changed
               -- each session: id, date, day_order, kind, minutes
hand_move      (planned_session_id, week_start, kind, from_date, to_date)
issued_plan    (planned_session_id, spec_hash, scheduled_for, state)   -- id: the workout plan's UUID
               -- state: issued | removed | done
notice         (key, subject_id, day)                         -- things to say only once
```

- **The week as first made.** The first time a week's plan changes after its Monday has begun, `Store` keeps the plan it had until then in `first_plan`. Changes made before the week begins don't count, so a week that was planned months ahead for another goal isn't compared with that. For someone who starts in the middle of a week it is that week's first plan. The wall takes a row's height and "Changed" from it.
- **One plan per week.** `session_ids_json` lists the sessions of the plan. If a week was planned twice, for example on a new phone before importing the old file, the later plan counts as a whole and the other's sessions aren't added to it. A session that was started or done stays, because it happened. Planning a week again doesn't delete the sessions it leaves out, because the watch may have done one that the phone hasn't heard of yet.
- **The week is read back from the picks.** Nothing is written to `plan_week`, `planned_session` and `first_plan` yet. The rules need to know what each day of this week was for, and the app takes that from the picks it showed: the last one on that day, or else on a day before it. Today's own picks don't count for today, or a day that "Tired" made easy would stay easy after "Fine". Two things start it again: a changed setting or race makes the next pick the week's first plan, and after a move by hand the days ahead are those of the first pick after it.
- **Moves by hand.** One row per move, with the kind of workout, its day and the day the user chose. While the week isn't in `planned_session`, each move has an ID of its own there. The layout reads these rows as wishes and still follows the rules. "Put everything back" deletes the week's rows. What else had to move isn't a move by hand. The watch gets the moves in the day snapshot.

- **One race at a time.** The latest `goal` that is `active` counts. Another date, distance or aim is a new row, and the old one ends. `set_on` stays, because lighter weeks are counted from it. The verdict isn't saved on its own: it's worked out from the goal, and every pick holds the one of its day (`output_json`).
- **Accepted risk** is kept on the goal it was shown for, with the exact text and the time. `Writer.setRace` refuses a best-effort goal without a text. It changes the label from "too tight" to "best effort", and the user's own target time stays on the goal. If the date, distance or aim changes, the app asks again.
- **Race day.** The run-walk pattern is in the race session's `spec_json`.
- **Notices** record what the app must say only once, such as the race-week risk or "still there after 6 weeks", so the phone and watch don't both say it.
- **A config saved by another version** stays readable: a setting it doesn't have gets its default, and one this version doesn't know is ignored. A value that can't be read is an error, never a silent default.
- **The mix** is in `config`, because it's a setting. A week's sessions come from it and from the race. `lift_min` is the number of lifts in it for that week, and with any lifts at all a crowded week keeps at least 1. While a race is the goal, the week with [what the race adds](recommendation.md#what-a-race-adds) is worked out from it, and kept on the goal only if the user changed it (`mix_json`), so the user's own mix comes back untouched.
- **Two sessions in a day** are two rows with a `day_order`.
- **Replanning** raises `revision` and replaces only sessions still in `planned` or `issued`. `Store` refuses a plan that changes one that was started, done, missed or dropped, or that uses the ID of a session in another week. A session that moves keeps its ID and notes the old date in `moved_from`.

### Health, pain and feel

```sql
-- rebuilt from Health
daily_metric   (day, tz, hrv_rmssd, hrv_sdnn, sleeping_hr, asleep_min, nap_min, score,
                score_parts_json, missing_json, method_version)   -- day: local wake-up date
workout        (type, started_at, ended_at, day, tz, source_bundle, group_id, counts,
                indoor, km, active_min, avg_hr, effort, effort_source, session_load,
                run_class, hard_run, heavy_legs,
                planned_session_id, lift_session_id)              -- id: the UUID in Health
               -- effort_source: user | apple | default
               -- indoor: missing if Health doesn't say     active_min: without pauses
run_effort     (workout_uuid, day, method_version, trusted, indoor, efforts_json)
               -- best stretches of a run, one row each. Fixed ID from the workout, see records.md
result         (day, what, value_milli, unit, reps, method, race, workout_uuid, exercise_id,
                source, source_key, note)                         -- typed in, or from a file
health_day     (kind, day, value, min, max, unit, in_health)      -- fixed ID from kind and day
               -- only for the server: in a saved copy if kept, never on the watch, see health.md
               -- in_health: another | never | there | gone | asked | kept. What this phone's own Health
               -- says of it. No part of the record
weight_day     (kind, day, value, min, max, unit, in_health)      -- key: kind and day. On the phone only
               -- the weight and what gives it away. No record: never synced, exported or in a copy
health_said    (id, kind, day, value, min, max, unit)             -- on the phone only
               -- changed or deleted elsewhere: what Health here says. No value: it lacks it

-- what the phone knows of the server. No records either, and never in an export. The key isn't here
server         (is_on, host, turn, user_id, asks_about, store_id, cursor, has_read_all, others_cursor,
                has_read_others, has_read_readings, began_on, waits, began_at, sent_all_at, lifts_sent,
                backup_at, problem, app_build, unread_from, list, readings_day, readings_sent)   -- one row
               -- turn: drawn each time sending is turned on. asks_about: the user it asks about
               -- list: the number of the list of what is sent that the user said yes to
               -- others: everything but the readings. readings_sent: on readings_day, in UTC
               -- has_read_others, has_read_readings, began_on: once, of this user. They stay when it is off
               -- waits: a phone younger than a day that met a server with data
server_version (kind, id, version, came_from_there)               -- the version last seen there
server_refused (kind, id, hash, reason, at)                       -- hash: of the version that was refused

-- recorded by our app
run_session    (pick_id, started_at, ended_at, day, tz, indoor, active_s, km, most_km,
                ended_as, parts_json, splits_json)                -- id: the run's, as in Health
               -- its parts and splits are in running.md. No position, ever

-- only the user knows
day_feel       (day, feel_json, ill_json, emergency_json)         -- fine | tired | ill
pain_issue     (area, side, tissue, opened_on, opened_as, had_since, trend,
                usual_during, usual_morning, opening_json, signs_json, hold_week_km,
                hold_longest_km, closing_json, note)
               -- tissue: tendon | joint | muscle | bone_edge | bone_stress
               -- opened_as: new | already_had     trend: better | steady | worse
               -- closing_json: when it was last closed as a mistake or opened again
pain_check     (issue_id, day, moment, workout_uuid, during_json, this_morning_json,
                signs_json)                                       -- morning | after_session
visit          (issue_id, date, seen_by, result, no_run_until, riding_ok, tissue, limits_json,
                limits_until, signs_json, pain_at_visit, replaces_id)
               -- seen_by: doctor | physio | other
               -- result: ok | ok_with_limits | no_running | withdrawn
answer         (day, question, workout_uuid, value_json)
user_override  (day, pick_id, kind, from_json, to_json, reason)
               -- easier | swap | something_else | not_today | harder
               -- to_json has "planned" for a day taken from a suggestion, and from_json has "use" for its undo

-- what Claude suggested
proposal        (proposal_id, made_at, made_on, from, says, made_from_json, weeks_json)
proposal_answer (answered_on, answer, days_json)                  -- used | not_now

-- what the app said
pick           (day, kind, planned_session_id, output_json, inputs_hash,
                engine_version, config_version, made_on, has_last_night, input_counter)
pick_start     (pick_id, day)                                     -- the user started it

-- only on this device, not synced or exported
pain_state     (issue_id, from_day, state, rule, engine_version)
               -- stop | worse | managed | watch | resolved
pain_state_due (issue_id, mark)                                   -- to be worked out again
pick_inputs    (pick_id, saved_at, inputs_json)                   -- for 30 days
device         (id, input_counter, created_at)                    -- this one
               -- created_at: when this database was created. Empty if that was before version 9
peer           (id, takes)                                        -- who gets which kinds
unsent         (peer_id, kind, id, number)                        -- not confirmed yet
```

- **Pain belongs to an issue, not a day.** Two sore spots are two issues, each with its own tissue, check-ins and limits. `opening_json` keeps every answer given when it was opened, including the stop and bone questions, and `tissue` is the limit set they led to. It also keeps the running and lifting just before that day: the usual week (`base_km`, from before a break if they had just stopped running), whether there was any run in the 90 days before, and the days with a run and with a lift in each of the last two weeks. Limits such as "half the usual week" are held against that, not against the smaller weeks since.
- **Answers that merge one by one.** `feel_json`, `during_json` and `this_morning_json` hold the value with its own time and device. Each sign in `signs_json` and `emergency_json`, and `ill_json`, is a list of reports: `[{at, device_id, cleared: {at, on, reason}}]`. `cleared` is there once that report was taken back, because it was a mistake, it passed (only being ill) or a doctor said OK (only an emergency). A sign is on while any report has no `cleared`. Merging keeps every report from both sides. If both sides cleared the same report, a doctor's OK stays before "passed", that before a mistake, and that before `issue_closed`.
- **Taking back** clears exactly the reports the user was shown. A mis-tap corrected on the phone therefore never clears what the watch reported, whatever either clock says. A sign that is still ticked when a check-in is saved again is a new report. `Store` refuses to take back an emergency as a mistake after `emergencyUndoMinutes`. From then on only a doctor's OK ends it.
- **How it was opened** matters later. For an issue the user [already had](recommendation.md#if-they-already-have-it), the row keeps how long, the trend, and the usual pain during runs and the next morning. The `hold_` columns keep the weekly average and longest run of the two weeks before opening, because the first 7 days are held to them. `had_since` counts toward the suggestion to see someone, but never toward speed work, which counts from `opened_on`.
- **Check-ins** are one per issue in the morning and one after each run or lift that loads the area. The after-session one records pain during it, and the morning one records pain that morning. `signs_json` lists the signs by name, including the bone questions. It is empty if the answer was "none", and missing if the question wasn't answered. If Health doesn't have the workout yet, `workout_uuid` is missing too, and is filled in later on the same row, if there is only one it can be: it began before the answer, it isn't a run if the spot is in the arm, and no other check-in has it. Several answers share a workout only if all of them came before its end, because the last answer about a workout is the one that counts. So with one of two workouts in Health, the second check-in waits for the other one. Until then two devices never share a row, because they can mean two sessions.
- **States** are worked out day by day from check-ins and visits. `pain_state` keeps each change with its date and the rule behind it. When an issue, check-in or visit changes, `Store` lists the issue in `pain_state_due` in the same transaction, so a crash can't leave an old state in place unnoticed. The entry has a mark that is new after every change, and saving states removes it only if the mark is still the one from when they were worked out. Correcting a mis-tap works the states out again from that day. Old picks keep the state they were made with. The watch has every check-in and visit of the open issues, so one that arrives late counts there just as on the phone.
- **A visit** is a recorded check by [someone qualified](recommendation.md#after-seeing-someone). It holds the date, the result, the tissue they named, their limits and the signs they looked at. `limits_json` can hold a pain limit, longest run, runs per week, no speed, no hills and the IDs of the exercises to avoid. Older visits can have typed names there. They rule out nothing, and the app asks the user to pick the exercise.
- **What a visit changes.** It ends a `stop`, or keeps it until `no_run_until`. `riding_ok` says whether they allowed riding a bike. Missing means no. Their limits replace the app's tissue limits, under the ceilings in the rules. The signs they looked at stay quiet for 28 days unless pain is 2 or more above `pain_at_visit`. New signs always count, and the most serious ones are never quiet. A correction is a new row that points to the old one, also when the visit was saved with the wrong issue. `withdrawn` takes a visit back. Both issues are then due. `Store` returns every visit with its links, and `Visit.counted` in `Core` is the only place that decides which count. Store the kind of professional, never a name.
- **Food, weight and the optional logs** have six small tables. Only `weight_phase` is synced. The rest are [phone only](food-and-weight.md#for-builders).
- **Records** have two tables: best stretches of runs, and results that were typed in or read from a file. Bests themselves are worked out, never stored. `RecordLog` in `AppLogic` does that from what is saved, away from the screen and only when a screen shows a record. It reads in short parts, because a write waits for as long as a read takes. `Known`, which the pick is made from, never reads either table. See [records.md](records.md#for-builders). Jump tries from video and bar speed have three more, and hold numbers only: [measuring.md](measuring.md#for-builders).
- **Answers** are replies to one-off questions, such as "Did you train legs?", "Was this a race?", "Its distance isn't right" or "What was your longest run this month?". Anything the user says about a run, "leave this one out" included, is an answer and not a change to `workout`, because reading Health again replaces that row.
- **The leading pick** of a day is one the user started. Otherwise it is the one with the highest `input_counter`, then one made with last night's data, then the newest. Every device with the same records agrees on it.
- **`input_counter`** says how much of what the user said a pick knew. Each device has a counter. Whenever it learns something from the user, typed or merged, the counter goes to the highest of the time in milliseconds, its last value + 1, and 1 more than any pick the device has. A pick keeps the value from when its inputs were read. A `result` and the answers `not_a_record`, `run_place` and `progress_cards` leave it alone, because no pick looks at records.
- **The pick to show** comes only from `pickToOffer`. One number can't tell what another device knew, so the leading pick can be a run that was made without knowing a stop sign, and a new pick with the same counter doesn't always beat it. `pickToOffer` therefore returns:
  1. nothing while pain states are due: work them out, make a pick and ask again
  2. while something can stop or limit training, only a pick that this device made itself with its present counter, or nothing
  3. otherwise the leading pick

  These can: an open report of an emergency or of being ill, a doctor's OK for an emergency given that day, an issue whose latest state isn't `resolved`, and a new sore spot reported on the watch that day. This only decides whose pick counts. What the pick says is up to `Core`. That a pick was started changes nothing here, so a run isn't offered again after an emergency. A screen for a workout under way uses `wasStarted`.
- **Closing an issue** means it was a mistake and was never there. It takes back the signs that are on, with the reason `issue_closed`, and is refused if the user wasn't shown one of them, or an answer with pain above 0. `closing_json` keeps when and where that was, the day, and the answers with pain that they saw. If a sign is on or there is another answer with pain, in the issue or in one of its check-ins, the issue stays open. Reopening it brings back everything that closing took, and nothing the user took back otherwise. Closing and reopening merge by their own time, so another change to the issue can't undo them. An issue that got better isn't closed: `resolved` is a state that `Core` works out.
- **A new sore spot on the watch** can't be described there, so it isn't an issue. The watch saves an `answer` for the day with the question `new_sore_spot` (`Answer.newSoreSpot`) and the value `true`. `Core` gives no run that day, and the phone asks the user to describe it.
- **"Yes, but only easy for now"** after an emergency sign is an `answer` with the question `doctor_allows_easy` (`Answer.doctorAllowsEasy`). Its value lists the reports that the user was shown, `[{at, device_id}]`. The reports themselves stay on until a doctor allows everything, so a version of the app that doesn't know this answer sees an open emergency and allows no training. A report that comes later isn't in the list, so it counts in full.
- **"There is nothing older"** is an `answer` too, with the question `nothing_older_workouts` or `nothing_older_nights` and the value `true`. It holds for good, not only for its day, until a later one says `false`. So do [`rest_reminder` and `rest_seconds`](#how-it-works-on-the-watch), [`plate_looks`](#lifting), and [`progress_cards`](records.md#data), which no pick looks at.
- **Two starts that are one lift, and two logs that are one set,** are an `answer` with the question [`same_lift` or `same_set`](#one-lift-with-two-starts). No pick looks at them.
- **"Keep Tuesday as a rest day"** is an `answer` on that day, with the question `keep_rest` and the value `true`, or `false` once the day is opened again.

### Where each result lives

| In recommendation.md | Stored in |
|---|---|
| The whole output: `pick`, `second`, `reason`, `facts`, `rules_fired`, `would_change`, `alternatives`, `confidence`, `missing`, `week`, `goal` | `pick.output_json`, exactly as shown to the user |
| `date`, `engine_version`, `config_version`, `inputs_hash` | Columns on `pick`. What `decide` was given is about 70 KB, so it stays in `pick_inputs` on the device that made the pick, for 30 days. After that the output still says what was shown and why |
| `derived` | Not stored. Rebuilt from the tables here, and sent to the watch as the snapshot |
| Moved and dropped sessions | `planned_session`: `moved_from`, `state`, `reason` |
| Verdict | In `pick.output_json` (`goal`). Offers and the predicted time are worked out when they are shown |
| `risk_accepted`, "best effort" | `goal.risk_json` |
| How an issue was opened, and the answers | `pain_issue` |
| Pain states, visits, quiet signs | `pain_state`, `visit` |
| Messages shown once | `notice` |
| Session load, effort, hard run, heavy legs | `workout` |
| Best stretches of a run, such as the mile or 5K | `run_effort` |
| Light and maintain days | `planned_session.light`, `lift_session.mode`, `session_exercise.is_light` |
| Trims for time, and exercises left out for pain | The `started` event of the lift |
| Swaps and skips | `session_exercise`: `state`, `reason`. After a swap, the exercise differs from its slot's in the `started` event |
| Why the A/B order changed | `lift_session.departure_json` |
| Current weight, misses in a row and the other counts | `track_state` |
| Weights the user set | `track_event`, or `lift_set` during a workout |
| Overrides, and days taken from a suggestion | `user_override` |

### Lifting

Only the first five tables are records. They are synced and exported. The others are worked out from them on each device, in the same transaction as the change.

```sql
gym            (name, gear_json)                  -- bar, plates, dumbbells, pins, assistance
exercise       (name, rules_json, track_scope, note, archived)
               -- rules_json: equipment, muscles, loaded areas, swaps, step, rests, one-sided
               -- track_scope: auto | shared | per_workout
routine_version(number, workouts_json)            -- never edited, the latest one counts
               -- each workout: id, name, minutes, slots. The IDs stay the same between versions
               -- each slot: exercise, track, rep target, scheme, size, optional, back-off drop
track_event    (track_id, kind, weight_json, from_track_id)
               -- kind: weight_set | usual_backoff_drop | copied
lift_event     (session_id, counter, kind, payload_json)          -- see "Lift log"

-- worked out, on each device
lift_session   (id, started_at, ended_at, day, device_id, state, asks_about_discard,
                planned_session_id, workout_id, workout_name, gym_id, mode, departure_json,
                planned_sets, done_sets, logged_sets)
               -- state: live | finished | discarded
               -- mode: normal | light | maintain | taper
session_exercise(session_id, position, id, exercise_id, track_id, state, reason,
                is_seconds, is_light)              -- state: active | skipped
lift_set       (session_id, exercise_position, position, id, role, state, reason,
                planned_milli, planned_unit, milli, unit, reps, other_side_reps, effort,
                logged_at)
               -- role: warmup | work | top | backoff | ramp
               -- state: open | done | dropped
track_state    (track_id, at, source_id, position, state_json, outcome, suggestions_json)
               -- one row for each lift and track event that changed the track
               -- outcome: success | missed | fewer | skipped | held
```

An imported lift is made of the same events, so it needs no table. [Importing](#importing-stronglifts-history) says how it is marked.

**Versions.** Editing a routine creates a new `routine_version`. A session starts with a copy of everything it needs: the exercises and their rules, the slots, the gym, the settings and the plan. So history never changes when any of them does.

**Plates and their colors.** A plate has a weight and a number of pairs, and can have a color, a kind (bumper, iron or small) and a diameter in millimeters. There can be two of one weight that look different, each with its own pairs. Colors come from a short list and not from free values, so that light, dark and the watch can each draw them. [Which plates go on](recommendation.md#loadable-weights-and-units) is up to the rules, and a color never changes a weight.

*How it is saved.* An app or server from before colors refuses a gym over a field it doesn't know, and every lift with a copy of that gym. So the looks are an `answer` with the question `plate_looks`, which such a version passes on without a word. No pick looks at it. `PlateLooks` in `packages/Store` reads and writes its value:

```json
{
  "gym": "0c0c0c0c-0000-4000-8000-000000000031", "unit": "lb", "order": ["iron", "bumper", "small"],
  "plates": [
    { "weight": 45000, "pairs": 2, "color": "blue", "kind": "bumper", "diameter_mm": 450 },
    { "weight": 5000, "pairs": 1 }
  ]
}
```

- Weights are in thousandths, as in the gym. All plates are in it. What isn't known is left out, and so is `order` for the usual one.
- **The latest answer about a gym counts.** `Writer.saveGym` gives one only if the looks changed.
- **`Reader.gym`, `liftBook` and `lift` put the looks on the gym.** `find` doesn't. A lift has no looks of its own: it shows those that its gym has now, also if it was started on an older watch, and also long after.
- **Looks go to plates of the same weight,** so they stay if an older app edits the plates. If one of two alike is gone, the pairs say which one is left. If they don't, both are drawn neutral, like any plate without looks.
- **The server's tools** don't read gyms yet. One that does has to read this answer too.

*Ready-made sets* are in `PlateSet`, in `apple/AppLogic`. Adding one gives a plate of the same weight that nobody described its look and keeps its pairs. The rest comes with one pair each. Colors, diameters and sources, looked up on December 31, 2026:

| Set | Plates | Source |
|---|---|---|
| Competition colors, kg | 25 red, 20 blue, 15 yellow, 10 green. All 450 mm | [IWF rules 2026](https://iwf.sport/wp-content/uploads/downloads/2026/10/IWF-TCRR-2026.pdf), 3.3.3 |
| Small plates in competition colors, kg | 5 white 230 mm, 2.5 red 210, 2 blue 190, 1.5 yellow 175, 1 green 160, 0.5 white 135 | Colors: the same rules. Diameters: [one maker](https://www.roguefitness.com/rogue-kg-change-plates) |
| Color bumpers, lb | 55 red, 45 blue, 35 yellow, 25 green. All 450 mm. 15 and 10 black with 0 pairs, because only the third line has them | [Training](https://www.roguefitness.com/rogue-color-lb-training-2-0-plates), [competition](https://www.roguefitness.com/rogue-competition-plates), [Echo](https://www.roguefitness.com/rogue-color-echo-bumper-plate) |
| Color change plates, lb | 10 white 230 mm, 5 blue 190, 2.5 green 162, 1.25 white 133 | [Change plates](https://www.roguefitness.com/rogue-lb-change-plates) |
| Color fractional plates, lb | 1 red 130 mm, 0.75 blue 125, 0.5 yellow 120, 0.25 green 120. [An older version](https://blog.roguefitness.com/2011/12/rogue-fractional-plates/) had 1 black, 0.75 red, 0.5 blue, 0.25 white | [Fractional plates](https://www.roguefitness.com/rogue-lb-fractional-plates) |
| Black bumpers | 45, 35, 25, 15 and 10 lb, or 25, 20, 15, 10 and 5 kg. All 450 mm | [Pounds](https://www.roguefitness.com/gb/rogue-lb-echo-bumper-plates-with-white-text), [kilograms](https://www.roguefitness.com/gb/rogue-echo-bumper-plates-with-white-text-eu) |
| Iron | 45, 35, 25, 10, 5 and 2.5 lb, or 20, 15, 10, 5, 2.5 and 1.25 kg. Gray, without a diameter: a 25 lb plate is 277 mm across in [one line](https://www.roguefitness.com/rogue-olympic-plates) and 300 in [another](https://www.roguefitness.com/rogue-machined-olympic-plates) of the same maker | The same two pages |

The makers' pages and the rules refuse a program that opens them, so this is their text as a search engine gives it. **[Not confirmed]** in a browser.

*For a bar on video,* `Gym.plateOnVideo` says how wide the largest plate at a weight is and its hue. A plate nobody described counts as the usual 450 mm, as before. One that is smaller than full size and was never measured gives no numbers, and neither does an empty bar. Of several full-size plates it takes the color of the outer one, which hides the others. Nothing calls it yet.

**Which workout is next.** The one done longest ago, with ties in list order. A session counts as done when at least half of its planned work sets were done (`workout_done_share`), counted after any trimming. Below that, the same workout stays next. This is worked out from past sessions, so there is no counter to get out of sync, and a workout that was passed over comes up next by itself. `departure_json` records why the engine left the order, because two of its reasons can't pass over the same workout twice in a row.

**The same exercise in both A and B.** Progression belongs to a `track`. Shared progression means the slots of both workouts point to one track. Progression per workout means each has its own. `track_scope` is `auto` by default, which shares when the style and rep target match. `Writer.saveRoutine` decides this for every slot. Going from shared to separate copies the current state into two tracks, with a `track_event`. Going back asks which one to keep. An exercise that comes back to the routine goes on with its last track.

**Top set and back-off sets.** Each set has its own target and role, and the slot has the back-off drop, such as 10% below the top set. The result is rounded to the nearest weight the user can load, ties down, and is always below the top set. For example, the plan is a top set at 200 lb with back-offs at 180. The user does 195, and 10% less is 175.5, so the watch changes the open back-offs to 175. Sets already done, or weights the user changed by hand, stay as they are.

**Exercises to choose from.** `AppLogic` has a list of common exercises with their muscles, loaded areas and swaps. Each has a fixed ID, so two devices never make two squats, and becomes an `exercise` record once it is in a workout or stands in for one that is. For an exercise the user makes up, the loaded areas are guessed from its muscles on the careful side, because a sore spot must count from the first day.

**What the user asks of today's lift,** such as another workout, other minutes or a cut put back, holds for that day. It is in the phone's `LocalState` and goes to the watch with the day. Both plan with `Reader.nextLift`, so they show the same lift.

**What happened to a set or exercise.** The rules in `recommendation.md` can treat each of these differently:

| What happened | Stored as |
|---|---|
| Done as planned | Set `done`, actual reps at or above target |
| Missed reps | Set `done`, actual reps below target. 0 is allowed |
| Fewer sets than planned, on purpose | Remaining sets `dropped`, with an optional reason: time, tired, pain, other |
| Cut by the app before the start, to fit the time | Not among the sets, because they are not part of today's plan, so finishing the rest is a full success. The start event lists the cuts |
| Exercise skipped | Exercise `skipped`, with an optional reason. Its sets stay `open`, and its track does not change |
| Light day, or stopped for pain | Outcome `held`. The track does not change |
| Never logged | Sets still `open` after the finish. The finish screen offers to log, drop or leave them |

**Weights.** Store a whole number of thousandths plus the unit entered: 2.5 lb is `2500, lb` and 1.25 kg is `1250, kg`. Never convert a stored weight. Convert only to display or compare, and mark converted numbers as such. Changing units rounds the *next* target to a weight the user can load and leaves history alone.

**Bodyweight, added weight and assistance.** For `added` exercises the stored weight is one signed number: positive is added, 0 is plain bodyweight, and negative is assistance. A pull-up with 20 kg of help is `-20000, kg`, and one 1.25 kg step of progress makes it `-18750, kg`. Other kinds can't be negative. Charts that need total load use body mass from Health in the 60 days up to that session ([which reading](food-and-weight.md#for-builders)), or show reps only.

**Time budget.** Optional on a workout and changeable for today. `decide` trims the workout to fit, in the order set by the rules, and the start screen shows the trimmed workout with each cut listed. Any cut can be undone there, which plans the lift again without it. Once the workout has started, the app only suggests further cuts. If the user agrees, those sets are `dropped` with the reason "time".

**Tracks.** `track_state` gets a row after every session. `state_json` is `LiftTrack` in `Core`, with the counts the rules need, such as successes at this weight, back-off misses and the weight to return to after a gap. A weight the user sets between workouts is a `track_event` and is applied in order with the sessions. When the rules change, tracks carry on from their last state, and old sessions are not judged again. Editing an old session, or one that arrives late, recalculates its tracks from that point, with that session's own copy of the plan. Each later session is still judged from the weight it was planned with, and the next weight follows from there. The table is not in the export, so bringing a file into an empty database judges every session with the rules of that version.

**Computed on the device, offline:** next workout and weights, workout length, history list and calendar, per-exercise charts (top weight, estimated one-rep max, volume, reps at a weight), hard sets per muscle group, records, and last time's numbers. All can be rebuilt from sessions and track events.

## Sync and conflicts

### Lift log

A lift is an append-only list of events (`lift_event`): started, set logged, set edited, set reopened, set added, sets dropped, weight changed, exercise skipped, exercise resumed, note changed, finished, resumed, details changed, discarded, kept. `LiftSession` in `packages/Store` works out the lift from them, and `lift_session`, `session_exercise` and `lift_set` are built from that. Editing an old lift adds events too.

- Set IDs are fixed when the session starts, in the `started` event with the whole plan. Two devices that log set 2 are talking about the same set and can't create two.
- Each event has a counter that is one higher than any the device has seen. Order is by counter, then device ID, so both devices reach the same result in any arrival order. Wall-clock time is not used for order.
- Merging means keeping all events from both sides. Applying one twice does nothing. A lift shows up once its `started` event has arrived.
- Undo and discard name the logs that the user saw. A log they didn't see stays.
- Pain holds an exercise until the user resumes it, whatever else is logged in it, before or after, on either device. Its outcome is `held`, and the lift goes on with the other exercises.
- Taking up an exercise again names the skips and stops that were on the user's screen, in the `undoes` of `set_reopened`, and ends only those. Nobody takes back a stop for pain that they never saw. An older version wrote `exercise_resumed` or an empty list, without names. That still ends every stop of its start, so old lifts read as they did. And an older version that gets a list keeps the exercise stopped, which is the safe side.
- A correction names the log that it is about by its time (`done_at`). It goes with that log if it turns out to be of another set, and it is over if that log is taken back and the set is done again.
- An event's time is only for the rest timer and the end of the lift.

| Phone and watch disagree | Result |
|---|---|
| Both log the same set | One set. The later event wins and the earlier stays in the log. `LiftSession.unsure` has the two until [somebody says](#one-lift-on-the-phone-and-the-watch) whether it was one set |
| One corrects a set, the other logs it | The correction, whichever comes later: the other device didn't know of it |
| One takes a set back and does it again, the other corrects the first log | The new log |
| One changes the weight while the other logs | The logged set keeps the weight it was logged with |
| One skips an exercise, the other logs a set in it | The exercise is not skipped. A logged set is never hidden. If it was skipped for pain, its weight still doesn't change |
| One stops an exercise for pain, the other skips it and takes it up again, not having heard of that | It stays stopped on both, until somebody who sees the stop takes it up again |
| One finishes, then a late set arrives | The set is added and the end time moves if needed |
| One discards, the other has newer sets, or logs one later | Nothing is discarded. Ask the user |
| Both start the same planned lift while apart | One lift with two starts, as soon as one of the devices knows both |

#### One lift with two starts

Each device plans with its own pick, and can have an older copy of the workout. So a lift that both start out of reach has two `started` events, with two plans. The same workout on the same day, at the same time, is the same lift.

**That they are one is a fact, and nothing else changes.** It is an `answer` with the question `same_lift`, and its value lists the IDs of the starts. Either device writes it as soon as it knows both, and it can be there any number of times. No event is copied, and neither lift is discarded. `LiftSession` reads the events of all starts together:

- The start that was first by its time leads, and the lift has its ID. The ID of the other one finds the same lift.
- The first set of an exercise is the first set of that exercise in the other plan, the second the second, and so for warm-ups. Exercises and sets that only the other plan has come after the rest, as added ones, which can't be missed.
- An end on either side ends the lift. So does pain for its exercise. Whoever takes an end back says so in every start that they know of, so nobody takes back what they hadn't heard.

**Whether two logs are one set** is the other fact: an `answer` with the question `same_set` and the value `{lift, logs, is_one, by_clock}`. `logs` are the IDs of the two events, so the same answer on both devices is one answer. The latest counts, and what the user says counts more than `by_clock`. Two sets that one device logged are always two, because it never logs a set again that it has. So if a log of set 1 on the watch is the phone's set 2, what the watch logged as set 2 afterwards is set 3.

One set that was logged as two different ones is the first of them, with the weight and the reps of that log: the other device had gone on to the next set, and was tapped as well. Only if the first has another log is it the later one, because then the other device was still one behind. What was logged before the answer stays where it is. So after a late one, the set in between is open again and comes at the end.

A log that is another set than the one it was tapped for goes to the next open set of the exercise, or becomes one more, with an ID made from that of the event.

**Why no events.** An app from before this refuses a kind of event that it doesn't know, and passes on such an answer, [as with colors](#lifting). It shows two lifts until it is updated, and then the same as the other device: `Store.sortOut` brings the rows up to date. The server's tools read lifts by the same rules, in `one_lift.rs`, and `vectors/two-starts.json` checks that both come to the same.

### Everything else

| Data | Written by | Rule |
|---|---|---|
| Health-derived rows | Phone | Rebuilt from Health. Latest calculation replaces |
| Best stretches of a run | Phone | Later one wins. Deleted when the run leaves Health |
| [A value for each day](#a-value-for-each-day) | Phone | Later one wins. Deleted when it leaves Health |
| Typed results | Phone | Later edit wins, and a deletion is an edit |
| Pain check-in | Either | One per issue, day and moment, and one per workout after a session. The later answer wins for each number, and a question not asked changes nothing. Reports of signs from both sides are kept, and taking back covers only the reports they were shown. Pain of 7 or more is saved as the sign `severe_pain` too, because the later number can be lower |
| Pain issue | Phone | Latest edit wins, but the signs given at opening merge like those of a check-in, and closing or reopening by its own time. `Store` refuses an edit on the watch, so an old copy there can't undo a corrected tissue. The same area and side opened on two phones on one day is merged into one |
| Pain state | Whoever runs `decide` | Not synced. Each device recalculates it from the merged check-ins. If the devices disagree, the more careful state holds until then |
| Visit | Either | Only added. A correction or withdrawal is a new row that names the old one. It never quiets a sign it doesn't list |
| Feel | Either | One per day, latest wins. "Ill" stays until the user says it has passed. An emergency stays until they confirm a doctor says it's OK. Either answer covers only the reports they were shown |
| Answers, overrides, track events, notices | Either | Only added. The latest answer to a question counts |
| Pick | Either | Never edited, only replaced by a newer row. A pick made with last night's data beats one made without, unless the other knew more of what the user said, such as a stop sign. Starting one adds a `pick_start` row, and then it is fixed |
| First plan of a week | Phone | Only added |
| Run session, with its parts and splits | The watch that recorded it | The later edit wins. The phone passes it on to the server |
| Goals, accepted risk, plan, moves by hand, settings, routines, exercises, gyms | Phone | One writer. The watch asks for changes, such as "move to tomorrow" |
| Verdicts | Phone | Only added |
| Proposal from Claude | Server, for [Claude](#claude) | One at a time, under one fixed ID. The latest replaces. Deleted after 7 days, by the server and by the phone, and no older version is kept. The watch's database refuses it, and a saved copy leaves it out |
| Answer to a proposal | Phone | Only added. Has the proposal's own ID, so a proposal is answered once. If two phones answer, the first answer stays, but "used" always wins over "not now": its days are in the plan then, on both. What was used is in [overrides](planning.md#what-is-used), not here. The watch doesn't get it |
| Phone-only records: weight goals, food answers, the daily log | Phone | Never synced, and refused if they arrive. From a saved copy they only fill gaps |

Each rule gives the same result in any order and any number of times. One exception: if there is a second version of something that only one device can have made, such as a visit, a set or an answer, each device keeps the one it has, whatever the time on the other. After a merge that brings something the user said, the app works out the pain states that are due and makes a new pick.

### What still has to be sent

A sign saved on the watch must reach the phone even if the app dies a moment later. So `Store` keeps the list itself, in `unsent`, and adds to it in the same transaction as the save.

- **Connect** each device to the others once, with the kinds of records it should send there: the watch to the phone, the phone to the watch, the phone to the server. The list then starts with everything there is of those kinds. The watch sends `pain_issue` too, though only the phone changes it: a new phone may have the watch's check-ins and not the sore spot they belong to. Until it arrives, the issue stays due and no pick is offered.
- **Connect again after an older database comes back,** for example from a phone backup. It has the same device ID, so the others think it still has what they sent. Call `connect` on both sides, with the same kinds: everything goes on the lists again.
- **Send** what `unsent(to:)` returns, in that order, at every start of the app and after every save. The order matters: a stop sign goes before the pick that knows it. The list holds only keys, so what is sent is always the current version.
- **Confirm.** The receiver merges the records, naming the sender, and answers with a `Receipt` for each: its kind, ID and a hash of the version it got. Only a receipt for the current version takes a record off the list. A lost message or receipt means that it is sent again, which is harmless.
- **Passing on.** What the phone merges from the watch goes on its list for the server, and the other way round. It goes back to the sender only if the merged version is different.
- "The system took the message" is not a confirmation. For the server, a change that `POST /v1/sync` accepted is one.

### Between phone and watch

| Channel | Carries |
|---|---|
| `updateApplicationContext` | Day snapshot. Only the latest matters |
| `transferFile` | A snapshot too big for the context |
| `transferUserInfo` | Gyms, exercises, workouts and their weights, lift events, sore spots, pain check-ins, feel, answers, overrides, picks, and receipts. Queued until delivered |
| `sendMessage` | The same bytes a second time while both apps are open, because the queue can take minutes and the simulator has none. Getting them twice does no harm |
| `transferCurrentComplicationUserInfo` | A changed pick, so the complication updates soon |
| `sendMessage` with an answer | The heart rate during a lift, only while the phone shows the lift. Never queued |

`Exchange` in `apple/AppLogic` makes and reads the messages, and `apple/Shared/Link.swift` sends them. The rest is up to these rules:

- **Of imported lifts, the watch gets only what it needs:** the last one of each exercise and of each workout. The others change nothing there, and years of them would keep it busy for days. `Writer.holdBackImports` takes them off its list, but never one that the user changed on the phone, because the watch can have it already. And `Writer.sendingImports` puts one back when it starts to count, also after an edit or an undo.
- **A message** holds the sender's database ID, records, receipts, whether the watch asks for a day, and [a note about the lift](#one-lift-on-the-phone-and-the-watch) that they belong to. It is compressed JSON of at most 40 KB. More records go in several messages, cut between lifts where that is possible. The other side still can't count on it, so an imported lift doesn't exist there until all of its sets have arrived.
- **The first contact** is the day, which names the phone, or the watch's hello. Each side then connects to the other in `Store`. There is one phone and one watch at a time: another one takes the place of the old one and gets everything again.
- **To send another kind,** add it to `Exchange.kinds`. `LocalState.peerKinds` remembers the kinds that the other device was last brought up to date with. If they aren't the same anymore, each side connects again the first time it sends or hears something, so that what was saved before the update goes out too. An app that doesn't know a kind yet leaves it unconfirmed, and gets it again until it is updated.
- **A logged set** goes out by itself at once, and doesn't replace what still waits. Everything unconfirmed goes again at the next start of the app.
- **The day** goes out after every change that makes it different, and again when the watch asks. The watch asks when it opens without a pick or with a day from before today, which wakes the phone's app.
- **A sore spot that isn't the same in the day and in the watch's database** leaves the watch without a pick until both have arrived, because a pick could miss a stop. Describing one again on the same day counts too. A run or a lift that is going on doesn't wait for that: a limit that either of the two has holds until they agree. That they differ is no reason to stop by itself.
- **Last night** goes with the day, because the snapshot holds only the nights before it. As long as it is missing, the watch asks for a new day whenever it opens. It doesn't read nights itself yet.
- **The watch reads its own Health** for the workouts since the day was made. Without access they count as unknown, not as none.
- **Each device keeps its own picks.** The ID of a pick that is started goes onto the finished run, so the run says which pick it was. WorkoutKit does that by its plan ID.
- **What runs a planned run** is one type, `RunStarter` in `apple/WatchApp`. It starts [our recorder](running.md), or hands the run to Apple's Workout app if ours can't save to Health. Both put the pick's ID on the workout.

The watch ignores a snapshot older than the one it has. If it can't read one, because the phone's app is newer, it shows no pick. Activate `WCSession` at app start on both sides so background launches can receive data. Never put a token in the application context, which stays on disk. Test on real devices, because the simulator doesn't cover all of this.

### Between phone and server

The phone is the only uploader. The watch goes through the phone, so it needs no account and no token.

`POST /v1/sync` sends changes and a cursor, and returns results and anything newer:

```json
{ "store_id": "…", "cursor": 1042,
  "changes": [{ "base_version": 0, "record": { "kind": "pain_check", "id": "…", "schema": 1,
                "edited_at": "…", "device_id": "…", "body": {} } }] }
```

With `"skips": ["health_day"]` the answer leaves the readings out, and its cursor counts only for everything else. A server that doesn't know the field sends all of it, which is right too. A `record` is the same as in the [export file](../schemas/README.md). A deleted one has `"deleted": true` and no body. The answer has one result for each change, in the same order:

```json
{ "store_id": "…", "cursor": 1051, "more": false,
  "results": [{ "status": "saved", "version": 1051 },
              { "status": "stale", "version": 1031, "record": {} },
              { "status": "refused", "reason": "invalid", "at": "#/body/day" }],
  "changes": [{ "version": 1043, "record": {} }],
  "last_backup_at": "…",
  "notices": [{ "id": "…", "at": "…", "kind": "device_added", "device_id": "…" }] }
```

- IDs are made on the device, so a retry is safe. A change that the server already has is `saved`, whatever its `base_version`.
- The server gives each accepted change the next number in the store. That number is the record's version, and the cursor is the last one seen. `base_version` is the version the phone last saw, or 0.
- If `base_version` is out of date, the change is `stale` and the server returns its copy. The phone merges by the rules above and sends again.
- The server has the same merge rules (`server/crates/records/src/merge.rs`), in case of a mistake on the phone. It takes a change only if merging it with the stored version would give exactly that change, and everything else is `stale`:
  - An edit never replaces a later one.
  - A check-in, a sore spot or a day's feel must hold every sign report, every report taken back and every newer answer that the stored version has. After the phone has merged, it does, so sending again comes to an end.
  - A kind marked "only added" never changes. One that two devices can both make has an ID worked out from its content (a first plan, a notice, a started pick, the events of an imported lift), and of those the first version stays. Any other ID was drawn at random on one device, so another version of that visit, set or answer is `stale` if it is later, and `refused` at `#/id` if it claims to be earlier. The app has the same rule for what comes from the server, the other device or a file: it keeps the version it has. It also takes the record off its list for whoever sent the other version, so neither side sends it again, and the rest of the file or message comes in as usual.
- Deletes are tombstones, and only work for kinds where the latest edit wins. A pain issue, a check-in or a pick can't be deleted.
- `refused` is about one record, and the others are still taken. `reason` is `invalid`, `too_large` or `newer_app`, which means that the server must be updated first. The phone keeps the record and names it in Settings. It can't see that the server was updated, so it sends the same version again once a day, and at once after an update of the app or an edit.
- While `more` is true, the phone asks again with the new cursor.
- The copies for `stale` changes take up to about 4 MB of an answer. After that, the result is only `{ "status": "stale" }`. The phone then sends that change again, with `base_version` as it was, because it hasn't seen the server's copy. Each answer holds at least one copy, so this ends.
- After a restore the user has a different store, so an old cursor means nothing. If `store_id` is not the current one, or the cursor is one that this store never gave, the server answers 409 with `store_changed`, the `user_id` that the phone is registered for, and the current `store_id`. A phone that knows neither yet, because it is new, sends an empty `store_id`, and remembers both from the answer.
- **The phone starts again by itself only for the user it knows,** or if it knows none yet. It then goes from cursor 0 and sends whatever the store lacks or holds in an older version. If the `user_id` is another one, it stops, sends nothing and asks the person. Otherwise a phone that was registered for the wrong user would put one person's records among another's. Starting again also puts back anything logged after the backup. So a restore is against loss, and doesn't undo a bad edit: the phone still has that edit, and it is the later one. [Putting an older version back](#server) undoes it.
- One request holds at most 500 changes and 4 MB, and one record at most 1 MB.
- `notices` are the last 30 days of "a device was added" and "a backup had fewer records than the one before" (`records_dropped`, with `from` and `to`). The app shows each once, and remembers it as a `notice` record with that ID as its `subject_id`. Deleted records count, so the number only drops if some were lost or an older copy is in use.

**On the phone,** `ServerSync` in `apple/AppLogic` does this, `ServerCall` makes the request and reads the answer, and `ServerLink` in `Store` keeps where it stands. The rest is up to these rules:

- **Nothing goes out before the user pasted this phone's key in Settings and tapped the button** that says what goes where. A build without an address has no such section. The address is `SERVER_HOST_LIVE` in `apple/Config`, and `SERVER_HOST_LAB` for the test copy, so the test copy can't reach the real data.
- **The first request holds no records.** It only asks whose data the server has, and in which store. The answer's `user_id` stays on the phone, also after "Stop sending", so a key that belongs to someone else is noticed later too. An answer without a `user_id` counts as someone else's.
- **The first key on a phone can be someone else's,** and what was brought together once can't be taken apart. So a phone that knows no user yet looks through the store first, and takes nothing from it. If this phone has anything that a person did or said, such as a lift, a workout, a night, a reading, a sore spot, an answer or a goal, and the store has anything at all, one `lift_event` or workout has to be in both: their IDs were drawn on one device or by Apple Health. If none is, it stops and asks whether the data is the user's own. Until they answer, nothing is sent, taken in or remembered as theirs. Someone who only has readings on both sides is asked too, because two people can walk the same number of steps. **What it can't recognize:** an empty store of someone else, or a phone with nothing on it, such as one whose key is pasted before Apple Health was read. Then it goes on without a question. So check which user a phone is registered for before its key is pasted. If it went wrong, the phone keeps that user and refuses the right key. The way out is to save a copy, install the app again, and bring the copy in. That worked in a test with invented data, but wasn't tried on a real iPhone. The look reads the store once more, which is 10 answers for 5,000 records, and only the first time. Later only its first part is looked at, to see whether anything is there.
- **Each time sending is turned on counts by itself** (`turn`). An answer that comes after the user stopped, or after they began again with another key, changes nothing. A new address in the build counts as off until the user turns it on again, and nothing is known of its users yet.
- **An answer counts only as a whole.** Another store than the one asked for, fewer results than changes, versions out of order, a cursor that goes back, or anything but our JSON is no answer: nothing is taken from it and nothing is confirmed. A good one is taken in with one transaction: what it saved, what is new, and the cursor. If the app ends before that, all of it comes again.
- **Only a 401 says that the server doesn't know this phone.** 429, 503 and any other 5xx mean later. A redirect, a web page or a 403 comes from something in between. None of them deletes or forgets anything, and neither does the 401. Our own 400, 404 or 413 means that the app and the server don't fit together, and Settings says that.
- **A lift that is still coming isn't ended.** The phone saves a lift that was [left open](ui.md#a-lift-with-long-breaks) as of its last set. While it reads a store for the first time, one that came from there can only look open, so that waits until everything was read, or for a day, and the watch gets it only then. A lift that was here before isn't affected.
- **What this version can't read is never lost.** A record from a newer version of the app, or one that can't be merged, is left out, and the others come in. The phone remembers from where, and reads from there again after an update of the app. It never sends its own version over one that it couldn't read.
- **To send another kind,** give it a number in `Kind.serverList`, raise `Kind.newestServerList` to it, and name it on the page in `ServerRows.swift`. A kind without a number is refused here too if it comes.
- **The user said yes to a list, and nothing beyond it is sent.** The phone keeps the number of that list. After an update with a longer one, what they said yes to goes on as before, and what is new waits until they tap the button under "There is more to send now". Then only the new kinds are added to what still has to be sent. Turning sending on, and pasting a key, is a yes to the list as it is then. List 1 is everything before the readings from Apple Health, list 2 has those, and list 3 also what Claude suggested and what the user did with it.
- **The readings go last.** Years of days are more than 200 requests, and a sign or a lift never waits for them. A request holds 500, and each answer is taken in before the next one, so it goes on wherever it stopped.
- **At most 15,000 readings go up in a day,** counted in UTC as [Cloudflare does](#cost), and only once this phone has everything that the server has. The count is in the database, so a restart, "Stop sending" or a new key doesn't begin it again. The rest goes the next day, and Settings says so without a warning. What was deleted goes first and counts for the same limit, so it waits only if the day's are used up. Everything else goes at once. Each phone counts for itself.
- **They come down last too.** A new phone asks for everything else first (`skips`), with a cursor of its own. The same goes for any later time when an answer isn't the last one, such as after weeks without a connection. After every answer with something other than readings, the screens load again, and today is made anew.
- **A new phone suggests nothing until everything else is there** (`Known.waitsForServer`), because a sore spot or a stop can be among it. New is one whose database was created less than a day before it meets a server that has data (`device.created_at`). What is in it doesn't matter: after the app was installed again Health brings the workouts back, the watch its lifts and a saved copy the rest, and none of them has the latest sore spots. A database from before version 9 counts as old. The time is about this installation, so it is in no record, export or copy. If the clock was changed, the phone waits when in doubt: a database from the future is young, and of the phone's time and the server's (`Date` of its answer) the earlier one counts. A phone that waits goes on waiting after that day too, until the server has answered. Only the suggestion waits: the watch gets a day without a pick, and a run or a lift can be recorded on both. Today says what it waits for. "Try again" and "Stop sending" are the ways on. **A phone in use never waits.** It keeps its workout, and one line on Today says that it is still getting the rest. Once a phone had everything of a user, neither comes up again, also after "Stop sending" and a new start.
- **A kind that the server doesn't know yet** is tried with one request a day. Its first `newer_app` holds the rest of that kind back, or an older server would be sent years of days every time. Nothing is lost: all of it still waits, and Settings says how much. The other kinds go on.
- **When:** as the app comes to the front, 10 seconds after a save, so that what belongs together goes together, and once a night in the same background task as [the copy](#before-the-server-ships), if the system gives it time. During a lift at most every 15 minutes, because the sets are on the watch and the phone already. After a failure 5 minutes later. If the user has to put something right, only when the app comes to the front and at night.
- **Nothing waits for it.** It runs beside the rest, and what goes wrong is only in Settings. Taking in 500 records held the database for about a quarter of a second on a Mac, which happens on a new phone and after a restore. **[Not confirmed]** on an iPhone.
- **Settings warn** if not everything was sent for 2 days, or if the server has finished no backup for 2 days.
- **Not built yet:** showing the `notices`.

## Server

One Worker handles routing, sign-in and limits. It has two SQLite-backed Durable Object classes:

- **`Directory`**, one for the whole server: users, each user's stores and which one is current, devices with the Client ID of their [service token](#sign-in), notices, and a log of operator actions. No health data. Its alarm runs every hour for whatever is due: nightly backups, stores and copies whose time is up, restores that were cut off, and deletes that failed. So a failure is tried again an hour later.
- **`UserStore`**: everything about one user. It is named with a random store ID, not the user's ID, so a restore can fill a new store beside the old one. Each user has one store in use. Any other store has a date when it is deleted. Only `Directory` makes one, and it keeps a deleted one on its list for as long as a restore may still write to it, at most an hour, so that what comes late is deleted too. After a delete it takes nothing in, so a sync that was under way can't leave data behind.

```sql
record (version INTEGER PRIMARY KEY,
        name BLOB UNIQUE,                -- a keyed hash of the kind and ID
        sealed BLOB,                     -- everything else, encrypted
        is_reading INTEGER)              -- 1 for a day's reading from Apple Health
kept   (version INTEGER PRIMARY KEY,     -- what was replaced or deleted
        last_day INTEGER,                -- goes after this day
        sealed BLOB)
```

`is_reading` is there so that everything else can be read first. An index has only the rows without it, so a phone that asks for the rest reads none of the years of steps. It says how many readings somebody has, and nothing about them.

In `record`, what is [sealed](#encryption-with-our-own-key) is the record as the exact text of the export file, so an export needs no conversion, and when the store got it. The record's `device_id` and `edited_at` are about the device where it was edited, which can be the watch. Nothing says which device sent it. A store gets "this is this device of this user" from the Worker, and never learns how somebody signed in.

SQL can't sort by kind and ID, because it doesn't know them. So an export or backup first opens every record once and keeps its version and ID in memory, 32 bytes for each, and then reads the records in that order, in parts of 256 KiB. Checked with 107 MB in 7,574 records, and with 200,000 small records: the Worker's own memory stayed under 24 MB of the 128 MB an object has.

**Older versions.** When a record is replaced or deleted, the version before moves to `kept` and stays for 90 whole days, against a mistake in the app or an edit that somebody else made. A daily job in the store, just after midnight UTC, then removes it. Older versions are in no sync, export or backup, and go with the account. A restored store starts without any, and the store it replaces still has its own for the 30 days it stays. Nothing limits how many there are, and none is dropped early. So the log line of each backup has their number and size (`kept`, `kept_bytes`).

**A reading from Apple Health has no older versions** (`keeps_versions`). What the user deletes there is to be gone here too, and today's steps change all day long. Only the note that it was deleted stays, with no value. It is still in the backups until they are 30 days old.

The store can do two things with them (`history.rs`), which no route offers yet:

- **List what changed since a time,** up to 90 days back: each record's version now, and the one it had then. What came with a restore doesn't count.
- **Put an older version back, as a new edit.** Phones take it like any other: it gets the next version, the device of the version that comes back, and the time now, or 1 ms after the version it replaces if that is later. The caller names the version it expects to replace, and a mismatch is refused (`changed_since`). What it replaces is kept too. If the record already says the same, the answer has `"changed": false` and there is no new version.

**Putting a version back never takes a stop or a limit away** (`undo.rs`), because no screen asked the user about it:

- In a check-in, a sore spot or a day's feel, every report of a sign stays. A sign that was on in the older version and is off now is reported again at the new time, so it is on again. A sore spot that is open stays open, and one that was closed since opens again.
- It is refused with `fewer_limits` if it could loosen something. That goes for every deletion, for any other pain number, for a better feel than the current answer, and for a sore spot that differs in anything but its note, because [the rules](recommendation.md) work out its state and limits from all of it. It doesn't matter whether that spot is closed: a check-in in another record can open it again. More pain isn't always the careful side: if it hurt more at first, a sore spot that got no better looks better.
- The same goes for what limits come from elsewhere: any difference in a workout, a run or a night, an exercise's rules, a heart rate ceiling that is higher or that only one of the two versions has, lifts that no longer count for the legs, and an accepted risk. The plan, moves by hand, free time and gyms can come back, because today's limits hold whatever the plan says.
- A kind that is only added is refused with `only_added`. A first plan, a notice, a started pick and an event of an imported lift can be replaced by an earlier version, and then the replaced one is kept for 90 days like any other. But it can't be put back, because the earliest counts on every device.

One generic table is enough, because sync and backups never look for records by what is in them. The tools for [questions](questions.md) read every record of the kinds they need instead. Each kind is checked against a JSON Schema in `schemas/`, which the Swift tests read too. `server/crates/records/src/kinds.rs` lists the kinds with their schemas and merge rule. Add typed tables when a web view needs them. Deploy a server that understands a new schema version before the app that sends it.

| Route | Who | Purpose |
|---|---|---|
| `POST /v1/sync` | Device | Push and pull |
| `GET /v1/export` | Device | Everything, as JSON. If a sync changes something meanwhile, the download breaks off, and the app asks again |
| `GET /v1/devices` | Device | List the user's devices |
| `DELETE /v1/devices/{id}` | Device | Revoke one |
| `DELETE /v1/account` | Device | Delete the user's data |
| `GET /v1/claude` | Device | Whether [Claude](#claude) may ask (`on`), which groups it gets, and when it last asked. `since` is when that last changed, also to off, or `null` if it never did. It is always later than the one before |
| `PUT /v1/claude` | Device | The person's yes: the number of the `list` they saw, the groups they `share`, and the `since` that the phone saw, or `null`. Another list is 409 `other_list`. If `since` is another one by now, it is 409 `changed`, and the phone asks again. If the phone was removed or the account deleted meanwhile, nothing is saved and it is 401 |
| `DELETE /v1/claude` | Device | Switch it off, from the next message on. It needs no `since` and always counts |
| `POST /v1/mcp` | A person, signed in with Cloudflare Access for Claude | One message of [Claude's](#claude), and its answer |
| `GET /v1/health` | Anyone, without a sign-in | Up, and when all stores were last backed up. Nothing about users |
| `GET /.well-known/oauth-protected-resource` | Anyone, without a sign-in | Where Claude signs in: the address of our team at Cloudflare. Nothing about users |
| `/v1/ops/…` | Operator, signed in with Cloudflare Access and with the key | See [Operator access](#operator-access-and-restore) |

**Device** is a phone that [signed in with Cloudflare Access](#sign-in) and that the operator registered. The `/v1` in a path is the API version, not a release.

Conventions:

- `wrangler.jsonc` with separate, fully written environments (bindings are not inherited). `workers_dev` is on for lab and live only, and `preview_urls` nowhere. `server/test/settings.test.ts` knows every binding, so one to another app's storage fails in CI.
- Declare the classes with the current [`exports` setting](https://developers.cloudflare.com/durable-objects/reference/durable-objects-migrations/) and `"storage": "sqlite"`, not the older `migrations` list.
- Write in `transactionSync`, and keep no per-user data in module variables, because objects can share an isolate. `Directory` creates its tables in the constructor. A `UserStore` does so only once it was opened, so that a deleted one stays empty.
- Log store, user and device IDs, counts and timings. Never log a request body, a record's ID or a sender's address. An error's text can quote them, so the log gets the line of our code where it happened, and no error leaves an object, because the runtime would log its message. Only `log.rs` may write to the log. Cloudflare's own line for each request is off, because it holds the address, and so are its traces, which hold the city.
- Always end a stream that is written, also after an error. The reader waits for the rest otherwise.
- An answer that leaves an object can hold 32 MiB at most, so everything in it has a limit.
- Hash and encrypt with `node:crypto`. It is synchronous, so sealing records inside a transaction is one step. It is also about 14 times as fast on large values as a Rust crate in WebAssembly, and adds nothing to the build. Compare secrets with its `timingSafeEqual`.
- A panic can't be caught in WebAssembly, and every request in the same copy of the Worker would hang. So `crash.rs` logs its place and ends that copy, and the next request gets a new one. Clippy refuses `unwrap`, `expect`, `panic!` and indexing.
- A whole number on its way to or from SQLite passes through floating point, which changes it above 2^53 without a word. `Directory` therefore sends its values, and gets each row, as one JSON text (`database.rs`). `UserStore` can't, because a body may be too long for that, but its own numbers are small.
- An error inside `transactionSync` has to come out of it as an error, or nothing is undone. `runtime::transaction` takes care of that.
- `crates/records` reads and writes JSON the way JavaScript does, because the phone and the export file go by that. It refuses to load a schema with a keyword that it doesn't know.

### Sign-in

| Option | Release 3 | Notes |
|---|---|---|
| Cloudflare Access | **Use** for phones, for the [operator](#operator-access-and-restore), and for a web page if there ever is one | Signs people in with a browser, and a phone with a service token of its own |
| Sign in with Apple | Not needed. One choice if there are ever people for whom the owner can't make a token by hand | Needs a paid developer account. Also works on watchOS |

**No sign-in code of our own** (decided by the owner). A proven service says who somebody is, and a maintained library checks its token. There are no passwords, codes or tokens of ours.

**How a phone signs in**

- **A [service token](https://developers.cloudflare.com/cloudflare-one/access-controls/service-credentials/service-tokens/) for each phone,** which the owner makes at Cloudflare. It has a Client ID, which isn't secret, and a Client Secret. It is never built into the app, because then every copy would share it. The Keychain keeps it as `AfterFirstUnlockThisDeviceOnly`.
- **The phone sends both with each request** that needs a sign-in, in the headers `CF-Access-Client-Id` and `CF-Access-Client-Secret`. Access checks them and adds [its signed token](https://developers.cloudflare.com/cloudflare-one/access-controls/applications/http-apps/authorization-cookie/application-token/#service-token-authentication), in which `common_name` is the Client ID and `sub` is empty.
- **The Worker checks that token** exactly like [the operator's](#operator-access-and-restore), but for the phones' application. A token that names a person opens no device route.
- **A service token is only ever used for one user.** A phone that changes hands, or the test copy for another user, gets a new one.
- **`Directory` says whose phone it is.** The operator registers the Client ID once, for a user. One that is unknown or revoked gets the same 401 `unauthorized` as no sign-in at all, also if Access lets it in.
- **Only Access needs the Client Secret.** Whether it takes that header out before the Worker gets the request is **[Not confirmed]**. So the Worker may receive it, but never reads, stores or logs it. The phone doesn't send it to `/v1/health`, where Access doesn't check anything. A secret that is sent in place of a Client ID is refused.
- **Revoking works at once,** because `Directory` is asked with each request. Deleting the token at Cloudflare as well keeps the phone from getting past Access.
- **A service token has an end,** a year after it was made unless the owner chooses otherwise. After that the phone gets no further than Access, and syncs again once the owner has refreshed it.
- **503 `try_again`** means that the Worker doesn't know the key that signed the token and couldn't ask Access for it just now: no good answer came, another request is asking, or it asked less than a minute ago. So it doesn't know whether the sign-in is good. The phone tries again later, and doesn't tell the user that it was shut out.
- **The phone needs its own care:** it doesn't follow redirects, and takes only JSON for an answer, because [Access may answer instead](#releasing-the-server) of the server.

### Claude

Claude's own apps can use the tools for [questions](questions.md) and [proposals](planning.md#what-a-proposal-can-say) at `POST /v1/mcp`, by the [Model Context Protocol](https://modelcontextprotocol.io/specification/2026-07-28). One message comes in and one JSON answer goes out. The server keeps nothing between two messages, opens no stream and can't send Claude anything by itself.

| Part | Does |
|---|---|
| `server/crates/mcp` | The protocol alone, as plain functions: the version of July 2026 and the ones before it, because Claude's apps don't all speak the same |
| `server/crates/tools` | What can be looked up and proposed. It opens no address and saves nothing |
| `claude.rs` and `look.rs` in the Worker | The route, the limits, and one person's records for the tools |

**Three things have to be there before a record is opened:**

1. **A sign-in with Cloudflare Access,** for an application of its own. Access does [the whole of it](https://developers.cloudflare.com/cloudflare-one/access-controls/applications/http-apps/managed-oauth/) with Claude, and adds its signed token to each request. The Worker checks that like [the operator's](#operator-access-and-restore), with the same library, but for `ACCESS_CLAUDE_AUD`. A token for the operator or a phone opens nothing here, and this one opens nothing else. If that setting is empty, the route is shut.
2. **A user that this person is linked to.** The token has an ID of the person (`sub`), and `Directory` keeps which user it belongs to. No address is stored. Somebody who signed in and isn't linked gets 403 `nobody_here`, not 401, or Claude would ask them to sign in again and again.
3. **[The person's yes](questions.md#a-new-yes-for-the-connector),** which their phone sent.

**The operator links whoever signed in for that request,** so today only the owner can be linked, to one user. A second person needs another way, which isn't decided. If somebody is removed from the team at Cloudflare and added again, they get a new ID and have to be linked again.

**Limits:** 300 messages an hour for each user, and 30 of them proposals. After those 30 Claude can still look things up. 64 KB for a message, and about 6 KB for an answer. A request from a web page is refused. The log has the route, the store, the tool's name, sizes and times, and nothing of what was asked or answered.

**"Today"** is the date in the time zone of the newest record that has one, because Claude doesn't say where the person is.

**Tested** in `server/test/claude.test.ts`, against a local Worker with invented people and a stand-in for Access: who is turned away, what each switch opens, and that nothing but a proposal is written. **Not proved yet:** Cloudflare's own sign-in with one of Claude's apps, which needs a live server.

### Operator access and restore

Registering a phone, backing up now and restoring are done by scripts that the owner runs. Every request to these routes needs two things, and neither is enough by itself:

1. **A person who signed in with [Cloudflare Access](https://developers.cloudflare.com/cloudflare-one/access-controls/policies/),** for this app. `/v1/ops` has an application of its own in Access, apart from the one for phones.
2. **The operator key,** which no device holds. It is separate from the phones' service tokens and from the Cloudflare release key.

| Route | Does |
|---|---|
| `GET /v1/ops/status` | Lists users with their stores, devices and backups, and the last 50 operator actions. The other routes need these IDs. Someone who deleted their account is listed for as long as it can be undone |
| `POST /v1/ops/devices` | Lets a phone in: the `client_id` of its service token and a `name`, for a new user or an existing one (`user_id`). Never the Client Secret. A Client ID that is registered stays with its user (`already_registered`) until that device is revoked or the account is deleted. After that, register it again only for the same user |
| `POST /v1/ops/backups` | Backs up every current store now |
| `POST /v1/ops/restores` | Fills a **new, empty** store from a chosen `backup`, then compares the number of records and the whole file with the backup. The caller makes up the new `store_id`. Refuses a store that holds anything. With `as_copy`, the store gets a new user of its own |
| `PUT /v1/ops/users/{id}/store` | Makes a checked store (`store_id`) the current one. The caller also names the store it expects to replace (`replaces`), and a mismatch is refused |
| `DELETE /v1/ops/stores/{id}` | Deletes a store, or a copy with its user and devices. Refuses the store that a real user has in use |
| `DELETE /v1/ops/devices/{id}` | Revokes a device, for when the only phone is lost. Then also delete its service token at Cloudflare |
| `PUT /v1/ops/users/{id}/person` | Links the person who signed in for this request to a user, for [Claude](#claude). A person has one user, and a copy can't be linked. Unless it was the same person already, Claude is off until a new yes |
| `DELETE /v1/ops/users/{id}/person` | Takes the link away, and the yes with it. Claude gets nothing from the next message on |

A misspelled or unknown field is refused. A failed restore leaves nothing behind. `bad_backup` means that the file is damaged, so take another. `unknown_key` means that it needs a [data key](#encryption-with-our-own-key) that the Worker doesn't have, so add that one again. `restore_failed` means that something went wrong on the way, so try again.

**A restore never overwrites anything.** Restore and switch are separate commands. The old store is kept for 30 days and then deleted, and so is a restored one that was never switched to. Until then the owner can switch back. Only the store in use gets nightly backups. After a switch it counts as not backed up yet, so it gets one within the hour. Backups hold no devices. Phones that are already registered follow the switch.

**For the owner it is one command,** `restore lab|live` in [the release script](#releasing-the-server). It lists the backups with their times and numbers of records, restores the chosen one into a new store, compares its count and size, backs up what is in use, and switches only after words that the owner types. It also finds the backups of somebody whom `Directory` has lost. The restore test in lab runs the same code.

**To look at a backup on a phone,** restore it with `as_copy`, make a new service token for the test copy of the app, and register that for the `user_id` in the answer. Delete the token at Cloudflare when you are done. The copy is a separate user from then on. Nothing done on that phone reaches the real user, and neither user's store can be switched to the other's. A copy gets no backups. It goes when the operator deletes its store, when the phone deletes the account, when the real user deletes theirs, or after 30 days.

**To undo a delete** while the backups are still there: find the user and the newest backup in the status, restore it, switch to the new store with `"replaces": null`, and register the phone again. Its service token can stay the same.

**The sign-in**

- **Checked twice.** Access stops whoever isn't on its list. The Worker checks the [token that Access adds](https://developers.cloudflare.com/cloudflare-one/access-controls/applications/http-apps/authorization-cookie/validating-json/) again (`sign_in.rs`), so the routes stay shut if Access is ever missing or set up wrong. It reads only the header that Access sets, never one with just an address in it.
- **How.** The `jsonwebtoken` crate checks it, not code of ours: signed with RS256 by our team's key, for this application, not expired and not too early. Our clocks may differ by 5 seconds. Nothing in the token chooses how it is checked, apart from which of the team's keys.
- **The team's keys** come only from the team's own address, and a redirect isn't followed. The Worker keeps them for an hour at most. It asks again for a key it doesn't know, but once a minute at most, or once a second while no answer came. An answer without a usable key counts as none, and never replaces the keys it has. If it can't get them, nobody new gets in, and the log says `access_keys_failed`.
- **People only.** A token that names no person, as Access makes them for [phones](#sign-in), is refused, also with the operator key. Who may sign in is set in Access, not here. Who did is in no log, and goes no further than the check.
- **Access first, then the key.** Without a sign-in nobody learns anything about a key, and no guess is counted. Whatever is missing or wrong, the answer is the same: 401 `unauthorized`. Only someone who did sign in can get another one: 429, after 10 wrong keys.
- **Settings.** `ACCESS_TEAM` is the team's address, `ACCESS_AUD` the tag of the operator's application, `ACCESS_PHONE_AUD` the tag of the one for phones, and `ACCESS_CLAUDE_AUD` the tag of the one for [Claude](#claude). They are empty in `wrangler.jsonc`, in every environment, and then nobody gets in. The release script passes the real ones, but not Claude's yet. Lab and live each have applications of their own, so a sign-in for one doesn't open the other.
- **One request at a time.** While the Worker fetches the team's keys, for the first request and then once an hour, any other operator request gets a 401, and any other phone a [503](#sign-in). So operator scripts never send two at once, and repeat a 401 once, a second later.
- **No way around it,** also not on this machine. Tests, `npm run restore-check` and the verify skill use a stand-in for Access (`server/test/access.ts`), with a key that is made up at each start.

**The key**

- **What it is.** 32 random bytes, one key for lab and another for live. The Worker holds only the SHA-256 hash, as a [Worker secret](https://developers.cloudflare.com/workers/configuration/secrets/), and compares it with [`timingSafeEqual`](https://developers.cloudflare.com/workers/runtime-apis/web-crypto/). Reading the Worker's settings therefore doesn't reveal the key.
- **Where it is kept.** Only with the owner, who approves each use. It is never in the repo, GitHub, CI, a file or a command's arguments.
- **What it can do.** Operator answers contain no records. Someone with the key, the sign-in and a service token could still register a phone and read everything that way, so treat it as the master key.
- **Rotation.** One script makes a new key, saves the owner's copy, sets the new hash with `wrangler secret put`, and checks that the new key works and the old one fails. Devices stay registered. Rotate once a year, and at once if it may have leaked. After a leak, also check the device list and revoke anything unknown.
- **Trace.** Each use is logged with time, action and IDs. The app lists the devices, so a new one is visible there. After 10 wrong keys from one address in 10 minutes, the answer is 429. The right one always works, even from that address, so nobody can lock the owner out. `Directory` counts them, because the Workers [rate limiter](https://developers.cloudflare.com/workers/runtime-apis/bindings/rate-limit/) is approximate and counts per location. The hourly alarm deletes old addresses.

### Releasing the server

Nothing is deployed yet. The script for it is ready, and [its runbook](../server/live/README.md) has the owner's steps.

- **The first version is put there by the owner, by hand,** from a checked commit on `main`, with the script below. So is every new secret, setting, bucket or kind of storage.
- **Later versions wait for the owner's yes,** as in all the owner's apps. When a batch of work is finished, one plain line goes into `.github/batch.md`. The merge that changes it starts [`release.yml`](../.github/workflows/release.yml), which builds and tests all of `main` and sends the files to the owner's release Worker. That makes a version which isn't live, and puts it live only after the owner's yes with Face ID. Other merges release nothing. There is at most one open question for this server at a time.
- **No key for Cloudflare is on GitHub.** GitHub signs which repository, branch and workflow the job is, and the release Worker takes only this one, for a push to `main`. Its address is the secret `RELEASER`, because this repo and its logs are public.
- **What this way doesn't do:** it runs no restore test in lab and makes no backup first. So before a change to storage, backups or encryption, the owner runs the script for lab, and before each yes the agent checks that last night's backup finished, and says on the card if the version before can't read what the new one saves. The names and addresses of the owner's accounts are not in this repo.
- **The release script,** `server/live/cloud.ts`, takes a commit of `main` that passed all of GitHub's checks, builds it from a fresh copy, shows what will happen, and waits for the owner's yes. The first time it also makes the bucket, the keys and the two applications of Access. Live takes only the files that passed the restore test in lab. Before a new version goes on a live server that anybody could ever get into, a backup must have just finished, or the owner types that it goes on without one.
- **It keeps lab and live apart.** Each has its own Worker, bucket, keys and applications. The restore test runs only in lab, and its code takes no other place.
- **Access covers `/v1` of that address,** with two applications in each environment:
  - **For phones, on `/v1`:** one policy with the action [Service Auth](https://developers.cloudflare.com/cloudflare-one/access-controls/policies/#service-auth), which lets in service tokens with this server's tag, so one for lab opens nothing in live. `/v1/health` is a [public path](https://developers.cloudflare.com/cloudflare-one/access-controls/applications/http-apps/self-hosted-public-app/#make-specific-paths-public) in it. "401 Response for Service Auth policies" is on.
  - **For the operator, on `/v1/ops`:** one policy that allows the owner. The [more specific path wins](https://developers.cloudflare.com/cloudflare-one/access-controls/policies/app-paths/#policy-inheritance) and inherits nothing, so a phone's token doesn't get in there.
  - **For Claude, on `/v1/mcp`,** there will be a third one, with managed OAuth and one policy that allows the owner. The script doesn't make it yet, and until then nobody gets in there.
  - Cloudflare describes this for [a single path](https://developers.cloudflare.com/workers/configuration/cloudflare-access/#protect-a-specific-hostname-custom-domain-or-path) and for a `workers.dev` name, but not for both together **[Not confirmed]**. So lab tries it first.
- **Without a sign-in, Access answers and not the Worker.** On `/v1/ops` that is a redirect to its login page. For phones it is a 401 with that setting on, and otherwise also the redirect. For a request with a wrong service token it is 401 or 403, if [strict service token authentication](https://developers.cloudflare.com/cloudflare-one/access-controls/service-credentials/service-tokens/#strict-service-token-authentication) is on, as it is for every new team. This is what Cloudflare's docs say, and lab shows whether it is so **[Not confirmed]**. None of these is our JSON, and an unknown path under `/v1` gets the same instead of our 404. So only an answer with `{"error": "unauthorized"}` shows that the Worker itself refuses. The release script checks that in lab, and then in live, before the applications are there, and doesn't follow redirects.
- **Its address** is one that only the owner can change, because whoever can move a name can pose as the server. That is `workers.dev`, turned on for lab and live on purpose, or a domain that no automation can edit. It isn't in this repo.
- **Only its own storage.** The Worker binds to its own two classes and its own bucket for each environment. CI checks that.
- **Every request is checked inside the Worker,** by [a phone's sign-in](#sign-in), or by [a person's sign-in and the operator key](#operator-access-and-restore). If there is ever a web page, it gets a Cloudflare Access application of its own, and the Worker checks that the sign-in was meant for it.

### Encryption with our own key

Built and tested with invented data. Nothing is deployed yet.

- **What it covers.** The Worker seals everything that a user's store keeps, older versions included, and each backup, before it is written: the body, kind, ID, schema, device and time of each record, and whether it was deleted. Someone who reaches the stored data without the key learns none of it. The file that the user exports is not encrypted.
- **How.** AES-256-GCM with a new random nonce each time (`seal.rs`). A sealed value is the name of its key (4 bytes), the nonce (12), the encrypted text and the tag (16). A record is found again by an HMAC-SHA-256 of its kind and ID.
- **Bound to its place.** A record opens only in its own store and row, and under its own version. A backup is sealed in parts of 256 KiB, and each opens only under the backup's own name, with its number and the count of all parts. So nothing can be passed off as something else, and no part can be changed, moved or left out.
- **A key for each store and each backup.** One secret is never used by itself. HKDF makes a key from it for each purpose: for the records of one store, for the hashes in one store, and for one backup. So no two people share a key or a table, and each person's data can be exported and deleted alone. It is a key for each store and not for each user, because a store always knows its own ID, also while a restore fills it or as a copy to look at, and switching stores then changes nothing. A backup needs only its name and the secret, so it opens without the store it came from, and without this Worker: `server/test/sealed.ts` does that in a few lines.
- **The secret** is `DATA_KEYS`, a [Worker secret](https://developers.cloudflare.com/workers/configuration/secrets/): 32 random bytes in hex, one for lab and another for live. The owner keeps a copy. It is never in the repo, on GitHub, in a log or on a device. The [release script](#releasing-the-server) makes it, and saves the copy in the owner's password manager before it sets the secret. It never makes a new one in place of one that is lost.
- **To replace a key,** put the new one before the old one, with a space between them. New writes use the first. A store notes a new key with the first record that it seals with it, so until then the old key alone is still enough. Once a day each store checks for a new one, and seals what it has with the new key, a part at a time. Backups stay as they are. So take the old key out only after 30 days, when no backup needs it any more. A store refuses to work without a key that it still needs.
- **Without the right key** the server fails: no plain text is ever written instead, no answer has only a part of the data, and the log gets only the place in our code. Deleting needs no key.
- **What stays readable in a store:** each record's version, its size, how many there are, for an older version the day it goes, the names of the keys, whether the store is ready or still being filled, and when its daily job runs. **In R2:** each backup's name, with the user's ID and the time, its size, the ID of the store and the number of records. Not a checksum of the content, because someone could compare that with a guess. **In `Directory`,** which holds no records: the IDs of users, stores and devices, the names and Client IDs of devices, when each was added and last used, times of backup, and counts and sizes. From all this someone could tell how much is logged and how often, but not what.
- **What it doesn't do.** The Worker has the key, so Cloudflare could still read the data, and so could anyone who can release a new version of this Worker. Someone who can write to the stored data can't change a record, but could remove one, or put a whole store or backup back as it was before.
- **If the key is lost,** the server's copy and all its backups are lost. The data is still on the phone and in the exported file. So the restore test also runs once from the owner's saved copy of the key.

### Privacy, backup and deletion

- **Upload less.** Send daily numbers, [one value a day](#a-value-for-each-day) of the other readings, workout summaries, the best times of runs, typed results, pain and feel check-ins, goals, plans and lift logs. No single sample is sent, such as raw heart rate, and no [GPS route](running.md#where-the-route-is-kept), which our app never keeps. Weight, food answers and the daily log [aren't sent yet](food-and-weight.md#privacy). [Video, and raw motion of anything but a lift](measuring.md#video-and-motion-data), are never uploaded or kept. [Raw motion of lifts](measuring.md#raw-motion-of-lifts) may be kept and, once the server is live, synced to the user's own server: only for the speed of the bar, and only if the user switched it on. No version sends it yet.
- **No iCloud.** Apps may not store personal health information there ([guideline 5.1.3](https://developer.apple.com/app-store/review/guidelines/)). Don't use CloudKit, and exclude our database from device backups. That is a cautious reading of the rule, and it makes our server the only automatic backup, beside a folder that [the user picks](#before-the-server-ships).
- **Encryption.** TLS in transit. Cloudflare [encrypts Durable Object data at rest](https://developers.cloudflare.com/durable-objects/reference/data-security/) with its own keys, and the Worker does so first [with ours](#encryption-with-our-own-key). Encrypting on the phone would keep Cloudflare from reading the data but would rule out a web view, and a lost key would mean lost data. Not planned.
- **On the device,** use file protection "until first unlock". The phone must be able to save sets while locked.
- **Backup.** The hourly alarm in `Directory` writes a full export to R2 once a night, after 08:00 UTC, sealed, as `<user ID>/<time>.sealed`. A backup is never overwritten. If the store changes while it is written, or R2 has other bytes than were sent (compared by their MD5), it is not kept. Copies older than 30 days are deleted, but only after a new one was saved, so if backups stop, the last ones stay. Don't let the bucket expire them by age, for the same reason. Don't use an R2 bucket lock, because it would also block the user's own delete. Cloudflare can also [restore an object](https://developers.cloudflare.com/durable-objects/api/sqlite-storage-api/) to any point in the last 30 days. Test a restore before StrongLifts is retired.
- **Export and delete** are in the app. Deleting clears all of the user's stores, with [older versions](#server), copies and devices at once, and the backups 30 days later. Deleting a single record leaves its last version on the server for 90 days, but [not a reading](#server) from Apple Health. If something fails, the devices are already shut out and the rest is tried again every hour. The answer says what is left. Whether Cloudflare's own restore history outlives a delete is **[Not confirmed]**.
- **How long backups stay after a delete** is `BACKUP_DAYS_AFTER_DELETE` in `server/wrangler.jsonc`, for each environment. Live has 30, which the owner decided, and the lab has 0. For those days the operator can [undo a delete](#operator-access-and-restore), but the backups of whoever deletes also stay that long. The app says so before the delete, in these words: "Your backups are kept for 30 more days, in case you change your mind. Then they are deleted too." After it, the app shows the date from the answer (`backups_delete_at`). Whatever was restored meanwhile and never switched to goes with them.

For a public App Store release, add a privacy policy, in-app account deletion, an explanation of how picks are made, a reminder to ask a doctor, and no ads or data sale. TestFlight for the owner alone doesn't need all of it, but nothing here blocks it.

#### Before the server ships

Releases 1 and 2 store things Health can't rebuild: pain issues, check-ins and visits, feel, answers, overrides, goals, accepted risks, settings and past picks. The database is not in device backups, so a lost phone would lose them.

From release 1, the phone app can **export everything to one JSON file and import it again**. It is the same format as `GET /v1/export` ([schemas/README.md](../schemas/README.md)), so the restore path is tested early. The app shows how old the last export is and reminds the user every two weeks. The user chooses where the file goes, and the app says that it contains health information.

**A copy every night** (`NightlyCopy` in `AppLogic`) saves that file without being asked, once the user has picked a folder for it, and never before:

- The system wakes the app some time after 3 AM, if it does at all. A night without a copy is made up when the app opens next.
- Each copy is a new file, under a name of its own until it was read back. Only then does it count. One that was cut off goes before the next one is saved, or when the user picks another folder or stops. If it can't be removed then, the app tries again with each copy.
- Then our own copies older than 14 days are removed, but never the last 7. Otherwise a long gap, or one night with a wrong clock, would take all the older ones at once. The phone remembers the name and a hash of each copy. A file that isn't the same any more, for example because the user saved one by hand over it, isn't ours any more and stays.
- A folder in iCloud Drive is refused, for the reason above, when it's picked and again before each copy, because a folder can be moved there. The system answers "in iCloud" with yes, or leaves the answer out. If asking fails, the folder is refused too. For some folders of other apps it may also say yes. Then the app says that "On My iPhone" and a server work.
- A folder that is gone or refused is said on the Settings page.
- Each copy is marked to stay out of device backups. A server may not keep that mark, and the copy counts without it.
- **Lifts don't wait.** With the first lift, logged or imported, and no copy outside this phone, Today says so at once: Health has no sets or weights. The watch holds some of them, but it never counts as a copy, because Apple says to erase it when the phone is lost. After a copy, the reminder comes every 14 days, or at once with 5 or more new lifts, and names lifts if new ones came in. A copy that was brought in from outside this phone counts for the lifts in it, with the day in its name. The file itself doesn't say when it was made, so under another name the day isn't known.
- One that is on this phone is lost with it, so it doesn't count for the reminder, and neither does one saved there by hand. The app knows such a folder by its path. A copy from a day that is still to come, saved while the clock was wrong, doesn't count either.
- Picking another folder and stopping work also while a copy waits for a server that doesn't answer. What was on its way doesn't count for the new folder, and nothing more is written to the old one.
- The file isn't encrypted. Whoever can open the folder can read it, and Settings says so.

An import is checked in full before anything is written, and then written at once. It merges by the rules above, so a setting that the user saved on a new phone first is newer than the one in the file, and stays. Of [a guessed week](#the-guessed-week) only the parts that they said do. A file is refused, and changes nothing, if the settings that would count after it are looser than [the rules](recommendation.md) allow.

#### Files for a spreadsheet

`Spreadsheet` in `AppLogic` makes four CSV files on the phone, also without signal: `workouts`, `lift-sets`, `nights` and `bests`. They are for the user to look at and add up. The app never reads them back.

- The first row has the names, with the unit in them, such as `distance_km`. Days are `2026-03-01`, and times are local with how far they are from UTC. Lines end with CR LF, and the file begins with the mark that makes Excel read it as UTF-8.
- Numbers have a point, and are as they are stored. What isn't known is empty, and never 0.
- `weight_kg` has every weight, exact also for pounds. `weight_lb` has only those that were entered in pounds.
- Text is in quotes. If it begins with `=`, `+`, `-` or `@`, also after spaces or invisible characters, an apostrophe comes first, so that it can't run as a formula.
- Each workout is there once: what Health and our own log both have is one row, also if ours is in two parts, and copies from other apps have none. A run that the user left out is there, marked `left_out`. `workout_id` in the other files is the `id` in this one.
- Notes and how the user felt that day are in them. Sore spots are not, because these files are made to be passed on. They are in the copy.
- `bests` are the rep bests of each lift, the longest hold at each weight and the longest run. The fastest times of a distance, which the app shows under [Progress](records.md), aren't in it yet.

### Cost

| Item | Cost |
|---|---|
| Durable Objects and Workers | From day to day one user is far below the [free limits](https://developers.cloudflare.com/durable-objects/platform/pricing/). [Years of readings](#a-value-for-each-day) aren't: the free plan ends at 100,000 rows written a day, and past that every object of the account refuses to save until midnight UTC. A new reading writes 2 rows, because the hash of its name has an index, and a changed or deleted one 3. So 8 years with 40 values a day, about 117,000 records, are 234,000 rows, more than two days of the whole limit. At 15,000 readings a day it is 30,000 rows, or 45,000 if all of them are changes, and takes 8 days. Two phones still fit. **A restore can't be spread out:** it writes 2 or 3 rows for each record at once, so from about 50,000 records on it needs the paid plan, $5 a month for the whole account |
| R2 | $0 under [10 GB a month](https://developers.cloudflare.com/r2/pricing/) |
| Apple Developer Program | $99 a year |
| GitHub Actions | $0 for a [public repo](https://docs.github.com/en/actions/reference/runners/github-hosted-runners) on standard runners |

Set a billing alert in Cloudflare anyway.

## Importing StrongLifts history

An import on the phone, as often as the user likes. They export in StrongLifts under [Settings > Export Data](https://support.stronglifts.com/article/131-export), save the CSV to Files, and pick it in our app: on an empty Lift tab, or in Settings. The file is read where it is, no copy is kept, and it never goes through the repo or CI. Test files are invented.

`StrongLiftsFile` in `AppLogic` reads the file, `LiftImportDraft` says what it would add, and `LiftImporting.swift` in `Store` saves it.

**Format.** StrongLifts does not publish the columns. An older export had one row per exercise with these, and 5.0 may differ **[S9]**:

`Date (yyyy/mm/dd)`, `Workout`, `Workout Name`, `Program Name`, `Body Weight (LB)`, `Exercise`, `Sets×Reps`, `Sets×Time`, `Top Set (Reps×LB)`, `e1RM (LB)`, `Reps`, `Volume (LB)`, `Workout Volume (LB)`, `Duration (hours)`, `Start Time (h:mm)`, `End Time (h:mm)`, `Notes`, then `Set 1 (Reps)`, `Set 1 (LB)`, `Set 1 (Time)` and so on.

**Parser rules**

- Accept comma, semicolon or tab, with or without a byte order mark. Find columns by name, and accept any number of set columns.
- Read the unit from the header, such as `(LB)`. `(KG)` is assumed for kilogram users **[Not confirmed]**. Stop if the unit is unclear, or not the same everywhere.
- The same exercise can appear twice in one workout. Include its position in the key.
- Count what it can't read, by reason, and list columns it doesn't know. Drop nothing silently. A date to come can't be right either.
- Refuse a row with more cells than the header: after a comma too many, such as one in a weight of `62,5`, every cell is in the wrong place. Refuse the whole file if text in quotes never ends, and say where it began.
- Don't guess. A set with fewer reps may have been the plan, so never import a miss.

[learnings.md](learnings.md#stronglifts-history) lists the pitfalls of the file itself.

**Mapping**

| From the file | To our data | If unclear |
|---|---|---|
| Exercise name | The user's exercise of that name, or one that the app knows, also by the names that other apps give it. Only case, punctuation, a plural and the order of the words may differ. What the user chooses is remembered for the next file | A new exercise of that name, the same on every phone. What it trains is read from its name, and counts as legs if the name doesn't say. If a set has no weight, it is one with the body, so that no set is lost. The same goes for an exercise that the app knows with a weight, and that never has one in the file. The user can pick another one or leave it out |
| "Assisted" in the name | The weight is help, whichever way the file writes it | |
| Vertical, broad and box jumps | Sets of reps, never with a weight to go up in. The file has no height or distance | |
| Workout name | The user's workout of that name | A past workout of its own. It changes no routine |
| Reps, weight or time per set | A `done` set with role `work`, planned as what was done | Counted in the preview |
| A set of 0 reps, or without a weight | Not imported | Counted in the preview |
| Heavier first set, then lighter equal sets, in most of the last 5 | The workout to go on with has a top set and lighter ones, and the user can say no | History stays `work` |
| Exercise row with no sets | Left out | Counted in the preview |
| Fewer sets than usual | Only the sets that were done | Not marked as `dropped`, since the file doesn't say why |
| Bodyweight exercise | Reps plus added weight, 0 if empty | The exercise it is matched with says whether it is one **[S9]** |
| Body weight, `e1RM`, volume | Not imported. Health has body weight, and we compute the rest | |
| Start and end time | Start and length | Without a start only the day is known, saved as noon, and nothing counts hours from it. Without an end, the duration. Without both, the length is unknown. A length over 600 minutes is no length, and a time that can't be read is counted in the preview |
| Notes | Workout or exercise note, depending on what 5.0 exports **[S9]** | Workout note |

**Preview before saving.** Show counts of new, already imported, changed and duplicate workouts, the date range, name mapping, and everything that couldn't be mapped. Nothing is written until the user confirms, and then it is one transaction. `LiftImportDraft` works all of it out once after each answer, not each time the screen is drawn. In a release build on a Mac, 840 lifts take 2.4 seconds to save, away from the screen.

**How it is saved.** As ordinary `lift_event`s, so history, bests and next weights have them without a second way to read lifts. The plan of each exercise carries the mark: source, key, a hash of the content, the batch, and the name in the file. It is in `core`, which holds any JSON, so no table, schema or server rule changed. Each exercise is `held`, so that no version of the app counts it as made or missed.

**Safe to run twice.** The key is source, date and workout number. The same content is skipped. Changed content is shown, and replaces the lift only if the user hasn't edited it in our app. IDs are worked out from the content, so the same file on two phones makes the same lifts. Nothing saved is ever changed: a new version is a new lift, and events that discard the old one.

StrongLifts can give a lift another number, and the user can change its day. So each lift in the file is compared with the ones that are here in this order, and each of those is only ever one of them:

1. The same key and content, or the same day and content: it is here.
2. The same day at an overlapping time, the same key, or the same number and sets on another day: it has changed. The last one counts only if the file has some other lift that is here, because after a fresh start in StrongLifts the numbers begin at 1 again.

Lifts from an earlier file that this one doesn't have stay, and the preview says how many there are.

**Undo** discards every lift of a batch and brings back what it had replaced, unless that was undone itself. A lift that was taken back and comes with a file again is a new lift of that import, so one undo always takes back all of the last one. Workouts stay, and so do the weights that the user went on with: those next to the workouts that the preview offered, and those that they typed. They are saved as set by the user.

**Duplicates with Apple Health.** StrongLifts already [saves each workout to Health](https://support.stronglifts.com/article/32-apple-health) as traditional strength training. `Writer.linkImports` ties the lift to that workout, whichever comes in first: by time if they share at least half of the shorter one, or if a lift without an end began during the workout or up to 5 minutes from it. The file has the time on the clock and no time zone. If most of its lifts are at the time of a workout once they are all moved by the same half hours, up to 14 hours, the file is from another time zone, and they are tied without a question. An hour more or less is right too, because summer time doesn't begin everywhere at once.

A lift that fits none by its time is the nearest free workout of its day, and nobody is asked. Two of a day are two only if both sides have two. If the one at the right time comes to Health later, it takes the place of the other one, which then counts by itself. The sets of a lift from a file count for the workout that it is, and "Did you train legs?" isn't asked about it any more. Imported history is never written to Health.

**After the import,** each exercise goes on with the heaviest weight of its latest imported session, or with the user's own if that is newer. Nothing before it moves a weight: an imported lift from before a lift or a weight of the user's own counts for the next weight only if it was already here by then, on whichever device the lift was logged. `Reader.importsThatMove` decides that each time a track is worked out. A lift in which the user skipped the exercise is no word on its weight. For a user without workouts, the preview offers those that the last 45 days of the file have. The weights are on the same screen, to confirm or change. For a user with workouts, it shows what the next lift is planned with, after the [cut for a gap](recommendation.md#next-weight), and says why. A weight that they leave alone stays the file's, and goes with an undo.

**During the changeover,** if both apps record a lift, our session is the one that counts, by the [duplicate rules](#duplicates-and-other-apps). An import leaves out a StrongLifts workout that overlaps one of ours, and says how many. If one of ours is on the same day at another time, the preview asks, with nothing chosen. It also asks if one of ours only fits because the clock in the file seems to be off: two lifts at the same distance in time look like that too, and a lift that is left out is lost. If the file has no time, "the same" is chosen when there is only one. Use one app per workout: only one can hold the watch session.

**Two cases that stay as they are:**

- The user corrects the day of a lift in StrongLifts, and Health keeps the workout on the old day. Then the load has both, until the workout is deleted in Health.
- Two phones replaced the same lift, each from its own file, and one of them takes its import back. Then neither version may be left. Adding the file again brings the lift back.

## Signing and distribution

| | Free account | Paid program |
|---|---|---|
| HealthKit | [Yes](https://developer.apple.com/help/account/reference/supported-capabilities-ios) | Yes |
| WorkoutKit, background delivery | Not listed **[Not confirmed]** | Yes |
| Sign in with Apple, push | No | Yes |
| App expires | [After 7 days](https://developer.apple.com/support/compare-memberships/) | TestFlight builds last [90 days](https://developer.apple.com/help/app-store-connect/test-a-beta-version/testflight-overview/) |
| TestFlight | No | Yes |

**Use the paid program from the start.** Reinstalling a watch app every week is not workable. Use TestFlight internal testing for the real app and the test app, and [direct installs](#without-testflight) for the test copy, or while TestFlight is out. Upload a new build at least every 90 days.

### Uploading to TestFlight

**From GitHub.** Run [`ios-release.yml`](../.github/workflows/ios-release.yml) from `main`, or push a tag such as `ios-v0.2`. It calls the [shared workflow](https://github.com/oldsj/workflows) on a GitHub Mac, which costs nothing for a public repo. The environment `testflight` holds five secrets: `ASC_KEY_ID`, `ASC_ISSUER_ID`, `ASC_KEY_P8`, `APPLE_TEAM_ID` and `IOS_BUNDLE_ID`, the full ID of the phone app. All five are secrets, so that GitHub hides them in the log, which anyone can read. It uploads the main app only.

**From the Mac,** as the fallback and for the test app: `make testflight APP=probe`, or `APP=app`, builds the app with its watch app in Release and uploads it. It refuses placeholder IDs, uncommitted changes and a commit that isn't on `main`. `make testflight-archive` does the same build and checks, and sends nothing. `make testflight-send` uploads that archive later.

- **No device or certificate is needed.** Archiving with automatic signing needs a development profile, which needs a registered device. So the archive only gets a local signature that holds the entitlements. The export signs again for the App Store, with a [certificate that Apple keeps](https://developer.apple.com/help/account/certificates/cloud-managed-certificates/), through an App Store Connect API key, or the account in Xcode if there is no key.
- **The build number** is the time in UTC, such as `202603011530`, so it always goes up and says when the 90 days end.
- **Builds are marked internal only,** so none can go to outside testers or the App Store.
- **Encryption:** the apps use only Apple's own, so `ITSAppUsesNonExemptEncryption` is `NO`. Check that again before adding a library that brings its own.
- **Privacy manifest:** the test app declares `UserDefaults`. The main app and its watch app have none, because their release builds use no API on the list (checked with `nm -u` on 2026-12-23), and GRDB brings its own. Add one as soon as a release build uses [an API on Apple's list](https://developer.apple.com/documentation/bundleresources/describing-use-of-required-reason-api).

#### Without TestFlight

`make device-build` builds the real app, signed for development. `make device-install` then puts it on the iPhone that is plugged in, and on its watch. Nothing is uploaded, and it needs [the key](#the-upload-key) for signing.

- **It goes over the app that is there** and keeps its data, because the ID and the team are the same. The command never removes an app. If it can't read which apps are on the phone, it stops.
- **A device that is new to the team** is registered at the install, because Xcode needs it connected for that. The app is signed again for it, and the command checks that Apple's profile names it.
- **First time:** pair the phone, then the watch, in Xcode's [Device Hub](https://developer.apple.com/documentation/xcode/managing-your-simulated-and-physical-devices-in-device-hub), and turn on [Developer Mode](https://developer.apple.com/documentation/xcode/enabling-developer-mode-on-a-device) on both. Its switch shows only after pairing has begun.
- **After that no cable is needed,** if the devices are on the same Wi-Fi as the Mac and IPv6 is on.
- **If the watch isn't ready,** the phone is done alone. Run it again for the watch.
- **It ends with the profile,** at most a year later. A TestFlight build goes over it in the same way.

**The test copy beside it:** `make device-build COPY=test` and `make device-install COPY=test`. It is an app of its own, "Try Training" with an orange icon that says TEST, on the phone and the watch. Nothing done in it reaches the real app.

- **Apple Health is left alone.** It never asks for access, reads invented data, and saves no workout. So the watch runs no workout session either: it can't end another app's workout, has no heart rate, and its screen goes off as in any other app. The next raise of the wrist may show the clock first.
- **Lifts are there at once,** from two invented workouts. Runs don't start, because the only other way is Apple's Workout app, and that saves to Health.
- **Filming works** as in the real app, with the real camera.

#### The upload key

With an App Store Connect API key, an upload needs no Xcode login, and is meant to work while the Mac is locked. Without one it uses Xcode's account, which needs an unlocked screen.

1. In App Store Connect, Users and Access, Integrations, make a **team key** with the **Admin** role. Lower roles can upload, but signing with the certificate that Apple keeps is an extra permission for them, and Apple describes no way to give it to a team key. The role of a key can't be changed later.
2. Put the file at `~/.appstoreconnect/private_keys/AuthKey_<key ID>.p8`, mode 600, in a folder with mode 700.
3. Put `ASC_KEY_ID=` and `ASC_ISSUER_ID=` in `~/.config/health-fitness/app-store-connect.env`, mode 600.

The key reaches every app in the account. It is kept in the password manager and in the GitHub environment `testflight`, and on the Mac only while the fallback needs it. Never in the repo or a log. If it leaks, revoke it on the same page and make a new one.

#### What Apple must know before the first upload

The upload never registers or changes an ID, so the owner does this first. `PREFIX` is the real bundle ID prefix.

1. At developer.apple.com, Certificates, Identifiers & Profiles, Identifiers: register four explicit App IDs, each with **HealthKit** ticked: `PREFIX.app.probe`, `PREFIX.app.probe.watchkitapp`, `PREFIX.app` and `PREFIX.app.watchkitapp`.
2. In App Store Connect, Apps, New App, platform iOS: one app for `PREFIX.app.probe` and one for `PREFIX.app`. The watch apps come inside them. Names must be unique in the whole App Store, and can change later.
3. In each app, TestFlight, Internal Testing: make a group with automatic distribution and add yourself.

### Versions

**The app requires iOS 27 and watchOS 27 or later.** This is decided. There are no code paths for older versions. These parts are new in 27, and we use them here:

| New in 27 | Where we use it |
|---|---|
| [Preferred workout zones](https://developer.apple.com/documentation/healthkit/accessing-workout-zone-data) | Warn when the person's Health zones differ from the engine's easy limit |
| Time in zone on finished workouts | Show it on a finished run. The engine still uses the raw heart rate, because zone settings change and older runs have none |
| [Earliest authorized date](https://developer.apple.com/documentation/healthkit/authorizing-access-to-health-data) | Tell "the user shared only 30 days" from "no training" |
| `transferCurrentComplicationUserInfo` works with WidgetKit complications (fixed in the [watchOS 27 notes](https://developer.apple.com/documentation/watchos-release-notes/watchos-27-release-notes)) | Update the complication when the phone changes today's pick, up to 50 times a day |

### Before Xcode is installed

The main development Mac has only Apple's Command Line Tools and XcodeGen 2.49.1.

| Works now (checked) | Needs Xcode |
|---|---|
| `swift build` and `swift test` for packages, using Swift Testing. `XCTest` is not available | iOS and watchOS SDKs, simulators, previews |
| GRDB on macOS | Signing, device installs, archives, TestFlight |
| Type-checking phone code, with UIKit, HealthKit, WorkoutKit and WatchConnectivity, against the Mac Catalyst half of the macOS SDK (`make apps`). Building a `WorkoutPlan` | Anything that shows a watch or phone screen |
| Type-checking watch code the same way, with a stub for WatchKit. It can't notice a call that only watchOS lacks | |
| The whole server, with tests | |

So the engine, planner, lift log, merging, next weights, import parser, database, server and `project.yml` can all be built first.

## Testing

| Layer | How | Runs on |
|---|---|---|
| Engine, planner, lift rules | Swift Testing plus JSON vectors in `vectors/`: input, expected output, reason. The worked examples in `recommendation.md` come first | Linux and macOS |
| Engine split | The last 3 days go through `derive`, or reach `decide` as new events, and give the same answer with baselines held fixed. Also with the snapshot encoded and decoded, and at 3, 4, 7 and 8 days old | Linux and macOS |
| Pain | The pain state tables in `recommendation.md`, for new and already-had issues, corrected check-ins, visits, and check-ins merged from two devices | Linux and macOS |
| Lift log | Apply the same events in random order and twice, and expect one result. Stop after every event, reload, and lose nothing | macOS |
| Weights | Pounds and kilograms, small steps, back-off rounding, no drift after many sessions | Linux and macOS |
| Import | Invented files: duplicate exercise, odd columns, missing sets, second run | Linux and macOS |
| Database | Migrations from every released version. Export, import, and compare | macOS |
| Server | Vitest sends requests to the built Worker, with Durable Objects and R2 running locally in [Wrangler's test harness](https://developers.cloudflare.com/workers/testing/). `test/world.js` wraps the Worker to stop its clock, fail or hold a call, and look into an object: auth, operator key, sync, a changed store, conflicts, delete, backup and restore | Linux |
| App builds | Unsigned simulator builds | macOS |
| Following a run: steps, pace, splits, the run log | The [invented runs](running.md#invented-runs-for-the-tests), and a log cut off after every line | macOS |
| Health, sessions, haptics, sync between devices | By hand | Real iPhone and watch |

The simulator is good for screens, navigation and invented Health samples. It can't show background delivery, haptics, real heart rate, Always On timing, mirroring or the Workout handoff. Keep tests light, with no UI tests until the design settles. The tests for lost sets, pain stops, sign-in and deletion always stay.

## Repo, config and renaming

```
apple/
  project.yml             XcodeGen source. The .xcodeproj is not committed
  Config/App.xcconfig     name, bundle ID prefix, app group (placeholders)
  Config/Local.xcconfig   not committed: team, real prefix, server URL
  App/  WatchApp/  Widgets/  Shared/
  Design/                 package: how the week, today's place and the icons look
  AppLogic/               package: what the apps do that isn't a screen. Reading Health, the week, sore spots.
                          `Invented` in it makes the test copy's data
  RunPlan/                package: our RunSpec, and its conversion to a WorkoutKit plan. For the fallback
  RunRecorder/            package, from step 44: following a run's steps, and recording it
  BarVideo/               package: reads a video and has the Rust core measure the bar. For the phone app's bar screens
  RustRules/              package: asks the Rust core about a week that somebody else made. For the phone app
  Probe/                  the test app of steps 5 and 18. The phone app shares its lift camera and level
packages/Core/            Engine, Planner, Lifting, Records. Foundation only
core/                     the same rules in Rust, one by one. So far the phone asks them only about a suggested week
  crates/rules/           so far what a sore spot allows today, the log, and the limits of a day and the ones after it
  crates/gate/            a last gate for runs, proved
  crates/bar/             the path and speed of a bar, from the frames of a video. For tools/bar and the phone
  crates/phone/           what Swift can call. crates/bindgen writes the Swift side of it
  crates/plan/            reads a pasted plan. No app uses it yet
packages/Measure/         from step 31: the math for jump video and bar speed. Foundation only
packages/Store/           GRDB database and queries
server/                   Worker and Durable Objects, in Rust, with tests in TypeScript
  crates/records/         which records it takes, and their exact text
  crates/tools/           what Claude can look up in them. Nothing calls it yet
  crates/worker/          requests, sign-in, stores and backups
schemas/  vectors/        shared by the Swift code, the Rust core and the server
docs/
```

**Renaming.** The display name, bundle ID prefix and app group come only from `App.xcconfig`, and the Worker name only from `wrangler.jsonc`. Code uses neutral names such as `Core`, `App` and `WatchApp`. Changing the bundle ID after installing creates a new app with an empty database, so choose the ID before real use. The display name can change at any time.

**Nothing personal in the repo.** Use `com.example.app` and `TEAMID` as placeholders. Real identifiers go in `Local.xcconfig`, `.dev.vars` or GitHub secrets. Health files, exports and screenshots of real data are never committed. Ignore `*.csv` outside the invented fixtures. The [personal-data check](plan.md#personal-data-check) runs before every push.

**CI,** on GitHub-hosted runners:

- `ubuntu-24.04`: Swift core tests (the image has Swift 6.4), the [Rust core](#the-rust-core) compared with them, the server built and tested, lint, secret scan.
- `xcode-27`: database tests, a drawn video measured through the Rust core, and unsigned builds. The [image](https://github.com/actions/runner-images/blob/main/images/macos/xcode-27-arm64-Readme.md) defaults to Xcode 27.1, so select 27.3.
- Pin actions by commit. Never use `pull_request_target`.
- CI holds no key for Cloudflare and puts nothing live. One job, on `main` only, sends a finished batch to the owner's release Worker, [which waits for the owner's yes](#releasing-the-server).
- TestFlight uploads run only from `main` or a release tag, in an environment that no other branch can use.

## Releases

[plan.md](plan.md) has the build steps. In short:

1. **Today's pick and runs on the wrist.** Health data, both engine steps, pain check-ins, feel, overrides, the handoff to Workout, then our own run recorder, the complication, and the file export. The week is the user's mix, without a race. On a lift day the app says "lift", the user logs it in StrongLifts, and it comes back through Health.
2. **Goals and the week plan.** Race goal, verdicts and offers, accepted risk, build-up and taper. Personal bests and progress for people without a goal.
3. **Lifting, with sync and backup.** Watch logger, next weights, history, a lift on the phone, StrongLifts import, and the server. A restore is tested before StrongLifts is dropped.
4. **Later.** Live Activity, web view, more users.

Goals come before lifting because a race date is a deadline and planning is mostly engine code, while the user already has a working lift log. The data model covers all of this from the start, so later releases add tables but don't reshape them.

## Decisions

| Decision | Alternatives | Why |
|---|---|---|
| Engine on phone and watch | On the server, or both | Works offline and with the phone locked |
| The rules in one [Rust core](#the-rust-core) (decided by the owner), Swift until each has moved | Swift for good, as at first. Everything at once | One version for phone, watch, server and Android. Moving rule by rule, each compared with the old one, means that no limit changes on the way |
| Engine in two steps, `derive` and `decide` | Whole engine on both devices | The watch lacks 60 days of history, and the phone may be locked in the morning |
| Pain as issues with their own check-ins | One pain note per day | Limits depend on the tissue, and states depend on each issue's history |
| Goals before lifting | Lifting first | A race date is a deadline, and StrongLifts works until ours is ready |
| Own session for runs (decided by the owner) | WorkoutKit and Apple's app | The plan's steps and limits are in the run, and nobody builds a workout by hand. It costs us the [tuning Apple has done](running.md#against-apples-workout-app) |
| Own session for lifts | WorkoutKit steps, separate app | Only this can log sets and suggest weights |
| Sets in our store | Health metadata | No Health type for them |
| Lift log as events | Last write wins on whole sessions | Two devices can log offline without losing a set |
| Progression as tracks | A next-weight field on each exercise | Same exercise shared or separate across A and B |
| Whole-number weights with their unit | Decimals in one unit | No rounding drift |
| GRDB | SwiftData, Core Data | Clear SQL and migrations, testable without Xcode |
| Server in Rust (decided by the owner) | TypeScript, as it was at first | The compiler catches more mistakes. It costs us our own JSON reader, and care with panics |
| Generic server records | Typed tables | Only the devices query the data |
| Watch syncs through the phone | Watch talks to the server | One uploader, no token on the watch |
| A service token of Cloudflare Access for each phone | Pairing codes and device tokens of our own, as at first. Sign in with Apple | No sign-in code of our own, which is the owner's rule. It costs a few steps at Cloudflare for each phone |
| Operator routes need a sign-in with Cloudflare Access and a key (decided by the owner) | The key alone, as at first. Access alone | A stolen key opens nothing, and neither does a mistake in Access |
| First release by hand, later ones by a yes from the owner for each finished batch (decided by the owner) | A deploy job on GitHub with a key | No pull request can reach a release, and GitHub holds no key |
| Records and backups encrypted by the Worker | Only Cloudflare's own encryption | Stored data is useless without our key |
| Restore into a new store, then switch | Restore over the old one | A bad restore can't destroy good data |
| iOS 27 and watchOS 27 or later (decided by the owner) | None open | New Health features and no old-version branches |

## Risks

| Risk | What limits it |
|---|---|
| Phone lost before the server ships | File export from release 1, with a reminder |
| Phone and watch give different picks | Same code, day rows, an evening `derive`, split tests |
| The snapshot goes stale | Confidence drops after 3 days, easy only after 7 |
| Watch learns of a `stop` before the phone | The watch app offers no run |
| Lost sets | Save first, event log, crash tests, two delivery paths, server backup |
| Logger slower than StrongLifts | The speed table is an acceptance test on a real watch, before StrongLifts is dropped |
| A run is lost, or its distance is wrong | A log on disk, crash recovery, [S10](running.md#the-test-on-a-real-watch), and the Workout app as the fallback |
| Last night's data not ready in the morning | The pick is made with what exists, says what is missing, and updates until started |
| Export format changed in 5.0 | Columns found by name, preview before saving |
| Watch keeps too little Health data | Baselines come from the phone |
| Personal data in a public repo | Placeholders, ignored files, secret scan, invented fixtures |

## Real-device tests

S1 to S4 run early in release 1, on a small test app. The engine and storage are built at the same time, because no answer changes the rules. What each answer holds up:

- **S1:** the first wrist version, and later only the fallback.
- **S2:** nothing. If it fails, those runs are matched by type and day. Runs from our recorder know their pick.
- **S3:** only how the day's data is sent. Listing runs ahead isn't planned anymore.
- **S4:** reading last night on the watch, and so the recovery score.
- **S5 to S9:** the lift logger and the import, in release 3.
- **S10:** relying on our own run recorder, in step 44.

[plan.md](plan.md#if-tests-s1-to-s4-fail) says what happens if one fails.

| | Question |
|---|---|
| S1 | Does `openInWorkoutApp()` start the run or show a start screen? How many taps in total? |
| S2 | Does the finished workout's `workoutPlan` carry our ID? How do interval steps appear in the workout? |
| S3 | On 27.3, do scheduled runs reach the watch, and do removals? Can the watch schedule them itself? At what size does the application context fail? |
| S4 | When the user wakes, are last night's heartbeat series, heart rate and sleep on the watch with the phone still locked? How far back does its data go? |
| S5 | Does the rest haptic play on time with the wrist down for a full hour? In Low Power Mode? |
| S6 | Do Double Tap and the Action button log a set with the wrist down, or only when the screen is active? |
| S7 | One lift on both: how long a set takes to the other device, with the phone locked and the wrist down, and after walking away and back |
| S8 | Force-quit and crash during a lift: does the session recover, and is every set there? |
| S9 | StrongLifts 5.0 export: columns, units, skipped exercises, added weight, more than five sets, and what its Health workouts contain |
| S10 | Our own run recorder: distance against Apple's app, cues with the wrist down, a crash, one copy in Health with its route, battery ([how](running.md#the-test-on-a-real-watch)) |
| S11 | "Start on your watch" on the phone, with the watch app closed, in the background and open, and with the watch locked, off the wrist and out of reach: does the app come to the front, how soon, and what does the phone say? Nothing may be recorded before the tap on the watch |

[watch-test.md](watch-test.md) is the owner's guide to S1 to S4.

Also check early: how reliable background delivery is, and whether iOS 27 statistics queries miss data.

## Setup only the owner can do

1. Join or confirm the paid [Apple Developer Program](https://developer.apple.com/programs/).
2. Install [Xcode 27.3](https://developer.apple.com/documentation/xcode-release-notes/xcode-27_3-release-notes) from the Mac App Store. It needs an Apple silicon Mac on macOS 26.6 or later. Open it once, accept the license, and add the iOS and watchOS platforms.
3. Sign in to Xcode with the developer account and put the team ID in `Local.xcconfig`.
4. Update the iPhone and watch to 27.3. Developer Mode is only for [installs from the Mac](#without-testflight).
5. Choose the bundle ID prefix before real use. The app's name can wait.
6. Register the IDs and create both apps in App Store Connect ([list](#what-apple-must-know-before-the-first-upload)).
7. Set up Cloudflare for [releases](#releasing-the-server), by [the runbook](../server/live/README.md). Its script makes [the two applications of Access](#releasing-the-server) for lab and live, the [operator keys](#operator-access-and-restore), the [data keys](#encryption-with-our-own-key), and a [service token for each phone](#sign-in).
8. At first launch, allow Health access to **all** recorded data, not only the past 30 days.
9. Export the StrongLifts CSV and keep it on the phone.
