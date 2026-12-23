# Measuring jumps and bar speed

How the app measures a jump from slow-motion video, and how fast a bar moves, with the watch, the phone's camera, or both. The part down to [Steps](#steps) takes about ten minutes. After it come details for builders and the evidence.

1. **Jumps:** film one in slow motion, pick the frame where the feet leave and the frame where they land, get the height.
2. **Bar speed:** the watch measures it during a normal set, with nothing to set up. A phone on a tripod is optional. It also works alone, and with the watch it covers what the watch can't see.

**These are extras.** A jump can always be [typed in](records.md#jumps), and lifts are logged and planned the same way without any of this.

**A number is only called what a test has shown it to be.** Each method has a [small test](#the-real-tests) with a pass mark set in advance. A method that hasn't passed is labeled "rough": it can't set a [record](records.md) and isn't compared over time.

**Speed never raises a weight and never lifts a limit.**

## Jumps from video

**What the user does.** Phone low and steady, about 2 m away, feet and head in the picture, good light. Tap record, jump, tap stop. The app shows the moment of takeoff, and one slider moves frame by frame. The same for landing. Then: "38.2 cm", Save or Again. The three tries of a day become one result, the best.

**How it works.** In the air only gravity acts. So the time between takeoff and landing gives the height: height = 9.81 × time² ÷ 8.

| Height | Time in the air | One frame off, at 240 a second | At 120 | At 30 |
| --- | --- | --- | --- | --- |
| 20 cm | 0.40 s | 0.4 cm | 0.8 cm | 3.4 cm |
| 30 cm | 0.49 s | 0.5 cm | 1.0 cm | 4.2 cm |
| 40 cm | 0.57 s | 0.6 cm | 1.2 cm | 4.8 cm |
| 50 cm | 0.64 s | 0.7 cm | 1.3 cm | 5.4 cm |

- **240 frames a second is what we use.** 120 is accepted and marked rough. Normal video is refused.
- **The frames aren't the biggest error. The landing is.** Someone who lands with bent knees or flat feet stays in the air longer without jumping higher. Landing with the body 5 cm lower than at takeoff adds about 2.5 cm, and 10 cm lower adds about 5.
- **Vertical jumps only.** For a broad jump a tape measure wins: it's right to a centimeter in ten seconds. Video would need a known length lying exactly in the line of the jump, and a scale 2% off is already 4 cm on 2 m.

### Finding the frames: a ladder

Picking by hand is always possible, and is what every other way is measured against. Each rung is built only if the one below isn't good enough.

| Rung | How | Costs | Moves on when |
| --- | --- | --- | --- |
| **0. By hand** | Slider, frame by frame | Part of step 33 | Always there |
| **1. Rules on Apple's body points** | Vision finds the person in each frame, on the phone. The hips rise and fall on a free-fall curve. That says roughly when the flight starts and ends, and puts the slider there | Part of step 33. No training | [M2](#the-real-tests): if both frames are within 1 of the hand pick in 90% of tries, the app picks and the user confirms. If not, it only places the slider, and rung 2 is worth it if picking annoys people |
| **2. A small trained model** | Looks only at the feet in about 60 frames around each moment, and marks the frame. Runs on the phone with Core ML | [Step 37](#steps): labeled clips, and a few hours of training on a desktop GPU or the Mac | The same test, on people and places it has never seen |
| **3. A language model that can see** | | | Never. See below |

**What we expect of rung 1.** Vision gives 19 points, and the lowest is the ankle. It doesn't see toes, and the toes leave last and land first. So it should find the moment, but probably not the exact frame.

**Does the free-fall curve beat two frames? No, but it's a good check.** We tried it on invented jumps, because fitting a curve through a hundred frames sounds more exact than picking two:

| Height by | Usual scatter at 240 a second | When landing 5 cm lower |
| --- | --- | --- |
| Two frames, each off by one 40% of the time | 0.5 cm | 2.5 cm too high |
| Takeoff frame and the top of the curve | 0.8 cm at best. 1.6 cm if the hips move 1 cm against the rest of the body, as they may when the arms swing | Right on average |

So the height comes from the two frames, and the curve is used as a warning. If the landing comes more than 30 ms later than the curve says: "You may have landed low. Again?" That catches most landings 10 cm too low in a 30 cm jump, and few that are 5 cm too low, so the instructions still matter.

**Training a model (rung 2).**

- **Labels are the hand-picked frames.** The slider already produces them.
- **How many clips:** for one person in one or two places, about 100 to 150. For anyone, about 300 to 500 clips from at least 15 people and 15 places. This is judgment. In published work a compact model found moments in sport to within one frame in 96% of cases for tennis, with 3,345 clips, but in 68% for diving, with 3,000. Ours is easier (one person, a still camera, two moments) and stricter (240 frames a second).
- **First label 30 clips twice,** a day apart. Two hand picks also differ, and no model can beat that.
- **Public clips:** we found one set that fits, BioCV: 15 people, 10 jumps each, nine cameras at 200 frames a second, with force plates that give the true moments. It's given on request, for developing motion measurement, and doesn't say whether a model trained on it may ship in an app. Ask before using it. Another has only 50 frames a second.
- **A cheaper try first:** a small decision tree on the curves of the body points. It trains in seconds with the same labels, but can't be sharper than the points themselves.

**Why no language model.** They look at a few frames a second. One large provider's documentation gives 1 a second by default and 24 at most, with times in whole seconds, and says that fast action can get lost. We need 240. Tests of 21 such models found clear weaknesses in following detailed motion. Showing it single frames would be slower, less exact and more costly than rung 1, and most would need the video to leave the phone.

## Bar speed

**What it's for.** The same weight moving faster is a sign of getting stronger, without a heavy test. And a set in which the last rep is much slower than the first was a hard one.

### With the watch, the default

Someone turns on "Bar speed" once. From then on the watch measures during sets logged on it, and the user does nothing else. The set is saved first, always. The speed appears on the rest screen a moment later: "0.46 m/s. Last rep 18% slower."

**How far to trust the wrist:**

| Exercise | What studies show | So at first |
| --- | --- | --- |
| **Squat** | Best case. Apple Watch on the wrist: typical error 0.06 m/s in 22 trained people | Rough until [M3](#the-real-tests), and likely to pass |
| **Bench press** | Mixed. One wrist sensor was good in 10 powerlifters, one on the forearm wasn't in 29 rugby players, and an Apple Watch app miscounted reps | Rough, may fail |
| **Deadlift** | Apple Watch counted reps well. No study of speed at the wrist found. The bar hits the floor | Rough, may fail |
| **Overhead press, rows** | Nothing found for the wrist. In a row the body moves too | Rough |
| **Pull-ups, dips, machines, dumbbells** | The wrist doesn't move with the weight, or each hand moves alone | Not measured |

- **It needs a short stop at the top** (on the floor for a deadlift). A motion sensor only feels changes in speed, so small errors add up, and each stop resets them. In our invented sets without a stop, the error was about five times as large. Such sets are marked rough.
- **Without a watch workout running, nothing is recorded.**

### With the phone's camera

Phone on a tripod, about 3 m to the side, at the height of the middle of the lift, so that the end of the bar stays in the picture. The user taps the plate once and gives its size (450 mm unless changed). It films at 60 frames a second, follows the plate and shows each rep.

- **It works alone,** and can be as good as the string-and-reel devices used in gyms: in 20 powerlifters the best of three apps was off by 0.01 to 0.04 m/s in squat, bench and deadlift. The other two were worse, and one missed most bench reps. So the method can work, and ours has to show that it does.
- **What spoils it:** a wrong plate size, a camera that isn't square to the bar, someone walking past, plates of other sizes in front.

### Both together

The camera sees where the bar is. The watch feels every change. Neither sees everything, so each is trusted for what it does best:

| For | Trusted | Why |
| --- | --- | --- |
| How far and how fast | Camera | It measures position, so its error doesn't grow |
| Removing the watch's drift | Camera | Same reason |
| Counting reps, start and end of each | Watch, checked against the camera | It never loses sight of the bar |
| While the plate is hidden, up to half a second | Watch | Longer than that, the rep is marked rough |
| Whether the plate size is right | Watch | If the two distances differ by more than 8% over a set: "Check the plate size" |

**Lining up the two clocks.** The watch and phone don't share a clock. When a set starts, a message there and back gives the difference to within about half a second. Then the app slides one speed curve over the other until they fit best. One shift for the whole set. On invented sets this was right to about 10 ms, and to about 30 ms without stops between reps.

**When they disagree** by more than 0.08 m/s for the set, or in the number of reps: the camera's speed is shown with "Watch and camera disagree", marked rough. The logged reps are the user's own and never change.

**Is both really better?** On invented sets, yes: the error was about a third of the camera's. But invented signals flatter the watch. There its error is about 0.01 m/s, and in the one real study it was 0.06, so most of the real error comes from things we can't invent, such as the strap, the wrist and a bar that doesn't go straight up. We found no study that compares camera, wrist and both on a bar. The camera alone may already be good enough, and then the gain is mostly hidden plates and missed reps. Test M5 settles it. If joining doesn't win, the app shows the camera when there is one and the watch when there isn't.

**Teaching the watch.** After at least 20 reps with both, at 2 or more weights, the app can work out how this person's wrist differs from the bar in this exercise, and correct later sets with the watch alone. It fixes what is the same each time, such as how the wrist rolls, not the random part. It's kept for each exercise and renewed after 90 days. Whether it holds on another day isn't known: test M6.

### Finding the plate and counting reps: the same ladder

| Rung | Finding the plate | Counting reps |
| --- | --- | --- |
| **1. Rules** | The user taps it once. Then Apple's object tracker, checked by the plate's round edge | Bar speed crossing zero, with a shortest distance for each exercise |
| **2. Small trained model** | If M4 fails or the tap annoys people. Finding round plates in a picture is an easy job for a small model: about 500 to 1,000 marked pictures, an hour or two of training. Public sets marked CC BY 4.0 exist, one with 642 pictures, but where their pictures come from has to be checked | Only if M3 fails on counting |
| **3. Language model** | No | No |

## What speed is good for

| Use | What the evidence says | In the app |
| --- | --- | --- |
| **Progress at the same weight** | The link between weight and speed is steady for a person, but a measuring error of 0.06 m/s hides small steps | A line on the exercise's page, once its test has passed: "80 kg moved at 0.52 m/s, 0.45 in October" |
| **How hard a set was** | With one's own history, off by under 2 reps on average in the squat and about 1 in the bench. In the trap bar deadlift it failed. Without any device people are off by about 1 | After a slow set: "Looked like a 9. Right?" The user's tap is the rating. Never offered for a set that looked easy, because a low rating can [speed up the next steps](recommendation.md#next-weight) |
| **Stopping a set** | Stopping at a fixed loss of speed gives the same strength as other plans. Stopping early gives less muscle and a bit more for jumps and sprints | Off. If turned on, a line after the set: "The last rep was a third slower. One set fewer is fine." It can only make a workout shorter |
| **Today's max** | Off by 6 to 8% in the squat, and 13% either way for a single person. A normal step is 2.5 kg, so on 100 kg the error is several steps | Not shown |
| **Seeing the number** | People move the bar about 8% faster when they see it | After the set, not during it. Fast isn't the goal of every set |

**Is it worth it for someone who isn't advanced?** For getting stronger, hardly: weights that go up with each success do as well. It's worth it for people who enjoy seeing it, or who want to see progress when the weight stands still. So it's off until someone turns it on, and nothing else in the app waits for it or mentions it.

**Never:** a higher weight, a longer set, more sets, a pain or light-day limit lifted, or a rating saved that the user didn't tap.

## Video and motion data

- **All on the phone and watch.** Video is worked on where it was filmed. No server, no cloud model.
- **Deleted when the result is shown,** unless the user taps "Keep the video". Anything left over from a crash is deleted at the next start.
- **Keeping it** puts it in the user's own Photos. The app says that Photos may copy it to iCloud. It keeps no copy.
- **Never in sync, a backup, the export file or a log.** Only numbers are stored.
- **Filmed without sound,** so the app never asks for the microphone. It asks for the camera at the first use.
- **Raw motion from the watch** is deleted once the set's speed is worked out, or at the end of the workout.
- **Training on one's own clips** is a separate choice, off by default, with its own screen. It copies the chosen clips and their two frame numbers to the user's own computer, and nowhere else. They never go into the repo. **A model trained on them is personal too** and stays out of the repo, in a folder that git ignores.

## Steps

All after release 1. None holds up a gate, the lift logger or [the records steps](records.md#steps).

| Step | Builds | Xcode | Needs | Size |
| --- | --- | --- | --- | --- |
| **31** | [The math](#31-the-math), on invented signals | No | 1. Can start today | 3 pull requests: jumps, bar, both |
| **32** | Test pages for M1 to M7 in the [test app](plan.md#5-test-app-on-the-real-phone-and-watch) | Yes | 5, 31 | 2 |
| **33** | Jump from video: filming, slider, rung 1, the result | Yes | 29, 31, 32 | 2 |
| **34** | Bar speed on the watch, on the rest screen and the exercise's page | Yes | 20, 31, 32 | 2 |
| **35** | Bar speed with the camera | Yes | 23, 31, 32 | 2 |
| **36** | Both together, and teaching the watch | Yes | 34, 35 | 1 or 2 |
| **37** | A trained model for jump frames, or for plates | Partly | 33 or 35, and a failed M2 or M4 | 2, and the labeling |

## The real tests

Like S1 to S9, in the test app. The pass marks are set now, before anyone has measured anything. All are judgment. They decide what a number may be called, and what gets fixed. A pass is written into the app for that method and exercise, so users don't repeat it. One person's test says little about others, so it's repeated when there are more users.

| Test | What to do | Compared with | Pass | If not |
| --- | --- | --- | --- | --- |
| **M1. Hand picks** | 30 jumps on 2 days, half with arms swinging. Pick the frames twice, a day apart. Also film something dropped from exactly 1 m, 10 times | The other pick. For the drop: 0.452 s | Both frames within 1 of each other in 90%. Drops right to 2 ms on average | Own video stays rough. Better light, or a closer camera, and again |
| **M2. Automatic picks** | The same clips and 30 more, from another place | The hand picks | Both frames within 1 in 90%, none off by more than 3 | The app only places the slider |
| **M3. Watch** | For each exercise 30 reps at 3 weights, on 2 days, camera running | The camera, once M4 has passed | Reps right in 29 of 30. Speed within 0.08 m/s in 90% and 0.04 on average. The slowdown within 10 points in 9 of 10 sets | That exercise stays rough. If reps are wrong too, it isn't measured |
| **M4. Camera** | 30 reps. Mark the bar's lowest and highest point on the rack and measure the distance with a tape | Tape distance ÷ time from frames picked by hand at 240 a second | Distance within 3%. Speed within 0.04 m/s in 90%. No rep missed | Rough. Check scale and angle, then rung 2 for the plate |
| **M5. Both** | The M3 sets, and 10 sets in which someone hides the plate for a moment | Hand picks and tape, as in M4 | Error at least 20% smaller than the camera alone, over 60 reps or more, and not larger in any exercise | Not joined. Camera if there, else watch. The watch only fills hidden moments |
| **M6. Teaching** | Work out the correction on day 1. Use it 2 weeks later | The camera on that day | The watch's error at least 20% smaller | Left out |
| **M7. Cost** | An hour of lifting with it on, another with it off | Battery, time to save a set, rest haptics ([S5](architecture.md#real-device-tests)) | At most 5 points more battery. Every set still saved within 100 ms, haptics on time | Only top sets are measured, or it stays out |

**Time for the owner:** M1 and M2 about 30 minutes, once. M4 about 15 minutes with a tape. M3, M5 and M7 happen during normal lifts, with the phone on a tripod.

**Why 0.08 m/s?** A set usually starts near 0.5 m/s, and a slowdown of 20% is 0.10. An error larger than that can't tell a fresh rep from a tired one.

## 31. The math

A package of its own, `packages/Measure`: pure Swift, no dependencies, builds on Linux, reads no clock. Input is numbers with times (frame times, points, plate positions, accelerations). It never sees a video, a sensor or a device. Everything here runs today with `make`.

**Three pieces, each with a function that makes the invented signals and one that measures them.** The made ones know the truth, so a test compares the two. Same seed, same signal.

### Jumps

- **Time in the air:** from frame time stamps, never from "240 a second". Takeoff is the middle between the last frame with a foot down and the first without. Landing is the middle between the last frame in the air and the first with a foot down.
- **Height** = g × T² ÷ 8, with g = 9.80665.
- **Curve check:** fit *a + b·t + c·t²* by least squares to the height of the hips, from 30 ms after takeoff to 60 ms before landing. Leave out points more than 3 typical errors away, once. The top is at −b ÷ 2c. *Late* = (landing − top) − (top − takeoff). Over 30 ms: landed low. If c isn't negative, or fewer than 30 points are left: no check.

**The invented jump:** starting speed √(2gh). Feet and hips follow v·t − g·t² ÷ 2 until they are `low` cm under the takeoff height. Frames start at a random moment. The hips get 8 mm of noise, 0.7 carried from frame to frame, and a slow sway of 5 mm.

| | Signal | Pass |
| --- | --- | --- |
| **J1** | 10 to 70 cm, 240 and 120 a second, random start, 1,000 jumps | Never off by more than one frame's worth |
| **J2** | Time stamps off by up to 1 ms, one frame missing in mid-air | As J1, plus 0.3 cm |
| **J3** | A frame missing right at takeoff or landing | Says so. Off by two frames' worth at most |
| **J4** | Landing 5 and 10 cm low, from 30 cm | 2.5 and 4.8 cm too high, as physics says, within one frame's worth |
| **J5** | Curve check at 30 cm: 0 and 10 cm low, 1,000 each | "Landed low" in at most 2% and at least 80% |
| **J6** | Landing before takeoff, no flight, 2 seconds in the air, no points | An error, never a height |

### Bar speed

- **A rep** starts when the speed upward passes 0.05 m/s and ends when it falls below. It counts from 12 cm. **Speed** is distance ÷ time in that window. **Slowdown** is 1 − last ÷ fastest.
- **Watch, step by step:** acceleration along gravity. Find still stretches of at least 0.25 s: steady, *and* close to the value before the set, because a steady push looks still too. Add up to speed, and take off a straight line between still stretches. Then use what a lift guarantees: at each stop the bar is at the same height again and its speed is 0. Between two stops, take off the one parabola that makes both true, and repeat about five times. **Take the middle of the stop,** not the moment the speed falls under 0.05: that small difference made every speed read 0.03 too low.
- **Camera:** height = position ÷ plate size in the picture × real plate size. Speed from a straight line through 9 frames.
- **Both:** the shift that makes the two speed curves fit best, searched within 1 second and refined between steps. Then a standard two-way (Kalman) smoother with three unknowns: height, speed and the watch's steady error. The watch moves it on, and each frame with a visible plate corrects it.
- **Fall back to the camera** if the fit has no single clear best.

**The invented set:** 2 s still, 5 reps, 1.5 s still. Down in 1.6 s, 0.3 s at the bottom, up in 0.7 to 2.2 s, 1 s at the top. Each rep takes 8% longer than the first. Distance 35 to 65 cm. Going up, with *u* from 0 to 1, the speed follows 30u²(1−u)² × (1 − k·e^(−((u−0.55)÷0.12)²)), scaled to the distance. *k* from 0 to 0.5 is the sticking point. Down is the same with k = 0.

**Usual errors.** Watch, 100 a second: noise 0.05 m/s², a steady error of about 0.05 that wanders by 0.02 per √s, and 1 cm of wrist movement in step with the bar. Camera, 60 a second: noise 3 mm, plate size off by about 1%, clock off by up to 0.5 s.

"95%" is the error that 95 of 100 reps stay under, in m/s, over at least 250 reps. In brackets, what a quick trial version reached.

| | Signal | Watch | Camera | Both |
| --- | --- | --- | --- | --- |
| **V1** | No errors at all | 0.02 (0.01) | 0.02 (0.02) | 0.01 (0.00) |
| **V2** | Usual | 0.04 (0.02 to 0.06) | 0.04 (0.03) | 0.02 (0.01) |
| **V3** | Wrist moves 3 cm | 0.04 (0.01) | | 0.02 (0.01) |
| **V4** | Steady error 0.15, or noise 0.15 | 0.04 (0.01 to 0.02) | | 0.02 (0.01) |
| **V5** | Plate size off by 3% | | 0.05 (0.03) | 0.03 (0.01) |
| **V6** | Plate hidden for 0.4 s in each rep | | 0.04 (0.02) | 0.02 (0.01) |
| **V7** | No stop between reps: top 0.15 s, bottom 0.05 s | Marked rough (0.09 to 0.11) | 0.04 (0.02 to 0.04) | 0.02 (0.01) |
| **V8** | 45 cm given for a 40 cm plate | | | "Check the plate size" in at least 9 of 10 sets, and in at most 1 of 50 with the right size (all, and 1 in 200) |
| **V9** | Clock shift: usual, then no stops | | | Typically within 15 ms, never over 80. Then 40 and 150 (10 and 60, 30 and 120) |

- **Reps:** in V1 to V6 at most 2 in 100 missed by the watch, none by the camera or both, and none invented.
- **Known weak spot:** in about 1 set in 50 the trial version lost the whole set, because it took a slow part of a rep for a stop. That is where the 0.06 in V2 comes from. When the stops don't fit a sensible set, the answer is "rough" or nothing, not a number.
- **V10. Nothing there:** no movement, a walk to the water fountain, one rep, a set cut off in the middle, a plate never seen. → No speed, never a made-up one.
- **Passing here proves the math, not the method.** Real wrists and real gyms are M1 to M7.

## For builders

```sql
jump_try  (id, result_id, day, what, flight_us, fps, picked, late_ms, method_version)
          -- picked: hand | rules | model
set_speed (id, set_id, source, reps_json, rough, corrected, method_version)
          -- source: watch | camera | both
          -- reps_json: [{start_ms, mean_mm_s, peak_mm_s, distance_mm}]
speed_fit (id, exercise_id, slope_milli, offset_mm_s, reps, made_on, method_version)
```

| Kind | Written by | Merge |
| --- | --- | --- |
| `jump_try` | Phone | Later edit wins, can be deleted. The best try of a day becomes a [`result`](records.md#data) with method `own_video` |
| `set_speed`, fixed ID from the set | Watch, then the phone if a camera was there | Later edit wins. Goes when the set is deleted |
| `speed_fit`, fixed ID from the exercise | Phone. Reaches the watch with the routine | Later edit wins |

- **Three new kinds, each in its own migration** when its step is built. The lift log and `workout` don't change, so nothing has to be added to storage version 1.
- **Watch motion:** [`CMBatchedSensorManager`](https://developer.apple.com/documentation/coremotion/cmbatchedsensormanager) gives motion 200 times a second on Series 8 and Ultra, in batches of one second, and only during a workout session. The lift logger has one. For newer models, ask `isDeviceMotionSupported`. On the others `CMMotionManager` gives up to 100, and 100 was as good as 200 on our invented sets. Read the real rate from the sensor and take 100 when there's a choice.
- **After the set is on disk,** never before: motion from the end of the rest to the tap, at most 3 minutes, is worked out on the watch in the background. The [100 ms](architecture.md#speed-requirements) for saving a set don't move.
- **With the camera:** the watch sends the set's motion to the phone after the set. If it doesn't arrive before the next set, the camera's own number stands.
- **Frame times** come from the capture session's [clock](https://developer.apple.com/documentation/avfoundation/avcapturesession/synchronizationclock). Motion has its own time on the watch.
- **Video files** go to the app's temporary folder, are left out of backups and have full file protection. Deleting one doesn't depend on the result being saved.
- **Vision** has [body points](https://developer.apple.com/documentation/vision/detecting-human-body-poses-in-images) down to the ankle and an object tracker. Pose models that see toes exist, but check the license of the model *and* of its training pictures.
- **A trained model has to give the same frames on the phone as on the computer** for 20 clips before it counts.

## Evidence

Opened and read, as full text or the abstract, unless it says otherwise. **In short:** solid for jump height from hand-picked frames. Fair for a camera at the plate, and for the wrist in a squat. Nothing found for joining the two on a bar, or for most lifts at the wrist. Our own numbers come from invented signals.

**Jump height from video.** 21 studies agree almost perfectly with lab equipment, and name late landings as a source of error ([Gençoğlu 2023](https://pmc.ncbi.nlm.nih.gov/articles/PMC10656545/)). Operators don't need experience ([Yang 2026](https://pubmed.ncbi.nlm.nih.gov/41586013/)). Bent legs at landing make flight time read too high, and following the hip at 240 frames a second fixed that in the lab ([Nishioka 2025](https://pubmed.ncbi.nlm.nih.gov/39500308/)). An app that finds the frames by itself varied by 4.1%, against 2.9% for a force plate ([Tan 2024](https://pubmed.ncbi.nlm.nih.gov/38953840/), 88 athletes). A free pose model that sees toes read 5 to 6% high ([Aleksic 2024](https://pmc.ncbi.nlm.nih.gov/articles/PMC11511341/), 12 people). Using gravity to turn pixels into centimeters works but is noisy: 95% within −3.2 to +6.0 cm at 30 frames a second ([2023 study](https://pmc.ncbi.nlm.nih.gov/articles/PMC10249733/), 16 people).

**Models and clips.** Finding exact moments in sport, with clip counts and accuracy: [Hong 2022](https://arxiv.org/abs/2207.10213), trained on one GPU, [code](https://github.com/jhong93/spot) under BSD-3. Jump clips with force plates: [BioCV](https://pmc.ncbi.nlm.nih.gov/articles/PMC11604968/), [on request](https://researchdata.bath.ac.uk/1258/). [ForcePose](https://arxiv.org/abs/2207.05845) has 50 frames a second. Pictures of plates: [one set](https://universe.roboflow.com/barbell-weight/barbell-weight-detect) of 642. For ForcePose and the plate pictures we saw only a search summary. Language models: [frame rates of one provider](https://ai.google.dev/gemini-api/docs/video-understanding), and a [test of 21 models](https://arxiv.org/abs/2503.14935) on fine motion.

**Bar speed at the wrist.** Apple Watch in the free back squat: typical error 0.064 m/s at the wrist, 0.049 on the bar ([Achermann 2023](https://pmc.ncbi.nlm.nih.gov/articles/PMC10383699/), 22 trained people, with short stops between reps, worked out later on a computer). Another wrist sensor: 0.04 to 0.07 in bench, squat and hip thrust ([Balsalobre-Fernández 2017](https://pmc.ncbi.nlm.nih.gov/articles/PMC5581394/), 10 powerlifters). A forearm band: fine in one study of 12 men ([Pelka 2022](https://pmc.ncbi.nlm.nih.gov/articles/PMC9864822/)), not valid for speed in one of 29 rugby players ([Orange 2019](https://pubmed.ncbi.nlm.nih.gov/29742745/)). An Apple Watch app counted reps well in squat and deadlift, not in bench, and only 9% of its max estimates worked at all ([Oberhofer 2021](https://pmc.ncbi.nlm.nih.gov/articles/PMC8471343/)). A review found most such sensors valid ([Clemente 2021](https://pmc.ncbi.nlm.nih.gov/articles/PMC8038306/)), and another warned that most studies had no proper reference ([Weakley 2021](https://pmc.ncbi.nlm.nih.gov/articles/PMC7900050/)).

**Bar speed by camera.** The comparison of three apps with motion capture ([Renner 2024](https://pmc.ncbi.nlm.nih.gov/articles/PMC11575817/), 589 reps, phones 3 m to the side) is the reason for our setup. An older app wasn't good enough ([Kasovic 2021](https://pubmed.ncbi.nlm.nih.gov/33666594/)).

**Using speed.** No gain in strength over ordinary percentages ([Liao 2021](https://pmc.ncbi.nlm.nih.gov/articles/PMC8601436/), [Wang 2026](https://pmc.ncbi.nlm.nih.gov/articles/PMC12870409/)). How much speed to lose in a set doesn't matter for strength, and losing less means less muscle ([Jukic 2023](https://pmc.ncbi.nlm.nih.gov/articles/PMC9807551/)). Reps left, from speed: under 2 off with one's own curve in the squat ([Jukic 2024](https://pubmed.ncbi.nlm.nih.gov/38418370/)), about 1 in the bench ([Martínez-Rubio 2025](https://pubmed.ncbi.nlm.nih.gov/40125884/)), not usable in the trap bar deadlift ([Chen 2026](https://pubmed.ncbi.nlm.nih.gov/42328880/)). The speed a few reps before the end of a set was about the same in beginners and trained lifters ([Morán-Navarro 2019](https://pubmed.ncbi.nlm.nih.gov/29944141/), 30 men). Without a device, about 1 off ([Halperin 2022](https://pubmed.ncbi.nlm.nih.gov/34542869/)). Max from speed: 6 to 8% off ([Fitas 2024](https://pubmed.ncbi.nlm.nih.gov/39356873/), 53 people). Seeing the speed makes people move about 8% faster ([Weakley 2023](https://pubmed.ncbi.nlm.nih.gov/37410360/)).

**Sensor rates** and the need for a workout session: [Apple, 2023](https://developer.apple.com/videos/play/wwdc2023/10179/).

**Others' methods.** Phone apps for jumps and bars exist, and some ways of measuring are patented. We met one US patent on timing jumps with a sensor and a phone, and an app built on the hip method above. We read neither closely. This page uses textbook physics and published studies, and copies no app's design, words or steps. If the app is ever sold, someone qualified should check first.

**Not confirmed:**

- What measuring costs in battery. Apple gives no figure, and we found only complaints. That is M7.
- Whether motion keeps coming with the wrist down and the screen dim on watchOS 27. One developer asks about gaps there. M3 and M7 show it.
- How fast Vision works through a clip at 240 frames a second.
- Whether BioCV or the plate pictures may be used for a model inside an app.
