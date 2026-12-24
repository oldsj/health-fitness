# Testing on your phone and watch

A small orange app called **Test app** answers four questions before we build the real one. It shows counts and times from Health, keeps only the answers, and sends nothing anywhere by itself.

You need about 25 minutes outside, 10 minutes at home, and one minute on each of three mornings.

## Install

**You, once:**

1. Do the [setup list](plan.md#now-before-the-test-app-about-45-minutes-plus-downloads): Xcode, your account in it, the bundle IDs, and TestFlight on the phone.
2. When Apple emails that the build is ready, open TestFlight on the phone and install Test app. If it isn't on the watch after a few minutes, open the Watch app on the phone and tap Install beside it.

**An agent, or you:**

1. Copy `apple/Config/Local.xcconfig.example` to `Local.xcconfig` and put in your team ID and bundle prefix.
2. On `main`, run `make testflight APP=probe`. It builds, signs and uploads.

With a cable instead: put the device IDs in `Local.mk`, turn on Developer Mode on both devices, then run `make probe-build`, `make probe-phone` and `make probe-watch`.

## At home, 10 minutes

1. Open Test app on the **phone** and tap **Allow Health**. Turn everything on, and choose **all** data, not the last 30 days.
2. Do the same on the **watch**.
3. *Skip 3 and 4. Listing runs in the Workout app isn't planned anymore.* Phone: **S3 List a run**. It puts a run on your watch, changes it, and removes it. Each time, look in the watch's Workout app and tap Yes or No. Give each one up to 2 minutes.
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
| S1 | Start in our app opens your run | You start runs by hand until [our own recorder](running.md) is there |
| S2 | The app knows by itself which run you did | It matches by type and day, and asks when unsure |
| S3 | The day's data fits in one message to the watch. Listing runs in the Workout app isn't planned anymore | We send it as a file |
| S4 | The watch can score last night while the phone is still locked | The score comes a bit later |

No answer stops the first version.

## Later: one outing with our own recorder

**S10,** once step 44 is ready. 25 minutes outside, walking is fine, with the phone at home. The steps and what passes are in [running.md](running.md#the-test-on-a-real-watch).
