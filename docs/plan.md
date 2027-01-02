# Build plan

The part down to [Gates](#gates) takes five or six minutes. After it come short details, then notes for builders. It is called "Training" under its icon, and every example here is invented.

Related docs: [recommendation.md](recommendation.md) has the rules, [architecture.md](architecture.md) says how they are built, [learnings.md](learnings.md) has the pitfalls, and [ui.md](ui.md) has the screens. [food-and-weight.md](food-and-weight.md) covers food, the optional logs, and losing or gaining weight. [records.md](records.md) covers personal bests and progress without a goal, [measuring.md](measuring.md) jumps from video and bar speed, [planning.md](planning.md) planning a week with Claude, [metrics.md](metrics.md) what the body page shows and passing health data on, [vo2max.md](vo2max.md) a steadier VO2 max, and [running.md](running.md) recording runs ourselves.

## The short version

- **The first version is steps 2 to 10, up to [gate 1](#gate-1-is-the-daily-pick-good-enough-to-rely-on).** No food logs and no assistant are built before that gate. **Records, and bar path and speed, don't wait for it:** both are built now, side by side. Two parts of the assistant don't wait either: the server side of letting Claude read the data, with made-up data, which doesn't hold up the first version, and [planning a week with Claude](planning.md) by copy and paste, because that is a main way to plan.
- **The first version on the wrist is step 7.** It shows today's workout and why, starts a run in Apple's Workout app, and asks how you feel and how a sore spot is doing.
- **Our own run recorder comes right after it,** in [steps 44 and 45](#recording-runs-steps-44-to-48): first steady runs, then runs with steps. Then nobody builds a workout by hand anymore.
- **Four of the six steps before it need no Xcode**, so work can start today.
- **A tiny test app goes on the watch before the real one.** It answers the four questions that could change how runs work (S1 to S4). The rules are built at the same time, because no answer changes them.
- **The first wrist version works even if those tests go badly.** At worst, the owner starts the run in the Workout app by hand.
- **The wait is on two things only the owner can do:** set up Xcode with the phone and watch, and do one short test run.
- **StrongLifts stays in use** until ours is as quick, a restore has been tested with real data, and the owner says stop.
- **Bevel and Health Auto Export stay too,** until ours [does what each of them does](metrics.md#when-the-other-apps-go) and the owner says stop. The six night metrics, VO2 max and the widget come first (step 54), then health data to the owner's own dashboard (step 55).

## The first wrist version

| In | Left out, and when it comes |
|---|---|
| Today's workout with one sentence of why: a run, ride, walk, lift or rest, from the week the user chose | Recovery score and last night's sleep (step 8) |
| Run distance held to the safe cap, with a heart rate limit | Complication on the watch face (step 10) |
| Start, which opens a run in Apple's Workout app until [our recorder](running.md) is there (step 44). A ride or walk is started there by hand | Goals, races and the Plan screen (steps 11 and 12). The phone shows this week as one picture |
| Feel: fine, tired, ill, or an emergency sign | Runs recorded by our own app (steps 44 and 45) |
| All the pain rules: opening an issue on the phone, check-ins on the watch, "stop and see someone", visits | Opening a pain issue on the watch. A new sore spot reported there, under "Something feels wrong", takes running off for today until it is described on the phone |
| Change today: easier, something else, or not today | Sets and weights. On a lift day it says "Lift", names any sore area to avoid, and the owner logs in StrongLifts. The lift logger (step 20) takes over once there are workouts in the app |
| Works with the phone locked or off, once the phone has synced | Notifications, charts, server backup. A file export covers backup until the server is live in step 21 |

**Why no recovery score yet.** The rules already say what to do without one: use feel, pain, spacing and distance. The score depends on test S4, which takes three nights, and this way nobody waits for them.

**Why nothing thinner.** A watch screen that only repeats the phone's answer saves little work and is out of date on mornings when the phone hasn't been opened. Pain rules ship whole or not at all.

## Steps

"No" under Xcode means it can be built and tested on the main Mac today. The details of each step are [below](#details-for-builders).

| # | Step | Xcode | Needs | Can run beside | Device tests |
|---|---|---|---|---|---|
| | **Release 1: today's pick and runs on the wrist** | | | | |
| 1 | Repo, personal-data check, CI, verify skill, threat model | No | | | |
| 2 | Safety rules: pain, distance cap, daily rules | No | 1 | 4, 5 | |
| 3 | Week layout and the finished pick | No | 2 | 4, 5 | |
| 4 | Storage, with file export and import | No | 1 | 2, 3, 5 | |
| 5 | Test app on the real phone and watch | Yes | 1, owner setup | 2, 3, 4 | S1 S2 S3 S4 |
| 6 | Phone app: setup, Health, Today, sore spots | Yes | 3, 4 | 5, 11 | |
| 7 | **First wrist version** | Yes | 5 (S1 only), 6 | 8 (the math), 11 | |
| 8 | Last night: sleep, HRV, recovery score | Partly | 5 (S4), 7 | 11, 14 | |
| 9 | Check against real history, on the phone | Yes | 8 | 10, 11 | |
| 10 | Complication and fixes from daily use | Yes | 7 | 9, 11 | |
| | **Gate 1** | | | | |
| | **Start from the past: before anyone trains by the app** | | | | |
| 49 | Bring in the past, open advice in steps, record without a pick | Yes | 7, 17, 44 | 8 to 23 | |
| | **Recording runs: right after step 7. Gate 1 waits for 44 only** | | | | |
| 44 | **Steady runs, recorded by our own app** | Yes | 7. The package can start now | 8 to 12 | S10 |
| 45 | **Steps from the plan:** warm-up, repeats, recoveries, cool-down, run-walk, fast finish | Partly | 44. The part in `Core` can start now | 8 to 12 | |
| 46 | Every kind of hard session, paces from own runs, another kind today | Partly | 27, 45 | 8 to 23 | |
| 47 | A run's page on the phone | Yes | 45 | 8 to 23 | |
| 48 | Pacers, voice, Action button | Yes | 12, 46 | 14 to 23 | |
| | **Release 2: goals and the week plan** | | | | |
| 11 | Race plan rules | No | 3 | 4 to 10, 14 to 17 | |
| 12 | Goal and week screens | Yes | 7, 11 | 14 to 18 | |
| 24 | Everyday food rules: a few hints, carbs on long runs | No | 3 | 4 to 23 | |
| 27 | Record rules: best stretches, what counts, how you've changed, the next mark | No | 1 | | |
| 28 | Record storage | No | 4 | 11 to 26 | |
| 29 | Records on the phone: bests from old runs, typed results, the cards | Yes | 6, 27, 28 | 11 to 26 | |
| 52 | **Three levels of intensity,** with the recovery score leading more on Aggressive | Yes | 7 | 8 to 23 | |
| 53 | **Lifting at your own pace:** load from sets, a lift that stays open, rest between sets | Partly | 20 | 24 to 29 | |
| 54 | **Metrics up front:** six for the night, VO2 max, a widget | Yes | 8 | 11 to 29 | |
| 55 | **Health data to a place of your own,** by itself and without gaps | Yes | 54 | 11 to 29 | |
| 56 | Cardio load, long trends, the day as a line, two ages. **Then Bevel can go** | Yes | 54 | 11 to 29 | |
| 57 | **Load per muscle group,** and which are still tired | Partly | 17, 53 | 24 to 29 | |
| 61 | **The rules in one Rust core,** for phone, watch, server and later Android | No | 52 | 14 to 29 | |
| 58 | **Plan with Claude by copy and paste,** and paste a plan you already have | Partly | 7, 45 | 14 to 29 | |
| 59 | **Plan with Claude inside the app,** with the person's own key | Yes | 58, 61 | 14 to 29 | |
| 62 | **All readings on the user's own server,** body weight included | Partly | 21 | 14 to 29 | |
| 41 | Optional logs: rules, and storage that isn't synced | No | Gate 1, 4, 24 | 11 to 23 | |
| 42 | Optional logs on the phone | Yes | 8, 12, 41 | 13 to 23 | |
| 43 | "Say more": typed words become suggested taps | Yes | 42 | 13 to 26 | 40 sentences |
| | **Gate 2** | | | | |
| | **Release 3: lifting, sync, backup, import** | | | | |
| 14 | Lift rules: next weight, plates, time | No | 3 | 11, 12, 15 to 17 | |
| 15 | Lift log that can't lose a set | No | 4 | 14, 16 | |
| 16 | Server: sync, backup, restore, delete | No | 4 | 14, 15, 17 | |
| 17 | StrongLifts file reader | No | 15 | 14, 16 | |
| 18 | Lift test app on the real watch | Yes | 15 | 14, 16, 17, 19 | S5 S6 S7 S8 S9 |
| 19 | Workouts and gym setup on the phone | Yes | 14, 15 | 16 to 18 | |
| 20 | Watch lift logger | Yes | 18, 19 | 16, 21 | |
| 21 | Server live, phone syncing, restore tested | Yes, for the phone part | 6, 15, 16 | 19, 20 | |
| 60 | **Plan from the Claude app** through a connector (MCP) | No | 21, 58 | 19, 20 | |
| 22 | Import, then the first real lifts | Yes | 17, 20, 21 | 23 | |
| 23 | History, charts, phone view of a lift | Yes | 20 | 22 | |
| | **Gate 3, then StrongLifts stops** | | | | |
| | **Release 4: later.** Live Activity, web view, more users, and first: | | | | |
| 25 | Cut and gain rules | No | 8 (the math), 11, 24 | 12 to 23 | |
| 26 | Cut and gain on the phone | Yes | 12, 22, 25, 41 | 23 | |
| 30 | Test days, and jump results from a file | Partly | 3, 12, 23, 29 | 25, 26 | |
| | **Measuring: the power clean on camera first, the rest when there is room** | | | | |
| 50 | **Power cleans on video: a program on a Mac,** then what Claude says about the numbers | No | | Everything | C1 to C5 |
| 31 | The math: time in the air, bar path, reps, drift, joining watch and camera | No | | Everything | |
| 32 | Test pages for bar speed and jumps in the test app, where the app's own screens aren't enough | Yes | 5, 31 | Everything | |
| 33 | Jump from slow-motion video | Yes | 29, 31, 32 | 12 to 30 | M1 M2 |
| 34 | Bar speed on the watch | Yes | 20, 31, 32 | 21 to 30 | M3 M7 |
| 35 | Bar speed with the phone's camera, with a level while filming | Yes | 50, and the camera's part of 31 | Everything | M4 C6 |
| 36 | Watch and camera together | Yes | 34, 35 | 24 to 30 | M5 M6 |
| 51 | Jumps with a run-up, off one foot or two | Yes | 33 | | M8 |
| 37 | A small trained model, only if M2 or M4 fails | Partly | 33 or 35 | | M2 or M4 again |

The shortest path to the wrist:

```mermaid
flowchart LR
  O([Owner: Xcode, phone, watch]) --> S5[5 Test app] --> R([Owner: one short run]) --> S7[7 First wrist version]
  S1[1 Repo] --> S2[2 Safety rules] --> S3[3 The pick] --> S6[6 Phone app] --> S7
  S1 --> S4[4 Storage] --> S6
  S1 --> S5
  S7 --> S44[44 Steady runs] --> S45[45 Steps from the plan]
```

## What the owner does

Minutes are attention, not waiting. Agents write, review and merge the code.

### Now, before the test app: about 45 minutes, plus downloads

1. At developer.apple.com, open Account and check that the membership is paid and active. If it isn't, join. Approval can take a day or two. (5 min)
2. On the main Mac, install Xcode 27.3 from the App Store. Open it, accept the license, and tick iOS and watchOS. (10 min, plus a long download)
3. In Xcode, Settings, Accounts, sign in with the developer account. (2 min)
4. Update the phone and watch to 27.3. (5 min, plus the update)
5. Choose the bundle ID prefix. Changing it after step 7 means a new, empty app. The app's name can change at any time. (1 min)
6. Register the [four IDs and two apps](architecture.md#what-apple-must-know-before-the-first-upload), and add yourself as an internal tester of both. Install TestFlight on the phone. (20 min)
7. Read the private word list the agents drafted, kept outside the repo, and add what is missing. (5 min)

### Later

| Before | What to do | Minutes |
|---|---|---|
| **Step 7**, with the test app | Do one test session from the watch, with a few short faster parts. Walking it is fine | 20 |
| | Three nights: wear the watch. Each morning open the test app on the watch *before* unlocking the phone, then on the phone. Step 7 doesn't wait for this | 1 a day |
| **Step 7**, test copy | Connect the phone to the main Mac with a cable, and tap Trust on the phone and watch. Turn on Developer Mode on both, in Settings, Privacy & Security | 10 |
| **Step 7**, first install | Install the app from TestFlight, allow Health access to **all** recorded data, answer the questions on Today, and check "What the app found" in Settings | 15 |
| | Look through [the last 30 mornings](#6-phone-app) | 5 |
| **Step 44** | [One outing](running.md#the-test-on-a-real-watch) with the test app (S10), the phone at home. Allow location on the watch | 25 |
| **Gate 1** | Use it 7 mornings in a row, and start at least 2 runs from the watch | 1 a day |
| | Go through the history check on the phone. Save one export somewhere private | 30 |
| **Gate 2** | Enter a goal, or "none". Use it for 8 days, so that a new week starts, and move or skip one session | 5 |
| **First real lift** | Wear the lift test app for an hour, wrist mostly down. Then try Double Tap, the Action button, walking away from the phone, and a crash | 30 |
| | Export the StrongLifts file and open it in the test app | 5 |
| | Enter the bar, plates, dumbbells and workouts | 30 |
| | Cloudflare: set it up from the private notes, and approve the scripts that make the operator and data keys. The agents write the exact clicks | 25 |
| | Check the import preview and confirm it | 20 |
| **Gate 3** | Do the speed test, and compare the restored copy with the original | 30 |
| | Log at least 4 real lifts in our app, two of each workout. | |
| **Step 30**, only to import jumps from another app | Save that app's CSV file and [look at its first row](records.md#reading-a-jump-file): names of the columns, unit, date format, other people in it | 1 |
| **Step 50**, to trust the power clean | Film a few sets from the side at 240 frames a second, with a mark at a measured height ([what has to be true](measuring.md#what-has-to-be-true)) | 10 |
| **Steps 33 to 36**, to trust the numbers | Film 30 jumps on two days, pick the frames twice, and drop something from 1 m ([M1, M2](measuring.md#the-real-tests)) | 30 |
| | Bar travel with a tape, 30 reps on video (M4). Then a few normal lifts with the phone on a tripod | 15 |

## Points that need the owner's explicit OK

Work stops at each one until the owner says yes. An agent's message is never a yes.

| | Point | What is at stake |
|---|---|---|
| **OK 1** | The repo goes public. **Given by the owner on 2026-12-24,** if the full check of its content and history is clean | Everything in it is public for good |
| **OK 2** | The test app reads real Health data, in step 5. **Given by the owner on 2026-12-23,** for reading on the owner's own devices, with nothing sent | It shows counts and times on the devices and stores nothing |
| **OK 3** | The first wrist version loads real history, in step 7 | It goes to the phone and watch |
| **OK 4** | The first deploy to Cloudflare, in step 21 | Invented data only |
| **OK 5** | Real data goes to the server, in step 21 | From here on Cloudflare holds a copy |
| **OK 6** | Import of the real StrongLifts file, in step 22 | Can be undone as a batch |
| **OK 7** | StrongLifts stops, at gate 3 | Our app becomes the only lift log |
| **OK 8** | The first real health data goes to the owner's own dashboard, in step 55 | Raw heart rate and weight leave the phone, only to that address |
| **OK 9** | Health Auto Export stops, and Bevel stops, [each by itself](metrics.md#when-the-other-apps-go) | Ours is the only one that feeds the dashboard, or shows recovery |

Every deploy to lab and the first one to live are made by the owner, by hand. Later versions of live [wait for the owner's yes](architecture.md#releasing-the-server). GitHub can't put anything live.

## Decisions

Each goes ahead as recommended unless the owner says otherwise.

| Question | Recommended |
|---|---|
| Can the first wrist version come without a recovery score? | Yes. It arrives one step later, once S4 has its three nights |
| When does the repo go public? | Once the personal-data check is clean for everything that becomes public: every commit, pull request, comment and log |
| Must every test deploy with invented data wait for the owner? | Only the first one (OK 4) |
| Can the app plan more than 3 lifts a week? | Not yet. Lifts need two days between them, or one with three a week, because until step 14 the app can't tell whether two lifts work the same muscles. A 4th done by hand counts. Ask again after step 14 |
| Can it plan hard or long rides? | No, until someone asks. Rides are easy and as long as the user sets. A harder one done by hand counts |
| Can a wish without a date, such as a faster mile, change the plan? | No. It's only [shown first](records.md#working-on-one-thing). With a date it's a race, which the plan already knows |
| Does the app suggest testing a best? | No. Someone can ask for a [test day](records.md#safety), and it takes the place of a hard session |
| **Open.** Without a race date, does the lift logger come before goals and races (steps 11 to 13)? | Yes. Goals come first only because a race date is a deadline |
| Does our run recorder come before goals and lifting? | Yes, steps 44 and 45 right after step 7 |
| Where are the routes of runs kept? | [Only in Apple Health](running.md#where-the-route-is-kept). Our app keeps none and draws no map |
| Are runs still listed ahead in Apple's Workout app (old step 13)? | No. Our own watch app starts any run of the week |
| Without a race, which hard sessions? | [All kinds in turn](running.md#which-hard-session), one a week, starting with the gentle ones |
| What does the watch show during a run? | [One big number](ui.md#during-a-run), the one that the step is steered by |
| Do jump video and bar speed wait for their tests? | No. They are built, and called "rough" until the [test](measuring.md#the-real-tests) is passed. A rough number sets no record and makes no trend. It may stand beside earlier sets of the same exercise, each marked rough |
| Can bar speed change a weight? | No. It can only suggest stopping sooner, and only if that is turned on |

## Gates

A gate is a short talk with the owner: go, fix first, or stop here. Stopping after any release leaves an app that works.

### Gate 1: is the daily pick good enough to rely on?

| Go when | No go if |
|---|---|
| On 7 mornings in a row the watch had a pick for the right day | Yesterday's pick was ever shown as today's |
| The phone and watch agreed each day | |
| At least 2 runs started from the watch and were matched to their plan. The last one was recorded by our app, and Health has it once | A run was lost |
| Every pain example passes. In the test copy of the app, a stop sign removes every run, and nothing can bring it back except a visit | A run is offered in `stop`, in any way at all |
| The owner has gone through the history check and the numbers look right | A night on the wrong day, a run counted twice, or a wrong longest run |
| An export was imported into the test copy, and the counts match | A check-in was lost |
| The owner wants to keep opening it | |

### Gate 2: is the race plan believable?

| Go when | No go if |
|---|---|
| All goal examples pass, including the ones where there is too little time | An open injury ever makes a verdict better |
| The owner has read the verdict for their own goal, on the phone, and agrees with the reasons | |
| One full week rolled over, with a missed session handled and nothing crammed in | |
| An export with goals was imported, and the counts match | |

### Gate 3: can StrongLifts go?

| Go when | No go if |
|---|---|
| **Speed:** ours needs no more taps than StrongLifts in any row of the [speed test](#the-speed-test), and is no slower from wrist raise to logged set | The owner says it feels slower |
| **No lost sets:** 4 real lifts with every set there on phone, watch and server | One set lost or doubled |
| **Restore:** last night's real backup passed the [restore test](#the-restore-test) | The restore needed a manual fix |
| Backups ran on each of the last 7 nights, and the app shows it | |
| Everything marked Keep in the [StrongLifts table](architecture.md#compared-with-stronglifts) works | |
| The import matches StrongLifts: number of workouts, dates and last weights | |
| A final StrongLifts export is saved somewhere private | |

After a go, StrongLifts stays installed for a month, unused.

## If tests S1 to S4 fail

None of them stops the first wrist version.

| Test | If it fails | Effect on the plan |
|---|---|---|
| **S1**: Start opens the run | Our app shows distance and heart rate limit, and the owner starts an outdoor run by hand | Step 7 ships anyway, and only until step 44 |
| **S2**: the finished run says which plan it was | Match by type and day, and ask when two could fit | None. Runs from our own recorder know their pick |
| **S3**: how much data fits in one message to the watch. Its other half, listing runs ahead, isn't needed anymore | Send the day's data as a file | None |
| **S4**: last night's data is on the watch at waking | No beat data: use Apple's HRV value, with its own baseline. Data late: show the pick without a score and update once. No data: the phone works the night out when it is first unlocked | Step 8 changes, step 7 doesn't |

**S10,** the one outing with our own recorder, comes with step 44. [What it decides](running.md#the-test-on-a-real-watch).

## Top risks

| Risk | What limits it |
|---|---|
| A rule bug offers a run on an injury | Pain rules come first, with every example as a test, a second agent's review, and a check on the real watch at gate 1 |
| **The pain rules are built as written, and the page is wrong.** Agents wrote the rules, the code and the tests from the same pages, and most settings are judgment | The owner compares the [last 30 mornings](#6-phone-app) with real life. Before anyone but the owner trains by the app, a sports physio or doctor reads the [pain rules](recommendation.md#pain-and-injuries) |
| Personal data ends up in the public repo | A check before every push, not after. Real data stays on the owner's devices and server |
| The phone is lost, or the app deleted, before the server is live | File export from step 6, with a reminder every two weeks, and at once for lifts that were never copied. The test copy has its own ID, so deleting it is harmless |
| A run is lost, or its distance or battery use is bad | A log on disk, crash recovery and test S10. Going back to the Workout app is one line |
| Our logger is slower than StrongLifts | Tested on the watch early, in step 18, and again at gate 3. StrongLifts stays until it passes |
| Steps pile up waiting on the owner | Device tests are grouped, and work without Xcode continues beside them |
| The app stops opening, because TestFlight builds last 90 days | The app shows the days left. A new build goes out at 60 days even if nothing changed |
| It grows too big for one user | Each gate can end the project with a working app |

## Deliberately not planned

- Runs listed ahead in Apple's Workout app, and a map of runs in ours
- Notifications and nagging. The app answers when it is opened
- Machine learning or a chat coach in the pick, or a pick made on the server. Two small uses of a model may come, both on the phone and neither in the rules: [finding the frames in a jump video or the plate on a bar](measuring.md#finding-the-frames-a-ladder), and [turning typed words into suggested taps](food-and-weight.md#in-your-own-words)
- iPad, Mac, Android or a web view. Sign in with Apple, more users, an App Store release
- Built-in lifting programs and exercise videos
- Building up anything but running, and mobility routines. Sports other than running, riding, walking and lifting count [as training](recommendation.md#other-sports), but the week never plans one
- Calorie counting, meal plans, body fat and body photos. [What is planned for food](food-and-weight.md) has nothing to log unless you turn it on
- iCloud sync, which Apple's rules don't allow for this data
- Any diagnosis. The app says when to see someone, and stops there
- Automated tests of the screens, until the design settles

---

# Details for builders

## How the work is run

- **Coding agents build, a supervisor merges, the owner decides.** Each step is one or a few pull requests. The supervisor reads each diff and merges when the checks pass.
- **Three lanes**, so agents don't edit the same files:

| Lane | Files | Steps |
|---|---|---|
| Rules | `packages/Core`, `core/`, `packages/Measure`, `vectors/` | 2, 3, 8 (math), 11, 14, 24, 25, 27, 30 (rules), 31, 41 (rules), 45 and 46 (rules), 61 |
| Data | `packages/Store`, `server/`, `schemas/` | 4, 15, 16, 17, 21 (server), 28, 30 (file), 41 (storage), 44 (storage) |
| Apps | `apple/` | 5, 6, 7, 8 (reading), 9, 10, 12, 18 to 23, 26, 29, 30 (screens), 32 to 37, 42 to 48 |

- **Reviewed by a second agent that wrote none of it:** steps 2, 4, 7, 11, 15, 16, 21, 25, 30, 44, 45, 55, 58, 60 and 61. These cover pain stops, data loss, location, sign-in, deletion and the limits on losing weight.
- **Build in parallel what can be.** The owner chose this over finishing one release at a time. A step starts when what it needs is done, whatever release it is in. Gates still decide what the owner relies on, and every OK point still waits for the owner.
- **Share the main Mac.** Other projects run there. At most about 5 agents at once, builds at low priority with few jobs, one heavy job at a time, and none while the 1-minute load is 60 or more. [Which checks to run when](../AGENTS.md#commands).
- **Three copies of the app**, each with its own bundle ID and its own icon color, so a test can never touch real data:

| Copy | Data | Installed by |
|---|---|---|
| Real | The owner's | TestFlight |
| Test copy (`.dev`) | Invented, except in the [restore test](#the-restore-test) | Xcode |
| Test app, steps 5 and 18 (`.probe`) | Invented only. Shows counts from real Health data but stores none. Workouts it saves, and the test run with its route, are marked as tests, ignored by the real app, and removed with one button. The run of S1 is saved by Apple's Workout app, so only the owner can delete it, in Fitness | TestFlight, no cable needed |

- **Invented mode.** The test copy can load any story from `vectors/`, so every screen and every stop can be shown without real data. Screenshots come only from here.

## Release 1

### 1. Repo, personal-data check, CI

- **Builds:** the [folder layout](architecture.md#repo-config-and-renaming), with empty `Core`, `Store` and `server` packages that each have one test. `project.yml` with placeholder IDs. `make check` runs everything that works without Xcode. Also the [personal-data check](#personal-data-check), a pre-push hook, [CI](#ci), and an `AGENTS.md` with the rules in this section.
- **A verify skill,** `.claude/skills/verify/SKILL.md`: how an agent proves that a change works end to end, not only that its tests pass. It starts with the Worker running locally on invented data. Step 6 adds the iPhone simulator and step 7 the watch simulator. It also lists what only a real watch can prove, such as the hand-off to the Workout app, haptics, Double Tap and last night's data at waking.
- **A short threat model,** `docs/SECURITY.md`: what we protect, health data first, who we protect it from, what we accept, and the rules that follow. It is public, so it holds no private details, hostnames or live weaknesses. Steps 16 and 21 are checked against it, and update it if the design changes.
- **Watch out:** team IDs, device IDs and the real bundle prefix often sit in a Makefile or a config file. Here they go in the ignored `Local.xcconfig` and `Local.mk`, with `.example` files committed.
- **Done when:** `make check` passes on the main Mac. The hook refuses a push with a planted fake token, a listed word in a file, a listed word in a commit message, a `.csv` outside the fixtures, and a missing word list. CI is green on a pull request. An agent that did not write the verify skill follows it from a clean clone and gets the local Worker to answer. `AGENTS.md` points to both new files.
- **Owner:** the word list, then **OK 1**.

### 2. Safety rules

- **Builds:** the [quantities](recommendation.md#quantities), `run_cap`, caution points, and rules R0 to R12 and R14. All of [pain](recommendation.md#pain-and-injuries): the opening questions, "already had it", the five states, limits by tissue, visits and quiet signs. Limits combine by taking the strictest.
- **Includes** marking a run as a race, because an unmarked race in the last 30 days would raise the distance cap.
- **Includes people who don't run:** [limits with no usual week](recommendation.md#daily-rules-in-order), planned rides, and [sore spots without running](recommendation.md#without-running).
- **Done when:** P1 to P30 pass. A history with no runs, or one run a month, gives limits that are neither missing nor a ban. Every stop sign gives `stop` in every area it applies to, checked against a table written by hand. Raising a number or adding a sign in today's check-in never loosens today's limits, unless a visit covers that sign. A mis-tap that is corrected gives the same result as if it never happened. Nothing in `Core` reads a clock.

### 3. Week layout and the finished pick

- **For the week and Rearrange:** a call that checks one move and returns what else moves, or the rule that stopped it. Also estimated minutes for each planned run, from the user's own recent pace.
- **Active rest and six days a week** are tested: a walk or easy ride on a day off never uses up a training day.
- **Builds:** `derive` and `decide` as in the [contract](recommendation.md#engine-contract), [the mix](recommendation.md#the-mix) with its settings, the plan without a goal, [starting something new](recommendation.md#starting-something-new), the [week layout](recommendation.md#laying-out-the-week), the full output with its reason, and the day snapshot. A small command, `swift run pick <vector file>`, prints a pick as text.
- **Not in here:** race week (R13, step 11).
- **Never fewer than one lift a week for more than 2 weeks in a row** is built from the log of what was done, without the plans of earlier weeks: [two weeks without a lift](recommendation.md#two-weeks-without-a-lift). It can't make anyone lift, so a third week can still pass without one. What `lift_floor_per_week` does is [keep two lifts in the guessed week](recommendation.md#the-usual-week-from-the-past).
- **Left over:**
  - Bone edge after a long layoff starts from the week that was really run. That is lost once the break is no longer in the 90 days of the log, and the limit on the week goes back to 50% of the old week. Keep that week with the issue.
- **Until step 14,** a lift pick has no exercises. It carries the minutes, normal or light, legs as usual or light, and the areas to avoid or go easy on ([details](recommendation.md#lift-days-before-the-app-logs-lifts)).
- **Done when:** worked examples 1 to 8 and 12 to 14 pass, with the week's targets given as input and lift contents left out. No mix gets a kind it doesn't have. For a mix without runs, no reason, question or missing input is about running. The [split test](recommendation.md#engine-contract) holds, including after the snapshot is encoded and decoded, and at 3, 4, 7 and 8 days old. Random weeks (some tens of fixed seeds), from random mixes with zeros in them, never break any of the seven rules under "Never broken". Adding a kind at any point never plans more than its start allows.

### 4. Storage, with file export and import

- **For the week and past weeks:** each week keeps its plan as first made (kind and minutes of each session), beside the current one, and moves made by hand are kept so a new layout respects them (`first_plan` and `hand_move` in [the data model](architecture.md#settings-goals-and-plan)).
- **For records:** a workout can say that it was indoors, and how long it was without pauses ([`indoor` and `active_min`](records.md#data)).
- **Builds:** the database for release 1 tables, the [merge rules](architecture.md#everything-else) for check-ins, feel, answers, overrides and picks, and one export file in the format the server will use. Before each database upgrade, the app keeps a copy of the old file.
- **Kept only on the device:** what each pick was given (about 70 KB), for 30 days, and the list of [what still has to be sent](architecture.md#what-still-has-to-be-sent).
- **Done when:** export, import into an empty database and export again give the same file. An import that is interrupted changes nothing. An import never replaces a newer row with an older one. Two devices' check-ins, in any order, give the same result. A sign that the user never took back is on after everything has synced, whatever the clocks say and whatever was lost on the way. A database and an export from every earlier version still open.

### 5. Test app on the real phone and watch

- **Builds:** a throwaway app with one screen per test and an invented session. The code that turns our run into a WorkoutKit plan is the real one and is reused in step 7. It can be written and type-checked before Xcode arrives.

| Test | What the app does |
|---|---|
| S1 | Opens the session in Workout. The owner taps in how many taps it took |
| S2 | After the run, shows whether the plan ID came back and how many steps have results |
| S3 | Lists a run from the phone, changes it, removes it. Also tries listing from the watch. Sends test data of growing size until it fails |
| S4 | Each morning, shows how many beat series, heart rate samples and sleep segments from last night are on the watch, when the last one ended, whether the phone was locked, and how far back data goes |

- **Also counts** how often background delivery woke the app, and whether day totals from statistics queries match the samples.
- **Done when:** each of S1 to S4 has a yes or no in [architecture.md](architecture.md#real-device-tests), with taps, sizes and delays, but no readings.
- **Owner:** the setup list, the test list with its [guide](watch-test.md), and **OK 2**. S1 and S2 take one session. S4 takes three nights, and only step 8 waits for it.

### 6. Phone app

- **Builds:**
  - Setup, which step 49 replaced with [the opening](ui.md#the-opening): units, one of five starting mixes and its numbers, free days and minutes, training days a week (up to 6), and a walk or easy ride on days off. Then only what the mix needs: long-run day, heart rate limit, length of rides and walks, and whether lift days always train legs. That last answer saves a question after every StrongLifts workout.
  - Health import of runs, rides, walks and lifts, newest month first, safe to stop and resume. [Duplicates](architecture.md#duplicates-and-other-apps) are counted once. Each workout keeps whether it was indoors and its time without pauses.
  - "What I found": how many of each kind. With runs: usual week, longest run in 30 days, today's cap. Runs can be marked as a race or left out.
  - The Today screen with [the week](ui.md#the-week) and Change today. The pictures are already in `apple/Design`; this step gives them real days. The sore spots part of Body: opening an issue, check-in, "I saw someone". The Plan, Lift and History tabs stay hidden until their steps.
  - A page "The last 30 mornings": for each day, what the app would have picked with only what was known that morning, beside what the user did. No recovery score, and past feel and pain are left out. It isn't sent. The full check is step 9.
  - The settings screen in [ui.md](ui.md).
  - Export and import, and the days left on this build. A new phone offers the import on its first page.
  - The database, and the copy kept before an upgrade, with file protection "until first unlock" and left out of device backups ([why](architecture.md#privacy-backup-and-deletion)).
- **Two things the pain screens must do.** Ask about each sign in the [two lists](recommendation.md#check-in) separately, because limping when walking means `stop` and limping while running means `worse`. And give the emergency signs (R0) a place to be reported.
- **Corrections on the pain screens:**
  - the visit form refuses an end date on or before the visit, for "no running" and for limits;
  - correcting a mistyped 7 or more also takes back its `severe_pain` sign;
  - correcting a visit keeps its original entry time, so it doesn't cover signs reported in between.
- **Keep health data on screen only.** The app switcher shows a plain cover. Sore spots never appear on a lock screen, widget or complication.
- **Asks Health** only for workouts, heart rate, distance and effort scores. Step 8 asks for the rest.
- **Done when:** in the simulator, with invented samples, a new user gets from first launch to a pick with each starting mix, and only the Running one mentions a long run. With no permission it says "no data found, check permissions". An export from the simulator imports into a clean install. "The last 30 mornings" shows 30 days of invented history, each beside what was done.

### 7. First wrist version

- **Builds:** the day snapshot sent to the watch. The watch app: Today, Start, feel, pain check-in, change today, "Something feels wrong", and the lift day screen. Check-ins and picks go back to the phone by the queued channel, from [the list that `Store` keeps](architecture.md#what-still-has-to-be-sent), until the phone confirms them. Finished runs are matched by plan ID, or else by type and day, as they already are since step 6.
- **Without a snapshot** the watch shows no pick. It runs `decide` again before it starts any planned run, so an answer given since then counts.
- **Look:** Today and the check-in follow [ui.md](ui.md). The other screens may be plain system lists for now.
- **A ride or walk day** has a screen as simple as a lift day: minutes, reason, and to start it in the Workout app.
- **Corrections on the watch** follow the same three rules as [on the phone](#6-phone-app): no visit end date on or before the visit, a corrected 7 or more takes back its `severe_pain` sign, and a corrected visit keeps its entry time.
- **Done when,** on the real devices:
  - with the phone locked, the watch shows a pick with today's date;
  - Start opens the run with the right distance and heart rate limit, and afterwards the phone shows it as done;
  - in the test copy, each stop sign removes the run on both devices, and no override brings it back;
  - in the test copy, a snapshot 4 days old lowers confidence, and one 8 days old gives only easy, light or rest;
  - a check-in made with the phone off arrives later, once.
- **Owner:** the list above, and **OK 3**.

### 8. Last night

- **Builds:** one [sleep night](learnings.md#sleep-nights) function used everywhere, RMSSD with SDNN as the fallback (first look at [Apple's new RMSSD type](learnings.md#hrv)), sleeping heart rate, naps, baselines, the [recovery score](recommendation.md#recovery-score) with sleep as its third part (the math is in `Core`), the 7-night trend, and "waiting for last night". Recovery and running load on the Body screen. The math needs no Xcode and can start after step 3. Reading on the watch follows what S4 showed.
- **Done when:** all invented nights in [learnings.md](learnings.md#test-data) pass. Worked examples 1 to 3 score 81, 28 and 12, and Z1 to Z11 pass. A missing night gives no score, never yesterday's. On three mornings the watch shows a score with the phone still locked, or does what the S4 row above says.

### 9. Check against real history, on the phone

- **Builds:** a page in the real app, described [below](#checking-against-real-history).
- **Done when:** the owner has gone through it, everything marked wrong is fixed or explained, and each fix has a new invented test.

### 10. Complication and fixes from daily use

- **Builds:** the complication and Smart Stack card with today's pick, a prompt update when the pick changes, a sore spot's history chart, messages shown only once, large text and VoiceOver labels, and the owner's list of annoyances.
- **Done when:** the watch face shows the new pick shortly after it changes on the phone, and [gate 1](#gate-1-is-the-daily-pick-good-enough-to-rely-on) passes.

## Recording runs: steps 44 to 48

How it works is in [running.md](running.md), and the screens are in [ui.md](ui.md#during-a-run). Steps 44 and 45 are ready to build.

### 44. Steady runs, recorded by our own app

Easy and long runs. Runs with steps still open in the Workout app until step 45. Three pull requests, and the first two can start before step 7 is merged:

1. **The package** `apple/RunRecorder`: `RunFollowing` with its tests, `Recorder`, and `make run-recorder`. The page for [S10](running.md#the-test-on-a-real-watch) in the test app, with "Crash now".
2. **Storage:** the kind `run_session` in the next free migration, with its schema and merge rule, also in the server's list. `RunDetails.mostKm` in `Core`.
3. **The watch app:** Start, outside or treadmill, the [run screen](ui.md#during-a-run) with its controls page, "Something feels wrong", the end with [the piece going in](ui.md#a-piece-goes-in), recovery at launch. Our own runs first among [copies](architecture.md#duplicates-and-other-apps), and `PickID` read back. The background modes and permission texts in [the setup list](running.md#from-start-to-saved).

- **Done when:**
  - G1 to G7 pass on the Mac. After a cut at any line, a run goes on from its log.
  - In the test copy on the watch simulator: an easy run goes from Start to the piece going in, closing the app in the middle loses nothing, and the workout is in Health once, also after saving twice.
  - A sign under "Something feels wrong" ends the run, and no run is offered after it on either device.
  - No record, log or export has a field for a position.
  - S10 passes on the real watch. Step 45 doesn't wait for it.
- **Owner:** S10, 25 minutes.
- **Left over:**
  - A short copy that Health replaces by itself may leave its route behind.
  - Setting a log aside fails without a word if there is an `.unread` file with that name.
  - A run started right after launch doesn't wait until the lifts have looked for their session.
  - If Health only has errors for both at launch, and the runs find a lift's session in a later look, the lift gets it at the next launch.
  - If Start turns up an older run that was lost, today's run counts as started until that question is answered.

### 45. Steps from the plan

Two pull requests. The first needs no Xcode and can start now:

1. **`Core`:** `role`, `target` and `tap` for a step, `QualitySession` as a list of sets, and the [fast finish](running.md#kinds-of-runs) of a long run with its setting. Older picks and snapshots still open.
2. **The watch app:** the repeats, recovery and steps screens, [cues](running.md#cues), skip, one more, run-walk, the effort question, and parts saved in Health. From here on every run uses our recorder.

- **Targets** are the heart rate limit or a feel, until step 46 brings paces.
- **Done when:** G8 to G13 pass. In random weeks a fast finish never makes a long run longer, never comes on a day that rules out a quality run, and comes at most once a week. In the test copy, a run with repeats can be done to the end without touching the watch, and the phone has each part afterwards.

### 46. Every kind of hard session, and own paces

- **Builds, in `Core` first:** [the kinds](running.md#kinds-of-runs), [which one comes next](running.md#which-hard-session), and [paces from own runs](running.md#paces-from-your-own-runs). Then "Another kind today" on both devices, and reading the best stretches of the last 84 days with the code from step 27. No record cards, which stay after gate 1.
- **Done when:** the example with a 30:00 5K gives its two ranges. Over random weeks, no kind breaks a limit that a quality run keeps today, and none comes before its row in the table allows it. Without a result there is no pace, only a feel.

### 47. A run's page on the phone

- **Built:** [a finished run](ui.md#a-finished-run) opens from Today and the week. The phone reads splits and heart rate from saved parts and Apple Health when available.
- **Done when:** invented runs with a skipped repeat, one added, an early end and a sore spot each read right, and a run recorded by the Workout app shows what it has.

### 48. Pacers and extras

- **Builds:** [pacers](running.md#pacers) for races and time trials, an optional voice, the Action button on Ultra for the next step, and typing a treadmill's distance. Each can ship alone.
- **Done when:** on an invented 5K with GPS 1% long, a tap at each marker brings the finish within 3 seconds of the target.

### 49. Start from the past

- **Builds:** reading [everything older](architecture.md#everything-older) from Health, a StrongLifts file from the phone, [what opens when](recommendation.md#what-opens-when), a [run without a plan](running.md#a-run-without-a-plan) and a lift without a pick, and [what the screens say](ui.md#waiting-for-the-past) until the past is enough.
- **Done when:** importing twice makes no doubles, and an import that was cut goes on. A step stays closed one day short of what it needs. While everything is closed, a stop shows and rules out a run on both devices, and a run and a lift are recorded once. "There is nothing older" never opens the score.
- **The opening:** [one button, and no forms](ui.md#the-opening). The weeks of the past fall into place as they come in. The week starts as a guess from them and follows what the user does. Later questions are only those that a limit depends on.

## Release 2

### 11. Race plan rules

- **Rounding:** the forecast uses the same rounded distances as real runs, and on the way to a race those are [finer](recommendation.md#quantities). Extra miles do raise the next week's start, within the caps, because each week starts from what was actually done.
- **Builds:** race needs, [what a race adds](recommendation.md#what-a-race-adds) to the mix, the build-up, also for someone who has never run, cutbacks, taper, verdicts and offers, injuries in the forecast, best-effort plans, race day, R13, predicted times, and falling behind. The best efforts it predicts from are an input, worked out in [step 27](#27-record-rules).
- **Done when:** the [build-weeks table](recommendation.md#is-there-enough-time), worked examples 9 to 11 and 15, and the finish-or-target table pass. A race never adds more than its table says, and the mix is unchanged after it. No rule shortens a race. No training run breaks the cap. Adding an injury never improves a verdict. With a `stop`, no race plan is written.
- **Left over:**
  - With a `derived` that is 1 to 3 days old, the pick differs on about 8% of days, by up to 1.2 km, though the [contract](recommendation.md#engine-contract) says never.
  - `RaceAdvice.tooFar(ratio: .infinity)`, for a race with no run before it, can't be written as JSON.
  - From the review, still to look at: weeks that shrink while a bone heals (cause unknown), sore spots left out of the forecast's cap, free days from Monday to Friday only, the 30-day cap after a marathon, only the latest race counting for easy weeks, and 20% growth after an old break.
  - The first session at race pace shows a pace, though [running.md](running.md#paces-from-your-own-runs) says the first two of a kind go by feel.
  - In a rare case after a break, a verdict gets better with fewer runs.
  - The quality run takes the first day it may, not one with more time. With 20 minutes on weekdays it ends up on the weekend, and the long run on a short day.
  - `isLate` counts the weeks before a session with `calendar.builds`, also when `addWeeksNeeded` tries another number of weeks.

### 12. Goal and week screens

- **Builds:** the [week and past weeks](ui.md#the-honeycomb) and Rearrange, adding a goal and seeing what it adds to the week, the verdict with its number and offers, accepting the risk with the exact text shown, the week on phone and watch, moving a session, and race week and race day on the watch.
- **Done when:** invented stories for on track, thin, too tight, on hold and best effort can each be opened on both devices, and so can a week and past weeks with no runs in them. Changing the date asks for the risk again. A missed long run moves by at most 2 days, or is dropped with a reason.
- **Left over:** past weeks, "Training for a race?" in setup, dragging in Rearrange (a button and a list do it now), and a notice when the verdict changes.

### 13. Dropped

It would have listed runs ahead in Apple's Workout app. [Our own recorder](#recording-runs-steps-44-to-48) starts any run of the week.

Then [gate 2](#gate-2-is-the-race-plan-believable).

### 24. Everyday food rules

- **Builds:** [everyday mode](food-and-weight.md#everyday): hints F1 to F4 and how they fade, and the carb line on runs of 90 minutes or more. No logging, and no weight until step 26.
- **Done when:** examples N1, N3 and N4 pass, and N5 with weight given as input. No hint shows twice in a day or more than three times in 7 days. The workout in the pick is the same with and without food.

### 27. Record rules

- **Builds:** the rules on [the records page](records.md), as pure code, except test days (step 30).
- **Done when:** its worked examples pass as tests. Invented runs with one sample every few minutes, a gap, a pause or a jump in position never give a false best. A pick is the same with and without any records.

### 28. Record storage

- **Builds:** the kinds `run_effort` and `result` from [the list](records.md#data), in a new migration, with their schemas and merge rules.
- **Done when:** both are in the export and come back the same. A deleted result stays deleted after a sync or an old import. A run read twice is one row. An export from before this step still opens.

### 29. Records on the phone

- **Builds:** the History tab with only [Progress](records.md#where-it-shows) in it, reading old runs from Health in the background, and the one line after a run. Lift bests are typed in until step 23.
- **Done when:** in the simulator, a runner with three years of invented runs sees their bests without typing anything, and someone who has never run sees no running card. The reading can be stopped and goes on later. A run made with a sore spot open shows the check-in first.
- **It doesn't hold up gate 2.**
- **Built with it, ahead of step 23:** lift bests from logged and imported sets, because lifts were there first.
- **Left for later:** the line on the watch, and the mark in past weeks.

### 41. Optional logs: rules and storage

- **Builds:** [which question is on when](food-and-weight.md#optional-logs), the sentence about drinks and the two messages. The kinds `day_log`, `week_food` and `log_setting` in a new migration, as the first records that [aren't sent](food-and-weight.md#for-builders). Step 26 uses the same way for weight.
- **Done when:**
  - Every pick, and the picture of the week, is the same with any log and with none.
  - Sync, the server's schemas and the watch refuse all three kinds, with a guarded test. They come back the same from a saved copy, and are missing from one saved without them. A new phone that syncs with the server doesn't have them.
  - An unanswered question is a missing field everywhere. A changed answer replaces the old one.
  - The sentence about drinks appears only after "1 or 2" or "3 or more". The drinks message appears once at 8 of 14 days, not at 7, and not again the next evening. Unanswered days don't count.
  - With a cut and the daily log both on, there is one protein question and no weekly one.

### 42. Optional logs on the phone

- **Builds:** the card on Today, the Settings page with "Never show this", the answers in History once step 23 has it, both messages with their help page, and keep or delete when a log is turned off. In no gate.
- **Done when,** in the test copy: with nothing turned on, no screen but Settings mentions a log. The day takes one tap, and all three answers three. A hidden question is on no screen. No answer is in a synced record, a pick, a log file, or on the watch.

### 43. Say more

- **Start it only if** the log from step 42 is still used after a month.
- **Builds:** the text field, Apple's model on the phone with only the open questions, suggestions to confirm, and the note without suggestions where the model isn't there.
- **Done when:** a suggestion that wasn't tapped saves only the words, and a question that is off gets no suggestion. On a real phone with 40 invented sentences, 36 are right or left open, and no drink is made up. The sentences include "no beer today", someone else's wine, alcohol-free beer, yesterday's drinks, a whole bottle, and other languages. In airplane mode it works the same. With Apple Intelligence off, the note is still saved.
- **Owner:** 10 minutes with the 40 sentences.

## Release 3

**No real lift goes into our app until step 21 is done**, because sets then exist nowhere else.

### 14. Lift rules

- **Builds:** everything under [Lifting](recommendation.md#lifting): which workout is next, next weight, top and back-off sets, ramp sets, added weight and assistance, loadable weights, warm-ups, rest, time budget, light lifts, gaps, and swaps for pain.
- **Done when:** L1 to L14 pass, and the lift contents of worked examples 5 and 6. Over hundreds of invented sessions, no weight is ever one the user can't load, and pounds and kilograms don't drift.

### 15. Lift log that can't lose a set

- **Builds:** the [event log](architecture.md#lift-log), sessions built from it, routine versions, tracks, and editing old sessions.
- **Done when:** the same events in random order, or twice, give one result. Stopping after any single event and reloading loses nothing. Every row of the phone and watch disagreement table is a test. A logged set is never hidden. The export from step 4 now covers lifts.

### 16. Server

- **Builds:** sync, export, delete, health, devices that [sign in with Cloudflare Access](architecture.md#sign-in), nightly backup to R2, and restore, as in [architecture.md](architecture.md#server). Two environments: **lab** for invented data and **live** for real data, with separate buckets.
- **Operator jobs** need their own way in: register a device, back up now, restore, switch store, delete a store, and revoke a device. They need a sign-in with Cloudflare Access, and a separate operator key that no device ever holds. Each use is logged. See [operator access and restore](architecture.md#operator-access-and-restore).
- **Limits:** wrong operator keys are limited by source, and never lock out the right one after the sign-in. Requests and records have a size limit in bytes. Answers with data are never cached.
- **Warnings:** the app shows a notice when a device was added, and when the number of records drops between two backups.
- **Restore only ever writes into a new, empty store.** It never overwrites. Switching the user over to the restored store is a second, separate command.
- **Done when,** in local tests: an unknown or revoked device fails, as does a person's sign-in in place of a phone's and the other way around, and guesses at the key are limited. One user can't read another's data. The same change sent twice counts once. A stale change is returned, not applied. Delete removes the rows, devices and backups. Backup, restore and export give the same file. Restoring into a store that has data is refused. No log line contains a record's contents. One command runs "fill, back up, wipe, restore, compare" on the Mac.

### 17. StrongLifts file reader

- **Builds:** the [parser and preview data](architecture.md#importing-stronglifts-history).
- **Done when:** the invented files pass: six sets, a repeated exercise, kilograms, a bad date, an empty weight, missing times, unknown columns. A second run adds nothing. Undo removes the whole batch and nothing else. Every row that was not read is counted and shown.

### 18. Lift test app on the real watch

- **Builds:** a bare lift session on top of the real log from step 15, with three invented exercises. Starting, recovering and ending the session is the code from step 44.

| Test | What the app does |
|---|---|
| S5 | Plays rest haptics for an hour and records planned and actual times. Repeats 10 minutes in Low Power Mode |
| S6 | Counts sets logged by Double Tap and the Action button, wrist up and wrist down |
| S7 | Shows delay, order and reconnects while the owner walks away from a locked phone |
| S8 | Has a "crash now" button. Then compares the sets before and after |
| S9 | Opens the StrongLifts file and shows column names, units and patterns, such as "reps look like 5.0". No names, dates or weights |

- **Done when:** each has an answer in architecture.md. If S5 fails, the [reminder at the end of a rest](ui.md#rest-and-its-reminder) uses a notification with the wrist down, also during a session. If S6 fails with the wrist down, the promise becomes "with the screen awake".
- **Check speed here too:** with this bare version, time wrist raise to logged set. If it is slower than StrongLifts, fix it before building more.

### 19. Workouts and gym setup on the phone

- **Builds:** exercises, bars, plates and dumbbells, workouts A, B and so on, set styles, substitutes for pain, and time budget.
- **Done when:** an invented two-workout routine with a top set, back-off sets, a rep range and an assisted exercise can be entered in one sitting, and the start screen shows weights that can be loaded.

### 20. Watch lift logger

- **Builds:** everything in the [speed table](architecture.md#speed-requirements): log, missed reps, rest, weight change, undo, skip, stop early, finish. Also crash recovery, the workout and effort saved to Health, and working out the next workout with no phone.
- **Done when,** in the test copy: a whole invented workout takes one tap per set done as planned. With the phone off, A then B can be done, and both arrive later. A forced crash loses no set. The workout appears in Health once. Each set is on disk before the haptic, within 100 ms on the owner's watch.
- **Left over for the next build:** times that VoiceOver reads well, and the Action button. Also from the review: a workout of another app that overlaps a lift for only a minute, an effort that is changed after it went to Health, a day with less time than the lift takes that doesn't say so, and a haptic for a tap that was ignored.

### 21. Server live, phone syncing, restore tested

1. **Built first, with invented data:** [encryption with our own key](architecture.md#encryption-with-our-own-key) (done), [phones that sign in with Cloudflare Access](architecture.md#sign-in) (done on the server), a check in CI that the Worker binds only to its own storage (done), and [the release script](architecture.md#releasing-the-server) (done). On the phone (done): [sync](architecture.md#between-phone-and-server), with a place for its service token in the Keychain. Still to build on the phone: showing the server's notices, and deleting the account from the app. That delete must also forget the user's ID (`server.user_id` in the phone's database), or a new account after it counts as someone else's and is refused.
2. The owner goes through [the runbook](../server/live/README.md). On [an address that nothing else can move](architecture.md#releasing-the-server), its script makes the servers, the buckets, the keys and [Cloudflare Access](architecture.md#operator-access-and-restore), with [two applications](architecture.md#releasing-the-server) each for lab and live, one for phones and one for the operator. It also makes a service token for each phone. None of the real names go in this repo. The release script passes them, and accepts only `https://<name>.cloudflareaccess.com` for `ACCESS_TEAM`, with no slash at the end.
3. **OK 4:** deploy lab. Before the applications are there, the Worker itself refuses every route but health. Then the test copy is registered, syncs an invented story, and is wiped and restored. An operator route refuses the key without a sign-in and also with a phone's, and a phone never sees a login page.
4. Deploy live, empty, and open `/v1/health` once, which starts the hourly timer. Check that it shows a finished backup the next morning.
5. Before OK 5, the owner has decided how long backups stay after a delete: 30 days (`BACKUP_DAYS_AFTER_DELETE` in `server/wrangler.jsonc`). The Cloudflare login must have a passkey, recovery codes kept safe, no other members, and a billing alert. The reminder to save a file stays on after the server is live, as a copy outside Cloudflare. Deleting in the app also clears the phone and watch.
6. **OK 5:** the real app is registered and sends its data, from [the list that `Store` keeps](architecture.md#what-still-has-to-be-sent).

- **Deploy only by hand,** with [the release script](architecture.md#releasing-the-server), and never with an old `server/target`. `worker-build` doesn't check the tools it downloads. `tools/ci/install-worker-build.sh` does that for it, in CI and on the owner's Mac.
- **In lab, force a panic once,** with a build made for that, and look at Cloudflare's logs. Of the panic itself they may show only a file and line.
- **The app shows** when it last synced and when the last backup finished, and warns after 2 days without either.
- **Done when:** a full restore works in lab, also with only the owner's saved copy of the data key. In lab, the stored records and backups can't be read without it. On live, counts on the phone and server match, two nightly backups have run, and a revoked phone gets nothing.

### 22. Import, then the first real lifts

- **Order:** import first, so our app has the right starting weights. Then log every lift in one app only. If gate 3 fails, at most a few workouts have to be typed back into StrongLifts.
- **Done when:** the owner has confirmed the preview, the mapped exercises and the starting weights, and 4 real lifts are in with nothing lost.
- **Owner:** **OK 6**, on a fresh export.

### 23. History, charts, phone view of a lift

- **Added by the owner:** a lift starts and is logged on the phone too, with or without a watch, and both show the same during it. The rules, saving and sync [are built](architecture.md#one-lift-on-the-phone-and-the-watch). So are its [screens](ui.md#lift), in every build. Nobody has tried it on a real phone and watch yet **[S7]**, and until then it isn't finished. What is known to be missing is [named](architecture.md#what-one-lift-on-both-doesnt-do-yet).
- **Builds:** history list, calendar, workout detail and editing, charts per exercise, [lift bests](records.md#lifts) from logged and imported sets, notes, CSV export, the live view on the phone, and logging on the phone when there is no watch.
- **Done when:** every row marked Keep in the StrongLifts table can be shown, and [gate 3](#gate-3-can-stronglifts-go) passes.

## Release 4: later

**Before anyone but the owner trains by the app,** a sports physio or doctor reads the [pain rules](recommendation.md#pain-and-injuries), and what they find is fixed.

Losing or gaining weight comes first, in steps 25 and 26 below, then step 30. The rest isn't broken into steps. Candidates, in rough order: Live Activity, editing warm-ups, a web view, more users, and an App Store release. Each starts with the question of whether anyone needs it.

### 25. Cut and gain rules

- **Builds:** everything under [a cut or a gain](food-and-weight.md#a-cut-or-a-gain): verdicts, the race check, sore spots, reading the scale, the check-up and how it ends.
- **Done when:** N6 to N18 pass. No cut runs with a suspected bone injury, in the last 4 build weeks, or to a target under the floor, whatever the order of events. A cut never improves a race verdict, and adds no daily rule. Missing weigh-ins never count as a steady weight.

### 26. Cut and gain on the phone

- **Builds:** starting and ending one, the evening tap, the weekly look, the check-up, weight from Apple Health, and "Use my weight" for everyday mode. It comes after the first real lifts, so lifting doesn't wait.
- **Done when,** in the test copy: a cut can be started, paused, ended by hand and ended by each limit. No weight appears in a synced record, a pick, a log, on the watch or in the picture of the week. In everyday mode nothing asks for food or weight.

### 30. Test days and jump files

- **Builds:** [test days](records.md#safety): what each needs first, what it takes the place of, and when it drops out. Then the reader for a [file of jump results](records.md#reading-a-jump-file), but only once the owner has looked at a real one. The two can ship apart.
- **Done when:** a sprint with a sore calf is refused with the reason, a result past the distance cap sets no next mark, and a test on a day made easier is dropped and not moved. Over thousands of random weeks, a test never adds a session, never breaks the distance cap or the spacing, and is never offered in any state on the "not offered" list. An invented jump file read twice adds nothing the second time, and no name from it is stored.

## Measuring: steps 50, 51 and 31 to 37

What each does, the invented signals and the pass marks are in [measuring.md](measuring.md). None of these holds up a gate or another step.

**The order:** 50, then the camera (31 and 35), jumps (33, then 51), the watch (34), and watch and camera together (36). The program from step 50 can take a jump clip early, because it reads frames and their times the same way. The [real tests](measuring.md#the-real-tests) of the camera can be done with the app's own result screen, so step 32 doesn't come before 35. **Built of step 35 so far:** [reading and measuring a video on the phone](measuring.md#one-version-for-the-mac-and-the-phone), and the [screens for it](ui.md#lift). Saving is missing, and so is the [first real try](measuring.md#the-first-real-try).

### 50. Power cleans on video, on a Mac

- **Builds:** a [small Rust program](measuring.md#running-the-mac-program). It takes a video filmed from the side, and gives [the numbers for each rep](measuring.md#the-power-clean-first) and a drawing of the path with the lifter's side marked. The measuring is a [crate of its own](measuring.md#one-version-for-the-mac-and-the-phone) that never opens a video, and the program only reads the file and writes the report. Step 35 brings the same crate to the phone.
- **The first video is drawn,** so its true numbers are known. Then the owner's own, at 240 frames a second, also measured as 120 and 60.
- **Private:** the owner's videos and their numbers stay in a folder outside the repo. The program sends nothing anywhere, and refuses to write into a repo.
- **Done when:** C1 and C2 pass, a real video gives numbers or a plain reason why not, and three example answers from Claude, for invented reps, keep to [the rules for coaching](measuring.md#coaching).

### 52. Three levels of intensity

- **Builds:** [Relaxed, Normal and Aggressive](recommendation.md#how-much-to-train): the setting, what each level changes in the week and the day, and the line that says why. Beside it, [what you like and what is only needed](recommendation.md#what-you-like-and-what-is-only-needed). It comes before the rules move to Rust, so that they move once.
- **What it changes on Normal:** only what follows from the [load of a lift](recommendation.md#lifting-load), which came with it. Hours at home with few sets no longer count as more training than usual, and an imported lift without a length has a load now.
- **Left over from counting walks and short runs by size:** the week strip shows a short jog as rest, the text for Claude has no effort for a walk, and on a day off the ride that the user likes is offered even after a much bigger week than usual.
- **Done when:** the four example weeks are vectors. A level alone never changes the number, length or weight of lifts. Normal gives every pick of today, unchanged. On no level does a pain rule, `run_cap` or a missing score let more through than on Normal. A change of level counts the same day, and nothing that was done is lost.

### 53. Lifting at your own pace

- **Builds:** [the load of a lift from its sets](recommendation.md#lifting-load), which came with step 52. Then [a lift that stays open for hours](ui.md#a-lift-with-long-breaks), and a quiet timer for the rest between sets, shown with each set.
- **Left:** "Go on with this lift", for one that was finished earlier the same day. The log can do it already (`resumeLift`).
- **Done when:** the same 13 sets give the same load in 45 minutes and in 3 hours. A lift in two parts on one day is one lift, with no set lost or doubled. An imported lift never gets a rest time. No long break causes a notification.

### 54. Metrics up front

- **Order:** right after the workout override, beside the move of the rules to Rust. It reads and shows, and changes no pick.
- **Builds:** breathing rate, blood oxygen, wrist temperature and VO2 max from Health, for the past too. [The six, VO2 max and the widget](metrics.md#what-comes-first).
- **Done when:** a night without one of them shows a dash, never yesterday's. The widget shows no number on a locked phone. All six and VO2 max are on the first screen of Body.

### 55. Health data to a place of your own

- **Order:** after 54, which reads the same kinds. It doesn't need our server.
- **Builds:** [the sender](metrics.md#health-data-to-a-place-of-your-own), and a small receiver in the tests. The dashboard's side is built in its own repo.
- **Done when:** with invented data, a week without a connection arrives complete and once. Another host, plain HTTP and a redirect are refused. The key is in no log, copy or export. A kind that is switched off is never sent. After 2 days without a delivery the app says so.
- **Reviewed by an agent that wrote none of it.** Real data goes out only after OK 8.

### 56. Load, trends, the day and two ages

- **Builds:** the rest of [the table](metrics.md#what-comes-first), and the question of the two weeks on the page of step 9.
- **Done when:** the paper's example gives its blood age, and eight of nine values give none. Then the [two weeks beside Bevel](metrics.md#bevel).

### 57. Load per muscle group

- **Order:** the rule goes straight into the Rust core, after the load rules have moved and with step 53. The page comes with step 56.
- **Builds:** [the load, the usual and "still tired"](recommendation.md#load-per-muscle-group), from logged and imported sets.
- **Done when:** an imported history gives a level on the first day. The same sets give the same load, however long the lift took. With tired legs no quality or long run is picked at any level. No pick gets harder than without this step. A set without a rating never counts as easy only because the rating is missing.

### 61. The rules in one Rust core

- **Builds:** [the core](architecture.md#the-rust-core), one rule at a time: pain first, then the log and the limits of a day, which are both done, then the bounds of the settings, the recovery score and the plan of a week, then the rest.
- **Also built:** [a last gate for runs](architecture.md#what-is-proved), with proofs for distance, load, missing data and missed days. Before the app asks it, the code that fills it in needs its own tests, and the owner decides about the one place where it is stricter than the app.
- **Order of the parts for pain:** the rules in Rust beside the Swift ones, which is done. Then joined to Swift with UniFFI and built for the watch and phone, first in a simulator. Then the apps use them, and the Swift ones go.
- **Done when,** for each rule: the stories and the many invented cases give the same in both, on Linux and on a watch. No limit changes on the way: a mistake found in the Swift rules is fixed in both, as a change of its own.
- **Before the Swift pain rules go,** the comparison also needs:
  - every day of a story in place of three, so that a cap lifted a day early shows
  - the exact edges: a visit that ends yesterday, today and tomorrow, a quiet sign as it runs out, and days off, worse days and unsettled days one below and one at their limit
  - an error for every field in the file that Rust doesn't read, also inside a list of cases
  - each of the 89 planted mistakes that nothing noticed: caught, or shown to change nothing.
- **To settle in Swift first:** `suggestVisitDays` of 0 divides by zero, counting on the last day of the calendar never ends, and two visits with the same ID and time have no fixed order. No setting or screen of the app leads there today.

### 62. All readings on the user's own server

The server is [the home of the whole record](architecture.md#what-the-server-is-for), so every other reading from Apple Health and body weight go there too. In this order:

1. **One value a day for each kind,** as the phone keeps it in `health_day`, with its unit and the lowest and highest. No single sample and no route. A day that changes is sent again and counts once. What the user deletes in Apple Health is deleted on the server too once the app has read it again, and never comes back from there. If much is missing at once, the user is asked first. At most 15,000 go up in a day. [How it works](architecture.md#a-value-for-each-day).
2. **The page that turns the server on names all of it.** For someone who said yes to a shorter list, nothing more is sent until they say yes to the new one. What they said yes to goes on.
3. **The server is up,** and a restore was tested there with invented data (step 21).
4. **Body weight,** with [guards of its own](#body-weight-the-guards-that-replace-the-old-ones).

- **Built so far:** 1 and 2, with invented data. The server isn't live and nobody was asked, so no phone sends anything. Body weight is only designed.

- **Done when:** with invented data, years of days arrive once and complete, also after a week without a connection. A deleted day is gone on both sides. A new phone gets them back, and hears of a sore spot before the first of them. An older server that doesn't know them loses nothing. A backup with them was restored.
- **Reviewed by an agent that wrote none of it.** Real data only after OK 5 and the yes on that page.

#### Body weight: the guards that replace the old ones

Today the weight is in `weight_day`, a table on the phone that no record is made from, and sync and the server refuse it by name. With it are [nine more that give it away](health.md#what-gives-the-weight-away), alone or with another reading: body mass index, lean mass, body fat, waist, hips, resting and active energy, physical effort and running power. All ten go together, or none does.

**First the owner agrees to new words in `AGENTS.md`,** which now has "weight staying on the phone" among the tests that nobody may drop. Proposed: "weight going only to the user's own server: sealed, after a yes that names it, and never into a log, a pick or its reasons, the watch, or an answer without its own switch". Then it is one small change. The new tests come first, and the old guards go in the same pull request, not before.

| Guard | How | Test |
|---|---|---|
| **A kind of its own** | `weight_day` becomes a record that takes only these ten names. `health_day` goes on refusing them, so that door stays shut, and no yes, switch or list that covers the other readings covers the weight by accident | The cases in `vectors/records.json` stay as they are. New ones: `weight_day` takes the ten and refuses every other name |
| **Its own yes** | The next number in `Kind.serverList`, and its own words on the page. A yes to an earlier list sends no weight, and everything else goes on without it | `onlyWhatTheySaidYesToIsSent`, once more for this list |
| **Sealed like the rest** | Nothing to build: a store seals every record, whatever its kind, and each backup too | `npm run restore-check` searches the disk and everything the Worker prints for an invented weight |
| **In no log** | Nothing to build: only counts, times and IDs of stores and devices are logged. The kind isn't either | `server/test/logs.test.ts`, with an invented weight, also in a record that is refused |
| **Never in a pick or its reasons** | The rules have no input for it, in Swift or in Rust, and get none. That a cut is on, and its dates, is all they know | The same day with a weight of 60 and of 120 kg gives the same pick, byte for byte, with its reasons and what it was made from |
| **Not on the watch** | It isn't in `Exchange.kinds`, and the watch's database refuses it | `readingsAreInNoCopyAndNotOnTheWatch`, with this kind |
| **In no answer without its own switch** | `Never` in `server/crates/tools/src/listed.rs`. It opens later, in a change of its own, and only under the switch `weight_and_food`, which is off by default. The text to share with Claude never has it before that | The test that compares that list with the schemas, and one that no tool answers with it while the switch is off |
| **Deleted is gone** | As for the other readings: no older version on the server, only the note that it was deleted | `server/test/history.test.ts`, with this kind |
| **In no saved copy** | The phone's own files leave it out, like the other readings. The server's export and backups have it, because they hold everything that is there | `readingsAreInNoCopyAndNotOnTheWatch`, with this kind |

The migration makes records of the rows in `weight_day` that are there, as version 9 did for the others, and loses none. The server is released before the app that sends it. Weight goals, food answers and the daily log stay on the phone, and get their own guards later.

### 58. Plan with Claude by copy and paste

- **Built so far, and not shown yet:** [the page that asks](questions.md#the-page-that-asks), in the opening and in Settings, and the text to share. They are only in debug builds with invented data. And [the reader](planning.md#what-the-reader-reads) of a pasted plan, in the Rust core, which no app uses yet. The check of each day is there too and joined to the phone, all but the smaller version of a day ([how far it is](planning.md#how-far-the-check-is)). When the page is shown is the owner's decision.
- **Order:** once the daily plan and the load rules are in Rust, because the check of a week uses them. Before the other rules move.
- **Builds:** [the check of each day](planning.md#what-the-check-says), in the Rust core. The page that asks, the text to share, the page with the week, "Use this week", and the way to the watch.
- **Done when:** the example week is read whole. A proposal over the cap, on a sore spot, on tired legs and after a day that isn't known gets the right word, as vectors. A line that isn't clear is never guessed. Nothing changes before the tap. A week that was accepted still gets easier on a bad morning. The shared text has nothing from a group that is off.
- **Reviewed by an agent that wrote none of it.**

### 59. Plan with Claude inside the app

- **Builds:** a new yes on [the page that asks](questions.md#the-page-that-asks), because the app then sends by itself, the key in the Keychain, the tools of `server/crates/tools` on the phone, and `propose_week`.
- **Done when:** with invented data, ten conversations end in a proposal that the check can read. No tool but `propose_week` writes. A pasted sentence that gives Claude orders changes no limit. Without a key or a connection the page says so, and the week goes on.

### 60. Plan from the Claude app

- **Builds:** the MCP route with the same tools, behind Cloudflare Access, and proposals in sync.
- **Started early, with invented data only.** The server's half is there: [the route, the sign-in and the yes](architecture.md#claude), [the two tools that propose](planning.md#what-a-proposal-can-say), and the records `proposal` and `proposal_answer`. **Still to do:**
  - tests of the route through the Worker: who gets in, the yes and its switch, somebody else's records, the limits, and the log;
  - the check of step 58 behind `SuggestionCheck`. The phone has [the suggestion and what using it does](planning.md#what-is-used), and [the page that asks](questions.md#a-new-yes-for-the-connector) in Settings, all in debug builds with invented data;
  - changes to single exercises in a lift, which can't be used yet;
  - the third application of Access and the link in the release script.
- **Done when:** in lab with invented data, a proposal from the Claude app on a phone reaches our app and, after the tap, the watch. Another person's records can't be opened. After the switch is off, the next call is refused.
- **Reviewed by an agent that wrote none of it.** Real data only after OK 5 and the person's yes on the page.

### 51. Jumps with a run-up

- **Builds:** two new kinds of jump, off one foot and off two, typed in as a touch height first. Then [hip rise from video](measuring.md#jumps-with-a-run-up), with a known length at the takeoff spot, and time in the air as a check.
- **Early, on the Mac:** the program from step 50 takes a jump clip and shows both numbers side by side. The frames are picked by hand.
- **Done when:** M8 is answered. An invented jump that lands 15 cm low gets the right hip rise and no height from its time in the air. A jump with an open sore spot in the legs isn't offered.

| Step | Done when |
|---|---|
| 31 | [J1 to J6 and V1 to V10](measuring.md#31-the-math) pass, on the Mac and on Linux. It has no dependency and reads no clock. The package is part of `make check` |
| 32 | Each [real test](measuring.md#the-real-tests) can be done from one page, which shows pass or not, counts and errors, and nothing about the person. Clips and motion are deleted from the page, which has nothing to do with the [motion of real lifts](measuring.md#raw-motion-of-lifts). The [personal-data check](#personal-data-check) also refuses motion recordings and trained models, as it already does video |
| 33 | In the test copy, a jump is filmed, picked and saved in under a minute. The file is gone after the result, after a crash, and after going back without saving. Without the camera permission, typing still works. M1 and M2 are answered |
| 34 | A set is on disk before its motion is looked at. With the feature off, no motion is read. The motion of a lift [may be kept](measuring.md#raw-motion-of-lifts), and synced to the user's own server once that is live (decided by the owner on January 2, 2027). The switch, the limits and the delete button are there, and so is the recording. No speed changes a next weight: the lift rules give the same answer with and without it. M3 and M7 are answered |
| 35 | It works with no watch at all. A plate that isn't found gives no speed. The [filming screen](measuring.md#on-the-filming-screen) has a live level for tilt and lean, and says when the plate doesn't fit or isn't side-on. The angles are saved with the clip's numbers and corrected in the math. M4 and C6 are answered |
| 36 | With the watch missing, late or on another set, the camera's number stands. M5 and M6 are answered, and joining is left out if M5 fails |
| 37 | The new model passes the test the old way failed, on people and places it never saw. No clip and no model trained on private clips is in the repo |

## The speed test

The [speed table](architecture.md#speed-requirements) is the list. The owner does the same short workout in both apps on their own watch: 3 exercises, 3 sets each, in the current StrongLifts version. The StrongLifts part can be a normal real lift, so no fake sets land in its history.

| Measure | Pass |
|---|---|
| Taps for each action in the table | No more than StrongLifts |
| Wrist raise to logged set, middle value of 10 sets | No slower than StrongLifts, from a video of the wrist |
| Set saved before the haptic | Within 100 ms for every set, from our own log |
| 20 sets in a row, wrist down between them | None lost, none doubled |
| Changing a weight and undoing a set | No slower |

## The restore test

Done with invented data in step 21, and again with real data before gate 3.

1. Take last night's backup copy, not a fresh one.
2. Restore it on the live server [as a copy](architecture.md#operator-access-and-restore), into a new, empty store with a user of its own. The owner's store and account are not touched.
3. Make a new [service token](architecture.md#sign-in) for the test copy of the app on the owner's phone, register it for that user, and let the test copy sync from nothing.
4. Both apps show the count of each kind of record and a short checksum, up to the backup time. They must be the same. The owner also looks at three lifts in both.
5. Delete the copy's store and the test app, since both now hold real data. Also delete the test copy's service token at Cloudflare.

## Checking against real history

The rules need a check against real data, without that data ever reaching an agent or the repo. So the check is a page in the app, not a script.

- **What it does.** It reads about 150 days from Health and replays the last 90 mornings, each with only what was known that morning. Past feel and pain are unknown and left out.
- **What it shows:**

| Section | The owner checks |
|---|---|
| Nights | Right day, one source, sensible hours |
| Runs | Each run once, right length, races marked |
| Scores | The share under 55 and under 35. The rules expect about 1 in 3 and 1 in 8 |
| Picks beside what was done | Nothing plainly too hard or too soft |
| Distance cap | Would it have blocked runs that went fine? |

- **How problems come back.** The owner marks a day wrong and picks a reason from a list. "Copy summary" gives counts only, such as "nights: 88 read, 2 marked wrong day". It has no dates, readings, distances or areas.
- **How they get fixed.** An agent invents a case with the same shape, sees it fail, fixes the rule and keeps the case as a test.
- **Tuning stays on the phone.** If a setting is changed to suit the owner, it is saved in the app's settings. The repo's defaults change only for a reason that holds for anyone.
- **Agents never** copy the app's database, exports, logs or screenshots off the owner's devices.

## Tests

Light, because there is one user and the design will change. No tests of screens, and no coverage target. These are never dropped or weakened:

| Guards | Steps |
|---|---|
| Pain stops: every sign, no way around it, on both devices | 2, 3, 7, 11, 30, 45 |
| Distance cap and "unknown is not zero" | 2, 3, 8, 44, 45 |
| No run lost or counted twice, and no position in our own data | 44, 45 |
| No lost or doubled set, in any order, after any crash | 15, 18, 20, 34 |
| Export, import, upgrade and restore give back the same data | 4, 15, 16, 21 |
| Sign-in: wrong, used, expired and revoked | 16, 21 |
| Delete removes everything, and only that user's data | 16 |
| Import never guesses and never drops silently | 17 |
| The limits on losing weight, and weight and the logs not being sent | 25, 26, 41, 42 |
| Video, and raw motion of anything but a lift, are deleted, and never in sync, the export or a log | 33 to 36 |
| [Raw motion of lifts](measuring.md#raw-motion-of-lifts): only while it is switched on, all of it deleted with one button, and never in the way of a set | 34 |

A bug that reached the owner gets a test. Everything in architecture.md marked "by hand" is checked on the real devices, in the test copy.

## Personal-data check

For a public repo, CI is too late: by the time it runs, the push is public. So the check runs on the Mac, before the push.

1. **Secret scan** of every commit about to be pushed.
2. **Private word list**, kept outside the repo: names, places, hostnames, account, team and device IDs, the real bundle prefix, race names. It is compared with files, file names, commit messages and branch names. It holds no common words, such as body parts, which would match invented examples. If the list is missing, the push is refused.
3. **File rules.** No `.csv`, Health export, route, database or app export outside the invented fixtures in `vectors/`. An app export is found by its content, also when it is renamed, reformatted, only one record or its body, or rows printed by `sqlite3`. Commit messages are searched for one too. Encoded text, such as Base64, isn't found. No image with location or author data. No team ID or bundle prefix other than the placeholders.
4. **A person's eye, or an agent that knows the private brief,** on every new example, fixture and mock-up: could this be the owner's real training, injury or goal? Tools can't catch that.
5. **Pull request titles, descriptions and screenshots** go through the same check before they are posted.

Commits use a no-reply email address. GitHub's own push protection is on. If something gets through anyway, treat it as public: replace the secret, tell the owner, and only then clean the history.

## CI

GitHub-hosted runners only, which cost nothing for a public repo.

| When | What |
|---|---|
| Every pull request, on Linux | Core tests, the server built and tested, lint, secret scan, file rules |
| Every pull request, on macOS | Storage tests. From step 5, tests of the run plan code and unsigned builds of the phone and watch apps |

- The macOS jobs run only while the repo is public, because macOS minutes cost extra in a private one. If it is private, `make check-mac` covers them.
- CI has no key for Cloudflare and puts nothing live. [Each release](architecture.md#releasing-the-server) needs the owner.
- From step 21, CI refuses a `wrangler.jsonc` that binds to another Worker, or to storage that isn't named after ours.
- GitHub doesn't have the private word list, so CI checks everything but the words.
- Outside contributors' workflows need approval before they run. `pull_request_target` is never used. Actions are pinned by commit.
- [Builds go to TestFlight](architecture.md#uploading-to-testflight) from a GitHub Mac, from `main` or a release tag. Only that job can read the upload key.
- Before each TestFlight build: `make check` passes, and an export from the last version opens in the new one.
- Before each live deploy: a backup has just finished.
- If CI can't start, run the same checks on the Mac and say so in the pull request.
