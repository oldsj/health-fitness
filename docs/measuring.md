# Measuring jumps and bar speed

How the app measures a jump from slow-motion video, and how fast a bar moves, with the watch, the phone's camera, or both. The order of the steps and what each needs are in [plan.md](plan.md#steps).

**These are extras.** A jump can always be [typed in](records.md#jumps), and lifts are logged and planned the same way without any of this. Bar speed is off until someone turns it on.

**A number is only called what a test has shown it to be.** Each method has a [test](#the-real-tests) with a pass mark set in advance. Until it passes, its numbers are labeled "rough": they set no [record](records.md) and aren't compared over time.

**Speed never raises a weight and never lifts a limit.**

## Jumps from video

**What the user does.** Phone low and steady, about 2 m away, feet and head in the picture, good light. Film the jump. The app shows the moment of takeoff, and a slider moves frame by frame. The same for landing. Then: "38.2 cm", Save or Again. The three tries of a day become one result, the best.

**How it works.** Height = 9.81 × time in the air² ÷ 8. At 240 frames a second, one frame off is about 0.6 cm on a 40 cm jump. At 120 it is 1.2 cm, at 30 it is 4.8 cm.

- **240 frames a second is what we use.** 120 is accepted and marked rough. Normal video is refused.
- **The landing is the biggest error.** Landing with the body 5 cm lower than at takeoff adds about 2.5 cm, and 10 cm lower adds about 5.
- **Vertical jumps only.** For a broad jump a tape measure wins.

### Finding the frames: a ladder

Each rung is built only if the one below isn't good enough.

| Rung | How | Moves on when |
| --- | --- | --- |
| **0. By hand** | Slider, frame by frame. Every other way is measured against it | Always there |
| **1. Rules on Apple's body points** | Vision finds the person in each frame, on the phone. The hips rise and fall on a free-fall curve, which puts the slider near the right frames | If [M2](#the-real-tests) passes, the app picks and the user confirms. If not, it only places the slider, and rung 2 is worth it if picking annoys people |
| **2. A small trained model** | Looks at the feet in about 60 frames around each moment. Runs on the phone with Core ML | [Step 37](plan.md#measuring-steps-31-to-37). The same test, on people and places it has never seen |

- **Expect rung 1 to find the moment, not the exact frame.** Vision's lowest point is the ankle, and the toes leave last and land first.
- **The height comes from the two frames.** The curve is only a check, because it scatters more (0.8 to 1.6 cm, against 0.5). If the landing comes more than 30 ms later than the curve says: "You may have landed low. Again?"
- **Training a model.** The hand-picked frames are the labels. About 100 to 150 clips for one person, or 300 to 500 from at least 15 people and 15 places for anyone (judgment). First label 30 clips twice, a day apart: no model can beat that. Try a small decision tree on the body points first. Ask before using public clips, because their license may not cover an app.
- **Never a language model.** They look at 1 to 24 frames a second, we need 240, and most would need the video to leave the phone.

## Bar speed

**What it's for.** The same weight moving faster is a sign of getting stronger, without a heavy test. And a set in which the last rep is much slower than the first was a hard one.

### With the watch, the default

The watch measures during sets logged on it, and the user does nothing else. The set is saved first, always. The speed appears on the rest screen a moment later: "0.46 m/s. Last rep 18% slower."

| Exercise | What studies show | At first |
| --- | --- | --- |
| **Squat** | Typical error 0.06 m/s | Rough until [M3](#the-real-tests), likely to pass |
| **Bench press** | Mixed | Rough, may fail |
| **Deadlift** | Reps counted well. No study of speed found | Rough, may fail |
| **Overhead press, rows** | Nothing found | Rough |
| **Pull-ups, dips, machines, dumbbells** | The wrist doesn't move with the weight, or each hand moves alone | Not measured |

- **It needs a short stop at the top** (on the floor for a deadlift). Small errors add up, and each stop resets them. Sets without one are marked rough.
- **Without a watch workout running, nothing is recorded.**

### With the phone's camera

Phone on a tripod, about 3 m to the side, at the height of the middle of the lift. The user taps the plate once and gives its size (450 mm unless changed). It films at 60 frames a second, follows the plate and shows each rep. It works without a watch. A wrong plate size, a camera that isn't square to the bar, or someone walking past spoils it.

### Both together

| For | Trusted |
| --- | --- |
| How far and how fast, and removing the watch's drift | Camera |
| Counting reps, start and end of each | Watch, checked against the camera |
| While the plate is hidden, up to half a second | Watch. Longer than that, the rep is marked rough |
| Whether the plate size is right | Watch. If the two distances differ by more than 8% over a set: "Check the plate size" |

- **Lining up the clocks.** A message there and back when a set starts gives the difference to within about half a second. Then one shift for the whole set makes the two speed curves fit best.
- **When they disagree** by more than 0.08 m/s for the set, or in the number of reps: the camera's speed is shown with "Watch and camera disagree", marked rough. The logged reps are the user's own and never change.
- **Joining may not be worth it.** We found no study of it. M5 settles it. If it doesn't win, the app shows the camera when there is one and the watch when there isn't.
- **Teaching the watch.** After at least 20 reps with both, at 2 or more weights, the app can correct later sets with the watch alone. The correction is kept for each exercise and renewed after 90 days. M6 shows whether it holds.

**The same ladder for plates and reps.** Rules first: the tap, Apple's object tracker and the plate's round edge, and bar speed crossing zero with a shortest distance for each exercise. A small trained model only if M4 fails on the plate (about 500 to 1,000 marked pictures) or M3 fails on counting. Never a language model.

## What speed is good for

| Use | What the evidence says | In the app |
| --- | --- | --- |
| **Progress at the same weight** | Steady for a person, but an error of 0.06 m/s hides small steps | A line on the exercise's page, once its test has passed: "80 kg moved at 0.52 m/s, 0.45 in October" |
| **How hard a set was** | Off by under 2 reps in the squat and about 1 in the bench. Failed in the trap bar deadlift. Without a device people are off by about 1 | After a slow set: "Looked like a 9. Right?" The user's tap is the rating. Never offered for a set that looked easy, because a low rating can [speed up the next steps](recommendation.md#next-weight) |
| **Stopping a set** | Same strength as other plans, less muscle | Off. If turned on, a line after the set: "The last rep was a third slower. One set fewer is fine." It can only make a workout shorter |
| **Today's max** | Off by 6 to 8% in the squat | Not shown |
| **Seeing the number** | People move the bar about 8% faster when they see it | After the set, not during it |

**Never:** a higher weight, a longer set, more sets, a pain or light-day limit lifted, or a rating saved that the user didn't tap.

## Video and motion data

- **All on the phone and watch.** Video is worked on where it was filmed. No server, no cloud model.
- **Deleted when the result is shown,** unless the user taps "Keep the video". Anything left over from a crash is deleted at the next start.
- **Keeping it** puts it in the user's own Photos. The app says that Photos may copy it to iCloud. It keeps no copy.
- **Never in sync, a backup, the export file or a log.** Only numbers are stored.
- **Filmed without sound,** so the app never asks for the microphone. It asks for the camera at the first use.
- **Raw motion from the watch** is deleted once the set's speed is worked out, or at the end of the workout.
- **Training on one's own clips** is a separate choice, off by default, with its own screen. It copies the chosen clips and their two frame numbers to the user's own computer, and nowhere else. They never go into the repo. **A model trained on them is personal too** and stays out of the repo, in a folder that git ignores.

## The real tests

Done in the test app. The pass marks are judgment, set before anyone has measured anything. A pass is written into the app for that method and exercise. One person's test says little about others, so it's repeated when there are more users.

| Test | What to do | Compared with | Pass | If not |
| --- | --- | --- | --- | --- |
| **M1. Hand picks** | 30 jumps on 2 days, half with arms swinging. Pick the frames twice, a day apart. Also film something dropped from exactly 1 m, 10 times | The other pick. For the drop: 0.452 s | Both frames within 1 of each other in 90%. Drops right to 2 ms on average | Own video stays rough. Better light, or a closer camera, and again |
| **M2. Automatic picks** | The same clips and 30 more, from another place | The hand picks | Both frames within 1 in 90%, none off by more than 3 | The app only places the slider |
| **M3. Watch** | For each exercise 30 reps at 3 weights, on 2 days, camera running | The camera, once M4 has passed | Reps right in 29 of 30. Speed within 0.08 m/s in 90% and 0.04 on average. The slowdown within 10 points in 9 of 10 sets | That exercise stays rough. If reps are wrong too, it isn't measured |
| **M4. Camera** | 30 reps. Mark the bar's lowest and highest point on the rack and measure with a tape | Tape distance ÷ time from frames picked by hand at 240 a second | Distance within 3%. Speed within 0.04 m/s in 90%. No rep missed | Rough. Check scale and angle, then a model for the plate |
| **M5. Both** | The M3 sets, and 10 sets in which someone hides the plate for a moment | Hand picks and tape, as in M4 | Error at least 20% smaller than the camera alone, over 60 reps or more, and not larger in any exercise | Not joined. The watch only fills hidden moments |
| **M6. Teaching** | Work out the correction on day 1. Use it 2 weeks later | The camera on that day | The watch's error at least 20% smaller | Left out |
| **M7. Cost** | An hour of lifting with it on, another with it off | Battery, time to save a set, rest haptics ([S5](architecture.md#real-device-tests)) | At most 5 points more battery. Every set still saved within 100 ms, haptics on time | Only top sets are measured, or it stays out |

## 31. The math

A package of its own, `packages/Measure`: pure Swift, no dependencies, builds on Linux, reads no clock. Input is numbers with times. It never sees a video, a sensor or a device. Each piece has a function that makes invented signals and one that measures them, so a test compares the two. Same seed, same signal.

### Jumps

- **Time in the air:** from frame time stamps, never from "240 a second". Takeoff is the middle between the last frame with a foot down and the first without. Landing is the middle between the last frame in the air and the first with a foot down.
- **Height** = g × T² ÷ 8, with g = 9.80665.
- **Curve check:** fit *a + b·t + c·t²* by least squares to the height of the hips, from 30 ms after takeoff to 60 ms before landing. Leave out points more than 3 typical errors away, once. The top is at −b ÷ 2c. *Late* = (landing − top) − (top − takeoff). Over 30 ms: landed low. If c isn't negative, or fewer than 30 points are left: no check.
- **The invented jump:** starting speed √(2gh). Feet and hips follow v·t − g·t² ÷ 2 until they are `low` cm under the takeoff height. Frames start at a random moment. The hips get 8 mm of noise, 0.7 carried from frame to frame, and a slow sway of 5 mm.

| | Signal | Pass |
| --- | --- | --- |
| **J1** | 10 to 70 cm, 240 and 120 a second, random start, 1,000 jumps | Never off by more than one frame's worth |
| **J2** | Time stamps off by up to 1 ms, one frame missing in mid-air | As J1, plus 0.3 cm |
| **J3** | A frame missing right at takeoff or landing | Says so. Off by two frames' worth at most |
| **J4** | Landing 5 and 10 cm low, from 30 cm | 2.5 and 4.8 cm too high, within one frame's worth |
| **J5** | Curve check at 30 cm: 0 and 10 cm low, 1,000 each | "Landed low" in at most 2% and at least 80% |
| **J6** | Landing before takeoff, no flight, 2 seconds in the air, no points | An error, never a height |

### Bar speed

- **A rep** starts when the speed upward passes 0.05 m/s and ends when it falls below. It counts from 12 cm. **Speed** is distance ÷ time in that window. **Slowdown** is 1 − last ÷ fastest.
- **Watch:** take acceleration along gravity. Find still stretches of at least 0.25 s: steady, *and* close to the value before the set, because a steady push looks still too. Add up to speed, and take off a straight line between still stretches. At each stop the bar is at the same height again and its speed is 0, so between two stops take off the one parabola that makes both true, and repeat about five times. Use the middle of the stop, not the moment the speed falls under 0.05, which reads 0.03 too low.
- **Camera:** height = position ÷ plate size in the picture × real plate size. Speed from a straight line through 9 frames.
- **Both:** the shift that makes the two speed curves fit best, searched within 1 second and refined between steps. Then a two-way (Kalman) smoother with three unknowns: height, speed and the watch's steady error. If the fit has no single clear best, use the camera.
- **The invented set:** 2 s still, 5 reps, 1.5 s still. Down in 1.6 s, 0.3 s at the bottom, up in 0.7 to 2.2 s, 1 s at the top. Each rep takes 8% longer than the first. Distance 35 to 65 cm. Going up, with *u* from 0 to 1, the speed follows 30u²(1−u)² × (1 − k·e^(−((u−0.55)÷0.12)²)), scaled to the distance. *k* from 0 to 0.5 is the sticking point. Down is the same with k = 0.
- **Usual errors.** Watch, 100 a second: noise 0.05 m/s², a steady error of about 0.05 that wanders by 0.02 per √s, and 1 cm of wrist movement in step with the bar. Camera, 60 a second: noise 3 mm, plate size off by about 1%, clock off by up to 0.5 s.

The pass mark is the error that 95 of 100 reps stay under, in m/s, over at least 250 reps. A quick trial version met them all, except V2 on the watch, which ranged from 0.02 to 0.06.

| | Signal | Watch | Camera | Both |
| --- | --- | --- | --- | --- |
| **V1** | No errors at all | 0.02 | 0.02 | 0.01 |
| **V2** | Usual | 0.04 | 0.04 | 0.02 |
| **V3** | Wrist moves 3 cm | 0.04 | | 0.02 |
| **V4** | Steady error 0.15, or noise 0.15 | 0.04 | | 0.02 |
| **V5** | Plate size off by 3% | | 0.05 | 0.03 |
| **V6** | Plate hidden for 0.4 s in each rep | | 0.04 | 0.02 |
| **V7** | No stop between reps: top 0.15 s, bottom 0.05 s | Marked rough | 0.04 | 0.02 |
| **V8** | 45 cm given for a 40 cm plate | | | "Check the plate size" in at least 9 of 10 sets, and in at most 1 of 50 with the right size |
| **V9** | Clock shift: usual, then no stops | | | Typically within 15 ms, never over 80. Then 40 and 150 |

- **Reps:** in V1 to V6 at most 2 in 100 missed by the watch, none by the camera or both, and none invented.
- **V10. Nothing there:** no movement, a walk to the water fountain, one rep, a set cut off in the middle, a plate never seen. → No speed, never a made-up one.
- **Known weak spot:** in about 1 set in 50 the trial version took a slow part of a rep for a stop and lost the whole set. When the stops don't fit a sensible set, the answer is "rough" or nothing.
- **Passing here proves the math, not the method.** Real wrists and gyms are M1 to M7.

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

- **Three new kinds, each in its own migration** when its step is built. The lift log and `workout` don't change.
- **Watch motion:** [`CMBatchedSensorManager`](https://developer.apple.com/documentation/coremotion/cmbatchedsensormanager) gives motion 200 times a second on Series 8 and Ultra, only during a workout session. For newer models, ask `isDeviceMotionSupported`. On the others `CMMotionManager` gives up to 100, which was as good on invented sets. Read the real rate from the sensor.
- **After the set is on disk,** never before: motion from the end of the rest to the tap, at most 3 minutes, is worked out in the background. The [100 ms](architecture.md#speed-requirements) for saving a set don't move.
- **With the camera:** the watch sends the set's motion to the phone after the set. If it doesn't arrive before the next set, the camera's own number stands.
- **Frame times** come from the capture session's [clock](https://developer.apple.com/documentation/avfoundation/avcapturesession/synchronizationclock).
- **Video files** go to the app's temporary folder, are left out of backups and have full file protection. Deleting one doesn't depend on the result being saved.
- **Vision** has [body points](https://developer.apple.com/documentation/vision/detecting-human-body-poses-in-images) down to the ankle and an object tracker. For any other model, check the license of the model *and* of its training pictures.
- **A trained model has to give the same frames on the phone as on the computer** for 20 clips before it counts.

## Evidence

Read as full text or abstract. Solid for jump height from hand-picked frames. Fair for a camera at the plate, and for the wrist in a squat. Our own numbers come from invented signals.

- **Jump height from video** agrees almost perfectly with lab equipment, and late landings are a source of error ([Gençoğlu 2023](https://pmc.ncbi.nlm.nih.gov/articles/PMC10656545/), 21 studies). Operators don't need experience ([Yang 2026](https://pubmed.ncbi.nlm.nih.gov/41586013/)). Following the hip fixed bent-leg landings in the lab ([Nishioka 2025](https://pubmed.ncbi.nlm.nih.gov/39500308/)). An app that finds the frames itself varied by 4.1%, against 2.9% for a force plate ([Tan 2024](https://pubmed.ncbi.nlm.nih.gov/38953840/)). A pose model that sees toes read 5 to 6% high ([Aleksic 2024](https://pmc.ncbi.nlm.nih.gov/articles/PMC11511341/)). Using gravity for scale is noisy ([2023 study](https://pmc.ncbi.nlm.nih.gov/articles/PMC10249733/)).
- **Models and clips.** A compact model was within one frame in 96% of cases for tennis (3,345 clips) and 68% for diving (3,000) ([Hong 2022](https://arxiv.org/abs/2207.10213), [code](https://github.com/jhong93/spot)). Jump clips with force plates: [BioCV](https://pmc.ncbi.nlm.nih.gov/articles/PMC11604968/), [on request](https://researchdata.bath.ac.uk/1258/). [ForcePose](https://arxiv.org/abs/2207.05845) has only 50 frames a second. [642 pictures of plates](https://universe.roboflow.com/barbell-weight/barbell-weight-detect), of unchecked origin. We saw only a search summary of the last two. Language models: [frame rates](https://ai.google.dev/gemini-api/docs/video-understanding), and a [test of 21](https://arxiv.org/abs/2503.14935) on fine motion.
- **At the wrist.** Apple Watch in the squat: typical error 0.064 m/s ([Achermann 2023](https://pmc.ncbi.nlm.nih.gov/articles/PMC10383699/), 22 trained people, with short stops). Other sensors: 0.04 to 0.07 in bench, squat and hip thrust ([Balsalobre-Fernández 2017](https://pmc.ncbi.nlm.nih.gov/articles/PMC5581394/)), fine in [Pelka 2022](https://pmc.ncbi.nlm.nih.gov/articles/PMC9864822/), not valid in [Orange 2019](https://pubmed.ncbi.nlm.nih.gov/29742745/). An Apple Watch app counted reps well in squat and deadlift, not in bench ([Oberhofer 2021](https://pmc.ncbi.nlm.nih.gov/articles/PMC8471343/)). Reviews: most sensors valid ([Clemente 2021](https://pmc.ncbi.nlm.nih.gov/articles/PMC8038306/)), but most studies had no proper reference ([Weakley 2021](https://pmc.ncbi.nlm.nih.gov/articles/PMC7900050/)).
- **By camera.** The best of three apps was off by 0.01 to 0.04 m/s, and the others were worse ([Renner 2024](https://pmc.ncbi.nlm.nih.gov/articles/PMC11575817/), 589 reps, the reason for our setup). An older app wasn't good enough ([Kasovic 2021](https://pubmed.ncbi.nlm.nih.gov/33666594/)).
- **Using speed.** No gain in strength over ordinary percentages ([Liao 2021](https://pmc.ncbi.nlm.nih.gov/articles/PMC8601436/), [Wang 2026](https://pmc.ncbi.nlm.nih.gov/articles/PMC12870409/)). Stopping sets early means less muscle ([Jukic 2023](https://pmc.ncbi.nlm.nih.gov/articles/PMC9807551/)). Reps left: squat ([Jukic 2024](https://pubmed.ncbi.nlm.nih.gov/38418370/)), bench ([Martínez-Rubio 2025](https://pubmed.ncbi.nlm.nih.gov/40125884/)), trap bar deadlift ([Chen 2026](https://pubmed.ncbi.nlm.nih.gov/42328880/)), beginners and trained lifters alike ([Morán-Navarro 2019](https://pubmed.ncbi.nlm.nih.gov/29944141/)), without a device ([Halperin 2022](https://pubmed.ncbi.nlm.nih.gov/34542869/)). Max from speed ([Fitas 2024](https://pubmed.ncbi.nlm.nih.gov/39356873/)). Seeing the speed ([Weakley 2023](https://pubmed.ncbi.nlm.nih.gov/37410360/)).
- **Sensor rates** and the need for a workout session: [Apple, 2023](https://developer.apple.com/videos/play/wwdc2023/10179/).

**Patents.** Some ways of measuring are patented. This page uses textbook physics and published studies, and copies no app. If the app is ever sold, someone qualified should check first.

**Not confirmed:** what measuring costs in battery (M7), whether motion keeps coming with the wrist down on watchOS 27 (M3 and M7), how fast Vision works through a clip at 240 frames a second, and whether BioCV or the plate pictures may be used for a model inside an app.
