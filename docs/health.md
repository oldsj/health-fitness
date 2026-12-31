# What the app reads from Apple Health

The app asks once, in one go, for pretty much everything that Apple lets an app read. It only reads: nothing new is written. The runs and lifts that it records itself are saved to Health as before, and nothing else is.

**Where it goes:** the daily values below are in the app's database on the phone, and go to the [user's own server](architecture.md#what-the-server-is-for) once they said yes to a list that names them. That server isn't live yet, so nothing goes anywhere today. Someone who turned sending on when the list was shorter is asked again first. They don't go to the watch, into a log, a spreadsheet file or a saved copy, or to an AI, and no tool on the server answers with them.

**Weight, body mass index, lean mass and body fat aren't sent** to that server either, until [their own guards](plan.md#body-weight-the-guards-that-replace-the-old-ones) are there. Height, waist and resting energy are sent. Health works resting energy out from the weight, height, age and sex, so with the height it gives a rough idea of the weight, but not the number. This is how it is built today and no promise to the user, so no text in the app says that data stays on the device.

**What the pick is made from** is only this, as before: workouts, sleep, heart rate, heart rate variability with the beats it is worked out from, walking and running distance, and effort. How is in [recommendation.md](recommendation.md). No other kind changes a pick. A test holds that.

## How a day is kept

There is one value for each day and kind, with its unit and, where it helps, the lowest and highest of the day. A day without a value is unknown, never 0. No single sample is kept: Health has them, and they can be read again. That is also why a saved copy leaves the days out. They are in the table `health_day`, and those that give the weight away in `weight_day`. What is deleted in Health is deleted here and on the server. [How that works](architecture.md#a-value-for-each-day).

The one list is `HealthKind.all` in `AppLogic`, with the unit and the way a day is summed up. A new kind is one line there and one here, and `askVersion` goes up by one, so that the app asks about it once. A new kind is sent to the server too. If it says something about the weight, put it in `HealthDay.isWeight` and in `is_weight` on the server first.

| A day is | For |
|---|---|
| The total | What adds up: steps, distances, energy, food. Health itself leaves out what the phone and the watch both counted |
| The average, with the lowest and highest | What is measured many times: heart rate, speeds, oxygen |
| The last one, with the lowest and highest | What is measured now and then: weight, VO2 max, resting heart rate |
| The number | Notices, ECGs, routes, hearing tests, washing hands. What is in them isn't read |
| The worst grade | A symptom: 0 not there, 1 there, 2 mild, 3 moderate, 4 severe |
| The minutes | Mindfulness and brushing teeth. For sleep, those of each stage, on the day the user woke up |

A day is a day on the phone's clock in the time zone where it is read, so days on a journey can be off by some hours.

## The kinds

| Kinds | What for |
|---|---|
| Steps, walking and running distance, flights climbed, exercise, move and stand minutes, stand hours, the goals of the rings | How active a day was besides the workouts |
| Active and resting energy, physical effort | What a day took, beside the food eaten |
| Wheelchair pushes and distance, NikeFuel | The same for those who have these instead of steps |
| Distance, speed, power, cadence and threshold power for cycling. Distance and strokes for swimming, and depth under water. Distances and speeds for rowing, paddling, cross-country skiing, downhill snow sports and skating | Progress in each sport |
| Workout routes | Only on how many days there are some. [Where a route is kept](running.md#where-the-route-is-kept) stays as it was |
| Running speed, power, stride length, up and down, and ground contact | Running form over months |
| Walking speed, step length, asymmetry, both feet on the ground, stairs up and down, six-minute walk, walking steadiness and its notices, falls | A change in walking that can follow an injury |
| Heart rate, resting and walking heart rate, both kinds of heart rate variability, cardio recovery, VO2 max | Fitness and recovery over months. The pick goes on using its own numbers of the night |
| Time in atrial fibrillation, perfusion index, blood pressure, ECGs, notices of a high, low or irregular heart rate, of low cardio fitness and of hypertension | Beside the training, for the user and their doctor. The app says nothing about them |
| Sleep and its stages, wrist temperature, breathing rate and disturbances, blood oxygen, sleep apnea notices | Nights over months, and signs of getting sick |
| Forced vital capacity, air out in one second, peak flow | Breathing over months |
| Weight, body fat, lean mass, body mass index, height, waist and hips | Body measurements over months. No rule on [food or weight](food-and-weight.md) reads them |
| Body temperature, blood glucose, skin conductance | Signs of getting sick, and how food and training show |
| Energy eaten, protein, carbohydrates, fiber, sugar, water, caffeine, all fats, cholesterol, alcoholic drinks, blood alcohol | Food beside the training |
| All minerals and vitamins that Health has | The same |
| Every symptom that isn't left out below | What went on in a week that went badly |
| Daylight, UV, sound around and in headphones, how much quieter things were made, their notices, hearing tests, water temperature, mindful minutes, washing hands and brushing teeth | Everything else that a habit can be seen in |
| Date of birth, sex, blood type, skin type, wheelchair use and the move ring | Asked for with the rest, for ranges by age and sex later. Not read or saved yet |

## Left out

Each of these gets a switch of its own later, off until the user turns it on:

- **Doctor's records:** clinical records and documents, vision prescriptions.
- **Medications:** the list and the doses taken. Insulin and inhaler use belong here too.
- **The cycle, pregnancy and sexual health:** everything that Health has under those, the basal body temperature, and the symptoms that are mostly about them: pelvic and breast pain, vaginal dryness and hot flashes.
- **Mood:** state of mind, the questionnaires on anxiety and depression, and mood changes in the list of symptoms.

Apple has a question of its own for each single item of the vision prescriptions and the medications. So they could not be part of the one question anyway.

## Asking

- The opening shows Apple's page once, for all of it. No page of ours comes before it besides the first one.
- **A phone that was set up by an earlier version** gets one page of ours on Today, "Read more from Apple Health?", at a moment when nothing is being read and no sore spot or lift is waiting. Then Apple asks only about what is new. "Not now" is for good. The page stays in Settings, under "Where your data comes from".
- **Health never says what the user refused.** A kind without values looks the same as one that may not be read, so the app never says that one was refused.
- **What the user deletes in Health is deleted here,** however old it is: from the last 90 days within a day, and from older days within a week. Workouts and nights go the next time the app reads. If the app missed that a workout was deleted, it goes after all of Health was read again, but only when [Health clearly shows that it is gone](architecture.md#everything-older).
- **Each kind is looked at once a day,** and the few that the Body screen shows also when the user opens the app, every 15 minutes at most. iOS tells the user how often an app read Health, and every question costs battery. "Read Apple Health again" and Apple's question don't wait for that.
- A kind that this version of iOS or this phone doesn't have, or that can't be read, is left out until the next day. It stops no other kind, and never the opening.
