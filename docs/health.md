# What the app reads from Apple Health

The app asks once, in one go, for pretty much everything that Apple lets an app read. It only reads: nothing new is written. The runs and lifts that it records itself are saved to Health as before, and nothing else is.

**Where it goes:** the daily values below are in the app's database on the phone, and go to the [user's own server](architecture.md#what-the-server-is-for) once they said yes to a list that names them. That server isn't live yet, so nothing goes anywhere today. Someone who turned sending on when the list was shorter is asked again first. They don't go to the watch, into a log or a spreadsheet file, or to an AI, and no tool on the server answers with them. A saved copy has only those that Health doesn't have any more and that the user [chose to keep](architecture.md#a-value-for-each-day).

**The weight, and whatever gives it away, isn't sent** to that server either, until [its own guards](plan.md#body-weight-the-guards-that-replace-the-old-ones) are there. [Which kinds that is, and why](#what-gives-the-weight-away). This is how it is built today and no promise to the user, so no text in the app says that data stays on the device.

**What the pick is made from** is only this, as before: workouts, sleep, heart rate, heart rate variability with the beats it is worked out from, walking and running distance, and effort. How is in [recommendation.md](recommendation.md). No other kind changes a pick. A test holds that.

## How a day is kept

There is one value for each day and kind, with its unit and, where it helps, the lowest and highest of the day. A day without a value is unknown, never 0. No single sample is kept: Health has them, and they can be read again. That is also why a saved copy leaves the days out, but for those that only the app still has. The weight isn't in it even then, because no record can hold it. They are in the table `health_day`, and those that give the weight away in `weight_day`. What is deleted in Health is deleted here and on the server [once the app has read Health again](#asking). [How that works](architecture.md#a-value-for-each-day).

The one list is `HealthKind.all` in `AppLogic`, with the unit and the way a day is summed up. **A new kind** is one line there and one here, and `askVersion` goes up by one, so that the app asks about it once. Then settle where it goes, because a test holds the names of all that a yes covers, and fails with a new one:

- **It says something about the weight:** put it in `HealthDay.isWeight`, and in `is_weight` on the server, which has to be released first. A value in kilograms is refused on both sides whatever its name.
- **It doesn't:** name it on the page in `ServerRows.swift`, raise `Kind.newestServerList`, and hold that name back until the user said yes to the new list. The list goes by the kind of record today, and every reading is a `health_day`, so holding back one name has to be built with the first of them.

| A day is | For |
|---|---|
| The total | What adds up: steps, distances, energy, food. Health itself leaves out what the phone and the watch both counted |
| The average, with the lowest and highest | What is measured many times: heart rate, speeds, oxygen |
| The last one, with the lowest and highest | What is measured now and then: weight, VO2 max, resting heart rate |
| The number | Notices, ECGs, routes, hearing tests, washing hands. What is in them isn't read |
| The worst grade | A symptom: 0 not there, 1 there, 2 mild, 3 moderate, 4 severe |
| The minutes | Mindfulness and brushing teeth. For sleep, those of each stage, on the day the user woke up |

A day is a day on the phone's clock in the time zone where the user was, as far as the app knows: it notes when the phone is in another one. So a trip or a move changes no old total. What was before the app was installed counts by the time zone at that moment, so a reinstall on a trip can move some hours of old days to the day beside them.

## What gives the weight away

A kind waits with the weight if it shows it to within about a tenth, or a change of a few kilograms, alone or with something else that the server has. The shares below come from formulas and from a few thousand invented people for each line, not from real data: half of them were closer than the first number, and nine of ten closer than the second.

| Kind | Why | How close |
|---|---|---|
| Weight, body mass index, lean mass, body fat | The weight itself, or the weight with the height | The number |
| Resting energy | Worked out from weight, height, age and sex by a public formula | 1%, 3% |
| Running power | Goes with the weight times the speed, and the speed is sent | 3%, 7% |
| Physical effort | Energy for each kilogram, so energy divided by it is the weight | Nearly the number, with the energy |
| Active energy | Running takes about 1 kcal for each kilogram and km, and the server has the distance of every run | 5%, 11% after 90 days with 3 runs a week. It shows 5 kg less nearly every time |
| Waist and hips | Go with the weight at the same height | 4%, 9% |

**These are sent, because they say much less:** the height alone, energy eaten and protein (12%, 29%, and only if every meal is written down), power and threshold power on a bike with VO2 max (9%, 22%), blood alcohol beside the drinks, the goal of the move ring, and minutes of moving and exercise. Somebody who knows a lot about a person can still guess from them, as from a run's pace. If one of them turns out to say more, it moves over.

They all go together, or none does: the [weight's own yes](plan.md#body-weight-the-guards-that-replace-the-old-ones) will name them.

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
- **What the user deletes in Health is deleted here,** however old it is, once the app has read Health again: from the last 90 days about a day later, and from older days within about a week. The server hears of it right after, before any other reading. Only if the [15,000 readings of that day](architecture.md#a-value-for-each-day) are used up, as they can be in the first days, it hears of it the next day. While the app isn't installed, isn't opened or has no access, nothing is deleted. If more than 30 days or all of three kinds are missing at once, [the user is asked first](architecture.md#a-value-for-each-day). Workouts and nights go the next time the app reads. If the app missed that a workout was deleted, it goes after all of Health was read again, but only when [Health clearly shows that it is gone](architecture.md#everything-older).
- **Each kind is looked at once a day,** and the few that the Body screen shows also when the user opens the app, every 15 minutes at most. iOS tells the user how often an app read Health, and every question costs battery. "Read Apple Health again" and Apple's question don't wait for that.
- A kind that this version of iOS or this phone doesn't have, or that can't be read, is left out until the next day. It stops no other kind, and never the opening.
