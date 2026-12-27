# Metrics, and the two apps that can go

What the app shows about the body, how it passes health data on, and when it can take over from Bevel and Health Auto Export. It is planned in [steps 54 to 56](plan.md#54-metrics-up-front). Every example here is invented.

**The same rule as for StrongLifts:** each app stays until ours does its job and the owner says stop. The look is our own, and no score is made to match another app's.

**The numbers are on the phone already:** one value for each day and kind, for nearly everything in Apple Health and as far back as it goes ([health.md](health.md)). These screens only have to show them.

## What comes first

| | Where | From |
| --- | --- | --- |
| **Six night metrics:** breathing rate, sleeping heart rate, HRV, blood oxygen, wrist temperature and hours asleep, each against the user's own range | The top of Body, and a widget for the home screen | Step 54 |
| **VO2 max:** the latest, the trend over 30 days, 3 and 6 months and a year, and the range for the age group | Right below them | Step 54 |
| **Load:** one line, a point a day, inside the band that is usual, with one word: "less", "usual" or "more". A switch between cardio and muscles | Body, one tap at most | Step 56 |
| **Load per muscle group,** and which are still tired | Body, one tap at most. The reason on Today names tired legs | Step 57 |
| **Long trends:** weight, HRV and heart rate baselines, body fat, lean mass, blood pressure | Body, one tap | Step 56 |
| **Two ages from published methods** | Body, one tap | Step 56 |
| **The day as a line:** last night's sleep, what was done and what is planned | Today, below the pick | Step 56 |

**There is no stress score,** and none is worked out in the background.

### The six

- **Own range:** the middle 80% of the last 60 nights, from 14 nights on. Below that, only the number. (Judgment.)
- **Words:** "usual", "higher than usual" or "lower than usual". Never "good", "bad" or the name of an illness.
- **They don't change a pick.** HRV, heart rate and sleep already do, through the [recovery score](recommendation.md#recovery-score). With three or more unlike the usual on one morning, the app asks how the user feels. It says no more than that.
- **A missing one is a dash,** with "not measured last night". Yesterday's is never shown as today's.
- **The widget** is off until the user adds it. On a locked phone it shows no numbers. Sore spots and illness are never in it.

### VO2 max

Apple's estimate, from walks, runs and hikes outdoors. The range for age and sex comes from [measured tests in the US](https://pubmed.ncbi.nlm.nih.gov/34809986/). **The watch can be well off:** in [a study of 30 people](https://pubmed.ncbi.nlm.nih.gov/40373042/) it read 6 ml/kg/min too low on average, and for single people anywhere from 18 too low to 6 too high. So the trend counts more than the number, and the page says so in one line.

**A steadier line beside it** follows the heart rate at the usual pace of what someone does regularly, and moves less for heat, meals or the time of day. How it works is in [vo2max.md](vo2max.md). Only the calculation is built, no screen yet.

## Biological age

| What | Can we build it? |
| --- | --- |
| **From blood:** "Phenotypic Age", from nine blood values and the person's age ([Levine 2018](https://pmc.ncbi.nlm.nih.gov/articles/PMC5940111/)) | **Yes.** The method is published. It needs all nine from one blood draw: albumin, creatinine, glucose, CRP, share of lymphocytes, MCV, RDW, alkaline phosphatase and white blood cells. With one missing there is no number. It changes only with a new test |
| **From fitness:** the age at which this VO2 max is typical, from the same table as the range above | **Yes, roughly.** As a range of years and never one number, because of the error of the watch |
| **One number a week** from sleep, activity, fitness, lifestyle and blood together | **No.** We found no published formula for it that has been tested. Mixing them needs weights that somebody made up. A number that moves every week would mostly show chance |

So there are two, side by side: "Blood age" with the date of the test, and "Fitness age" as a range. Each says how sure it is and what it was made from. They change no pick. Before it is built, the numbers of the formula are checked against the paper's own table, and its worked example is a test.

Blood values are typed in or read from Apple's health records. They stay on the phone, as [weight does](SECURITY.md#health-data).

## What Bevel shows that we don't plan

Read in its [help pages](https://help.bevel.health/en/articles/11251073) in December 2026.

| It shows | Ours |
| --- | --- |
| Recovery, hours asleep, usual HRV and heart rate | The same questions, with [our own score](recommendation.md#recovery-score). It uses fewer inputs: no blood oxygen, temperature or breathing |
| A sleep score from stages, efficiency and the drop in heart rate | Not planned. Hours count, and stages from a watch are uncertain. Time awake may join the night's page |
| Sleep needed, and a sleep balance over 7 days | Partly: four nights against the usual are in the score |
| Strain for the day, also from moving without a workout | **Missing.** Our load counts workouts only. Step 56 adds active energy for the day against the usual, beside the load and not mixed into it |
| A target for the day's strain | The pick is the target, and [the level](recommendation.md#how-much-to-train) says how much the week holds |
| Load for each muscle, from workouts logged there or read from a picture | [Our own](recommendation.md#load-per-muscle-group), from the sets that are logged here anyway |
| A library of ready-made workouts | Not pushed. The user's own workouts are the start, and exercises are found by name when somebody looks for one |
| Labels such as "peaking" or "overtraining" | Not planned: the load says "usual", "more" or "less" |
| Stress, and an energy balance | No |
| Food score, glucose | Not planned. Food is in [food-and-weight.md](food-and-weight.md) |
| A smart alarm, a journal of habits | Not planned. The [optional logs](food-and-weight.md#optional-logs) cover a little |
| Lab results | Only the nine values above |

## Planned workouts from other apps

- **A week that was planned with Claude** comes in as [a proposal or by paste](planning.md), steps included.
- **From another app, before the workout: no.** Apple gives an app [only the workouts that it scheduled itself](https://developer.apple.com/documentation/workoutkit/workoutscheduler/scheduledworkouts). A plan that another app put in the Workout app can't be read. If that app also writes it to the calendar, ours could read that with the user's permission. That is not planned until someone needs it.
- **After it: yes.** Health gives the [plan of a finished workout](https://developer.apple.com/documentation/healthkit/hkworkout) with its steps. So a run that followed another app's plan counts as what it was, such as a quality run.
- **The better way** is to have the plan here. Then the day line shows our own.

## Health data to a place of your own

Someone may have a dashboard at home that needs their health data. Our app reads Apple Health anyway, so it passes that on, and no second app is needed.

- **Off at first.** In Settings: an address, a key for it, and a switch for each kind: workouts, nights, heart and HRV, activity by the hour, body measurements. The app says what goes there and to whom.
- **Only to that address.** Only with HTTPS, never to a redirect to another host, never to our own server, and to nobody else. The key comes from that place, is kept in the Keychain on this phone only, and is in no copy, export or log. It isn't a way to sign in to our app.
- **By itself, in the background,** when Health wakes the app, and at each opening.
- **It fills gaps by itself.** The app keeps a list of days for each kind, and a day is done only when the place has confirmed it. A place that is only reachable at home gets everything later. A day whose data changes is sent again. Sending twice changes nothing there.
- **It never stops quietly.** After 2 days without a confirmed delivery although there is something to send, Settings and Today say which kind is waiting since when, and why.
- **The format is our own and open,** like the [export](../schemas/README.md), in small parts of at most a day, so that nothing needs much memory to read.
- **Weight and raw heart rate** otherwise [never leave the phone](SECURITY.md#health-data). This is the one exception, each with its own switch, and it needs [OK 8](plan.md#points-that-need-the-owners-explicit-ok).

## When the other apps go

### Health Auto Export

| Go when | No go if |
| --- | --- |
| For 14 days every kind that the dashboard needs was there by the next morning, sent by itself | A day is missing and nobody was told |
| Both ran side by side in these days, and the days, workouts and nights are the same on the dashboard | Something is there twice |
| The phone was away from home for a day, and that day came by itself afterwards | It needed a tap |
| The days that are missing from before are filled | |

### Bevel

| Go when | No go if |
| --- | --- |
| The six, VO2 max, the load, also per muscle group, the trends and the widget are in daily use | The owner still opens Bevel for one of them |
| **Two weeks side by side,** below | |

**The two weeks** can start as soon as our score is on the phone. Each morning the check page asks once what Bevel says: low, middle or high. It stays on the phone and is deleted at the end. Then the page shows both beside how the user felt.

- **Good enough:** in at least 11 of 14 mornings both are in the same band or ours is the more careful one. (Judgment.)
- **To look into:** each morning when ours said "ready", Bevel said "low" and the user felt tired. Two of them stop the switch until the reason is found.
- **Not a goal: the same number.** Bevel uses other inputs, and [matching another app was a mistake before](learnings.md). If the two differ, how the user felt decides who was right.

After a go, each app stays installed for a month, unused.
