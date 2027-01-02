# Measuring jumps and bar speed

How the app measures how a bar moves and how fast, with the phone's camera, the watch, or both, and a jump from slow-motion video. **The power clean, with the camera, comes first.** The order of the steps and what each needs are in [plan.md](plan.md#steps).

**These are extras.** A jump can always be [typed in](records.md#jumps), and lifts are logged and planned the same way without any of this. Bar speed is off until someone turns it on.

**A number is only called what a test has shown it to be.** Each method has a [test](#the-real-tests) with a pass mark set in advance. Until it passes, its numbers are labeled "rough", and they set no [record](records.md). A set may stand beside earlier sets of the same exercise, each marked rough, with no verdict and no trend. Nothing in the plan, the load or a weight uses them.

**Speed never raises a weight and never lifts a limit.**

## The power clean, first

**The phone's camera and the power clean come before everything else on this page:** before the watch, the squat and jumps. The first try needs no app. A program on a Mac reads a video filmed from the side, follows the plate and measures each rep ([step 50](plan.md#50-power-cleans-on-video-on-a-mac)). The phone gets [the same crate](#one-version-for-the-mac-and-the-phone), not a second version.

### What it gives, for each rep

| Number | What it is |
| --- | --- |
| **Bar path** | The line the center of the plate follows, with the lifter's side marked. Zero is straight up from where the bar left the floor. The picture contains no video frame |
| **Peak speed** | The fastest upward moment of the pull |
| **Average speed** | From the floor to the peak speed |
| **Pull height** | The highest point of the bar, from the floor |
| **Catch height** | The lowest point right after that, where the lifter has it |
| **Drop** | Pull height minus catch height |
| **Between pulls** | The speed and time of the low point after the first pull and before peak speed, if there is a clear dip |

Peak speed is the main one here. In a squat the average says most, but a clean is one fast pull. **No number is called good or bad** by comparing it with other people: each is compared with the same person's other reps.

### What has to be true

A video that misses one of these gets its reason and no number, where the program can see it. The rest is asked, and said beside the result.

| What | Needed | Otherwise |
| --- | --- | --- |
| **Frame rate** | 240 a second for the first videos | At 2 m/s the bar moves 0.8 cm between frames at 240, 1.7 cm at 120 and 3.3 cm at 60. Every first video is also measured with every 2nd and every 4th frame, which shows what is enough |
| **Real times** | The unedited original, with the time each frame was captured | Slow motion can be saved with its time stretched, and then every speed is wrong. A video that says 30 a second, or whose times jump, is refused until its real rate is known |
| **Plate size** | 45 cm across for a full-size plate, or measured | 1 cm wrong makes every distance and speed 2% wrong |
| **Angle** | Square to the plate, within about 10 degrees | At 10 degrees, a bar that slides 10 cm sideways looks like 1.7 cm toward or away |
| **Level** | The phone doesn't lean, within about half a degree, or something upright in the picture to correct it by | A lean of 2 degrees turns a straight pull of 1 m into 3.5 cm toward or away |
| **Distance and lens** | 3 to 4 m, the normal lens, at hip height, and never moved | The wide lens bends lines at the edges |
| **Light** | Bright enough for a short exposure | The edge of the plate smears |
| **The plate** | Seen all the time, floor to catch | Hidden for a moment: the rep is marked rough. Longer: no number |

### One version for the Mac and the phone

`core/crates/bar`, in Rust, does everything after reading the video: finding the plate, following it, and working out the reps. It has no dependencies.

- **It takes one frame at a time,** with the time it was captured, and keeps only the edges it found, never the picture. So a clip at 240 frames a second doesn't fill a phone's memory. It takes at most 2 minutes at that rate. The caller may look at several frames at once and hand them in in any order.
- **At the end it gives the reps, or one plain reason.** Never both.
- **What comes with the clip:** the plate's size (45 cm unless changed), and lean and tilt if they are known.
- **The lifter's side is asked, but not needed.** The path alone can't tell it: a bar that swings away first looks like one that is pulled in, filmed from the other side. Heights and speeds are the same either way. Only "toward" and "away" need the side, so it can be asked after the result, and changing it measures nothing again.

`tools/bar` adds what only a Mac needs: reading the file with ffmpeg, the report and the command line.

**On the phone,** the package `apple/BarVideo` reads the video with Apple's AVFoundation and lends each frame to the crate, through [the join to Swift](architecture.md#the-join-to-swift). The app's [bar screens](ui.md#lift) use it, in `apple/App/Bar/BarReading.swift`. One call does all of it, here for power cleans:

```swift
let cleans = try await BarVideo.cleans(in: AVURLAsset(url: file)) { progress in }
```

- **It gives the reps,** each with its path, or throws a `BarError` whose `reason` can be shown as it is. Canceling the task stops it. Nothing is logged, and no frame is written to disk.
- **`plate` is the plate's circle in the upright picture,** at the moment the first rep begins, to draw over the video: the middle from the left, the middle from the top and the radius, all as parts of the picture's width. If the circle isn't on the rim, the numbers are wrong too. That rep's path starts in its middle, and the radius is half the plate's size, so the path can be drawn with the same numbers. That is rough, because it leaves out how the camera is tilted. The app draws both over that one frame, under "Check the plate". It holds the frame in memory until the result is closed, and writes it nowhere.
- **Frames are made smaller while they are decoded,** to at most 960 on the long side. A video that lies on its side isn't turned: the edges are.
- **A video in HDR** is changed to normal colors first, or a plate would look pale. This hasn't been tried with a real one.
- **The app has to stay in front.** iOS takes the decoder away from an app in the background, and then the reason says so.
- **A drawn 10-second clip at 240 frames a second took about 7 seconds** on a Mac with an M1 Max, nearly all of it decoding, with about 150 MB of memory. No phone has been timed.

**Slow motion from Photos can come changed.** Photos plays it at normal speed with a slow part in the middle, and that is also what an app can get: a clip put together with a slow part, or a copy at 30 frames a second. Both are refused with a reason. To get what the camera saved:

1. Pick with `PhotosPicker` and `photoLibrary: .shared()`. Only then does a picked video say which one it is (`itemIdentifier`).
2. Find it as a `PHAsset`. This needs the user's permission for Photos, and they can give it for single videos.
3. Ask `PHImageManager` for it with [`version = .original`](https://developer.apple.com/documentation/photos/phvideorequestoptionsversion/original), which leaves out every edit, the slow part too.

Filming in the app needs none of this, and neither does a file from the Files app. The app does steps 1 to 3 and reads the file where Photos keeps it, without a copy. If the video is only in iCloud, Photos gets it first. This was tried with a drawn clip in the simulator, and not yet with a real slow-motion video. A copy that was slowed evenly and saved again at a high frame rate can't be told from an original.

### Running the Mac program

With Rust, `ffmpeg` and `ffprobe` installed, run `make bar` from the repo root. This builds the program with the server's Rust version and checks it on drawn movies. It needs no network once the tools are installed.

```sh
tools/bar/target/release/bar "$clip" "$output" --side right --compare
```

- Give the path to the local original and a new or empty folder outside Git. Its parent must exist. The program saves `results.txt` and one SVG per rep per frame selection. Only the owner can read the files. It keeps no frames.
- `--side` is the lifter's side in the picture, `left` or `right`. Set `--plate-mm` for a diameter other than 450. If another round object moves too, try `--color` with the hue in degrees (orange 30, yellow 60, green 120, blue 240).
- `--lean` is positive when an upright slopes right at the top. `--tilt` is positive looking up. Give both in degrees when known. Without lean the sideways margin assumes at most 3 degrees either way. More lean means more error.
- Use `--compare` on a 240 fps original. The three columns use all frames, every second frame and every fourth frame. Each selection gets its own tracking, scale and rep detection. Leave it off for a single pass, including trials at 120 or 60 fps. All results stay **rough** pending the real tests.

**Reading the numbers.** Heights go from the floor to the center of the plate. Average speed uses its rise from rest to peak speed. Sideways is positive toward the lifter. The four readings are the closest point while the bar rises 12 to 55 cm from rest, the furthest away from then to the top, the top and the catch. These are estimates from the bar alone. The program cannot see the knees.

**What it checks.** The program reads frame presentation times, refuses low rates and jumps, and uses a centered line fit over 72 ms for speed. It needs at least 80 ms at rest before the lift. It looks for a rise of at least 80 cm, peak speed of at least 1 m/s, then a drop of 2.5 to 45 cm followed by a rebound or a hold. Another rep has to start on the floor. More than 45 ms between visible positions during a pull or catch loses the measurement. A shorter interruption gets a warning.

**What to check yourself.** A uniformly stretched export can still look like a high-speed original. The program cannot prove capture timing, plate size, lens, camera distance or that the camera stayed still. It can flag a narrow plate when the full rim is clear near the floor, and camera movement when another plate shifts. It fits the visible rim, corrects for the change in radius with height and uses a distance of 3.5 m to estimate missing tilt. A colored plate with a distinct edge works best. If nothing with a color moved, it looks for a [dark plate](#dark-plates).

**A ring on a plate isn't the plate.** Black plates often have a colored ring, and taken for the rim it would make every number too large. So the program looks at what is around the circle it follows. What is behind a plate changes from place to place. If something round stays at the same distance outside the circle in more than half of the places it moved to, the circle is only a ring. Then it looks for the [dark rim](#dark-plates) instead, or gives a reason. A rim that the video doesn't show at all can't be noticed this way.

### Squat and bench press

**A second reading, for lifts that start at the top and are lowered first.** It uses the same way of following the plate. The Mac program doesn't have it yet, only the phone's package: `BarVideo.lowered(in:)`.

| Number, for each rep | What it is |
| --- | --- |
| **Time down, pause, time up** | The bar counts as moving from 0.05 m/s on. A pause under a tenth of a second means that it turned at once |
| **Average and peak speed** | Of the way up. A slow moment halfway belongs to the rep |
| **Distance** | Of the way up |
| **Path** | Down and up. Zero is where the bar was before it went down |

- **The bar has to be still for a quarter of a second before the first rep,** in the rack or at the top. Otherwise the clip may begin in the middle of one. Taking it out of the rack and putting it back don't count, up to 25 cm of height, nor does a dip of less than 12 cm.
- **The plate may be hidden** for 45 ms during a rep, and for 0.1 s if the bar hardly moved meanwhile. From 20 ms on, the rep is marked as interrupted.
- **No number, but a reason,** if the bar goes up first by more than that, if the plate is lost during a rep, or if a rep isn't whole: the camera stopped, or the bar stopped short of the top and went down again. One such rep refuses the whole set, so that none is left out without a word.
- **The average is a little lower than one timed by eye,** because the slow turn at the bottom and the last slow bit at the top belong to the way up. Compare it only with others from here.
- **Tested with drawn positions,** at 60 and 240 frames a second. It hasn't been checked against a tape or another device yet ([M4](#the-real-tests)), so it stays **rough**.

**What still fails with real ones:**

- **A black plate in front of something nearly as dark.** Its edge can't be seen, so there is a reason and no number.
- **The plate next to the rack.** A plate of the same kind stored right behind the bar can run into it in the picture, and then the edge is lost for a moment. In drawn scenes that gave a reason, never a wrong number. How close the bar comes to the hooks isn't measured, because the program doesn't know where they are.
- **A bar that touches the rack.** The time it is stuck counts as part of the rep. Nothing says so but the path and the low average.
- **Filming on while the plates come off.** The plate is followed to the floor, and the set is refused as incomplete.
- **The other end of the bar.** One camera sees one end. If the bar tilts, the number is right for that end only.

### Dark plates

Color can't show a black plate, nor any plate with strong light behind it. So each frame is also searched for dark round edges, by brightness alone. **They only count if no plate with a color moved,** and not at all if a color was given.

- **How:** the edge of something dark points to its middle. Many points of an edge that agree on one place are a plate, and its rim is then measured as for the others. Another edge close by, such as the plate on the far end, pulls the first guess to one side, so it is fitted again until it stays in place. About half of the rim has to stand out from what is behind it, so the lifter may cover the rest.
- **A ring on a plate** is round too, and is told apart as above. A bright ring right beside the rim hides it, and then there is no number.
- **It takes about 5 ms more for each frame** on one core of an M1 Max, in a room full of edges. Finding colored plates takes about 3.
- **Tested with drawn scenes:** black in front of gray, of a window and of a dark wall, with and without a lifter behind it. Distances were right to 2 mm, and what it couldn't see it refused. Other dark round things that move with the lifter are the likeliest mistake.

### On the filming screen

In the test app, **Film a lift** shows the level and guides. Record gives you five seconds to get to the bar. Stop shows the angles, the largest change and the average number of frames recorded per second. The numbers stay on this screen after you delete the video. Tracking the plate and correcting the path come in [step 35](plan.md#measuring-steps-50-51-and-31-to-37).

- **A live level** from the phone's motion sensors, for both ways it can be off: tilted up or down, and leaning to a side. Each shows its degrees and which way to turn. **Green** is a lean within 1 degree and a tilt within 5. Green always comes with a word or a sign too, not only the color.
- **The plate check:** a circle shows where the plate goes, and a line marks room for the bar at the top. A line below says [what the app sees](#what-makes-a-video-work). It doesn't know yet whether the top of the lift will fit.
- **It only advises.** Filming starts without green, and the result says what was off.
- **The angles belong to each clip's numbers:** tilt and lean at the start, and the largest change until the end. If the phone was bumped by more than 1 degree, the clip is marked rough. The test app shows them until you leave the result. From step 35 on they are saved, and stay when the video is deleted.

**The leftover is corrected in the math,** so nobody has to be exact. Worked out for a bar that rises 1 m, 3.5 m away from a phone at hip height:

| Off by | Without correction | With it |
| --- | --- | --- |
| **Lean,** 1 degree | 1.7 cm toward or away | About 0.5 cm, if the sensor is 0.3 degrees off |
| **Lean,** 3 degrees | 5.2 cm | The same |
| **Tilt,** up to 10 degrees | Under 0.5 cm of height | About 0.1 cm |
| **Not side-on,** 10 degrees | 1.7 cm for each 10 cm that the bar slides along itself | Not corrected |

- **Lean matters most.** The picture is turned back by the saved angle. Tilt needs the lens's focal length as well, which the camera gives.
- **The level can't see whether the phone is side-on.** Only the plate shows that, and weakly: turned by 10 degrees it looks 1.5% narrower, by 15 degrees 3.4%. So the check catches about 15 degrees and more, and a line on the floor helps better.
- **For a video from another app** the angles are missing. Tilt can be worked out from the plate, which looks smaller at one end of the lift. Lean can't, so toward and away stay rough.
- **To find out on a real phone:** how exact the sensors are when the phone is upright (against a spirit level), and whether the camera's own stabilizing turns the picture. If it does, it has to be off.

### What makes a video work

Tried in January 2027 with drawn lifts in drawn garages and rooms, on a Mac. It decided which tips the app gives, in this order. A real phone hasn't confirmed it yet.

| What | What it did | In the app |
| --- | --- | --- |
| **A plate smaller than 45 cm** | The only mistake that gives wrong numbers without a warning. At 42 cm distances are 7% too high, at 40 cm 12%, at 35 cm 28% | First tip |
| **Not from the side** | 10 degrees cost 0.3 cm. From 15 on it is refused | First tip, and "Turn its flat side to the phone" |
| **A black plate that moves between a bright and a dark background,** such as a half-open garage door | It is lost, and there is no number. A door that fills the whole background is fine, and so were colored plates | Second tip |
| **A black plate before something as dark, or hardly any light** | No number | Second tip, and "Too dark" |
| **Somebody walks past, or the plate leaves the picture** | No number | Third tip |
| **Distance** | The same from 1.5 to 6 m. At 8 m a black plate is too small | "Too close" and "Too far" |
| **60, 120 or 240 frames, a slower shutter** | No difference for slow lifts | No tip |
| **A ruler in the picture** | Nothing reads it. The plate is the ruler | No tip |

**While the phone is being set up,** the app looks at two frames a second and says whether it sees the plate, or what is in the way. It says it only after seeing the same twice, and keeps nothing of those frames. It stops when the countdown starts. Where a camera can't do both, there is no such line, and filming works as before. It only advises, and its limits for "too dark" and "bright light" are guesses until real phones have tried it. The code is in `core/crates/bar/src/sight.rs`.

### Tests

Same rule as below: "rough" until passed. The pass marks were set before anything was measured.

| Test | What | Pass |
| --- | --- | --- |
| **C1. Drawn video** | A drawn plate on a known path, saved as a real video file: 240, 120 and 60 a second, with noise, blur and a lean | Distances within 1 cm, peak speed within 0.05 m/s at 240, no rep missed or invented |
| **C2. Nothing there** | No plate, no lift, a deadlift, a rep cut off, stretched time | No number, and why |
| **C3. Tape** | The owner's video, with a mark at a measured height beside the bar | Pull height within 2 cm |
| **C4. By hand** | 10 reps of the owner's, the plate marked by hand in each frame at 240 | Peak speed within 0.1 m/s in 9 of 10, path within 1.5 cm |
| **C5. Frames** | The same clips with every 2nd and 4th frame | The lowest rate that still passes C4 becomes the least the app takes |
| **C6. Level** | One set filmed three times: green, leaning 3 degrees, tilted 8 | After the correction, toward and away within 1 cm of a string with a weight, hung beside the bar |

### The first real try

For the owner, 10 minutes at most, with an app from TestFlight or the Mac. It shows whether filming and picking work on a real phone, not how exact the numbers are: that is C3 to C6.

**You need** a bar with a **full-size plate, 45 cm across**, on the side you film. Smaller plates give wrong numbers without a warning. Take a light weight, no more than a warm-up. Stop if anything hurts.

1. **Set up (3 minutes).** Stand the phone upright on something steady, 3 to 4 m to the side of the bar, at hip height and square to the plate. Good light, and nothing between the phone and the plate.
2. **Film in the app (3 minutes).** In the Lift tab, under "Past lifts", open one with a power clean, squat or bench press, then "Bar path and speed". The [test copy](architecture.md#the-test-copy-beside-it) has invented ones to open. Choose a set of the exercise you will film. Nothing is saved, so any set will do. Tap "Film a set", allow the camera, turn the phone until it says "Level", put the plate in the circle, and tap Record. You have five seconds to get to the bar. Do 2 or 3 reps. For a clean the bar rests on the floor before each rep. For a squat or bench press, hold it still for a second before the first one. Then tap Stop, and keep the app open while it measures.
3. **Check the plate (1 minute).** On the result, tap "Check the plate". The circle should sit on the rim.
4. **Pick a video (3 minutes).** Use one that the phone's Camera app filmed in slow motion at 240 frames a second, from the side, of the same kind of lift. If there is none, film 2 reps that way now. Go back, tap "Pick a video", choose it, and allow access to that video or to all. Don't edit it first. Check the plate again.

**What to tell us,** in words. No video and no picture is needed:

- For each of the two: did numbers come, or which sentence came instead?
- Was the number of reps right?
- Did the circle sit on the rim? If not, was it too big, too small or beside it? What color is the plate, and does it have a ring?
- About how many seconds did measuring take, and how long was the video?
- Was anything unclear or in the way: the level, the five seconds, the question about Photos?

### Coaching

Claude gets **numbers only, never a video or a picture:** for each rep the six above and how the bar moved toward and away at four moments, how sure the program is, the weight, and the same numbers from earlier sets at a similar weight. No name, date of birth or place.

- **One thing to work on** for each set, with the numbers behind it. If the reps are alike or the numbers are rough, it says that instead.
- **It says what the bar did, not what the body did.** The bar's path can't show a bent arm or a rounded back, so Claude may ask about them and never claims them.
- **It never raises a weight, and never says to go on with pain.** The [lift rules](recommendation.md#next-weight) decide the weight, as for every lift.
- **Without Claude** the numbers and the picture are the same.
- **Real numbers go to Claude only after the owner's own yes.** Until then every rep is invented.

## Jumps from video

**What the user does.** Phone low and steady, about 2 m away, feet and head in the picture, good light. Film the jump. The app shows the moment of takeoff, and a slider moves frame by frame. The same for landing. Then: "38.2 cm", Save or Again. The three tries of a day become one result, the best.

**How it works.** Height = 9.81 × time in the air² ÷ 8. At 240 frames a second, one frame off is about 0.6 cm on a 40 cm jump. At 120 it is 1.2 cm, at 30 it is 4.8 cm.

- **240 frames a second is what we use.** 120 is accepted and marked rough. Normal video is refused.
- **The landing is the biggest error.** Landing with the body 5 cm lower than at takeoff adds about 2.5 cm, and 10 cm lower adds about 5.
- **Standing vertical jumps only.** With a run-up it takes [another way](#jumps-with-a-run-up), and for a broad jump a tape measure wins.

### Finding the frames: a ladder

Each rung is built only if the one below isn't good enough.

| Rung | How | Moves on when |
| --- | --- | --- |
| **0. By hand** | Slider, frame by frame. Every other way is measured against it | Always there |
| **1. Rules on Apple's body points** | Vision finds the person in each frame, on the phone. The hips rise and fall on a free-fall curve, which puts the slider near the right frames | If [M2](#the-real-tests) passes, the app picks and the user confirms. If not, it only places the slider, and rung 2 is worth it if picking annoys people |
| **2. A small trained model** | Looks at the feet in about 60 frames around each moment. Runs on the phone with Core ML | [Step 37](plan.md#measuring-steps-50-51-and-31-to-37). The same test, on people and places it has never seen |

- **Expect rung 1 to find the moment, not the exact frame.** Vision's lowest point is the ankle, and the toes leave last and land first.
- **The height comes from the two frames.** The curve is only a check, because it scatters more (0.8 to 1.6 cm, against 0.5). If the landing comes more than 30 ms later than the curve says: "You may have landed low. Again?"
- **Training a model.** The hand-picked frames are the labels. About 100 to 150 clips for one person, or 300 to 500 from at least 15 people and 15 places for anyone (judgment). First label 30 clips twice, a day apart: no model can beat that. Try a small decision tree on the body points first. Ask before using public clips, because their license may not cover an app.
- **Never a language model.** They look at 1 to 24 frames a second, we need 240, and most would need the video to leave the phone.

### Jumps with a run-up

**The running vertical,** off one foot or two ([step 51](plan.md#51-jumps-with-a-run-up)). One foot and two feet are different jumps, and neither is compared with a standing one.

| Way | What spoils it | Trust |
| --- | --- | --- |
| **Touch a height:** the highest mark on a wall or a hoop, minus the reach standing flat | Swinging past the best moment, one shoulder lifted higher | **The best one.** Needs chalk and a tape, no camera. The camera can only show which try was highest |
| **Hip rise** on video, from takeoff to the top | The size of a pixel at the jumper, a leaning phone, a knee or arms pulled up, which move the hip inside the body | **The camera's main way,** rough until [M8](#the-real-tests). Good for comparing one's own jumps, less so for the height itself |
| **Time in the air** | Leaving on a long, stretched leg and landing on a bent one, often on the other foot | **A check only.** It mostly reads too high |

- **Why time fails here.** Landing with the body 10 cm lower than at takeoff adds 5 cm, and 20 cm lower adds almost 10. After a run-up that is normal, and "land as you left" can't be asked of someone who is moving forward.
- **Hip rise needs a known length where the jump happens:** a stick or tape of 1 to 2 m, standing at the takeoff spot, filmed before the jump. If the jumper is 20 cm nearer than the stick, from 4 m away, a jump of 60 cm reads 63.
- **Square to the run-up and level.** The body travels forward in the air, so a lean of 2 degrees changes the height by 2 to 3 cm. The [level](#on-the-filming-screen) corrects it.
- **The hip rises from the last frame on the ground,** not from standing. So the number is lower than a reach, which has the stretched foot in it. The two are never mixed.
- **When the two camera ways differ** by more than the landing explains, there is no number, only "Again?"
- **Broad jump and long jump: a tape wins.** A phone 1% wrong about its scale is 2.5 cm off over 2.5 m, and it has to find the heel in the picture. A tape is good to about 1 cm and takes 10 seconds. The phone can show the try again, but the distance is typed in.
- **They load the shins, knees and heels more than a standing jump.** The [rules for jumps](records.md#safety) hold for them as they are: never with an open sore spot in the back, hips, legs or feet, and 10 jumps at most in all. The first time at about 80%.

## Bar speed

**What it's for.** The same weight moving faster is a sign of getting stronger, without a heavy test. And a set in which the last rep is much slower than the first was a hard one.

### With the watch

The default for the lifts below, but not for the power clean, and built after the camera.

The watch measures in every lift while it is worn, whichever device logs the sets, and the user does nothing else. The set is saved first, always. At first the speed is only on the page of the past lift, on the phone. Later it appears on the rest screen too, a moment after the set: "0.46 m/s. Last rep 18% slower."

| Exercise | What studies show | At first |
| --- | --- | --- |
| **Squat** | Typical error 0.06 m/s | Rough until [M3](#the-real-tests), likely to pass |
| **Bench press** | Mixed | Rough, may fail |
| **Deadlift** | Reps counted well. No study of speed found | Rough, may fail |
| **Overhead press, rows** | Nothing found | Rough |
| **Power clean** | Sensors on the bar or body varied by 0.11 to 0.32 m/s at the peak from lift to lift. The wrist turns over in the catch | Not measured. [The camera](#the-power-clean-first) does it |
| **Pull-ups, dips, machines, dumbbells** | The wrist doesn't move with the weight, or each hand moves alone | Not measured |

- **It needs a short stop at the top** (on the floor for a deadlift). Small errors add up, and each stop resets them. Sets without one are marked rough.
- **Without a watch workout running, nothing is recorded.** Only the test copy, which has none, records as long as it is open.
- **It is off until the user switches it on,** in Settings on the phone. What is kept of it is in [raw motion of lifts](#raw-motion-of-lifts).

### With the phone's camera

Phone on a tripod, about 3 m to the side, at the height of the middle of the lift. The user taps the plate once and gives its size (450 mm unless changed). It films at 60 frames a second, or faster for a [power clean](#the-power-clean-first), follows the plate and shows each rep. It works without a watch. A wrong plate size, a camera that isn't square to the bar, or someone walking past spoils it.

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
| **Progress at the same weight** | Steady for a person, but an error of 0.06 m/s hides small steps | A line on the exercise's page, once its test has passed: "80 kg moved at 0.52 m/s, 0.45 in October". Until then earlier sets may stand beside it, each marked rough |
| **How hard a set was** | Off by under 2 reps in the squat and about 1 in the bench. Failed in the trap bar deadlift. Without a device people are off by about 1 | After a slow set: "Looked like a 9. Right?" The user's tap is the rating. Never offered for a set that looked easy, because a low rating can [speed up the next steps](recommendation.md#next-weight) |
| **Stopping a set** | Same strength as other plans, less muscle | Off. If turned on, a line after the set: "The last rep was a third slower. One set fewer is fine." It can only make a workout shorter |
| **Today's max** | Off by 6 to 8% in the squat | Not shown |
| **Seeing the number** | People move the bar about 8% faster when they see it | After the set, not during it |

**Never:** a higher weight, a longer set, more sets, a pain or light-day limit lifted, or a rating saved that the user didn't tap.

## Video and motion data

- **Video is worked on where it was filmed.** It isn't sent to a server or a cloud model.
- **In the phone app,** the recorder requires 240 frames a second. The lean and tilt at the start go into the math. The app deletes the recording as soon as it is measured, refused or canceled, or when the person leaves. A picked video stays in Photos and isn't copied. Saving the numbers comes later: see [what one saved set holds](#what-one-saved-bar-set-holds).
- **Deleted when you leave the result** in the test app, or sooner if you tap Delete or Save to Photos. Anything left over from a crash is deleted at the next start.
- **Keeping it** puts it in the user's own Photos. The app says that Photos may copy it to iCloud. It keeps no copy.
- **Video is never in sync, a backup, the export file or a log.** Only numbers are stored.
- **Filmed without sound,** so the app never asks for the microphone. It asks for the camera at the first use.
- **Raw motion from the watch** is deleted once it was used, and never synced, except that of lifts, below.
- **Training on one's own clips** is a separate choice, off by default, with its own screen. It copies the chosen clips and their two frame numbers to the user's own computer, and nowhere else. They never go into the repo. **A model trained on them is personal too** and stays out of the repo, in a folder that git ignores.

### Raw motion of lifts

It may be kept, and synced to the user's own server once that is live. **Only for the speed of the bar,** and only after the user switched it on. Decided by the owner on January 2, 2027, so that a better calculation can be used on earlier sets too. Video and all other health data keep their rules.

- **The switch** is "Bar speed from your watch" in Settings, off at first. It says what is recorded and what for, and that it isn't sent to a server yet.
- **Recorded** in every lift that the watch measures, whichever device started it or logs the sets.
- **Kept** are only the sets of squats, bench presses and deadlifts with a barbell, [cut out by their time](architecture.md#one-lift-on-the-phone-and-the-watch). Everything between them goes once the lift is over, and so does a lift without sets. No other exercise, and never the power clean.
- **Its home is the phone.** At most 200 MB there, which is about 1,000 sets or more, and 50 MB on the watch. The oldest goes first.
- **One button deletes all of it** on both devices. What the watch sends later from before that is deleted as it arrives.
- **Not in** the export, a device backup, a spreadsheet, a log or an answer to Claude.
- **The speed is worked out on the phone** each time the page of the past lift is opened (`apple/App/Bar/WristSpeed.swift`), and isn't saved. So a better calculation also counts for earlier sets.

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
| **M8. Run-up** | 20 jumps off each kind of takeoff, on 2 days, touching a chalk mark | The change in touch height from jump to jump | Hip rise follows it within 2 cm in 9 of 10. Time in the air is noted beside it | Stays rough. Touching a height is the only way that sets a record |

## 31. The math

**The camera's part is built for the power clean and for lifts that are lowered first,** in Rust: [`core/crates/bar`](#one-version-for-the-mac-and-the-phone). **The watch's part is built too,** in the same crate: [what it does](#the-watchs-part). Jumps, and both together, are still to come.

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

#### The watch's part

`core/crates/bar/src/wrist.rs` measures squats, bench presses and deadlifts from the motion of one set, and gives the reps or one plain reason. Each rep has the time, the distance, and the average and peak speed of its way up. The set has the slowdown and why it is rough, which it always is. The number of logged reps changes nothing but a remark: "The watch counted 4 reps, and you logged 5." Swift calls `wristSpeed(file:lift:logged:)`.

**The file, version 1.** One for each set, little endian. It doesn't say which exercise, weight or reps: those are found by the set's ID, which is the file's name.

| Bytes | What |
| --- | --- |
| 0 to 3 | `LMO1` |
| 4 to 5 | Samples a second asked for, 100 |
| 6 to 7 | Zero |
| 8 to 15 | Time of the first sample, in microseconds since 1970 UTC, with a sign |
| Then 16 for each sample | Microseconds since the first sample (4, no sign). Acceleration without gravity, three times 2 bytes in 1/2048 g. Gravity, three times 2 bytes in 1/16384 g |

- **Which way is up.** Core Motion reads 1 g downward at rest and nothing in free fall, so its acceleration points against the real one. Its part along gravity is therefore up. **Check this with the first real recording:** if it is wrong, squats get no number.
- **Stops are guesses at first.** A bar that moves evenly looks as still as one at rest. So every pair of possible stops is tried. Between two real ones, speed and height come out near zero by themselves, and there is exactly one way down and up. The row of stops with the most such reps and the smallest corrections wins.
- **What the sensor reads at rest** is taken from other still moments within 10 s in which the watch was held the same way.
- **A deadlift is measured from the floor to the stop at the top,** if there is one, because a bar that hits the floor is too quick for the sensor. So the last rep may be dropped.
- **No number, but a reason:** a damaged file, more than 0.05 s missing within or up to 15 s before the set, reps without a stop before, between or after the others, distances that don't fit the lift (squat and deadlift 25 to 100 cm, bench press 15 to 70), and fewer than two reps.
- **A wrist that turns more than 40 degrees** isn't holding the bar. That keeps out most of what hands do between sets.

**Measured with invented sets,** 300 reps of each lift for each line, after up to half a minute of walking and arm movements. The errors are what 95 of 100 stay under, for the worst of the three lifts. No rep was missed or invented, and no set refused.

| | Average speed, m/s | Slowdown, in points |
| --- | --- | --- |
| **V1**, no errors | 0.012 | 1 |
| **V2**, usual | 0.009 | 2 |
| **V3**, wrist moves 3 cm | 0.024 | 2 |
| **V4**, steady error 0.15 | 0.009 | 2 |
| **V4**, noise 0.15 | 0.012 | 4 |
| Usual, and the body sways by 1 cm each way | 0.025 | 8 |

- **Where it gets worse.** Swaying by 2 cm: 0.045, and 24 of 180 sets had reps missing or no number, most of them bench presses. A way up of 3 s at an even speed: up to 0.05 off, in a deadlift 0.07, and 0.1 with a hard landing.
- **V7, hardly a stop.** With no stop at the top, none of 180 sets got a number. With 0.1 s about 1 in 16 did, and with 0.2 s about 2 in 3. Those numbers were within 0.04 in all sets but one, but about 1 in 10 of the sets had reps missing, with the remark.
- **V10, nothing there.** In 300 stretches of 90 s of walking and arm movements no squat or bench press was invented, and one pair of deadlifts was.
- **Not tried, because only real wrists can show it:** how still a lifter really stands under a heavy bar, how the watch's own filter handles a hard landing, and standing up between deadlifts without the bar, which can look like a rep.

## For builders

```sql
jump_try  (id, result_id, day, what, flight_us, fps, picked, late_ms, method_version)
          -- picked: hand | rules | model
set_speed (id, set_id, source, reps_json, rough, corrected, tilt_deg, lean_deg, moved_deg, method_version)
          -- source: watch | camera | both. The three angles only with a camera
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
- **The app uses `CMMotionManager` at 100 a second,** so that every watch gives the same. Each set is [one file](../apple/AppLogic/Sources/AppLogic/MotionFile.swift), named by its ID: a header of 16 bytes and 16 bytes for each sample, so at most 200 KB.
- **After the set is on disk,** never before: motion is cut and worked out in the background, once the lift is over. The [100 ms](architecture.md#speed-requirements) for saving a set don't move.
- **With the camera:** the watch sends the motion of its sets to the phone after the lift. Until it arrives, the camera's own number stands.
- **Frame times** come from the capture session's [clock](https://developer.apple.com/documentation/avfoundation/avcapturesession/synchronizationclock).
- **Video files** go to the app's temporary folder, are left out of backups and have full file protection. Deleting one doesn't depend on the result being saved.
- **Vision** has [body points](https://developer.apple.com/documentation/vision/detecting-human-body-poses-in-images) down to the ankle and an object tracker. For any other model, check the license of the model *and* of its training pictures.
- **A trained model has to give the same frames on the phone as on the computer** for 20 clips before it counts.

## Evidence

Read as full text or abstract. Solid for jump height from hand-picked frames. Fair for a camera at the plate, and for the wrist in a squat. Our own numbers come from invented signals. **For jumps with a run-up we found no test of a phone,** so what is said there is geometry and judgment.

- **Jump height from video** agrees almost perfectly with lab equipment, and late landings are a source of error ([Gençoğlu 2023](https://pmc.ncbi.nlm.nih.gov/articles/PMC10656545/), 21 studies). Operators don't need experience ([Yang 2026](https://pubmed.ncbi.nlm.nih.gov/41586013/)). Following the hip fixed bent-leg landings in the lab ([Nishioka 2025](https://pubmed.ncbi.nlm.nih.gov/39500308/)). An app that finds the frames itself varied by 4.1%, against 2.9% for a force plate ([Tan 2024](https://pubmed.ncbi.nlm.nih.gov/38953840/)). A pose model that sees toes read 5 to 6% high ([Aleksic 2024](https://pmc.ncbi.nlm.nih.gov/articles/PMC11511341/)). A stretched foot at takeoff and a flat one at landing can add up to 6 cm by itself ([Gonçalves 2024](https://pmc.ncbi.nlm.nih.gov/articles/PMC11368081/), worked out, not measured). One phone and a body model gave standing jumps close to a force plate, off one leg too ([2023 study](https://arxiv.org/abs/2302.10749), 16 people, read as an abstract). Using gravity for scale is noisy ([2023 study](https://pmc.ncbi.nlm.nih.gov/articles/PMC10249733/)).
- **Models and clips.** A compact model was within one frame in 96% of cases for tennis (3,345 clips) and 68% for diving (3,000) ([Hong 2022](https://arxiv.org/abs/2207.10213), [code](https://github.com/jhong93/spot)). Jump clips with force plates: [BioCV](https://pmc.ncbi.nlm.nih.gov/articles/PMC11604968/), [on request](https://researchdata.bath.ac.uk/1258/). [ForcePose](https://arxiv.org/abs/2207.05845) has only 50 frames a second. [642 pictures of plates](https://universe.roboflow.com/barbell-weight/barbell-weight-detect), of unchecked origin. We saw only a search summary of the last two. Language models: [frame rates](https://ai.google.dev/gemini-api/docs/video-understanding), and a [test of 21](https://arxiv.org/abs/2503.14935) on fine motion.
- **At the wrist.** Apple Watch in the squat: typical error 0.064 m/s ([Achermann 2023](https://pmc.ncbi.nlm.nih.gov/articles/PMC10383699/), 22 trained people, with short stops). Other sensors: 0.04 to 0.07 in bench, squat and hip thrust ([Balsalobre-Fernández 2017](https://pmc.ncbi.nlm.nih.gov/articles/PMC5581394/)), fine in [Pelka 2022](https://pmc.ncbi.nlm.nih.gov/articles/PMC9864822/), not valid in [Orange 2019](https://pubmed.ncbi.nlm.nih.gov/29742745/). An Apple Watch app counted reps well in squat and deadlift, not in bench ([Oberhofer 2021](https://pmc.ncbi.nlm.nih.gov/articles/PMC8471343/)). Reviews: most sensors valid ([Clemente 2021](https://pmc.ncbi.nlm.nih.gov/articles/PMC8038306/)), but most studies had no proper reference ([Weakley 2021](https://pmc.ncbi.nlm.nih.gov/articles/PMC7900050/)).
- **The power clean.** Ten weightlifters, 40 to 100% of their best, against 3D cameras at 250 a second: a cable device was within 0.07 m/s from lift to lift at the peak, and the sensors 0.11 to 0.32 ([Thompson 2020](https://pmc.ncbi.nlm.nih.gov/articles/PMC7404723/)). It tried no phone camera on the clean, and we have read no study that did. For the snatch, 61 elite lifters were measured from the side with a normal camera, the plate as the scale: the bar peaked at 1.9 m/s and dropped 17 cm into the catch, and lifts lost to the front had moved back less ([Nagao 2019](https://pmc.ncbi.nlm.nih.gov/articles/PMC6628121/)). That is another lift, so it sets no mark here.
- **By camera.** The best of three apps was off by 0.01 to 0.04 m/s, and the others were worse ([Renner 2024](https://pmc.ncbi.nlm.nih.gov/articles/PMC11575817/), 589 reps, the reason for our setup). An older app wasn't good enough ([Kasovic 2021](https://pubmed.ncbi.nlm.nih.gov/33666594/)).
- **Using speed.** No gain in strength over ordinary percentages ([Liao 2021](https://pmc.ncbi.nlm.nih.gov/articles/PMC8601436/), [Wang 2026](https://pmc.ncbi.nlm.nih.gov/articles/PMC12870409/)). Stopping sets early means less muscle ([Jukic 2023](https://pmc.ncbi.nlm.nih.gov/articles/PMC9807551/)). Reps left: squat ([Jukic 2024](https://pubmed.ncbi.nlm.nih.gov/38418370/)), bench ([Martínez-Rubio 2025](https://pubmed.ncbi.nlm.nih.gov/40125884/)), trap bar deadlift ([Chen 2026](https://pubmed.ncbi.nlm.nih.gov/42328880/)), beginners and trained lifters alike ([Morán-Navarro 2019](https://pubmed.ncbi.nlm.nih.gov/29944141/)), without a device ([Halperin 2022](https://pubmed.ncbi.nlm.nih.gov/34542869/)). Max from speed ([Fitas 2024](https://pubmed.ncbi.nlm.nih.gov/39356873/)). Seeing the speed ([Weakley 2023](https://pubmed.ncbi.nlm.nih.gov/37410360/)).
- **Sensor rates** and the need for a workout session: [Apple, 2023](https://developer.apple.com/videos/play/wwdc2023/10179/).

**Patents.** Some ways of measuring are patented. This page uses textbook physics and published studies, and copies no app. If the app is ever sold, someone qualified should check first.

**Not confirmed:** what measuring costs in battery (M7), whether motion keeps coming with the wrist down on watchOS 27 (M3 and M7), how fast Vision works through a clip at 240 frames a second, and whether BioCV or the plate pictures may be used for a model inside an app.

## What one saved bar set holds

Not saved yet. It needs its own migration, and takes the place of `set_speed` [above](#for-builders) for the camera. `LoggedBarSet` and `BarReading` in `apple/App/Bar` have all of it, so saving is one call, where the result appears. It is made again if the person changes which set the video is for.

- **Which set:** the ID of the logged set, which gives the lift, exercise, weight, reps and day. One result for each set, and it goes when the set is deleted.
- **How it was read:** `clean` or `lowered`, the camera, the version of the method, frames a second, tilt, lean if it is known, and whether the phone may have moved. Always rough for now.
- **For each rep:** peak and average speed (mm/s), the top and the catch or bottom (mm), the time down and up (ms) if it was lowered first, and whether the plate was hidden for a moment.
- **A thinned path for each rep:** about 60 points of time (ms), sideways, height (mm) and speed (mm/s). Always keep the first, the last, the fastest, the highest and the lowest point. That is about 1 KB a rep.
- **Never:** the video, the frame under "Check the plate", its name, its place, or its ID in Photos.
