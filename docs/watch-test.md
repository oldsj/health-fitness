# Testing on your phone and watch

A small orange app called **Test app** answers four questions before we build the real one. It shows counts and times from Health, keeps only the answers, and sends nothing anywhere by itself.

You need about 25 minutes outside, 10 minutes at home, and one minute on each of three mornings.

## Install

**You, once:**

1. Do the [setup list](plan.md#now-before-the-test-app-about-40-minutes-plus-downloads): Xcode, your account in it, Developer Mode on the phone and watch.
2. Connect the phone to the Mac with a cable. Keep the watch on your wrist, unlocked and near.
3. Say OK to the test app reading your Health data (OK 2 in the plan).

**An agent, or you:**

1. Copy `apple/Config/Local.xcconfig.example` to `Local.xcconfig` and put in your team ID and bundle prefix.
2. Copy `Local.mk.example` to `Local.mk` and put in the phone and watch IDs that `xcrun devicectl list devices` shows.
3. Run `make probe-build`, `make probe-phone` and `make probe-watch`.

If the build says that a device isn't registered, open `apple/App.xcodeproj` in Xcode, choose **Probe** and your phone at the top, and press Run. Then do the same with **ProbeWatch** and your watch.

## At home, 10 minutes

1. Open Test app on the **phone** and tap **Allow Health**. Turn everything on, and choose **all** data, not the last 30 days.
2. Do the same on the **watch**.
3. Phone: **S3 List a run**. It puts a run on your watch, changes it, and removes it. Each time, look in the watch's Workout app and tap Yes or No. Give each one up to 2 minutes.
4. Watch: **S3 List a run**. The same, once.
5. Open Test app on the watch and keep its screen on. Phone: **S3 Size limit**, then Start. Wait for the number.
6. Phone: **Day totals**, then Compare.

## Outside, about 15 minutes

Walking is fine. The session is 3 minutes easy, then 1 minute faster and 1 minute easy, three times, then 200 meters.

1. Watch: **S1 Start the run**, then **Start**. Count every tap you make in Workout until the clock runs.
2. Go. Let the watch lead you through the steps. Don't pause.
3. After the 200 meters, end the workout and save it.
4. Watch: open Test app, then **S1** again, and tap how many taps it took.
5. Watch: **S2 After the run**, then **Check**. If it finds no run, wait a minute and check again.
6. Phone: **S2 After the run**, then **Check**.

## Three nights

Wear the watch to bed, with sleep tracking on. When you wake up:

1. **Before you touch the phone,** open Test app on the watch, then **S4 Last night**. Wait until it says Yes or No.
2. Unlock the phone, open Test app there, then **S4 Last night**.

If it says No, tap **Check again** about 15 minutes later.

In these days, don't swipe Test app away on the phone. That stops the wake-up count.

## At the end

1. Phone and watch: **Wake-ups**, then **Keep this answer**.
2. Phone: **Answers**, then **Send answers**. Send them to yourself and paste them to the agent. They hold yes or no, taps, seconds and sizes, and no health readings.
3. Phone: **Clean up**, then **Remove all tests**. It clears the phone and the watch. A line from the watch shows up under Answers.
4. Delete the test session in the Fitness app if you don't want to keep it. The app can't, because Apple's Workout app saved it.

Keep Test app installed. Step 18 uses it again.

## What each answer decides

| Test | Yes means | No means |
|---|---|---|
| S1 | Start in our app opens your run | You start runs by hand for now |
| S2 | The app knows by itself which run you did | It matches by type and day, and asks when unsure |
| S3 | Planned runs can also be listed in the Workout app | We leave that out |
| S4 | The watch can score last night while the phone is still locked | The score comes a bit later |

No answer stops the first version.
