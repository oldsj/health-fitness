# Recording runs

Our watch app records runs itself, with the steps from the plan, and saves them to Apple Health. Nobody builds or manages a workout by hand. The steps are 44 to 48 in [plan.md](plan.md#recording-runs-steps-44-to-48), and the screens are in [ui.md](ui.md#during-a-run). Checked on December 23, 2026 against Apple's documentation and the watchOS 27.3 headers. Every run here is invented.

Start records with our own app. Apple's Workout app is only the fallback, for someone who doesn't let the app save to Health.

## Against Apple's Workout app

**Worse, or missing at first**

| Apple's app | Ours |
| --- | --- |
| Pace and distance tuned over years | The same distance from Health, with our own smoothing. [S10](#the-test-on-a-real-watch) compares them. One developer [reports](https://developer.apple.com/forums/thread/836159) less distance in their own app **[Not confirmed]** |
| Knows a running track and the lane, races an earlier run on the same route ([guide](https://support.apple.com/guide/watch/start-an-outdoor-run-workout-apdf2260a232/watchos)), and has [Workout Buddy](https://support.apple.com/guide/watch/use-workout-buddy-apd65c7938e6/watchos) | No. Apple offers none of these to other apps |
| Fewer GPS and heart rate readings to save battery on very long runs | No. That setting is for [the Workout app](https://support.apple.com/en-us/108320) |
| Up to 10 hours of outdoor running on a Series 12, 7 on an SE 3 and 18 on an Ultra 4 ([Apple](https://www.apple.com/watch/battery/)) | Unknown until S10. The aim is at most 15% an hour |
| Estimates how hard a run was | Perhaps not for ours ([thread](https://developer.apple.com/forums/thread/764884)) **[Not confirmed]**, so we ask with one tap |

**Better**

- The plan's steps, limits and reasons are in the run. Nothing to build, list or clean up.
- Today's distance limit holds during the run, and "Something feels wrong" is two taps away.
- Skip a repeat or add one, inside the limits.
- Afterwards the app knows which run it was and how each part went, and asks about a sore spot at once.

**The same:** heart rate, energy, distance, and outdoors [running speed](https://developer.apple.com/documentation/healthkit/hkquantitytypeidentifier/runningspeed) and [power](https://developer.apple.com/documentation/healthkit/hkquantitytypeidentifier/runningpower) are recorded by the system. The run is in the Fitness app with its route.

## The parts

One package, `apple/RunRecorder`, with two targets:

| Target | Holds | Tested |
| --- | --- | --- |
| `RunFollowing` | `RunScript`, `RunFollower`, `PaceWindow`, `Splits`, `RunLog`. Swift, Foundation and `Core` only | On the Mac: `make run-recorder`, part of `make check-mac` |
| `RunRecorder` | `Recorder`: the session, the builder, location and haptics. Watch only (`#if os(watchOS)`) | On the watch, by hand |

| Type | What it does |
| --- | --- |
| `RunScript` | Made from the pick's `Workout`, its ID and the user's unit. Holds the parts in order, with repeats written out, and today's most km. Never changes during a run |
| `RunFollower` | `take(event) -> [Cue]`. Events: a reading (active seconds, km and when they were measured, heart rate), pause, resume, next, skip, one more, feels wrong, end. `now` is all that a screen shows. It reads no clock |
| `PaceWindow` | [Pace that doesn't jump about](#pace-and-splits) |
| `Splits` | Each whole mile or km in active time, and the last piece with its length |
| `RunState` | Everything that has to survive a crash. Only a line of the log changes it, so the state after a line is always the state that the run had there |
| `RunLog` | A file on the watch that a run can be rebuilt from. `RunRecord` is the finished run, for our database |
| `Recorder` | `start`, `pause`, `resume`, `next`, `skip`, `oneMore`, `somethingFeelsWrong`, `end`, `keep`, `drop`, `recover`. It feeds the follower once a second and plays its cues. A screen shows its `phase` and `now` |
| `WorkoutSession` | Starting, recovering and ending a session. It knows nothing about runs, so the lift logger uses it too |

In `apple/WatchApp` it is behind `RunStarter`, as `RecorderStarter`. `WorkoutAppStarter` is the fallback. Today's most km is `RunDetails.mostKm` in the pick. It is optional, so older picks still open. A pick from before there were roles says only `easy`, so `RunScript` takes the first and the last of those, on their own, as the warm-up and the cool-down.

## From Start to saved

**Setup.** The watch target needs:

- `WKBackgroundModes`: `workout-processing`. `UIBackgroundModes`: `audio` for haptics ([guide](https://developer.apple.com/documentation/healthkit/running-workout-sessions)) and `location`.
- `NSLocationWhenInUseUsageDescription`. The Health text in `project.yml` that says "It saves nothing there" has to change.
- Health, write: workouts, workout route, effort score, and distance, which we write only for [a run rebuilt from its log](#surviving-a-crash). Read: also workout route ([page](https://developer.apple.com/documentation/healthkit/creating-a-workout-route)). Asked at the first Start, with one screen before it that says why. Ask to read every type that we write: when a type is asked for only to write it, Health forgets that it may be read (seen in the simulator with the effort score), and the app asks again and again.
- If location is refused, the run is recorded without a route. If Health is refused, Start hands the run to the Workout app.

**Start**

1. Check the pick again, as step 7 does, and save `pick_start`.
2. `HKWorkoutSession` with `.running` and `.outdoor` or `.indoor`, its `associatedWorkoutBuilder()`, and an `HKLiveWorkoutDataSource`.
3. `prepare()` and three seconds. An app that is closed in them leaves nothing behind.
4. Write the first line of the run log, with the time of the start. Then `startActivity(with:)` and `beginCollection(at:)` with the same time, and `addMetadata`: `HKMetadataKeySyncIdentifier` and `HKMetadataKeyExternalUUID` are the run's ID, `HKMetadataKeySyncVersion` is always 1, `HKMetadataKeyTimeZone` is the zone at the start, also when the run is saved later, and `PickID` is the pick's. With it now, a session whose log is lost still says which run it is.
5. Outdoors, and only if Health may get a route: a `CLBackgroundActivitySession`, and `CLLocationUpdate.liveUpdates(.fitness)` ([page](https://developer.apple.com/documentation/corelocation/handling-location-updates-in-the-background)). Leave out points that are more than 50 m off, and give the rest to `builder.seriesBuilder(for: .workoutRoute())`. A point is never written anywhere else.

**During.** Active seconds come from our own log: the time since the start without the logged pauses. That goes for "now" and for when a distance or a heart rate was measured. [`builder.elapsedTime(at:)`](https://developer.apple.com/documentation/healthkit/hkworkoutbuilder/elapsedtime(at:)) leaves out only the pauses that the builder knows, and [Auto-Pause](#pauses-rain-and-the-always-on-screen) isn't one of them. Distance and heart rate come from `builder.statistics(for:)`. We never add up distance from GPS points, so the watch, Health and [records](records.md) all have one number.

**End**

1. Write the `ended` line. `stopActivity(with:)`, and wait for `.stopped`.
2. Save the `run_session` record.
3. After a crash or a failed try, look in Health for the run's ID. If [all of the run](#surviving-a-crash) is there, go on with 6. The first try doesn't look, because Health can't have the run yet, and can't be asked while the watch is locked.
4. `addWorkoutEvents`: the pauses in our log that the builder lacks, and one `.segment` for each part (step 45). In the simulator the builder lacked a pause that the run ended in, and Health counted it as running. Then `endCollection(at:)`. The builder takes nothing after it.
5. `finishWorkout()`. It finishes the route too. The header says never to call `finishRoute` with a workout builder, though the web page still shows it. No workout *and* no error means it was saved while the watch was locked, so don't save again.
6. `session.end()`. Delete the log once the record and the workout are both saved.

If 3 to 5 fail, the session stays, because it still has the route and the heart rate. The same builder tries three times, and three times more after the last screen, or at once if an emergency hides that screen. Only then the session ends without a workout, and Health gets [a copy from the log](#surviving-a-crash). While the watch is locked the session stays, because a copy couldn't be saved either.

A run of less than a minute asks "Keep it?", unless something felt wrong. The answer goes in the log, so a crash doesn't ask again. An emergency hides the question, also one about a lost run, so then the run is kept without asking.

## What is saved when

| Moment | Run log, on the watch | Our database | Apple Health |
| --- | --- | --- | --- |
| Start | The script, today's limit, the time | `pick_start` | Collection begins |
| Every 10 seconds | Active seconds, km, heart rate | | The system adds its samples, and we add route points |
| A part ends, pause, a tap | A line with the exact seconds and km, on disk **before** the haptic | | |
| End | `ended` and why | `run_session` with its parts and splits, and on the list to the phone | Workout, route, parts |
| Afterwards | Deleted | Check-in, new pick | Effort, if given |

- **The log** is `Runs/<run ID>.jsonl` in `DataFolder`: one JSON object a line, only ever added to. It has the folder's file protection and stays out of backups. Four hours are about 200 KB. It holds no position.
- **`run_session`** is a new kind, with its table, schema and merge rule, in the next free migration:

```sql
run_session    (pick_id, started_at, ended_at, day, tz, indoor, active_s, km, most_km,
                ended_as, parts_json, splits_json)      -- id: the run's ID, the same as in Health
               -- ended_as: done | early | felt_wrong | lost
               -- parts_json: [{role, repeat, of, seconds, km, avg_hr, target, result}]
               -- role: warm_up | run | hard | quick | recovery | walk | cool_down
               -- target: {by: feel} | {by: heart_rate, at_most} | {by: pace, fastest, slowest}
               -- result: done | short | skipped | added
               -- splits_json: [{km, seconds, avg_hr}]
```

- What nobody measured is left out: the distance on a treadmill, a heart rate, the pick of a run that went on without its plan. Seconds leave out the pauses, and a pace is in seconds a km.
- The watch writes it, and the phone passes it on to the server. The later edit wins.
- `workout` keeps coming from Health and doesn't change. The two are joined by time and `pick_id`.

## Surviving a crash

| What happens | What the app does |
| --- | --- |
| **It crashes or is closed** | The system opens it again and calls `handleActiveWorkoutRecovery()`. `recoverActiveWorkoutSession()` gives back the session and builder. Set the delegates, data source and location again, and rebuild the follower from the log. Pauses that the log missed come from the builder's events. The screen says "Carried on" for a moment. A session that was already stopped is saved, not followed. Health gives the session only to the first one who asks, so a lift's session that the runs find waits for the lifts, and the other way round |
| **It can't find out** whether there is a session | An error isn't "no". Nothing is asked and no copy is saved, or Health could have the run twice. Try again after 30 seconds, then later and later, and at the next launch. From the fourth look on, the run goes to our database and a lost one is asked about, still without a copy in Health. The question stays on the screen during the next looks |
| **The session is gone too,** after an empty battery or a restart | The next launch finds a log without `ended`: "Your run stopped at 2.1 mi. Keep it?" It is saved with `HKWorkoutBuilder` from the log: start, end, distance. No route. Right before that, also for "Drop it", look for the session once more. The distance has a sync identifier of its own, `<run ID>.distance`. If saving fails, delete it, because discarding a workout leaves its samples in Health |
| **The watch shuts down in a run** | Health saves the open recording by itself, up to that moment and with our metadata. Compare its end with the last line of the log. If it reaches that (30 seconds less is fine), it stays, because it has the route and the heart rate. If not, first save the whole run with a higher sync version, then delete the short one if it is still there. "Drop it" deletes what Health has of the run, with its route: only from our app, and only with this ID. The answer is in the log, which stays until that has worked |
| **Saving to Health fails** | The record and the log stay. Try again after the last screen and at the next launch, but first look in Health for the run's ID: a run that is there has its route and heart rate, and one from the log doesn't. The [sync identifier](https://developer.apple.com/documentation/healthkit/hkmetadatakeysyncidentifier) alone isn't enough, because only a *higher* version replaces a workout. A recording has version 1 from its start, and a copy from the log at least 2, because Health may save the recording later by itself |
| **The last line is cut off** | Skip it. Everything before it counts |
| **The log can't be opened,** for example before the first unlock | Leave it and try again later |
| **The log can't be understood,** for example because a newer version wrote it | Rename it to `.unread` and tell the user. A later version tries it again. No log is deleted before its run is saved. If the run went on without it, Health may have all of the run: then the file goes, after its record is saved if our database has none. While Health can't be asked, it is left out, because "Drop it" would delete the whole workout |
| **The run goes on without its log** | Go on recording as a plain run, with the ID from the workout's metadata, the distance from the builder and today's limit |
| **Another app starts a workout** | Ours ends ([`errorAnotherWorkoutSessionStarted`](https://developer.apple.com/documentation/healthkit/hkworkoutsession)). Save what there is and say so |

Rebuilding uses the lines for finished parts as they are, and never works out again where a part ended. The time and distance since the last line come from the builder.

## Following the steps

- **A part ends** by time, by distance, or by a tap. By itself is the normal way.
- **Time doesn't drift.** What a reading runs over goes to the next part.
- **Between two readings** distance goes on at the pace just measured, for at most 5 seconds.
- **After a gap** over several parts there is one cue, for the part it is now.
- **No distance for 30 seconds** in a part that ends by distance: "Tap when you're there."
- **A heart rate older than 20 seconds** shows as "–", and cues nothing.
- **On a treadmill** parts by distance become parts by time, at the user's own pace.
- **Skip** ends the part. In a hard part, its recovery comes next.
- **One more** adds a recovery and a repeat, twice at most, from the last repeat until a minute into the cool-down. It is only there if the whole run with the cool-down still fits today's limit, at the paces of this run. Without a known limit it isn't there. In the cool-down, what was run of it counts as the recovery, and the whole cool-down comes afterwards.
- **Ending early** is asked about once, and counts as what it was.

### Cues

Short, because [heart rate isn't measured while a haptic plays](https://developer.apple.com/documentation/watchkit/wkinterfacedevice/play(_:)), and that call works in the background only during a workout.

| Cue | Feels like | When |
| --- | --- | --- |
| Get ready | One tick (`click`) | 5 seconds before a hard part |
| Go | Rising (`directionUp`) | A hard or quick part starts, or running after a walking break |
| Ease off | Falling (`directionDown`) | A hard part is over, or a walking break starts. On an easy run: over the heart rate limit for 30 seconds, at most every 2 minutes |
| That's the run | Long (`success`) | The planned end |
| Today's limit | Long (`notification`) | Once, at the most km for today. Not if the planned end was within 0.1 km of it |

No other buzz. The screen shows a pace that is off, but the watch doesn't nag. An optional voice comes in step 48.

### Limits during the run

- **The limit never stops the recording.** What was run has to count, or tomorrow's rules would be too generous.
- **It does end the steps.** Someone who runs faster than planned can reach it before the last repeat. Nothing asks for more after it.
- **Something feels wrong** is on the controls page, one swipe away. An emergency sign saves the report, ends the run and shows the stop screen. One that is reported on the phone ends it too, also right after a crash, and in the countdown no run begins. A sore spot ends the steps: "Stop running. Walk back only if that doesn't make it worse. If it does, get a ride." Then End the run or Keep recording, which also ends a pause. Something feels wrong stays there on the way back.
- **No cue after that.** Nothing asks for a faster part once something feels wrong, also not if a part ended in that very moment.
- **A stop that arrives from the phone** during a run shows at once and ends the steps, also when it came while the app was gone after a crash. If it comes in the countdown, or while the watch asks for access, no run begins, and today says that it has changed.

### A run without a plan

Before there is a pick ([what opens when](recommendation.md#what-opens-when)) the watch records a run all the same. It is a `RunScript` with no parts, only `most_km` and, on a day for easy running only, the heart rate limit. A race on its day has its parts, as with a pick.

**"Just run" under [Change today](recommendation.md#override)** is the same kind of run on a day with a pick, also after today's workout. The user chose it, so it has no heart rate limit. The most km is what is [left for today](recommendation.md#override), and none when [no run is better today](recommendation.md#override).

- **At Start** the same things are asked again as with a pick: an emergency, being ill, a stop, a new sore spot, and that the most km is still what the screen said. For a workout that the user chose, the line against it too: with a new one, in the countdown as well, no run begins, and today says that it has changed. Without a pick it is one run a day.
- **During it** the screen says "Run", with the distance and how far it is to today's limit. The limit is cued once. With a heart rate limit it says "Easy" and shows the heart rate, and "Ease off" comes as with a [plan](#cues). There are no steps, no Skip and no One more.
- **Afterwards** it is a `run_session` without a `pick_id`, joined to its workout in Health by time. Its kind stays unknown, like that of any run that no plan names. The plan of the day doesn't name it either, whatever its length.
- If this app may not save to Health, the screen says to start a run in Workout. There is no plan to hand over.

### Pace and splits

- **Now:** distance over the last 20 seconds. It needs 12 seconds and 25 m, else "–".
- **In a hard part:** the average of that part, from its 15th second.
- Leave out a reading that goes backward or is faster than 8 m/s.
- Shown to the nearest 5 seconds, and changed at most every 3.
- A split is measured on a straight line between the two readings around it.

All of these numbers are judgment. S10 checks them.

## Trying it in the simulator

`Recorder.replay(script, timesFaster: 20)` plays a whole run with an invented runner who does what the plan says: countdown, parts, cues, log and record. All buttons work. It asks for no access and writes nothing to Health, and it is only there in a debug build for the simulator. The test app has it under S10, and `-timesFaster 5` at launch slows it down.

`Recorder.start` works in the simulator too. The system makes up a heart rate and a distance, so starting, a crash and saving can be tried with the real session. In a debug build for the simulator:

- `-crashAt <place>` at launch crashes the app there: `started` (before the builder has begun), `stopped`, `finishing`, `finished` (saved, and the session not ended).
- `-failAt <place> -failTimes 2` makes that step fail twice. Also `recovering` (looking for the session) and `rebuilding` (a copy from the log).
- "Stand still or move" on the S10 page does what Auto-Pause does.
- The recorder tells the console what it finds after a crash: `log show --predicate 'category == "Recorder"'`.

## Pauses, rain and the Always On screen

- **Pause** is on the controls page. Pressing both buttons sends the app a [request](https://developer.apple.com/documentation/healthkit/hkworkouteventtype/pauseorresumerequest) that it has to act on. If Auto-Pause is on in the watch's settings, the session [reports it](https://developer.apple.com/documentation/healthkit/hkworkouteventtype/motionpaused) and we follow. It pauses neither itself nor its builder, so we add a `.pause` and a `.resume` to the builder, unless the session is paused too. Without them Health would count the time as running **[S10]**.
- **Rain:** Water Lock from the Control Center, as with any app. Steps go on by themselves and can be felt.
- **Wrist down:** the app [stays on screen](https://developer.apple.com/documentation/watchos-apps/designing-your-app-for-the-always-on-state) with fewer updates. The same numbers in the same places, dimmer, without filled areas.
- **No phone needed.** The pick, the steps, GPS and the log are on the watch.

## Kinds of runs

What the plan must be able to make, so that nobody misses a workout built by hand.

| Kind | Example | Steered by | Effort | In `Core` today |
| --- | --- | --- | --- | --- |
| Easy, long | 5 km | Heart rate limit, or talking | 3, 4 | Yes |
| Run-walk | Run 1 min, walk 2 min, 7 times | Time | 3 | Yes |
| Quick and relaxed | 6 × 30 s, 90 s easy | Feel | 6 | Yes |
| Short repeats | 6 × 2 min, 2 min easy | 5K pace | 8 | Yes |
| **Fast finish** on a long run | 6 × 20 s quick with 60 s easy, then 5 min easy | Feel | 4 | Yes |
| Steady | 15 min, then 20 | Feel | 6 | Yes |
| Threshold | 3 × 8 min, 2 min easy, then 3 × 10 and 3 × 12 | One-hour pace | 7 | Yes |
| Long repeats | 5 × 4 min, 2 min easy | 5K pace | 8 | Yes |
| Pyramid | 1, 2, 3, 2, 1 min, the same time easy | Feel, then 5K pace | 8 | Yes |
| Race pace | 3 × 2 km for a 10K, 2 × 20 min for a marathon, or the last quarter of a long run before a half or a marathon | Race pace | 7 | Yes |
| Time trial, race | 5 km | [Pacer](#pacers) | 9 | Step 48 |

**In `Core`:** each `RunDetails.Step` has a `role` (warm-up, recovery, cool-down, quick), a `target` (feel, heart rate, or a range of pace) and a length by distance, by time or until a `tap`. `QualitySession` is a list of sets, so it can hold a pyramid or repeats by distance. Saved picks and snapshots without these still open.

The phone gives `derive` two lists: `History.hardRuns`, made with `HardRun` from each `run_session` and its pick, and `History.results`, for the paces. Without them it goes by feel, and quick and relaxed comes up each time.

**Fast finish** is part of the long run's distance, not on top of it. It is on once quality runs are [due](recommendation.md#starting-something-new), at most once a week, and never on a day whose limits rule out a quality run. It is left out if it would be more than half of the run, with walking breaks, on a bone that is healing, or while a race is on that the user just wants to finish. One setting turns it off (`fast_finish`). With a target time, some long runs before a half or a marathon [end at race pace](recommendation.md#building-up) in its place, but only once there is a result to take the pace from.

### Which hard session

Without a race, the allowed one that was done longest ago. For a race, [its table](recommendation.md#building-up) goes first. Everything that limits a quality run today stays: when one is due, spacing, 40% of the week, and the distance limit. One that has no room is made shorter: steady to 15 minutes, threshold to 3 × 8, the others to 3 repeats. If that is still too much, the next one takes its turn. Before a race with a target time that is 6 × 2 min. Quick and relaxed comes last, and in a small week its 3 repeats may be more than the 40%. It is the only one on a bone that is healing, and by hand on a day that rules a quality run out or before one is due, in the weeks before a race too. The distance is worked out with the pace below, also while the session goes by feel and shows none.

One that was never done goes first, in the order of the table. A quality run whose kind nobody knows counts for the table, but not as one of the kinds. The same goes for one that ended in the warm-up, so its kind keeps its turn.

| Quality runs in the last 42 days | Allowed |
| --- | --- |
| 0 or 1 | Quick and relaxed |
| 2 or 3 | Also steady, short repeats, pyramid |
| 4 or more | All |

### Another kind today

Change today, Something else lists up to three other hard sessions that fit today, and an easy run. One tap, on the phone or the watch. It has the same limits and the same steps, and nothing to set up. `Choice` in `Core` still has to learn which kind.

## Paces from your own runs

| For | Pace |
| --- | --- |
| Easy, long, run-walk, recoveries | None. The heart rate limit, or talking |
| Short and long repeats | Predicted 5K pace |
| Threshold | The pace you could hold for one hour |
| Race pace | The goal, or what your best result says you can hold over that distance today if that is slower |

- **From what:** the best result of the last 84 days between a mile and 16 km. A race, a typed time, or the best stretch inside a run. Predicted [as for a race](recommendation.md#keeping-the-plan-current). A result faster than 2:10 a km is a mistake and isn't used. The best stretch of an easy run is slower than what you can do, so this errs on the careful side.
- **As a range:** from that pace to 4% slower. It shows as "10:05 to 10:25".
- **By feel first:** the first two sessions of each kind show no target, only "Hard, 8 of 10. A few words at a time". So does any session without a result, on a treadmill, or in the first two weeks after a break or a sore spot. The pick doesn't know about the treadmill, so there the recorder drops the pace.
- **Faster in small steps:** 1% after two sessions in a row with every repeat in the range or faster, and an effort no higher than planned, at most once a week. A session that nobody rated doesn't count as one. **Slower at once:** 2% after a session cut short, or 2 points harder than planned, also one by feel. Such a session doesn't make the next threshold or steady one longer. All paces come from one result, so they move together, and a new best result starts again.
- **Feel wins.** The range is a guide on a hot or hilly day, and the app says so.

*Example.* The best 5K is 30:00. Repeats get 6:00 to 6:15 a km. One hour would be 9.6 km, so threshold gets 6:15 to 6:30.

### Pacers

For a time trial or a race: the target, how far ahead or behind, and the pace for the rest. Even pace. GPS usually measures a course a little long, so a tap at a mile marker sets the distance to the sign's.

## After the run

1. The piece snaps into the week, with distance, time, and how the parts went in one line.
2. "Left knee, at its worst on the run?" if a sore spot is open.
3. After a hard run: "How hard was it?" Easy, Fairly hard, Hard, All I had. Saved as 3, 6, 8 or 10 with [`relateWorkoutEffortSample`](https://developer.apple.com/documentation/healthkit/hkhealthstore/relateworkouteffortsample(_:with:activity:completion:)).

**Counted once.** In a group of [copies](architecture.md#duplicates-and-other-apps), one with our own bundle ID comes first, then Apple's app, then others. A run that a second watch or the phone recorded too is still one run. `HealthKitSource` reads `PickID` from the metadata as `planID`, and falls back to `workoutPlan`.

**It counts from the end on,** also on a device whose Health doesn't have the workout yet. Until then its `run_session` stands in. The two are the same run if they overlap by at least half of the shorter one. The run keeps one ID for the day that the phone sends and for the watch's own count, so it is never added twice. If Health has the workout without a distance, ours counts. Leaving the workout out, or deleting it in Health on the phone, takes the run out too. Only our own copy does that: deleting another app's copy says nothing about ours. And if ours is deleted while another app's copy stays, that one counts from then on, without the hard parts that only our record has. A workout that ended more than 30 seconds before the run did takes nothing with it: it is the short copy from [a watch that shut down](#surviving-a-crash), and the phone can hear that it went before the whole one arrives. The watch's Health keeps about a week and clears the rest by itself, so a workout that goes there never takes our `run_session` with it.

## Where the route is kept

**Only in Apple Health.** It shows where someone lives. Our app hands each point to Health and keeps none: not in its database, the log, the snapshot, sync, a backup, the export or a log line. It draws no map. The Fitness app has one. The repo holds no route but invented ones, and those lie around latitude 0, longitude 0.

## The test on a real watch

**S10,** 25 minutes, walking is fine. It is a page in the test app, which uses the same `Recorder` and marks its workouts as tests. The phone stays at home.

1. Go once around a loop of about 1 km with our recorder, then once with Apple's Workout app.
   Ours has a session of 8 minutes, and goes on recording after it: 2 easy, 1 faster, 1 easy, 1 faster, 3 easy. It gives five cues, with the one at the end.
   Turn on Auto-Pause for running in the watch's Settings, under Workout.
2. On ours: wrist down for the five cues, one pause with both buttons, Water Lock for a minute, and "Crash now" once, in the easy part after the first faster one. In that faster part, stand still for a minute. At the end, tap Pause and then End.
3. Afterwards the page asks how many cues were felt. "Compare the runs" then reads both runs from Health and shows distance, copies, route, also after the crash, heart rate, how long the run was against our log, and the longest time without a distance. Look at the run in Fitness too.

| Passes if | If not |
| --- | --- |
| Distance is within 3% of Apple's app | Runs go back to the Workout app until it is fixed: one line, the `RunStarter` |
| All five cues were felt | The optional voice moves up |
| After the crash the run goes on, with no more than 10 seconds lost | Fix before any long run |
| Health has it once, with its route and heart rate, and the route goes on after the crash. Any test run at the same time counts as a second copy | Fix before real use |
| The clock of the faster part stops while standing still, and the active time in Health is within 5 seconds of our log | Fix before runs with timed parts |
| On the first run of about an hour, it uses at most 15% of the battery | Runs over 90 minutes go to the Workout app until it is fixed |

## Invented runs for the tests

| | Input | Expected |
| --- | --- | --- |
| **G1** | Easy 5 km, at most 6.2 km. Ends at 6.5 | "That's the run" at 5.0, "today's limit" once at 6.2. All 6.5 km are saved |
| **G2** | Easy 5 km, at most 5.05 km. Ends at 5.3 | One cue, at 5.0 |
| **G3** | A pause of 90 s in the middle | Active seconds, pace and splits leave it out |
| **G4** | One reading jumps 200 m in 3 s, one goes back 10 m | Neither moves the pace. No split comes early |
| **G5** | 5.4 km in miles | 3 splits and a last one of 0.36 mi |
| **G6** | The log of any run here, cut off after any line or in the middle of one | The same state as at that line |
| **G7** | Heart rate 4 over the limit for 5 minutes, then no readings | "Ease off" at 0:30, 2:30 and 4:30, then none, and "–" |
| **G8** | 6 × 2 min with a reading every 3.7 s | Every part is 120 s, and the last ends on time |
| **G9** | No readings for 100 s, from the middle of a 30 s part to after its 60 s recovery | One cue. Both parts are in the result |
| **G10** | Skip in repeat 4 of 6 | It is `skipped`. Its recovery comes next, then repeat 5 |
| **G11** | One more after the last repeat, once with room for it and once 0.2 km short | Added with a recovery. Not offered |
| **G12** | An emergency sign in repeat 2 | `felt_wrong`, saved, and no cue after it |
| **G13** | A pick without roles or targets, saved by the version before | Opens, and its first and last easy parts are the warm-up and cool-down |

G1 to G7 are step 44, and G8 to G13 are step 45. Two more came from a review: "one more" needs a distance that is measured right now, and a log loses no line after failed writes.
