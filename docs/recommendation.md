# What workout should I do today?

The app answers with one workout and one plain sentence of why. It works in two layers:

1. **A plan** lays out the week from [the mix](#the-mix) the user chose (how many runs, rides, lifts and walks), a race if there is one, and their recent training.
2. **Daily rules** check today against pain, recovery, fatigue and spacing, and can make today easier, shorter or a rest day. They never make it harder. (On the level [Aggressive](#how-much-to-train) a good recovery score can open a usual rest day, before these rules look at it.) After any change the rest of the week is laid out again.

When they disagree: **safety, then pain, then recovery, then the plan, then preferences.** The user can always do [something else](#override), except that there is no run while a "stop and see someone" flag is open.

Everything is fixed rules. The same inputs always give the same answer, and every answer lists the rules that produced it. No machine learning, no hidden score.

> The app is a training aid, not medical advice. It doesn't diagnose. Where this document says "stop and see someone", the app says so too and explains why.

Food, and losing or gaining weight, have their own page: [food-and-weight.md](food-and-weight.md). Food never changes a workout. The one thing on that page that changes training is a cut, which slows how fast running grows. Personal bests, and progress without a goal, are in [records.md](records.md). They never change a pick.

Contents: [Daily rules](#daily-rules-in-order) · [Quantities](#quantities) · [Recovery](#recovery-score) · [Caution points](#caution-points) · [Pain](#pain-and-injuries) · [Week](#laying-out-the-week) · [Goals](#goals-and-the-race-plan) · [How much](#how-much-to-train) · [Lifting](#lifting) · [Missing data](#missing-data-and-the-first-weeks) · [Override](#override) · [Output](#output) · [Config](#config) · [Examples](#worked-examples) · [Evidence](#evidence)

## Engine contract

Two pure functions. No clock, network or randomness inside either; dates and times are inputs.

```
derived        = derive(history, config)
recommendation = decide(derived, today, config)
```

**`derive`** turns raw history (90 days of nights, runs and workouts, all logged lifts, open pain issues, goal and settings) into a small set of values. It runs where the history is. **`decide`** needs only that set and what's new, so a watch can run it alone. [architecture.md](architecture.md) says which device runs which.

| `derived` holds | Contents |
| --- | --- |
| Stamp | Last day covered (`as_of`), time zone, engine and config versions, hash |
| Baselines | Mean, standard deviation and number of nights for RMSSD, SDNN, sleeping heart rate and hours asleep with naps; the last 7 nights' HRV and sleep; the last 2 scores |
| Training | One row for each of the last 90 days that had any: km, longest run and race km, what was done by kind, trained or not, `hard_run`, `heavy_legs`, `load`, minutes of the longest ride. `base_km`, the caps, the week of a [run-walk start](#the-run-walk-start) and whether quality runs are due are worked out from these rows. How the user felt, and being ill |
| Pain | Each open issue: area, tissue, how it was opened, state and since when, limits, last 14 days of check-ins, average of the first 7 days (for the 21-day `watch` rule), last visit |
| Plan | This week as the app saved it: as first made, as it last stood, and the moves by hand. What the last 13 days were for, the plan that holds this week in place, last week as first made, and the rest days that the user keeps, for [a missed day](#a-missed-day). What a race asks of this week (km, long run, quality session), its date and intent, `risk_accepted`. The days ahead aren't in here, because `decide` lays them out again |
| Lifting | Workouts and when each was last done, tracks (weight, misses, last time), each exercise's loaded areas and substitutes, usual set times, plates and dumbbells |

| `today` holds | Contents |
| --- | --- |
| Night | Last night's HRV readings, sleeping heart rate, hours asleep, naps so far today |
| Since `as_of` | Runs, lifts and check-ins the derived set hasn't seen |
| The user | Feel (fine, tired, ill), days and minutes available, overrides |

Daily values are kept per day, not as ready-made totals, so `decide` can move the windows on when `derived` is a few days old. Pain states, the next workout and the next weight are shared helpers that both steps call.

**Test that must hold:** passing the last 3 days through `derive`, or passing them to `decide` as new events, gives the same answer. Hold the baselines fixed for this test, since a few nights' lag there is accepted.

If `derived` is more than `derived_ok_days` (3) old, confidence drops and the answer says so. Past `derived_max_days` (7), only easy runs, easy rides, light lifts, walks or rest.

**`decide`, step by step:**

1. Bring the quantities, pain states and lift tracks up to today.
2. Run all daily rules. Each one that fires returns *limits* (for example "easy running only", "max 8.5 km", "no lower-body lifting"). Combine them by taking the strictest of each.
3. Lay out the remaining days with today's limits applied. Today's cell is the pick.
4. If it's a run, fit distance and time to the caps. If it's a ride or a walk, set the minutes. If it's a lift, choose the workout and build the sets.
5. The headline reason is the first fired rule, in table order, that ruled out what the plan had for today. If none did, it's the plan's reason, from the user's own week: "Quality day: 9 weeks to your 10K", "Second of three lifts this week", "An easy ride between two lift days". On a day of rest, a workout that the week still owes and has no other day for counts as today's: the reason is what held it back, a daily rule, a lift yesterday (W3) or a day off. "Nothing is left for this week" is said only when that is so.

## Daily rules, in order

| # | Rule | Fires when | Limits |
| --- | --- | --- | --- |
| R0 | Emergency | User reports chest pain or pressure, pain in an arm, the jaw, the neck or the upper back with effort, fainting or almost fainting, severe shortness of breath, a racing heart with dizziness, or the back pain signs under [Check-in](#check-in) | No training. "Stop. Call 911 or your local emergency number." |
| | Possible blood clot | A calf is sore and swollen, warm or red, and no [visit](#after-seeing-someone) has looked at it | No training of any kind, the user's own included. "This can be a blood clot. Call a doctor now. Short of breath or chest pain: call 911 or your local emergency number." |
| R1 | Ill | Feel = ill, today or on a day before | Rest until the user says it has passed; then one easy day first, or [three after 3 days or more](#after-being-sick). Answering "fine" or "tired" on a later day doesn't end it by itself, so the app asks |
| R2 | Stop and see someone | A pain issue is in state `stop` | No running. Lifts only without exercises that load the area |
| R3 | Already trained | Today's planned session is done | "Done for today", and tomorrow's pick. A second session only if the layout had two |
| R4 | Getting worse | A pain issue is `worse` | No run today. Lift away from the area. Next run at most half the last run that felt fine, or half of a shorter one since then, but never under 1.5 km |
| R5 | After a race | Within the recovery days for that distance | Rest first, then easy only |
| R6 | Rest due | `max_days_in_row` training days in a row. A day that hasn't synced counts, unless none of them has | Rest |
| R7 | Run down | Caution points ≥ `caution_rest`. On [Relaxed and Aggressive](#how-much-to-train) also a score under 35 | Rest or a walk |
| R8 | Take it easy | Caution points ≥ `caution_easy`. On Relaxed also a score of 35 to 54 | Easy running at normal easy distance, or a light lift. No quality or long run |
| R9 | Spacing | Hard run or heavy leg lifting yesterday | No quality or long run today |
| R10 | Pain limits | A pain issue is `watch` or `managed` | The limits for that tissue |
| R11 | Distance cap | Every run except a race | All of today's running ≤ `run_cap` |
| R12 | Back from a break | 7 full days or more without a run | Volume cut for the gap; no quality in the first week |
| R13 | Race week | Race within 7 days | Taper distances; light lifting only; no leg lifting in the last 2 days, and no lift at all then until the app knows what is in one. [Race day](#race-day) has its own rules |
| R14 | Time | User has less time than the pick needs | Shorten easy or long runs, rides and walks; trim the lift |

**The same rules for everyone,** whatever is in the mix:

- **Limits on runs are worked out every day, also for someone who never runs.** They change nothing until a run is added or picked by hand, and then they hold at once. They are never the reason given for another kind of workout.
- **Rides are easy, so R8 and R9 leave them.** R0, R1, R2 and R7 rule out every ride. R3, R4, R6 and the rest days of R5 rule out a planned one, and leave the [optional ride](#placing-the-sessions) of a day off. [Sore spots](#without-running) have more.
- **A walk** stays, except with R0, R1 and R2, or when walking hurts.
- **No usual week to go by** (R12 with a `base_km` of 0 or unknown): at most `start_runs_per_week` runs in any 7 days, a day between them, each within `run_cap`, no more than 9 km in those 7 days (three short runs) or the longest run ÷ 60% if that is more, and run-walk unless the user said how long their longest run was. That answer counts only while there are under 30 days of history, as for `longest_30`. "I haven't run" means a [run-walk start](#the-run-walk-start). A share of nothing would be a ban, and no history must not mean no limit.
- **A share of a small old week** (R12, bone edge and healing bone) is never less than one short run, `run_cap_floor_km`, and never more than the old week itself. An old week under 1 km counts as none. (Judgment.)
- **What nobody knows yet** counts as the careful answer: a day that hasn't synced may have had a run, or a hard one, also when one device saw something else on it. So it takes one of the runs that 7 days may have, also in the plan for the days ahead, and the one quality run of a bone. The reason says so: "You were told to run at most 3 times a week, and yesterday hasn't synced yet". What was seen counts too, and today is never held back for not being over. If no history can be read at all, that would rule out running for good, so then only the cap on each run holds. (Judgment.)
- **A new sore spot reported on the watch** (`new_sore_spot`) rules out a run that day, until it is described on the phone.

## Quantities

A run in two parts less than 15 minutes apart is one run. Runs include treadmill runs. All windows end today (day *d*) in the user's local time.

| Name | Definition |
| --- | --- |
| `acute_km` | Running km, days d−6 to d |
| `chronic_km` | Running km, days d−27 to d−7, divided by 3 |
| `acwr` | `(acute_km + today's planned km) ÷ chronic_km`. Hidden with less than 28 days of history or `chronic_km` under 8 |
| `longest_30` | Longest single run in the last 30 days, not counting races, nor [one that may have been a race](#race-day). Without 30 days of history, what the user says it was, for 30 days. Then the app asks again. Until there is an answer or 30 days, runs are easy only, because nobody knows what a hard one would add to. "I haven't run" is an answer, and means a [run-walk start](#the-run-walk-start) |
| `run_cap` | `longest_30 × (1 + run_step)`. If a new longest run was set in the last 6 days: `longest_30 × 1.0`. Never below `run_cap_floor_km`, which is also the cap when there is no run to go by |
| `base_km` | Median of the last four 7-day running totals, not counting race days. 0 if there was no running, unknown without history |
| `session_load` | Effort (1–10) × minutes, for runs, rides, lifts, other workouts, and walks that make a `training_day`. Any other walk has none. A lift has no minutes of its own here: they [come from its sets](#lifting-load), never from the clock. Effort comes from the user's rating, else Apple's estimate, else a default: easy run or ride 3, long 4, quality 7, lift or another workout 5. Estimates are marked |
| `load_ratio` | `(session_load of days d−6 to d + today's plan) ÷ (session_load of days d−27 to d−7 ÷ 3)`, as in `acwr`. Hidden with less than 28 days of history, or when that week is under `load_min_usual` |
| `hard_run` | Quality, long or race, or any run, ride or [other workout](#other-sports) with effort ≥ 7, or a walk that makes a `training_day` and that the user rated so. Also a run that nobody named or rated, and another workout without an effort, because it may have been one |
| `heavy_legs` | A lift with at least 4 leg work sets at effort ≥ 7 or not rated, or a lift with unknown content where the user hasn't said "no legs" |
| `training_day` | A day with a run, a lift or a planned ride. Any other ride counts if it's longer than `rest_ride_max_min` or harder than easy. [A walk or hike](#long-walks) counts if it's longer than `long_walk_min`, or from `counts_from_min` on if the user rated it harder than easy, planned or not. Apple's estimate decides neither for a walk. [Another workout](#other-sports) counts unless it was short and easy. [A short run that nobody planned](#a-short-run) doesn't count |

**A run without a kind**, from Health or another app, counts as what it looks like. (Judgment.)

- **Long:** at least 80% of the longest run in the 30 days before that week, and at least 1.2 times the usual one (the median). It's a `hard_run` whatever its effort. With effort ≥ 7 it is the week's quality run too.
- **Quality:** effort ≥ 7, from the user's rating or Apple's estimate.
- **Easy:** any other. A long or quality run that the week no longer owes counts as an easy one, as it does with a kind.
- **Effort unknown:** the careful answer. It is a hard run for the day after, and for a bone's one quality run in 7 days. In the week it counts as an easy run, or as the quality run once the easy ones are done.

#### Long walks

A day whose only training is a walk that the user didn't rate 7 or more is a `training_day`, but uses up none. (Judgment.) Otherwise someone who walks for 95 minutes every day would never get a run or a lift.

- It counts neither for `max_days_in_row` (R6, W5) nor for `max_train_days`, nor as a training day in [the usual week](#the-usual-week-from-the-past).
- It is no day of rest either: the app doesn't say "You rested", the day isn't missed, its load counts, and today is done after it.
- With a run, a lift, a ride or another workout on the same day, that day counts as always.

#### A short run

A run that nobody planned, under `counts_from_min` (15 minutes) and with a known effort under 7, is not a `training_day`. (Judgment.) The effort is the user's rating or Apple's estimate. Without one it may have been hard, so it counts as any other run.

- It doesn't end the day, and it is none of the week's runs. A lift that was planned for today stays today.
- **It loosens no limit on running.** Its distance counts for the cap, the longest run, the week, days since a run, the pain rules and the run-walk start.
- Parts of one run count together. A race always counts, and so does a run that may have been one.
- One that was today's plan counts, however short, such as the first run of a run-walk start. One without a known length counts too.
- After an emergency sign, a short run is all there is on that day, as any other workout is. It isn't the easy day that has to come first, so that day still comes.

The engine works in kilometers. Distances shown or sent to the watch round **down**, to 0.5 km or a quarter mile, so rounding never breaks a cap. On the way to a race it is 0.1 km or 0.1 mile: half a kilometer is more than a 10% step for any run under 5 km, so such a run would never get longer. The forecast uses the same rounded runs.

### Other sports

Any other workout, such as a swim, a class or a match, counts as training from `counts_from_min` minutes on. (Judgment.)

- It is a `training_day`, so it counts for `max_days_in_row` and `max_train_days`. Up to `rest_ride_max_min` at an effort of 3 or less it isn't one, as with a ride.
- With effort ≥ 7 it is a `hard_run` for the days around it, at any length. Without an effort it is one too: the careful answer. A rating in Apple's Fitness app within a week puts that right.
- It is never one of the week's runs, rides or lifts, adds no distance, and brings up no check-in for a sore spot.
- After one, today is done, and the days ahead are laid out around it. The week still owes a lift, quality or long run that was planned for today. On race day the race stays the pick.
- It isn't the easy day that comes first after being ill or after an emergency sign, because nobody knows what it was like. That day still comes. The same goes for a walk, however long, and for a `hard_run`: only a day with other training and without one is an easy day.
- Stretching, yoga, tai chi, mindfulness and cooling down count only with an effort. Health rarely has one for them, and most aren't training.

### What the app does with ACWR

The acute:chronic workload ratio (ACWR) compares this week's running with your recent normal. **It never decides a workout alone.** Above `acwr_high` (1.5) it adds one caution point, so it matters only when something else is also off.

Why so little weight: the evidence is weak and points both ways. In the largest study of runners (5,205 people), a higher ratio went with *fewer* injuries, and week-to-week change had no link at all. A trial in youth football found that managing training by ACWR didn't reduce health problems. Critics showed the ratio adds almost nothing to prediction. What did stand out in the runner study was **one run much longer than anything in the past 30 days** ([Frandsen 2025](https://pmc.ncbi.nlm.nih.gov/articles/PMC12421110/)). So `run_cap` is the rule with teeth.

- **Plain rolling averages, not EWMA.** In the runner study that compared them, EWMA (which weights recent days more) showed no clear link, and it's harder to explain.
- **Uncoupled:** this week is left out of the average it's compared with. Otherwise the week partly gets compared with itself.
- **All training, too.** Running says nothing about a week of lifts, rides or swims, so `load_ratio` compares the load of everything in the same way. It has the same threshold and shares the one point: a run is in both, so a big week of running would count twice. The reason says which one it was: "you've run more than usual this week", or "you've trained more than usual this week".
- **The load's ratio is no better founded.** The studies above are about ratios like this one, effort × minutes (or sets, for a lift) is a rough guess, and for a workout that nobody rated it is a default. The 1.5 and the floor are judgment. So it can make a day easier together with another sign, and never anything else.
- **What nobody knows is not zero.** With a gap in the usual week there is no ratio. Days of this week that haven't synced could only make it higher, so what is known of them counts.
- **Shown beside it, always:** last 7 days in km, usual week in km, longest run in 30 days, and today's cap. Label: "This week vs. your usual". No red or green zones. Left out for someone with no run in 28 days and none planned.

## Recovery score

One number, 1–100, shown on its own every morning with its three parts: HRV, sleeping heart rate and sleep. It answers "how recovered am I, compared with my normal?" and nothing else.

1. **HRV:** median of the night's RMSSD readings, natural log. If there's no beat-to-beat data, or fewer than 14 nights of it, SDNN with its own SDNN baseline. Never mixed.
2. **Sleeping heart rate:** mean of 5-minute averages while asleep; needs at least 12 of them.
3. **Sleep:** last night and the 3 nights before it, each against the usual. A night's sleep is the hours asleep plus the naps recorded on the day it ended.
4. **Baseline:** mean and (population) standard deviation of each over the last 60 calendar days, without today. At least 14 nights; "provisional" until 28.
5. `z_hrv = (ln(today) − mean) ÷ max(sd, 0.05)` and `z_hr = −(today − mean) ÷ max(sd, 1.0 bpm)`. Each kept between −3 and +1.5.
6. `z_sleep = (2 × d0 + d1 + d2 + d3) ÷ (√7 × max(sd, 0.75 h))`, kept between −3 and 0. `d0` is last night minus the usual in hours, `d1` the night before, and so on. An unknown night is left out, of the √(sum of squared weights) too. If last night's hours are unknown, there is no sleep part.
7. `c = 0.6 × z_hrv + 0.4 × z_hr + 0.25 × z_sleep`. If one heart measure is missing, use the other and mark the score "partial".
8. `score = round(100 × Φ(c + 0.52))`, kept within 1–100. A normal night is 70.
9. If any z is −2 or lower, the score is at most 54. A partial score is at least 35.

| Band | Score | Caution points |
| --- | --- | --- |
| Ready | 55–100 | 0 |
| Low | 35–54 | 1 |
| Very low | under 35 | 2 |

By this math about 3 mornings in 8 score under 55, and about 1 in 6 under 35, if the heart measures are loosely related. That's an estimate; check it against real history before launch.

The score belongs to the night that ended today. If that night is missing there is no score; yesterday's is never reused.

**Sleep, in plain words.** The two heart measures make the score. Short sleep takes something off, and long sleep adds nothing. How it is shaped, and why (all judgment):

- **A quarter of the weight of the heart measures:** however short the nights, sleep takes a normal 70 down to 41 at most. That is low, never very low, so sleep alone can't make a day easy.
- **Four nights together, last night counted twice:** last night shows most today, and one good night doesn't wipe out three short ones. The same shortfall four nights running weighs 2.5 times as much as once.
- **Never above 0:** more sleep than usual proves nothing about recovery.
- **Against the user's own usual:** someone who always sleeps 5 hours, or has done so for two months, has normal nights.
- **At least 0.75 h of spread:** for someone who sleeps like clockwork, half an hour is not an alarm.

**Without heart data** (no watch at night, or fewer than 14 nights of it), sleep carries a partial score, `c = z_sleep`, between 35 and 70. So it is one caution point at most, and it is never an all-clear: a quality run also needs "I feel fine". Before 10 AM the app waits for the readings if there usually are some. **With fewer than 14 nights of sleep too,** there is no score, and a night under `sleep_short_h` (6 h) is one caution point.

**The reason names sleep only if it was the cause:** if the score would be in a better band without it. It counts how many of the four nights were at least 30 minutes under usual: "Recovery is very low after four short nights, so today is easy." Otherwise sleep isn't mentioned.

**How often it eases a day.** In a simulation of 1,000 invented sleepers whose nights vary by 72 minutes, 20% of mornings were easy or rest for a usual 7.2, 6.2 or 5.2 hours. With the old points for short nights it was 21%, 30% and 46%.

**Also shown:** hours asleep, and the 7-night HRV average (at least 4 nights) against baseline. The trend is "low" when it is more than 0.5 standard deviations below. Studies that got results from HRV used multi-day averages, because one night is noisy.

### Changes from the old score

| Old | New | Why |
| --- | --- | --- |
| HRV 0.5, heart rate 0.3, sleep 0.2 | HRV 0.6, heart rate 0.4, and up to 0.25 off for sleep | Long sleep can't hide a bad heart measure. Four nights count, not one, and the reason says when sleep was the cause |
| SDNN, chosen to match another app | Median RMSSD, SDNN as fallback | RMSSD is what the training studies used; the median resists one odd reading |
| Last 60 nights with data | Last 60 calendar days | Old nights no longer count after a break |
| Standard deviation of 0 gives z = 0 | Small floors | A very steady baseline can't turn a tiny change into an alarm |
| z cut at ±3 | Cut at −3 and +1.5, and one very bad input caps the score | A high HRV can't hide a raised heart rate, and an unusually high HRV isn't always good news |
| Bands at 34 and 67 | Bands at 35 and 55 | "Low" now sits near 0.4 standard deviations, close to the 0.5 used in studies |
| Two baselines in two places | One | The tile and the score can't disagree |
| Tuned toward another app | Tuned only on the user's own feel and training | There's nothing to match |

Weights, bands and the 0.52 are still judgment.

## Caution points

| Sign | Points |
| --- | --- |
| Recovery low | 1 |
| Recovery very low | 2 |
| Recovery very low today and yesterday, by the heart measures alone | +2 |
| Slept under `sleep_short_h` (6 h), only while the usual sleep isn't known | 1 |
| Feels tired | 1 |
| 7-night HRV trend low | 1 |
| ACWR or `load_ratio` above 1.5 with today's plan | 1, also with both |
| A pain issue in `watch`, `worse` or `stop` | 1, however many there are |

`worse` and `stop` count too, so a day never gets lighter because a spot got more serious. A `managed` issue adds nothing. Its own limits already cover it, and counting it twice would cancel key runs for weeks.

**Short sleep counts once, inside the score.** It can help make a day easy, but it is never the only cause, and it never turns two easy mornings into a day of rest: for that the heart measures have to be very low by themselves.

- **0–1:** do the plan. One sign alone is common and usually noise.
- **2–3 (R8):** easy day. A quality or long run moves up to `key_move_days` (2) days if spacing allows; otherwise it's dropped.
- **4 or more (R7):** rest.

How someone *feels* is an equal input, not a footnote: a review of 56 studies found that people's own ratings tracked training stress better than objective measures.

## Pain and injuries

> These rules come from studies and judgment. Before anyone but the owner trains by them, a sports physio or doctor reads this section. See [the risks](plan.md#top-risks).

A sore spot doesn't mean rest. The app asks what hurts, how much, and whether it settles, and keeps the user training inside clear limits.

Running rules apply to the back, hips and legs. An issue in the arm or shoulder only affects lifts. Someone who doesn't run gets the same questions, states and check-ins, with [a few differences](#without-running).

### Opening an issue

The user picks an area. The app asks up to four plain questions and works out which limits to use. It never says what the injury *is*.

**The four bone questions** are asked for the shin, foot, hip and groin, where stress fractures in runners matter most:

1. Is it **one sore spot on the bone** that a fingertip covers?
2. Does it hurt **at rest or at night**?
3. Does **normal walking** hurt, beyond the first few steps?
4. Does hopping on that leg hurt **sharply or in one spot**? (Skipped if walking hurts.)

**Any yes means suspected bone stress: `stop`.** For other areas only question 1 is asked. If all are no, one more question picks the tissue:

| Area | Question | Yes | No, or "not sure" |
| --- | --- | --- | --- |
| Shin | Is it spread along the inner edge of the bone, at least three fingers wide (5 cm)? | Bone edge | Fleshy part: muscle. Otherwise joint limits |
| Foot | Is it the heel or arch, worst with the first steps? | Tendon | Joint |
| Back of heel | (none) | Tendon | Tendon |
| Knee | Is it the tendon just below the kneecap? | Tendon | Joint |
| Hip | Is it on the outer side? | Tendon | Joint |
| Groin | Does squeezing the knees together bring it on? | Muscle | Joint |
| Thigh, calf | (none) | Muscle | Muscle |
| Anywhere else | (none) | Joint | Joint |

So **"not sure" gets the careful joint limits and starts in `watch`**. It isn't treated as a fracture. For the four bone areas the bone questions are repeated in every check-in, so a change is caught. Groin and deep hip pain that lasts more than 7 days also brings a suggestion to have it looked at, because stress fractures there take longest to heal.

### If they already have it

The first question when opening any issue is "Is this new, or have you had it a while?" Someone who has been running on a sore spot for weeks shouldn't lose half their running for logging it. The same stop questions come first, then:

1. How long have you had it?
2. Is it getting better, steady or getting worse?
3. Usual pain during recent runs, 0–10?
4. Usual pain the next morning, 0–10?

| Opens in | When |
| --- | --- |
| `stop` | Any stop sign, or pain of 7 or more. Suspected bone stress always does, unless a [visit](#after-seeing-someone) that cleared it is recorded |
| `worse` | Getting worse, any sign from the `worse` list, morning pain over the limit, or over the limit and not settled by morning |
| **`managed`** | Had it at least 14 days, steady or better, within the tissue limit, settled by morning, **and** run history agrees: at least 2 runs in each of the last 2 weeks |
| `watch` | Everything else, including when answers and history disagree or there is no history to check |

For an arm or shoulder, lifts that load it stand in for runs, at least 1 in each week.

**The first 7 days hold steady** while real check-ins come in: weekly distance up to the average of the last two weeks as actually run, no run longer than the longest in those two weeks, no growth, no speed or hills. The tissue's other rules apply from day one, including the day between runs for bone edge. Any sign or over-limit run moves the state as usual.

On day 7, at least 3 check-ins within limits make it a normal `managed` issue, and growth follows the normal rules. With fewer, it goes to `watch`: easy only, at the held distance, not half.

**Reported time never unlocks speed.** The 3 runs within limits, and the 21 days for bone edge, count only from the day the issue is opened. It does count toward the suggestion to see someone: after 6 weeks or more, that comes at opening.

All of this is judgment.

### Check-in

Asked in the morning while an issue is open, and after each run, ride or lift that loads the area. Three taps:

1. Worst pain **during** the last session, 0–10.
2. Pain **this morning**, 0–10.
3. "Any of these?" The signs in the two lists below, in plain words. For bone areas: the four bone questions.

A sign can be called a mis-tap on the day it was reported or the next, and the state is worked out again. After that it takes a [visit](#after-seeing-someone), because a mis-tap and a sore spot that feels fine again look the same. (Judgment.) If both devices reported the same sign, each report is taken back by itself: a correction never clears a report the user wasn't shown. Being ill and emergency signs work the same way.

**Pain of 7 or more is kept as a sign beside the number** (`severe_pain`, with the number's time). For the number the later answer wins, so without it a lower answer on the other device would hide the stop. Correcting such a number takes the sign back too.

A check-in after a session belongs to the day of the session, also when it is saved after midnight.

**Signs that force `stop`, for any issue:**

- can't put weight on it, or limps when walking
- gave way or locked
- numbness or tingling
- a pop with sudden pain
- large or fast swelling
- one calf painful and swollen, warm or red (possible clot: "get this checked today"). R0 also rules out every lift, ride and walk until a visit has looked at it
- pain of 7 or more
- in a bone area, any yes to the four bone questions

Back pain with numbness, weakness or tingling in both legs, numbness around the genitals, or new bladder or bowel trouble is an emergency (R0).

**After an emergency sign** there is no training, that day or later, until the user confirms that a doctor says it's OK. Then one easy day comes first, as after being ill: a day with training and without a `hard_run`, and not only [another sport](#other-sports) or a walk. It has one workout, also when the week had two on it. After any training there is only a walk to choose that day. It holds for a race too: a race is the hardest effort there is, so it waits until an easy day has gone well. Feeling fine again isn't enough. A mis-tap can be taken back within 10 minutes; after that, only a doctor's OK counts.

**<a id="only-easy"></a>A doctor can also allow only easy training:** "Yes, but only easy for now". Then the first easy day comes the same way, and every day after it stays easy until the user says that a doctor allows everything: no hard or long run, no race, and light lifts. That holds by hand too. A run of the user's own goes no further than an easy run of that week, and there is no lift in full. The weeks ahead are laid out like that as well. It has no end of its own, because only a doctor knows it. A new sign ends all training again. An easy day in that time counts as the one that comes first, so once everything is allowed the plan goes on.

<a id="after-being-sick"></a>**After being sick** it depends on how long it lasted, from the day it was reported to the day that it had passed:

| Sick for | Easy days first | And |
| --- | --- | --- |
| 1 or 2 days | 1 | |
| 3 days or more | 3 | The first run is 20 minutes at most, at the user's own pace, or 12 minutes a km with walking breaks |
| More than 7 days | 3 | "Ask a doctor before you train hard." as long as one of them is left |

- An easy day is a day with training and without a `hard_run`, as after an emergency sign. [Another sport](#other-sports) or a walk alone is none. A day of rest in between is fine and counts for none, so the week has its first hard run after the third.
- On the first day back, always: "Stop with chest pain, a racing heart, dizziness or odd shortness of breath."
- **Unknown isn't fine.** A day in between that nobody answered for counts as sick, and so does "tired". Only "fine" doesn't.
- The 20 minutes hold for every run that the app writes, also when it is chosen by hand, and last until there was a run, for 4 weeks at most. A run of the user's own has them as "best today".

**Signs that mean `worse`:** limping while running, any swelling, a dull spread ache when hopping, or, outside the bone areas, pain when walking.

### The five states

The state is worked out day by day from the check-ins, checking `stop` first.

| State | How it starts | What happens |
| --- | --- | --- |
| **stop** ("stop and see someone") | A sign from the list above · `worse` for 14 days · `watch` for 21 days with the last 7 days no better than the first 7 · someone qualified said not to run | No running until a [visit](#after-seeing-someone) is recorded |
| **worse** ("getting worse") | A sign from the `worse` list · over the limit in the last session *and* not settled by next morning · over the limit in two sessions running · morning pain over the limit · 7-day average of morning pain up by 1 or more on the week before · a sudden muscle strain in the last 5 days | No run today. Ends after 2 settled mornings in a row, then `watch`. First run at most half the last one that felt fine, or half of a shorter one since then. Never under half of `run_cap_floor_km` (1.5 km), or a few bad first runs would end at 0 km |
| **managed** ("managed well") | At least 7 days in, at least 3 check-ins in the last 7 days, all within the limit and settled by morning, 7-day average not up by more than 0.5 | Keep training, with the tissue limits. Stays `managed` with at least 1 check-in a week |
| **watch** | Everything else: new, or too little to tell. An issue the user [already has](#if-they-already-have-it) can open as `managed` instead | Easy runs only, up to 80% of the planned distance |
| **resolved** | 14 days at 0–1, with at least 3 check-ins, and no [limits from a visit](#after-seeing-someone) that still hold. Bone edge: also 21 days in a row `managed`. Healing bone: all at 0, and running back to half the old week, not counting races. Without an old week, or if nobody knows it: 21 days in a row `managed` and 3 runs within limits, or [no run in the 90 days before it](#without-running) | Closed. Normal steps again |

"Settled" means 2 or less in the morning, and 0 for a healing bone. A check-in counts toward the 3 only when the morning is known: the evening after a run and the next morning are one check-in, not two. "No better" compares the average pain of the two weeks, during and in the morning: better means one is down by 0.5 or more and the other isn't up by that much.

**Managed well is not rest.** Easy and long runs stay. Weekly growth slows to 5%. Quality runs return after 3 runs within limits (bone edge: later, below).

**The calendar never stops a `managed` issue.** After 6 weeks, and every 6 weeks after that, the app suggests once: "Still there after 6 weeks. Worth having someone look at it." Nothing is blocked. The time limits for `worse` and `watch` count only while there are at least 3 morning check-ins in the last 7 days; without them the app asks, and doesn't stop anyone for silence.

**The old week** is `base_km` on the day the issue was opened. If they had stopped running by then for 7 days or more, or had just started again, it is `base_km` on the last run before that break, as in R12. If some of its four weeks aren't known, the share for a bone edge or a healing bone is taken of 7 average known days instead, if that is less: one full week, the only one that is known, isn't what they usually run. (Judgment.)

### Limits by tissue

| Tissue | OK during a run | Extra rules |
| --- | --- | --- |
| **Tendon** | up to 4 | Morning stiffness not rising week to week. No speed or hills while over 2 |
| **Joint** | up to 2 | No swelling. Shorter and more often: no more than 40% of the week's distance in a day |
| **Muscle** | up to 2 | After a sudden strain: no running for 5 days, then only if walking and single-leg hops are pain-free. No speed until 3 pain-free runs. If it was a sudden sharp pain, the app also says to get it looked at |
| **Bone edge** (spread soreness along the inner shin, often called shin splints) | up to 3 | See below |
| **Suspected bone stress** | none | `stop`. After it's cleared: 0 pain; walk pain-free first, then walk-run every other day at an easy pace; distance before speed, at 10% a week; no quality until back to half the old volume, and no race until it has closed. Any pain on a run is `worse` |

The studied tendon rule allows up to 5 out of 10 if it settles by the next morning. The app uses 4 to leave room for error (`tendon_pain_max`).

**Growth with an open issue** is 5% a week. After a stop of 7 days or more it is up to 20% until the old week is reached, and 10% for bone edge and a healing bone. A few days of `worse` don't count as such a stop. (Judgment.)

**Bone edge and a healing bone always have a limit on the week,** also when `managed`: the starting share (50% or 30% of the old week), or the last real week plus 10%, whichever is more. The last real week is the 7 days before the last 7. After 3 weeks in a row `managed` it is the larger of the two weeks before this one, so a lighter week doesn't hold them back. Races and running from before the limit don't count. Without an old week, 9 km (3 short runs) takes the place of the share. (Judgment.)

A weekly limit, such as "half the usual week", counts from the day it begins. Running from before that day isn't held against the user, or logging a new sore spot after a normal week would mean days of no running. After the first week it covers any 7 days in a row. A visit's "runs per week" also covers any 7 days in a row.

**Bone edge.** It's one of the most common running problems, and it can be managed while running, but it needs more care than a tendon because it can be an early sign of bone overload.

- **New, or coming back from `worse`:** half the usual week, easy only. One that opens as `managed` holds its current distance instead. A day without running between runs.
- **Pain:** up to 3 during and after, 2 or less next morning. The graded running trial we follow let people carry on below 4.
- **One run over the limit that settles by morning:** the next run is 20% shorter (never under 1.5 km), and distance holds until 2 runs are within the limit. Otherwise it's `worse`, as above.
- **Back from a break of 7 days or more,** the week also stays within one step of what was really run since. Half of an old week from before a long layoff would be a jump.
- **Once `managed`:** back toward the old volume at 10% a week, then 5% steps, as a limit on every 7 days; cutback every 3rd week. The day between runs stays.
- **Speed and hills last:** after 21 days in a row `managed`, counted from logged check-ins, one light quality run in 7 days, also before a race.
- **Flat and even ground** where there's a choice. Cycling or swimming is offered for a dropped run.
- **Any yes to the four bone questions is `stop`, at once.** A strip shorter than a hand's width (10 cm) is less clear-cut, so there the app asks for the hop check before every run.

This can take months: in that trial it took about 15 weeks on average to run 18 minutes hard, and about 1 in 5 gave up. Health services are more careful than this rule. The NHS says to stop the exercise that caused it, and the AAOS says to be pain-free for 2 weeks first. The app says so when the issue is opened and offers that path: no running until pain-free.

### After seeing someone

When someone qualified (doctor, physio) has looked at it, the user records:

| Field | Choices |
| --- | --- |
| Date | |
| Who | Doctor, physio or other. Never a name |
| Pain that day | 0–10, for the "2 or more above" rule below |
| Result | OK to run · OK with limits · no running, with an optional end date |
| Is riding OK? | Yes or no. Asked with "no running". Without a yes, no |
| What it is | Optional: replaces the app's guess at the tissue |
| Limits | Optional: pain limit, longest run, runs per week, no speed, no hills, which of the user's exercises to avoid, until when |
| Signs they looked at | The signs open at that time, ticked by default |

What it changes:

- **OK, with or without limits:** `stop` ends and the issue starts fresh in `watch`, with time limits counted from that day. It can be `managed` a week later. An issue that is `managed` and going well stays `managed`. The restart follows the tissue: a cleared bone injury starts at 30% of the old volume, others by the time off.
- **No running:** stays `stop` until the end date, then `watch`. With no date, until a new visit is recorded. An end date on or before the visit is a typing mistake and counts as no date.
- **Their limits win over the app's tissue limits,** looser or tighter. Two ceilings stay: pain never above 5, and 0 for a healing bone. Recovery, spacing, `run_cap` and the short first run after `worse` still apply.
- **Their limits hold until their end date,** and the issue doesn't close before that. Without a date, or with one on or before the visit, they hold until it closes, at least 14 days after the visit. A later visit that names no limits leaves them. To end them early, correct the visit that set them. (Judgment.)
- **The longest run is for the day:** what was already run today is taken off, also before a race. With a longest run of 5 km, a saved warm-up of 1 km rules out a race of 5 km. After a run without a distance nothing is left. (Judgment.)
- **They hold on race day too:** the longest run, the runs per week, and "no speed" means no race. The plan counts the race as one of those runs, for the days after it and for the days before it, so no run that it plans takes the place of the race. One that the user chooses all the same counts too, and can rule the race out. The app says so before they confirm it. From then on the race is out of the plan, with the reason, unless they take the choice back. A day that hasn't synced doesn't take the race out before its own day.
- **A visit only covers what came before it.** A sign reported after it, also for an earlier day, still counts, however late the visit is recorded.
- **Signs they looked at stay quiet** for 28 days, so a sore spot that was checked doesn't stop the user again. They count again if pain is 2 or more above its level at the visit, or after 28 days.
- **New signs always count,** whatever was recorded. Can't bear weight, limping when walking, giving way, numbness, a pop, big swelling, clot signs and pain of 7 or more are never kept quiet.

A visit can be corrected, moved to another issue or withdrawn. It and its corrections count as one visit, and the issue it was moved away from loses the OK. If both devices correct it without having seen the other's edit, the strictest counts: "no running", then withdrawn, then OK. So a small edit of the pain number never beats "no running".

The app can't check a visit. It shows it in the reason: "Cleared by your physio on May 3, runs up to 5 km."

### Pain and lifting

Each exercise lists the areas it loads as **high** or **low** (a squat: knee and hip high, lower back low; jumps: shin and foot high; calf raises: shin low). The built-in list can be edited.

| State | Exercises that load the area high | Exercises that load it low |
| --- | --- | --- |
| stop | Skip | Skip |
| worse | Swap, or skip if there's no swap | 20% lighter, stop if over the limit. If nothing lighter can be loaded, or no weight is known yet, swap or skip |
| watch | 10% lighter, no weight increase; swap offered | As planned, no weight increase |
| managed | As planned. Weight goes up only if last time stayed at 2 or less and settled by morning | As planned |

- **Swap** uses the substitutes the user set for that exercise, in order, taking the first that doesn't load the area high, isn't ruled out by another sore area and isn't already in the workout. The substitute has its own weight and history. Without a suitable one, skip.
- Choosing "sore" as the reason for a skip opens a check-in.
- An exercise skipped or cut short for pain is **not a miss**. Its weight and "last time" stay as they were.
- For a `managed` tendon the app keeps the lift for that area, because complete rest can set a tendon back.
- If pain passes the limit mid-workout: "Stop this one. Carry on with the rest?" and an evening check-in.

### Without running

For someone who lifts, rides or walks, and for a runner who can't run for a while.

- **What the user reads** names what they do: "No lifts that load your knee, and no rides, until someone has looked at it", not "No runs".
- **"Had it a while"** in the back, hips or legs needs run history to open as `managed`. Without it the issue opens in `watch`, so lifts that load the area are 10% lighter for the first week.
- **A joint with one or two runs a week:** 40% of the week for each run makes the week smaller, and the next one smaller again. So these weeks are planned from the usual week when the issue was opened, and the 40% is taken of that plan. In a week without planned runs, a run of their own may be `run_cap_floor_km` long if 40% is less. (Judgment.)
- **A healing bone with no running before it:** there is no old volume to take 30% or half of. If running starts, it's a [run-walk start](#the-run-walk-start) under the healing-bone limits. The issue closes after 14 days at 0 and `quality_after_days` (21) in a row `managed`. That is only for someone without a single run in the 90 days before it. Anyone who ran now and then, or whose history isn't known, also needs 3 runs within limits.

**Rides with a sore spot in the back, hips or legs:**

| State | Rides |
| --- | --- |
| stop | None, unless a [visit](#after-seeing-someone) says riding is OK |
| worse | None planned. An easy one is offered as a swap, but not if walking hurts, the area is swollen or the last ride was over the limit |
| watch | Up to 80% of the planned minutes |
| managed | As planned |

A yes to riding doesn't cover what comes after it: a stop sign they didn't look at rules out rides again, and so do the three reasons under `worse`. Without an answer today, the last one about walking and swelling holds.

The pain limit is the same as for a run, and the check-in follows a ride too. A ride never counts as one of the runs within limits that unlock speed.

**Ride instead.** When pain rules out running for more than today, and rides are allowed, the app offers once to make every run an easy ride for now (`rides_for_runs`). The user can also turn it on or off at any time. A race forecast counts those weeks as weeks without running, because riding doesn't prepare legs and bones for it. Coming back to running is R12, as after any break.

## Laying out the week

### The mix

The user chooses how many sessions of each kind a week holds. Any of them can be zero, but not all.

| Kind | A week | |
| --- | --- | --- |
| Long run (`mix.long`) | 0–1 | The longest run of the week, easy |
| Quality run (`mix.quality`) | 0–2 | The hard one |
| Easy run (`mix.easy`) | 0–6 | |
| Ride (`mix.ride`) | 0–6 | Always easy, beside runs or instead of them |
| Lift (`mix.lift`) | 0–3 | Three is the most that fits, with one day between them instead of two (W3), week after week |
| Walk (`mix.walk`) | 0–7 | Uses up no [training day](#long-walks) |

The app starts with [the usual week](#the-usual-week-from-the-past) of the user's own past, as a guess. If there is none, it offers five starting mixes, none chosen in advance. Every number can be changed. Until there is a mix, nothing is planned: the default in `Config` is only the one that the examples use.

| Starting mix | Long | Quality | Easy | Rides | Lifts | Walks |
| --- | --- | --- | --- | --- | --- | --- |
| Get moving | 0 | 0 | 0 | 0 | 2 | 3 |
| Strength | 0 | 0 | 0 | 0 | 3 | 0 |
| A bit of both, with runs or rides | 0 | 0 | 2, or 0 | 0, or 2 | 2 | 1 |
| Riding | 0 | 0 | 0 | 3 | 2 | 0 |
| Running | 1 | 1 | 1 | 0 | 2 | 0 |

- **Only the user changes the mix.** The app never adds a kind. A race adds [what it needs](#what-a-race-adds) for as long as it's the goal, shown before it's saved.
- **A change counts at once.** The days left are laid out again, and what was done this week counts. A new kind [starts small](#starting-something-new).
- **A week without a long run** has no run over `no_long_max_min` (60 minutes). Anything longer is a long run, with its spacing.
- **A run is planned at `run_min` (15 minutes) or more.** If the week's distance is too short for that many runs, there are fewer, and the week grows by the usual steps until they all fit.
- **Two quality runs in a week:** when they would take it further past the usual week than `week_step`, the second one gets shorter until the week fits. It can become [another kind](running.md#which-hard-session) that is no longer and no harder, then an easy run, and below `run_min` there is none. What was already run this week counts, a race doesn't. No other day gets longer or harder for it. If a later run may only be so long because of the full one, it gets shorter too. The limits of the day hold as they are. On that day the reason says that it's shorter, or easy, or left out, so that the week doesn't grow too fast.
- **Rides and walks** are planned in minutes, at the length the user set (`ride_min`, `walk_min`), and a ride has the same heart rate limit as an easy run. The app doesn't make them longer or harder over time. A longer or harder ride or walk is the user's own choice, and counts in `training_day` and `hard_run`.
- **Rides and walks never count as running:** not in the cap, the usual week or a race forecast.

### Placing the sessions

The week owes the mix and what a race adds. A day holds one session or rest. Where the user allows two, it can be a lift with an easy run, a ride or a quality run.

**Never broken:**

- W1. No two hard runs (quality, long, race) on consecutive days.
- W2. No leg lifting the day before a quality or long run. A workout without leg exercises is fine. One exception: if the week's only lift would otherwise be dropped, it may go there with its leg exercises [light](#light-lift).
- W3. At least two days without a lift between two (`lift_rest_days`). With three lifts a week it is one day, because three don't fit otherwise. It isn't a setting of its own.
  - It counts from lifts that were really done, also across weeks. A day that hasn't synced counts if the plan had a lift on it.
  - When the plan has a lift for today and it is too soon, today is a run or ride that the week still owes, and the lift goes to the first later day that fits. On a day with a caution point an easy run is a short one then. If today can't have a hard run and the lift needs its day, the hard run is left out, unless a goal puts that run before the second lift.
  - The reason says it: "You lifted on Thursday and recovery is very low, so today is a short, easy run. The lift moves to tomorrow." If a hard run had to go: "Your long run is left out this week." If no day fits: "No later day this week has room for the lift."
  - With "Keep my days" nothing moves, so the lift is left out: "Your days stay as they are, so this lift is left out."
  - A missed lift can be too close to the next one on every day that it may have. If a lift would be lost for that, a day with a lift and the day of an easy run, a ride or a walk trade places. That never costs a hard run.
  - By hand a lift is possible on any day.
  - In a week that trains for a race, and if Saturday and Sunday are both fine for the long run, it goes on the one that is at least 7 days after the last one. A run that comes earlier can't go further than that one did (`run_cap`), and W3 would otherwise move it back and forth.
- W4. No lift on the long run day.
- W5. No more than `max_days_in_row` training days in a row, and no more than `max_train_days` in a week. A [level](#how-much-to-train) can say less or more.
- W6. No leg lifting within 2 days before a race.
- W7. Only on days the user has. A usual rest day is one of them only after [a missed day](#a-missed-day), or when [Aggressive](#how-much-to-train) opens it.

W1 to W3 also look back at the days before, even across weeks, and a race early next week counts for W1 and W6. W5 counts the days already trained this week; if that's already at the limit, the days left are rest.

Until the app logs lifts itself, it can't know what a lift contains, so every planned lift counts as leg lifting here. See [Lift days before the app logs lifts](#lift-days-before-the-app-logs-lifts).

Go through every allowed arrangement of the days left and take the lowest cost, comparing these in turn:

1. Sessions dropped, most protected first (table below).
2. Only if the user moved something by hand this week: workouts that aren't where the user's week has them. After [a missed day](#a-missed-day) also: quality and long runs that aren't on their own day.
3. Number of two-session days.
4. Long runs not on a preferred day. Of those days that are still ahead and free, only the ones with the most time count.
5. Workouts on another weekday than the user mostly does that kind on, [as the past shows it](#the-usual-week-from-the-past).
6. Number of times the same kind comes on two days in a row, so that three walks or two runs are spread out.
7. Tie-break, so the answer is always the same: compare day by day with the order quality, long, lift, easy run, ride, walk, rest. On a caution day, an easy run or ride comes before a lift for today.

At most 7 days, and only the sessions still owed, so a plain search is fast enough.

**What gives way first when the week is too full:**

| Goal | Dropped first → last |
| --- | --- |
| Race with a target time | Walk, 3rd lift, ride, 2nd quality, easy, 2nd lift, quality, long, **1st lift** |
| Race, just finish | Walk, 3rd lift, ride, 2nd quality, quality, easy, 2nd lift, long, **1st lift** |
| No goal | Walk, 3rd lift, 2nd quality, ride, easy, quality, long, 2nd lift, **last cardio**, **1st lift** |

A kind that isn't in the mix is skipped. **Last cardio** is the week's only run or ride, whatever its kind, counting what is done. So without a goal, a crowded week keeps a bit of both. For a race without a long run, the longest easy run takes the place of "long".

**Active rest.** A user can say what they like to do on days off: nothing, a walk, or an easy bike ride (`rest_activity`). The pick is still **rest**, and the app adds the walk or ride as an option, never as something owed. (A walk or ride from the mix is owed, and is the pick on its day.) It counts as rest for W5 and R6, adds nothing to running load, and isn't "not done" when skipped. The option is never longer than `rest_ride_max_min`. Two limits: a longer ride, or a ride or walk harder than easy, counts as [a training day](#quantities), and on a day with an emergency sign, illness or a sore spot that hurts when doing it, the option isn't shown.

**Six days a week.** With `max_train_days` at 6 and one weekday not free, the week still has to pass W1 to W4, so the extra day is an easy run, a ride or nothing. The first weeks after raising it grow by the usual `week_step`, not by a whole extra run at once.

**Two sessions in one day.** Quality day: run first, lift at least 6 hours later (3 at the very least). Easy day: lift first, then run. The app shows the order.

**Moved by hand.** Two days of the week trade places. It fits when W1 to W7 and the limits on that day hold, also further than 2 days from where a quality or long run was. If not, the app names the first rule that stopped it, and nothing changes.

### A missed day

A day that is over, that the app has read to its end and that had no training was a day of rest, planned or not. Today isn't over yet. A day that nobody has read is neither rest nor missed: its workout may still come in, and then the week is laid out again.

A day of rest was **missed** if the plan had a workout for it, also after "Not today". What a day was for is what the app last showed for it. If the app wasn't opened that day, an earlier day of the same week says it, and for a Monday what Sunday had for tomorrow. After a longer gap nobody knows, and the day isn't missed. Two aren't either: a day that the [daily rules](#daily-rules-in-order) made a day of rest, and a usual rest day that was open and wasn't used.

A weekday without time for training is one of two things:

- **Kept free.** It is never used. Every such day is this, until the user says otherwise in Settings. The one or two days on which they never train are this from the start ([the usual week](#the-usual-week-from-the-past)).
- **"My usual rest day"** (`rest_days`). It is closed too, but a missed day can open it.

What a missed day does to the week is the user's choice (`days_can_move`):

- **Days can move.** The next usual rest day is open, also over the turn of the week, because the rest came earlier: "You rested Saturday, so Tuesday is open." One tap keeps it a rest day. It has the time that the missed day had. Each usual rest day settles all that was missed before it, used or not, so a missed day never opens two. A workout on a day that the week had left free settles one as well.
- **Keep my days.** Every workout and every rest day stays on its weekday, as far as W1 to W6 and the limits allow. Each week starts from the days that the settings alone give, not from the week before, so a week of being ill or sore doesn't move the ones after it. What was missed is gone, and so is what today's limits rule out, but a hard run is an easy one then.
  - On the next usual rest day the missed workout is offered as an extra, whatever its kind. It is no longer and no harder than it was, and it's only there if every limit and W1 to W6 allow it. Nobody owes it.
  - One that was missed before this week's plan was made isn't in this week. So it takes the place of the next one of its kind, and is no more than that either. The text says which one that is. An extra that would cost any other workout isn't offered.
  - Once it is chosen, it is never more than it was offered as, whatever the user says after that. If the rules rule it out, it goes. Chosen and not done, it costs nothing: the later one is there again.

**A missed day never makes another one longer or harder, never costs a planned hard run ([one exception](#two-weeks-without-a-lift)), and the week never holds more than was planned.** From then on a plan holds the rest of the week in place. With Days can move it's the plan as it last stood before today, with Keep my days the one that the week's first day ended with. On the day that makes the week, it's made anew each time the app opens, until something is done, chosen or moved, so "Fine" brings back what "Tired" took away, and opening the app again changes nothing.

- A day keeps what it was for, but for [a lift that trades places](#laying-out-the-week) (W3). It can have an easy run in place of a hard one, never the other way round. Only when Days can move and today's limits rule out all that today was for, it can have something else that is still to come.
- What moves goes to a day that the week had left free, or to a rest day that is open, one workout on each. If there is none, it's dropped.
- A quality or long run that is still to come stays on its own day. A rest day that opens is no reason to move it. It moves only if a missed lift has no day otherwise and gets one that way, and not in the last 7 days before a race. The week then says: "Sunday's long run moves to Saturday. That leaves a day for your lift."
- Nothing is longer or harder than the planned workout that it takes the place of. That is the one of its own day, or else the first one of its kind that wasn't done.
- W1 to W7 and every limit hold as always.

**Finishing a workout never adds one to the days ahead and never makes one longer.** With today's done, the rest of the week is held to the plan from before it. The workout comes out of that plan. If today was for something else, it comes out of a later day that had one of its kind, and what today was for moves like a missed one. This also holds with Keep my days, where nothing moves.

A missed easy run, ride or walk is gone, unless a rest day that it opens is still to come this week. A missed lift can move until Sunday. If no free day is left for it, it takes the place of a later easy run, ride or walk, so there is never a workout more. The day of a quality or long run can have it only once that run is on another day, and not in the last 7 days before a race. If a limit rules the run out, for example after being sick, its day gets no lift for it. It never goes to the day before a planned hard run, not even with light legs. So sometimes there is no room for it, and it's gone. A missed quality or long run can move up to `key_move_days`, or to the rest day that it opens, but never at the cost of another hard run.

"Not today" counts as missed from that moment on, and the days ahead are held to what the app showed before the tap, also on the mornings after it. So the rest of the week is the same as if the workout had simply not been done. Only a usual rest day waits until the day is over before it opens. If the app is first opened in a week after a missed day, the week is laid out without that workout first. It's made up for only if every hard run keeps its day.

When last week's missed day opens a rest day, this week has what it would have had without that. Only the days change. A lift that goes to the rest day is still there on that morning.

An invented week: Mika has a long run, a quality run, two easy runs and one lift, two usual rest days, Wednesday and Saturday, and the long run on Sunday. Thursday's lift doesn't happen, so Saturday opens. The lift is on Friday then, the easy run on Saturday, and the long run stays on Sunday. If Mika can't train on Fridays and has one easy run, the long run goes to Saturday and the lift to Sunday, because a lift can't be on the day before the long run.

Another one: Priya has the Running mix and time on Monday, Wednesday, Friday, Saturday and Sunday. Tuesday is the usual rest day, and on Thursday Priya can't. On Saturday the easy run doesn't happen. Sunday stays as it was, and in the week after it Tuesday can have one of the five workouts. Thursday stays closed. With "Keep my days" nothing moves. On Tuesday Priya can have an easy run if they like, and the next one of that week is left out.

#### Two weeks without a lift

After two whole weeks without a lift, this week's first one is the last thing to go, also after a missed day. If nothing else makes room for it, one hard run gives way: a quality run first, then the long run. The lift goes on that day or on another one that this frees. Every limit and W1 to W7 hold as always.

- The two weeks are the ones before this week, Monday to Sunday. The log of what was done says it, so no old plan is needed. Every one of those days has to be read: one that wasn't may have had a lift.
- It is only for the first lift of the week, and only until one is done.
- It doesn't count in the last 7 days before a race, and not once the user has moved something by hand this week. With "Keep my days" nothing moves, so it does nothing there.
- A lift that the limits rule out, for a sore spot or for being ill, stays out.
- **The app names the run that gave way.** On the lift's day, unless a rule of that day changed the workout: "No lift for two weeks, so today's comes first. Your long run is left out this week." With the week, on every day: "No lift for two weeks, so the next one comes first. Friday's long run is left out this week." Both go once the lift is done or has no day any more, the run is back, or the user moves something by hand. The plan keeps which run it was (`made_room`), because the next morning only sees a week without it.

### Starting something new

Adding a kind later gets the same careful start as beginning with it. Unknown history counts as new until the user says otherwise.

| Kind | When it's new | How it starts |
| --- | --- | --- |
| Run | No run in the 90 days of history | The [run-walk start](#the-run-walk-start). After a shorter break, [R12](#daily-rules-in-order) |
| Quality run | Fewer than 4 of the last 6 weeks had 2 or more runs | An easy run in its place until then |
| Long run | Before the run-walk start is over | An easy run in its place. After that, within `run_cap` |
| Ride | No ride of the set length in the last 30 days | At most 5 minutes longer than the longest ride of those 30 days, and 20 minutes if there was none. The same length again if that longest one was in the last 6 days |
| Lift | Fewer than 2 lifts in the last 28 days | [Light](#light-lift) until there are 2. From release 3 the lift rules see the weights and start low by themselves |
| Walk | | At the length the user set |

#### The run-walk start

| Week | 1 | 2 | 3 | 4 | After that |
| --- | --- | --- | --- | --- | --- |
| Run / walk, in minutes | 1 / 2 | 1 / 1 | 2 / 1 | 4 / 1 | Easy runs of 20 minutes |

- Each run is about 20 minutes, in whole rounds. At most `start_runs_per_week` (3) a week, with a day between them, each within `run_cap`.
- **Who starts here:** someone with no run before the first one in the history. Someone who says "I haven't run" too: then the days before the known ones count as days without a run, for 60 days, so that the start doesn't end just because 30 days are known. Not someone who says how long their longest run is, or whose usual week is 9 km or more already. After 28 days or more off, someone with an old week comes back under R12 with the pattern of week 4. A healing bone goes through all four weeks.
- **A week counts** when 2 runs were done (or the only one in the mix, if the user has said that it is only one) and none went over a sore spot's limit. Otherwise it's repeated. After 28 days without a run it starts again.
- **While growth is held to 5%** (an open sore spot, or a [cut](food-and-weight.md#what-a-cut-changes-in-training)), each week is done twice.
- After it, runs get longer only if asked, or for a race.

All of this is judgment.

## Goals and the race plan

A goal is **none**, or a **distance** (5K to marathon), a **date** and an intent: **just finish** or a **target time**.

**With no goal the week is simply the mix.** Running stays at 90–100% of `base_km`, spread over the runs in the mix, and grows only if asked. It is less when [easy runs](#easy-runs-stay-near-the-usual-one) would get much longer. Lifts follow [their own rules](#lifting), and rides and walks keep their length. Cutback weeks belong to running that grows, so nothing else has them.

#### Easy runs stay near the usual one

An easy run is at most `easy_over_usual` (1.15) times the median easy run of the 30 days before this week, or 20 minutes if that's more. A run without a distance isn't one of them, and says nothing about the user's pace. Someone who ran five times a week and now asks for three doesn't get all of the old distance in one easy run: what is left over stays unused. (Judgment.)

This only ever shortens an easy run. It doesn't hold where the week has a distance to reach: for a race, on the way back after a break or with a sore joint, and in the run-walk start.

The room that the week keeps for a quality run is the length of the next hard session that [has room](running.md#which-hard-session). One that is too long for this week takes nothing from the easy runs. Which one is next is taken from the day before the week, so the easy runs don't get longer once the hard one is done.

### What a race adds

While a race is the goal, the week owes at least:

| Race | Just finish | Target time |
| --- | --- | --- |
| Up to 5K | 2 easy runs | 2 runs, one of them quality |
| Longer | 3 runs, one of them long | 3 runs, one long and one quality |

- Runs already in the mix count, and an easy one becomes the long or quality run. Added ones take the place of walks first, then rides, and only then make the week fuller. Lifts stay.
- The user can change this week too, for example leave the long run out. The app plans what is left, and the verdict says what it costs: the longest run is then the week ÷ the runs, and at most 60 minutes.
- Only runs that the week has room for count. The app lays out a normal week with the free days, their minutes and the most training days, and forecasts with the runs that got a day. With three free days two of them go to lifts, so the warning says "Your free days have room for 1 of the 3 runs a week."
- The mix comes back by itself after the easy days that follow the race.

### What a race needs

The longest run and biggest week to reach before the taper, in km:

| Race | Just finish: least (long / week) | Just finish: good | Target time: least | Target time: good |
| --- | --- | --- | --- | --- |
| 5K | 4 / 8 | 5 / 12 | 6 / 15 | 10 / 30 |
| 10K | 7.5 / 15 | 9 / 20 | 10 / 20 | 14 / 35 |
| Half | 15 / 25 | 18 / 32 | 18 / 32 | 21 / 45 |
| Marathon | 25 / 40 | 29 / 50 | 29 / 50 | 32 / 65 |

For other distances, interpolate by distance. A race shorter than 5K uses the 5K row. For one longer than a marathon there is no plan: "The app plans for races up to a marathon." The half and marathon numbers follow what large runner surveys link to faster times and fewer problems; the exact cut-offs, and all of 5K and 10K, are judgment.

### Building up

Work back from race day: taper weeks first, build weeks before them. Weeks run from Monday, and race week is the last taper week. With a race on Monday to Wednesday the taper ends the week before, and a few easy days follow. A goal set from Friday on starts on the next Monday.

- **Week:** last build week × 1.10, or + 1.5 km if that's more, up to "good". Never more than the runs can hold: each easy run at most as far as the longest run, and a quality run only as far as its session. So with two runs a week some verdicts stay at "thin" or "too tight". The app then says that a third run would change it.
- **Longest run** (the long run, or the longest easy run in a week without one): × 1.10, no more than 60% of the week, up to "good". Short days make the week shorter, and then the long run too. With one run a week, that run is the week: the 60% doesn't apply, and lighter weeks and the taper shorten it like any long run.
- **Someone new to running:** the four weeks of the [run-walk start](#the-run-walk-start) come first and count as build weeks. The build-up then goes on from 2.5 km for each run (20 minutes at the pace used until there is one). Its first step may reach `run_cap_floor_km`.
- **Cutback:** every 4th week (every 3rd with an injury in the last 8 weeks) at 75% of the week and 70% of the long run. The next week builds on the week before the cutback. Skip a cutback that lands on the last build week.
- **While the user is [losing weight on purpose](food-and-weight.md#what-a-cut-changes-in-training):** 5% steps, and it ends before the last 4 build weeks.
- **Easy vs. hard:** hard minutes stay under about 20% of the week.

| | Just finish | Target time |
| --- | --- | --- |
| Volume | Stops at the "finish" numbers | Keeps growing to the "target" numbers |
| Quality | None in the first 4 build weeks, then at most one light session a week, and only when the week keeps its distance with it | One a week from the start, once [due](#starting-something-new). A second only with at least 4 runs a week, 30 km a week and 4 steady weeks |
| Long run | Easy, run-walk welcome | Easy. For a half and a marathon, in every other one of the last 4 build weeks the final quarter is at [race pace](running.md#paces-from-your-own-runs) |
| Cutback week | No quality | One early session, in the room it has |

Quality sessions, each with 10–15 easy minutes before and after. Late is the last 4 build weeks, once there were 2 quality runs in the last 42 days. The taper goes back to the early one, and race week is quick and relaxed. So is a second one in a week. After a session that was [too hard](running.md#paces-from-your-own-runs) the next is an early one, whatever week it is, and the long run doesn't end at race pace:

| | Early | Late |
| --- | --- | --- |
| 5K, 10K target | 6 × 2 min hard (effort 8), 2 min easy between | 5 × 4 min; 10K: in turn with 3 × 2 km at race pace, 2 min easy between |
| Half, marathon target | 3 × 8 min at effort 7, 2 min easy between | 3 × 12 min; marathon: 2 × 20 min at race pace, 2 min easy between |
| Finish | 6 × 30 s quick and relaxed | 15 min steady at effort 6, and 20 in the last two weeks |
| No goal | 6 × 30 s quick and relaxed | [All kinds in turn](running.md#which-hard-session) |

All kinds of sessions, and how their paces follow from the user's own runs, are in [running.md](running.md#kinds-of-runs).

With less room (a cap, little time, or a week where this would be over 40% of the distance) a quality run has fewer repeats, or shorter ones. If that is still too much it is [another kind](running.md#which-hard-session), and in the end an easy run. So is a long run that a limit leaves shorter than an easy one, with that limit as the reason. (Judgment.)

**Easy** means heart rate under `easy_hr_ceiling` *or* able to speak in full sentences. If they disagree, talking wins. The default ceiling is resting + 70% of (highest − resting), and the user can set it. A fixed percentage of maximum heart rate fits few people, which is why the talk test wins.

**Taper** (share of the biggest week; keep the same number of runs and some quality, cut the distance):

| Race | Weeks before the race |
| --- | --- |
| 5K | 70% |
| 10K | 60% |
| Half | 70%, 45% |
| Marathon | 80%, 60%, 40% |

Taper lifts keep the weight and halve the sets.

**After the race:** rest days, then easy only until the total: 5K 1 then 3 days; 10K 1 then 5; half 3 then 10; marathon 7 then 21. The plan shown before the race has these days too: no lift or run on a rest day, and no long or quality run on an easy one.

### Is there enough time?

Run the build-up week by week from today's `base_km` and `longest_30`, then compare with the needs table.

| Verdict | Rule |
| --- | --- |
| **On track** | Reaches "good" for both long run and week |
| **Thin** | Reaches "least" for both, not "good" |
| **Too tight** | Misses "least" on either |
| **On hold** | A sore spot is at `stop`, or a healing bone is `worse`. No date advice until it's cleared. One reported on the watch counts at once |

A **healing bone** rules out a race until it has closed: at least 14 good days, and half of the old week back. If that can't be done by race day the verdict is "too tight", without the offer to go ahead. If it can, it is "thin" at best. While it heals the app offers no later date, because nobody knows how long it takes.

Build weeks needed to reach least / good, from steady running. Taper weeks come on top. These rows double as tests.

| Week / longest now (km) | 10K finish | 10K target | Half finish | Half target | Marathon finish | Marathon target |
| --- | --- | --- | --- | --- | --- | --- |
| 14 / 6 | 3 / 6 | 7 / 12 | 14 / 16 | 16 / 18 | 20 / 23 | 23 / 24 |
| 20 / 8 | 0 / 2 | 3 / 8 | 8 / 11 | 11 / 14 | 16 / 18 | 18 / 19 |
| 24 / 10 | 0 / 0 | 0 / 4 | 6 / 8 | 8 / 10 | 12 / 15 | 15 / 16 |
| 30 / 12 | 0 / 0 | 0 / 2 | 3 / 6 | 6 / 7 | 10 / 12 | 12 / 14 |

**An open injury changes the simulation:**

| Issue | Change |
| --- | --- |
| Any, managed | 5% steps, cutback every 3rd week |
| Any, already had it and opened as managed | Hold 1 week at the last two weeks' actual average, then as managed |
| Bone edge, watch (new) | Restart at 50%, 10% a week back up, then as managed. No quality for 4 weeks |
| Any other, watch | Hold 1 week, then 5% steps |
| Bone edge, worse | Hold 2 weeks, then as for watch |
| Muscle strain | Hold 2 weeks, restart at 50% |
| Any other, worse | Hold 2 weeks, restart at 60% |
| Bone stress, cleared to run | Restart at 30%, no quality until 50% |

Except where the table says otherwise, returning toward an old volume may go up 20% a week until it is reached, then normal steps.

**When it's too tight, say so plainly, with the number behind it:** "Your longest run by race week would be about 9.4 km. The race is more than twice that. Runs that far beyond your recent longest went with about twice the injury rate in a study of 5,205 runners." Then offer:

1. **A later date:** the first date that gives "least", and the first that gives "good".
2. **A shorter race** on the same day, if that verdict is better. With a target time set, also **the same race, just to finish**, with its own verdict, since it needs less.
3. **Go ahead anyway,** with a [best-effort plan](#going-ahead-on-a-short-build-up), just to finish, with walking breaks. They make the day easier on the muscles. They don't replace the preparation, so the verdict stays.

A new distance, date or aim is a new risk, so it takes back an accepted one. The build-up keeps the day it began, or moving the race would put off the next lighter week.

The user decides, and the app doesn't nag. It checks again when a week rolls over, two key sessions are missed, 7 days pass without a run, a pain issue changes state, or the goal changes. It speaks up only if the verdict changed.

### Going ahead on a short build-up

When the user accepts the risk (`risk_accepted`), they get a real plan for the weeks they have, aimed at finishing comfortably. If the race is so far above the longest run that the app [advises not to start](#going-ahead-on-a-short-build-up), it doesn't promise that: "A plan to get to the finish. It's far less training than this distance asks for."

| Part | Best-effort plan |
| --- | --- |
| Long run | The point of the plan. Steps up to 20% instead of 10%, still at most 60% of the week. Back to 5% or 10% steps while any pain issue is open |
| Week | Normal steps. No quality runs at all, and any target time becomes "just finish" |
| Cutback and taper | Kept in full. Late cramming doesn't add fitness by race day |
| Run-walk | From the first long run, in the pattern planned for race day |
| Lifting | The lifts in the mix stay; light in race week |
| Daily rules | All still apply, with `run_cap` using the 20% step |

**Race pattern** (race distance ÷ longest run by race week): up to 1.5, run 4 min and walk 1; up to 2, run 2 and walk 1; above that, or without a run before it, run 1 and walk 1. Walk breaks start in the first minutes, not when tired. Easy effort for the first half. If pain passes the tissue limit, walk; with any `stop` sign, end the race.

**What the user sees:** the risk, once when accepting and once in race week. It includes the plan's own part: runs 10–30% past the recent longest went with about 1.6 times the injury rate in the same study. The goal is labeled "best effort" instead of "too tight". The daily pick doesn't repeat it. If the build-up goes better than planned and reaches "thin", the label changes.

**When the app advises not to start at all:**

- a `stop` issue, or a bone injury that isn't cleared
- a `worse` issue in race week
- ill, or not yet back to an easy run after being ill
- a half marathon or longer that is more than 2× the longest run (3× for shorter races)

It says why, once, and offers the later date. The user can still go, and gets the run-walk plan, except with a `stop` issue: there the app writes no race plan. After an emergency sign the easy day comes first, whatever the user chooses. If the last point is already clear when the goal is set, the app says it then.

### Race day

A race is its own kind of session. **`run_cap`, the 10% steps, spacing and caution points don't apply to it,** so nothing shortens the race. Recovery changes nothing, and the app doesn't mention a poor night: one before a race is normal, and hearing about it can't help. The one exception is a sleeping heart rate at least 2 standard deviations above normal, as in the recovery score, because that can be the first sign of being sick: "Your heart rate was far above normal last night. If you feel sick or have a fever, don't race." Only R0, R1, R2 and R4 speak up, with the advice above. A healing bone rules out a race the way `worse` does, also when it is `managed`, and [limits from a visit](#after-seeing-someone) hold.

Only the race itself is free of the other rules. Anything else on that day, chosen by hand or because the race is ruled out, goes by all of them.

This covers any run the user marks as a race, not only the goal. A race counts as a hard run for spacing and in the 7-day total. It doesn't count in `longest_30` or `base_km`, so one 21 km race doesn't allow 23 km training runs the week after.

**A race that nobody named.** Health doesn't say that a run was a race. One of the last 30 days that is at least `race_asks_from_km` long, and more than `race_asks_above` times as long as every other run from the 30 days before it to the 30 days after it, may have been one. If the user said how long their longest run was, it is that much longer than that too. Then the app asks first of all, whatever the week holds: "Was your 21 km run on Sun, Apr 5 a race?"

- **Until they answer, it counts as a race:** the cap comes from the next longest run, and the easy days after a race hold, with "may have been a race" as the reason. "No" makes it a training run like any other.
- **A run that followed a pick** is what the pick said, so nobody is asked. One that went more than `race_asks_above` times as far as planned is asked about, also if it was started from the pick: a race can start with one tap too.
- **An older one** that nobody answered is still no training run, so it doesn't hide the next.
- **Two long runs that are close to each other,** within `race_asks_above` times, are taken as training, without a question. Someone who ran that far twice in two months can run that far. Two unnamed races of the same length do raise the cap then, and that is accepted.
- **A race that is little longer than its pick.** If the pick was longer than any run before it, a race of up to about 1.37 times their longest run isn't asked about. That is accepted too, because the cap never passes 1.1 times what they really ran.
- **Without a week or a pick** it holds too, for the most to run when recording.

**A distance that isn't right.** A run that is faster than 2:30 a km from start to end was recorded wrong, such as a car ride with the watch still on: the best in the world run 5 km at 2:31. How far it went is unknown then. The question has a third answer for the rest, "It isn't right", and so does each run in Settings. Such a run still counts as one, with its minutes, and as with every run without a distance nobody knows what is left that day. It never raises the most to run. Only what the user called a race keeps its distance, because the easy days after it follow from that.

Both numbers of the question are judgment. One that is too careful costs a tap, and one that is too loose allows a run of twice the usual length.

### Keeping the plan current

**Target times.** Predict from the best effort in the last 84 days, over a mile or more: time × (distance ratio)^1.06 up to a half, and ^1.12 from half to marathon, since the usual formula is too hopeful there for about half of runners. Allow 0.3% improvement per build week, 5% at most. If the target is faster than that, call it "a stretch" and show the predicted time. It doesn't block anything.

**Falling behind.** Each new week starts from the larger of the last two *actual* weeks (race days left out), not from the plan. After a gap: 7–13 days off → 75% of the old volume; 14–27 → 50%; 28 or more → a run-walk restart at about 30%. That holds for one calendar week, the one with most of the first 7 days back, so a week that has begun keeps its distances. Then up to 20% a week until the old volume. A gap in the taper takes the same share of the taper's distances. What was run before a gap of up to 13 days still counts, but with a gap in the taper or the last build week the verdict is "thin" at best. From 14 days on it is "too tight" there.

**Soon after another race.** Weeks inside its [easy days](#building-up) are for recovery: easy runs only, at 75% of the usual week, and nothing in the week with only rest days. They aren't build weeks. Growth goes on from there, by up to 20% a week until the week from before that race, and not from the little that was run in between. The long run starts from the longest of the last 30 days, because the cap on a run knows no more than that. Three easy weeks after a marathon leave little of it, so a half soon after one can be "too tight".

**The race itself** is any run on race day of at least 80% of its distance, also if nobody named it, so it never counts as a long training run. That holds when the goal is changed or removed afterwards too. If it was changed before that day had begun anywhere on Earth, a run on it is like any other. The app doesn't know where the user was, and taking a run for a race is the careful mistake.

## How much to train

All the rules before this are the level Normal. The owner asked for "three different levels of intensity" with an "aggressive" one, and for the "recovery score to guide more".

**The level is about how much activity a day and a week hold:** runs, rides, walks and lifts together. It never makes a lift heavier or longer, and never adds a lifting day. What the room is used for is [a question of its own](#what-you-like-and-what-is-only-needed).

The user picks a level in Settings and can change it any time. Normal is the start. The app never changes it and never suggests a harder one. All numbers here are judgment.

| | Relaxed | Normal | Aggressive |
| --- | --- | --- | --- |
| Training days a week, at most | 4, or fewer if set | 5, or 6 if set | 6, or what is set if that is under 5 |
| Training days in a row, at most | 3 | 6 | 6 |
| Hard days in a row, at most | 1 if the week can be laid out that way | 2 | 2 |
| Load of the week, against the usual one | At most the same | What the mix gives, as now | The mix, and offers on top until the week is 20% over the usual one |
| Second session on a lifting day | None | Only if the week was set up with two | An easy ride, a walk or an easy run is offered after the lift |
| Usual rest days | Always hold | Hold, except after [a missed day](#a-missed-day) | Open with a score of 55 or more |
| Score 35 to 54 | Easy day | One caution point, as now | One caution point, and nothing extra opens |
| Score under 35 | Rest | Easy day, as now | Rest, or a walk |

A **hard day** has a `hard_run` or `heavy_legs` in it. The **load** is `session_load` of everything done and planned in the week. A walk of up to `long_walk_min` has none, so it is always possible.

**On Aggressive the score decides in both directions.** A good one opens a usual rest day, and a very low one is a day of rest, where Normal has an easy day. That is the trade: fewer fixed days off, and the score picks the day instead. By the [estimate above](#recovery-score) that is about one morning in six.

**Tired legs mean no hard run, at every level,** also with a good score. What makes more room is a [short lift](#what-you-like-and-what-is-only-needed): with fewer than 4 leg sets it isn't `heavy_legs`, so a quality run may be planned for the day after, if the legs aren't [still tired](#load-per-muscle-group).

- **Lifts come before what a level asks for.** Relaxed gives up its 4 days or its 3 in a row before a lift that Normal has. What goes is a ride, an easy run, the quality run or the long run, in that order.
- **On Relaxed the load is held by shorter runs and rides,** in the same order, and never by a lift or by leaving out the week's only run or ride. A day of this week that isn't known, or a workout of unknown load, counts as an even share of the usual week at least. There is no such limit while a race plan runs, or while nobody knows what is usual. The race plan itself is made for a week of at most 4 days, with one workout a day. Aggressive adds nothing to it, because each day's score decides.
- **What an opened day gets** is a workout that the week still owes. If it owes none, an easy ride or walk is offered. It never adds a hard workout.
- **The usual load** is the average of the three calendar weeks before this one. It isn't known with a workout of unknown load in them, or under `load_min_usual`. Then only a walk is offered, and so it is while a day of this week hasn't synced or has a workout of unknown load. The ride that someone likes on days off stays under the same load, on Relaxed too.
- **A day that the user can't train stays closed.** Only a usual rest day opens.
- **One day of rest in seven stays,** whatever the score. No rest day opens while one of the six days before it hasn't synced or has a workout of unknown load, or while the usual load isn't known.
- **The second session is an offer.** It isn't owed, and nothing is said when it's skipped. It takes at most 45 minutes, and no more than the day has left. It comes after the lift, and is left out with a score under 55 or any caution point, such as "tired". Without a mark it is a ride for someone who rides, then an easy run, then a walk. With it, the last 7 days stay under the load and the distance that would bring a caution point. An easy run in it counts toward the distance of the day and the week like any other. There is none during a race plan, or while one of the last 7 days hasn't synced or has a run without a distance.
- **An offer that was done** counts like any other ride or run, so it can take the place of one that the week still owes.
- **With "Keep my days"** no rest day opens. The offers are there.
- **On Relaxed a short night alone can make a day easy,** because 35 to 54 is enough there. On the other two it can't, as now.
- **Going up a level is no jump:** the load grows from what was really done in the usual week, not from what the new level would allow.

**The same at every level:**

- R0 to R2, R4, every [pain rule](#pain-and-injuries), limits from a visit, and the days after a race or a break.
- `run_cap`, `run_step` and `week_step`. What Aggressive offers on top has to fit under them.
- No two hard runs on consecutive days (W1), two days without a lift between two (W3), no heavy leg lifting the day before a quality or long run, and no leg lifting before a race (R9, W2, W6).
- The caution points and what they do. A level can add to that, and never takes anything away. With any point at all, Aggressive opens and offers nothing. Today's plan counts in that, and so does the workout that an opened rest day would get.
- **What isn't known never counts as good.** Without a full score for today (a missing night, a partial score, fewer than 28 nights to compare with), Aggressive is Normal for that day: the usual rest days stay and nothing extra is offered. The reason says so: "No recovery score today, so your usual rest day stays."

**While the user is ill, has a sore spot in `worse` or `stop`, or comes back from a break,** the days are those of Normal or stricter. So they are in the taper, in race week and in the easy days after a race. The level counts again after that.

**"You're recovered" is never said on a day the user feels tired.** The day may still be a hard one, and then the reason is only "This is your quality day."

**The reason names the level only where it changed the day:** "You're recovered and on Aggressive, so your usual rest day has room for your quality run." "Recovery is low and you're on Relaxed, so today's lift is light." A new level counts the same day, and what was done stays done.

Doing something else is possible at every level, as [now](#override).

### What you like, and what is only needed

Beside the level, each kind of the mix can be marked **"I like this"** or **"Only what's needed"**. Without a mark nothing changes.

- **Room goes to what the user likes.** What Aggressive offers on top, and what an opened day gets once nothing is owed, is a kind with "I like this" first.
- **Lifting as "Only what's needed"** is the least that should hold strength: 2 lifts a week with 6 hard sets each, so 4 a week for legs, for push and for pull. At a normal pace that is about 35 minutes. A full week keeps 1. The **weight stays**, because the studies that held strength with so little kept it: fewer sets, not lighter ones, and it doesn't go up by itself either. The plan has 2 sets each for legs, push and pull, in as few exercises as that takes, and at most 3 for legs. The other exercises of the workout are left out, and that is no miss. The whole workout is one tap away under Change today.
- **How sure:** fairly sure for some months, since [a review](#evidence) found that even one session a week held strength in younger adults for up to 32 weeks. Less sure for older people, who may need two, for fast lifts such as the power clean, and for any one person. So the app checks: if the estimated max of a main lift is more than 5% lower than 6 weeks ago, it says so beside the lift and offers one set more, which the user can add on the watch. It compares the best of the last 2 weeks with the best from 5 to 8 weeks ago, and adds nothing by itself. (Judgment.)
- **Runs or rides as "Only what's needed"** are never offered as an extra. How many there are stays the user's own number, and what a race needs stays too.
- The change to the week is shown before it's saved, like any other.

### One week at each level

Invented. Noor has the Running mix (1 long, 1 quality, 1 easy, 2 lifts), usual rest days on Monday and Friday, a ride as the activity for days off, a usual load of 1,250 and the same mornings each time. The weeks are in [`vectors/weeks.json`](../vectors/README.md#weeksjson).

| | Mon | Tue | Wed | Thu | Fri | Sat | Sun | Load |
| --- | --- | --- | --- | --- | --- | --- | --- | --- |
| **Score** | 72 | 66 | 31 | 58 | 70 | 64 | 44 | |
| **Relaxed** | Rest | Quality | Rest | Lift | Rest | Long | Light lift | 993 |
| **Normal** | Rest | Quality | Easy run | Lift | Rest | Long | Lift | 1,215 |
| **Aggressive** | Quality | Easy run | Rest | Lift, and an easy ride | Easy ride | Long | Lift | 1,455 |
| **Aggressive,** likes rides, lifts only what's needed | Quality | Easy run | Rest | Short lift, and an easy ride | Easy ride | Long | Short lift | 1,215 |

- **Relaxed:** four training days, so the easy run goes. Wednesday's 31 makes it a day of rest, and Sunday's 44 makes the lift light.
- **Normal:** as today. Wednesday's 31 brings the easy run forward and the lift moves to Thursday. Sunday's 44 is one sign alone, so the lift stays.
- **Aggressive:** 72 opens Monday for the quality run. Wednesday's 31 makes it the week's day of rest, and the lift moves to Thursday. Friday has nothing left to take, because Sunday's lift would be too soon there, so it is a day off with an easy ride as the option.
- **With "Only what's needed" for lifts:** 12 hard sets a week instead of 28. The week isn't at its limit of 1,500, so longer rides would fit too.
- **An offer is only that.** Noor takes the rides on Thursday and Friday and skips Wednesday's walk.

The loads are effort × minutes: quality 7 × 45, long 4 × 90, easy run 3 × 40, easy ride 3 × 40. Lifts count 3 minutes a set: 14 sets at effort 5, a light one 9 at 4, a short one 6 at 5.

## Lifting

Lifts are planned, run and logged in the app. The user builds their own workouts; no program is built in. Where nothing below says otherwise, behavior follows StrongLifts, which is the baseline for features and speed.

Most mixes have **2 lifts a week of about 30–40 minutes**. When the week follows [the past](#the-usual-week-from-the-past), 2 stay in it, also after weeks without a lift (`lift_floor_per_week`). Only the user takes them out. In a crowded week the first lift is the last thing [to go](#laying-out-the-week), and the second one goes late. After [two weeks without a lift](#two-weeks-without-a-lift) the first one also comes before a hard run when a day was missed. With no lifts in the mix the app plans none. Settings says then that two short ones a week are worth it for anyone. Strength holds for months on one session a week if the weights stay heavy, so the app cuts **sets before weight**. The target is 4 hard sets per muscle group a week. If someone doesn't enjoy lifting, that is the whole ask, and the app never pushes for more.

### Which workout today

The user has an ordered list of workouts (say A and B). **The next workout is the one done longest ago**; ties go to list order. For two workouts that is plain alternation.

| Case | What happens |
| --- | --- |
| Lift day missed | Nothing moves. The same workout is still next |
| Half or more of the planned work sets done | Counts as done. The order moves on; undone exercises are skips |
| Less than half done | Doesn't count as done. The same workout is next, and can be resumed the same day |
| User picks another workout | Allowed. The one passed over is now the oldest, so it comes next |

The engine departs from the order only when:

1. **Pain:** open issues would skip more than half of the next workout's sets, and another workout loses a smaller share of its sets.
2. **Key run tomorrow:** the next workout has leg exercises and another has none, or half as many leg sets. (The week layout avoids this day if it can.)
3. **Same muscles within 48 hours,** for example after an unplanned lift, and another workout has none of those sets, or at most half as many.

It says why, and the passed-over workout comes next. Reasons 2 and 3 can't pass over the same workout twice in a row. If every workout has heavy leg work and a key run is tomorrow, the order stands and the leg exercises go light.

### Next weight

Each exercise in a workout has: sets, a rep target (fixed, like 5, or a range, like 8–12), a **step** (smallest useful increase), how many successes before a step (default 1), rest times, and an equipment type.

A **track** holds the current weight, misses in a row and last session. How each exercise ended is judged against *today's* plan, after any trimming by the app:

| Result | Meaning | Next time |
| --- | --- | --- |
| **Success** | Every planned work set reached its reps | Fixed reps: weight + step. Range: same weight and one more rep per set, until every set hits the top of the range; then weight + step and back to the bottom of the range |
| **Missed** | A set was tried and fell short of the target (or the bottom of the range) | Same weight. Misses + 1 |
| **3 misses in a row** | `miss_limit` | 10% lighter, then build again. Misses back to 0 |
| **Fewer sets** | Every set done was good, but fewer than planned | Same weight. Not a miss; the miss count doesn't change |
| **Heavy, then lighter** | Equal sets were planned. Whatever had the planned weight or more was made, and other sets were lighter | Same weight. Not a miss, also if a lighter set fell short; the miss count doesn't change |
| **Skipped** | No sets done | Nothing changes: weight, count, and "last time" still show the last session actually done |
| **Light day** or stopped for pain | The app or pain held it back | Nothing changes |

Sets left unlogged at the finish count as not done, so the exercise is a skip or "fewer sets", never a miss. A success sets misses to 0. Skips and "fewer sets" neither add to nor reset the count.

Details:

- **Big steps.** If the next available weight is more than 10% heavier (common with dumbbells), first do 2 reps over the target on every set.
- **Effort is optional.** If the user rates the last set 9.5 or 10, a success repeats the weight once before going up. Nothing else depends on it, because people misjudge reps left by about one.
- **During the workout:** rest is longer after a miss. After two missed sets on the same exercise the app offers 10% less for the rest.
- **Fewer sets three times in a row:** "Make 2 sets the plan?" **Skipped three times in a row:** "Swap or remove it?"
- **Heavier than suggested and missed:** it counts as a miss, and the planned weight comes back.
- **Stuck:** a second 10% cut at about the same weight within 8 weeks brings one suggestion: a smaller step, two successes per step, a rep range, or top and back-off sets. For a range, "stuck" is 4 sessions with no more total reps.
- **No scheduled deload weeks.** In a trial, a planned week off didn't help size and cost some strength.
- **User's own weight.** Any weight can be changed. The next suggestion builds on what was actually lifted. If the user went *lighter* than suggested and made it, the next suggestion returns to the planned weight; after two lighter sessions in a row it continues from the lighter one. That is about going lighter in *every* set.
- **One heavy set, then lighter ones,** in a plan of equal sets, in any order. The lighter sets never lower the plan, and such a session ends a row of lighter ones. The weight doesn't go up either: a step comes when *every* planned set reached its reps, and one heavy set doesn't show that the others would have. Going up would also reward dropping the weight. Someone who wants the heavy set alone to move the weight plans [a top set and lighter ones](#top-set-and-back-off-sets), and the app says so. An easy rating counts for the lighter set that it was given for, so it doesn't double the next step. A long gap cuts from the planned weight, which was lifted. A sore spot allows no more than *every* set of that session had. If a heavy set fell short, the session is a miss as always.

**Same exercise in A and B** (`track_scope`): `auto` by default. If both use the same style and rep target they **share** one track, so a success in A raises B. If the style or reps differ (heavy 5s in A, 10s in B), each keeps its own. The user can force `shared` or `per_workout`. "Last time" always shows the last session of that track. With separate tracks a second line shows the other: "In B, 3 days ago: 3 × 10 at 40 kg."

**After a gap** in that exercise (days since its track was last trained):

| Gap | Weight |
| --- | --- |
| Up to 20 days | No change |
| 21–34 days | 10% lighter |
| 35–55 days | 15% lighter |
| 56 days or more | 25% lighter, and the first two sessions count as "first time" |

The cut starts from the weight last lifted, not from an increase that was never tried. Until the old weight is reached, a success adds two steps, but never past it. A light day in between counts as training: the cut stays, and the gap starts again. StrongLifts suggests a cut after about a week off. We wait longer because, with two workouts and one or two lifts a week, each exercise normally comes round only every 7–14 days. After an [import](architecture.md#importing-stronglifts-history) the gap counts from the day that the user confirmed or typed the weight, because they knew how long ago the last session was. Lifts are still [light at first](#starting-something-new) if there were few in the last 28 days.

**First time on an exercise:** no guess from other lifts. The app says: "Start light and add weight each set until it feels like 7 out of 10. That's your starting weight." If either of the first two sessions was rated 6 or less, the next step is doubled.

### Top set and back-off sets

One heavy top set, then lighter sets of the same exercise. In the app they are "lighter sets", never "back-off sets".

- **Back-off weight** = the top set's weight × (1 − `backoff_drop`), default 10%, rounded to the nearest loadable weight, ties down, and always below the top set.
- It follows the **actual** top set. Before the top set the screen shows the figure from the plan; it updates the moment the top set is logged. Back-off sets already done, or changed by hand, stay as they are. `backoff_from: planned` turns that off. No top set logged: use the plan.
- If the top set missed by 2 or more reps, the drop is 15% that day. After 3 good reps out of 5, sets of 8 at 90% are likely to fail.
- **Judged apart.** Only the **top set** moves the weight: success, miss, 3-miss cut and gap rules all apply to it. Back-off sets have no weight of their own.
- **Back-off misses** never hold back the top set. Two sessions in a row with back-off misses → the drop grows by 5 points, up to 20%. After 3 clean sessions the app offers to go back.
- **Fewer back-off sets** changes nothing.
- When the top set goes up a little, the back-off weight may stay the same because of rounding. The app says so.
- **Going over to it** keeps the number of sets and the weight: 4 equal sets become a top set and 3 lighter ones. The reps to begin with depend on the exercise, and the drop is the usual 10%:

| Exercise | Reps of the lighter sets |
| --- | --- |
| Lifted fast: cleans, snatches, jerks and the push press, by name | Those of the top set, 3 at most. [Tired reps get untidy](#evidence), so they add sets and not longer ones |
| Any other | 3 more than the top set, up to 8. The same as the top set from 8 on, and for a hold |

These are only a start: the user changes them on the workout page, and the app never changes a plan that is there. Example: power clean, 4 × 3 at 115 lb → 115 lb × 3, then 3 × 3 at 105 lb.

**Ramp sets** (each set heavier than the last) are judged by the last set only.

### Bodyweight, added weight and assistance

One signed number: added weight is positive, assistance is negative, plain bodyweight is 0.

- Default is a rep range (5–8 for pull-ups and dips). **Reps first, then load:** when every set hits the top, add one step (1.25 kg or 2.5 lb) and start again at the bottom of the range. For an assisted exercise the same step means *less* assistance.
- 3 misses in a row: two steps back, not 10%. The other cuts (gaps, light days, sore areas, back-off sets) work the same way: one step for every 5%.
- No warm-up sets, and the rule for big steps doesn't apply.
- Timed holds work the same way, with seconds as reps and 5 seconds as one rep.

### Loadable weights and units

- **Barbell:** bar + 2 × a set of plates the user owns. Plates are set per gym. A step up gives the lightest loadable weight at or above weight + step; everything else but a warm-up rounds to nearest, ties down.
- **Which plates go on:** the fewest that make the weight, heaviest first. For 25 kg a side from one 20, two 12.5 and two 2.5, that is 12.5 + 12.5 and not 20 + 2.5 + 2.5. Of two ways with as many plates, the one with more bumpers, then iron, then small ones; the user can change that order. After that, the one with the heavier plates. Colors never change which weights can be loaded or what comes next.
- **Dumbbells:** weight per hand, from the user's list. **Machines:** pin steps.
- **A cut is always lighter.** If 10% less rounds back to the same weight, take the next one down, if there is one. In another gym, a suggestion is never more than 10% above the planned weight when something lighter can be loaded.
- Weights are stored exactly as entered, with their unit. Changing unit rounds the *next* suggestion and leaves history alone. 1 lb = 0.45359237 kg.
- One-sided exercises count a set when both sides are done; the weaker side decides success.

**Warm-ups** are worked out, never counted, and can be turned off: empty bar × 5, then 40% × 5, 60% × 3 and 80% × 2 of the first work set. Skip a step less than 10% of the work weight above the one before. Dumbbells and machines: 50% × 5 and 75% × 3. If an earlier exercise already worked those muscles, only the last step.

**Rest:** 3 minutes after a good set, 5 after a miss (StrongLifts' defaults), 2 for smaller exercises, none between warm-ups. A barbell lift for the hips and thighs, such as a squat, a deadlift or a clean, has 3 wherever it stands in the workout, because it is heavy or fast. All can be changed per exercise.

### Warm-ups with a barbell

Quick to load, not exact. Work sets, back-off sets and typed weights stay exact, and so does a warm-up that the user changes by hand.

- Each step is rounded **up** to a weight with at most two plates a side, or as many as it takes if two can't reach it. No plate under 2.5 lb or 1.25 kg, and only pairs that the gym has.
- Up by an eighth of the work weight at most. The steps are a fifth apart, so a step stays below where the next one starts.
- Never more than 90% of the first work set, the empty bar too. Closer than that, a warm-up tires like a work set. (Judgment, like the eighth.)
- A step with no such weight is left out. Two are never the same.
- Of all the ways that leave out the fewest steps, take the one with the fewest plates to put on and take off, also on the way to the work set, and then the lightest.

| Work set, lb | Exact | Quick to load, plates a side |
| --- | --- | --- |
| 95 | 45, 57, 76 | 45, **65** (10), **85** (10 + 10) |
| 135 | 45, 54, 81, 108 | 45, **65** (10), **95** (25), **115** (35) |
| 315 | 45, 126, 189, 252 | 45, **135** (45), **225** (45 + 45), **275** (45 + 45 + 25) |

### Time budget

The user can set minutes per workout, and change it for today. Estimated time is the sum of:

| Part | Seconds |
| --- | --- |
| Warm-up sets | 40 each |
| Work sets (top, back-off, ramp, straight) | 45 each |
| Rests | One before every work set, at that set's planned rest. Exception: none before the first set of an exercise that has no warm-ups |
| Changes of exercise | 120 each, one fewer than the number of exercises |

No rest is counted between warm-ups, or after an exercise's last set (the change covers it). Rests are the ones for a good set, not a miss. After 3 sessions the user's own averages replace these numbers. Compare in seconds; show whole minutes.

The first two exercises are "main" and the rest "smaller", unless the user says otherwise. Without a time limit nothing is trimmed. A limit is the workout's own, the minutes that the user has today, or what the rules leave. Then trim in this order and stop as soon as it fits. Step 1 is one cut; in the other steps each exercise or set is its own cut. [L9](#lifting-1) works one through.

1. Rests: smaller exercises to 90 s, back-off sets to 2 minutes.
2. Anything the user marked optional, last one first.
3. Smaller exercises to 2 sets, last one first.
4. Drop smaller exercises, last one first, but keep one leg, one push and one pull.
5. Back-off sets, one at a time.
6. Main straight sets down to 2, last one first.

The trimmed workout is shown before it starts, and any cut can be undone.

**Never trimmed:** main warm-ups, top sets, and the rest before a top set. If it still doesn't fit: "This needs about 30 minutes." The user goes over, or stops early and the rest are skips. An alternative the user can turn on is pairing two smaller exercises that work opposite muscles, which saves time with similar results.

A trimmed plan is today's plan, so finishing it is a full success. A cut accepted *during* the workout counts as "fewer sets" instead, never a miss. The app notes any muscle group under 4 sets for the week and doesn't block anything.

### Light lift

Used on 2–3 caution points, in race week, or for leg exercises only when a key run is tomorrow:

- weights 10% lighter; with a top set and back-off sets, every set is at the back-off weight, for the lower of the two rep targets;
- a third of each exercise's sets removed (rounded up, at least 1 left);
- effort 6 at most. No weight goes up and nothing counts as a miss.

In very big running weeks the user can switch to **maintain**: same weights, fewer sets, no increases.

### Lifting load

**Running and lifting are shown side by side, never as one training number.** A hard set and a kilometer don't tax the same thing.

| Measure | Use |
| --- | --- |
| Hard sets per muscle group per week | Checks the minimum. 1 for the main muscles, 0.5 for helpers. Back-off sets count in full, warm-ups don't |
| `heavy_legs` | Spacing against key runs |
| `session_load` (effort × minutes, for a lift 3 a set) | A rough strain for the day. The weekly chart stacks runs and lifts in separate colors, labeled "rough strain". A week far above the usual one is [one caution point](#what-the-app-does-with-acwr) |

ACWR and `run_cap` use running only.

**The load of a lift comes from its sets, not from the clock.** Someone who lifts at home may do other things in between, so two hours can hold 13 sets. The minutes in `session_load` are `minutes_per_set` (3) × work sets, with the effort as now. Warm-ups and breaks add nothing. Sets that the user added count.

- **Without known sets,** as in a lift from another app, it counts for the user's usual number: the middle one of their lifts with known sets in the last 90 days, and of two the lower. Without any such lift it is `unknown_lift_sets` (15). Either way it is never more than `lift_max_min` (60) minutes' worth. Unknown is still not zero, and a lift known only by its start counts the same.
- **How long it took** is shown on the lift's own page, and one thing looks at it: a strength workout from another app has to last 20 minutes to be a lift at all. 20 minutes and 4 hours give the same load.
- **A rating** scales it as for any workout, whoever gave it: the user, or Apple.
- **A planned lift** counts the same way, or for the minutes that the day has for it if that is less.

That holds for the usual week too, also for lifts from a file. (Judgment.)

#### Load per muscle group

Planned, [step 57](plan.md#57-load-per-muscle-group). Worked out by itself from the logged sets. Nothing is typed twice, and no picture is imported. All numbers here are judgment.

- **What a set counts:** 1 for its main muscles and 0.5 for its helpers, as for hard sets, times how hard it was: 1 with 0 to 3 reps left, 0.75 with 4 or 5, 0.5 with more. Warm-ups count nothing.
- **How hard it was** comes from the user's rating. Without one it is worked out from the weight and the reps, against the estimated max from the best set of the last 6 weeks. If that isn't known, or for an exercise with the body, it counts in full.
- **The usual load** of a muscle is its average week over the last 6 weeks. Imported history counts, so someone who brings in a file has a level on the first day. With less than 3 weeks there is a number and no comparison.
- **Shown** for each muscle: the last 7 days against the usual, and "fresh" or "still tired". Hard and long runs show beside the legs, as runs, because a kilometer isn't a set.
- **Still tired:** until the second morning after a lift that gave the muscle at least 4. Until the third morning if that one lift gave it more than half of its usual week and at least 6. "My legs are sore" keeps them tired for that day, and "My legs are fine" is noted but doesn't shorten it.
- **What it changes:** with tired legs there is no quality or long run, which widens R9 from one day to two or three. The run moves as with [caution points](#caution-points). A lift for a tired muscle is passed over for another workout, or is light. An easy run, a ride and a walk stay. It never makes a day harder, and "fresh" is no reason to add anything.
- **An old lift without known sets** stays with the careful rule for `heavy_legs`.
- The user can still [choose otherwise](#override), with the reason in one line.

**Rest between sets, planned with it:** the time from one logged set to the next is kept with the later set. It helps to read a set fairly: the same weight after 1 minute says more than after 20. It is shown beside the set, and two sets are compared only when both rests are known. It never changes a next weight, a load or a pick. A rest that includes a pause, another exercise or a second part of the day is only "long". A file from another app has none, so those stay unknown.

**A strength workout from another app** (duration and heart rate only) counts as one lift if it lasted at least 20 minutes. Its length counts for nothing more: the [load](#lifting-load) is that of the user's usual number of sets, with 5 as the default effort. Heart rate is a poor guide to lifting effort, so it isn't used. The app asks one question: "Did you train legs?" No answer means yes, for spacing. It never asks when the sets are known, from our own log or a file, also when the file comes in later or Health has the same lift as a second record. It adds no sets, moves no weights and doesn't touch the A/B order.

### Progress measures

| Measure | Definition | Back-off sets | Added-weight bodyweight sets |
| --- | --- | --- | --- |
| **Top weight** | Heaviest work set that met its rep target that day | Not counted | The added weight |
| **Estimated 1-rep max** | Weight × (1 + reps ÷ 30); for 1 rep, the weight itself. Best set of the day. Shown up to 12 reps; over 10 is marked rough and can't be the best estimate | Counted | Body weight + added; needs a body weight from the last 60 days, else hidden |
| **Volume** | Sum of weight × reps over work sets. Two dumbbells count twice | Counted | (Body weight + added) × reps; without a body weight, show reps only |
| **Reps at a weight** | Most reps ever at that weight | Counted | At that added weight |
| **Hard sets per week** | Per muscle group, as above | Counted | Counted |

Volume is only compared within one exercise. Light days show as hollow points and are left out of trends. The best estimate is shown as an estimate, never as a record: [records](records.md#lifts) are what was really lifted. Skips leave no point. The estimate is a floor when the user stopped with reps to spare, and the chart says so.

## Missing data and the first weeks

**Unknown is never zero.** The output lists what was missing and lowers its confidence.

| Missing | What the app does |
| --- | --- |
| Last night's data, before about 10 AM | "Waiting for last night". Shows the plan, updates once |
| Last night's data, all day | No score. Uses the trend if known. Asks "How do you feel?" and offers a quality run only on "fine" |
| HRV or heart rate only | Partial score |
| Both heart measures | Partial score from [sleep](#recovery-score). Asks "How do you feel?" and offers a quality run only on "fine" |
| Hours asleep | The score from the heart measures. Unknown sleep is neither short nor fine |
| Part of the night, because the watch stopped recording | Score from the readings there are, without the sleep part |
| Hours asleep on one of the 3 nights before | The sleep part uses the others |
| Pain check-in on an open issue | Asks first. No answer: easy running only |
| Runs older than the last sync | "Last synced yesterday 6 PM. Did you train since?" |
| Unlogged lift | "Did you lift?" on the next opening. Unknown counts as heavy legs for spacing |
| Effort rating | Default, marked as an estimate |

### What opens when

What needs the past opens in steps, and only once all 90 days that the rules look at are read. The newest month alone can allow more than all three do: a break, a race or a big week may be just before it. Until then nothing counts as known, so there is no pick, and recording has the limits of someone whose past nobody knows. A good import opens all of them at once, because imported days and nights count like any others. The numbers are in [Config](#config), and `PastSteps` works them out from a few facts.

| Step | Needs | Until then |
| --- | --- | --- |
| Recording runs and lifts, timers, sore spots and stops, charts and records of what is here | Nothing | |
| Recovery score | 14 nights in the last 60 days. It says "early" until 28 | Hours asleep and feel do the job |
| Today's pick, the week and the way to a race | 28 days of training that is known, or the user says that there is nothing older. And a mix, from the past or from the user | |
| Training load, for someone who runs | 28 days, and a usual week of 8 km. Nothing the user says stands in for them | Hidden |
| The usual range, settled | 60 days since the first night | Comes from fewer nights |
| Longer trends | 90 days | |
| The weight of an exercise | One past session of that exercise, or a weight that the user entered | They choose it |

- **Known days** count from the first day that was read, but not from before the first workout that anyone recorded. If Health has nothing before last week, that can mean no training, no access or no watch, and only the user knows which. The rules count from the same day, so days that nobody knows are never a break and never a week of 0 km. "You're coming back from 85 days without a run", about days before the first workout, needs the user's word, however many days are known by then.
- **A week with runs, rides or walks** needs days that Health or our own recorder knows. Lifts from a file, or logged here, say nothing about those, so they are the past only of a week that has nothing but lifts. If only they go back far enough, the app asks what the user wants in their week, because only they know whether it holds anything else. They count without Health too: if it can't be read, a week of only lifts still gets its pick, and what Health would say about runs stays unknown.
- **"There is nothing older"** is an answer of the user, never a guess of the app. It opens the pick, which then [starts small](#starting-something-new). It never opens the score or the load. The days before the first workout then count as days without training, back to the first one that Health was read for. Someone who then says how far they ran this month did run, only nobody recorded it, so for them those days stay unknown.
- **A sore spot** gets no more room from either than with those days unknown, with one exception: the most for a week with a bone edge or a healing bone. After "there is nothing older" there may be no usual week, and then it is three short runs, where a share of the few known weeks can be less.
- **A spot that they had before,** steady for two weeks, is held at what they ran, also when the week before last began before the first known day. Then what is known of that week counts. It is at least what they ran, so the hold is at most too low.
- **Adding a run, a ride, a walk or a race** to a week of only lifts can close the pick. The app says so before the change is saved, with how long it takes.
- **There is no upgrade step** for someone who had a pick with fewer than 28 days before these steps came: nobody had set the app up by then.
- **The next step** is always the nearest one, with how far away it is: "9 more nights until your recovery score".
- Import the last 90 days of runs, rides, lifts, walks and sleep first, so most people skip the wait. Everything older follows, for charts and records. Lifts can also come from a [StrongLifts file](architecture.md#importing-stronglifts-history).
- If the week has a run, ask once for the longest run of the past month until there are 30 days, and use it for `run_cap`. Until it's answered the cap comes from the runs that are here, and without one it is `run_cap_floor_km`. Without a run in the week nothing is asked, and nothing counts as missing.
- Lifts in the mix but none logged: the user picks or builds a workout. The starter offers a leg press or squat, a push and a pull, 2 sets of 6–12.

**Without a pick**, before its step is open:

- A lock hides advice, never a limit. An emergency, being ill, a `stop`, a new sore spot and limits from a visit show and hold as always, and check-ins work on both devices.
- **Firm: nothing starts.** An emergency, being ill, a `stop`, a running area in `worse`, a new sore spot that isn't described, the days without a run that a sore spot, a visit, a bone, a break or a run-walk start asks for, and a lift on race day or in the 2 days before it. Being ill, `worse` and a lift on race day are firm only here. With a pick the user can [go past them](#override), after a longer look at why. The short run after two settled mornings comes with `watch`, as always.
- **Advice is said first, and then the user may.** That goes for a day of rest after 6 in a row (R6), when run down (R7) and after a race (R5). The sentence comes before the start: "You've trained 6 days in a row, so rest is the better choice today." Then "Start a run anyway" is there, but not as the main button. Recording works from the first day, so advice never takes it away.
- **What is offered is never looser than the same workout chosen by hand:** the distance, easy only, hills, walking breaks, and what a lift leaves out. On a day of rest that is an easy run and a light lift, and a lift after something else that day is light too.
- Two rules compare the day with a plan, and there is none: R3 (it is done) and R14 (the minutes of the day). Instead there is one run and one lift a day, and on the easy day after an emergency sign one of the two.
- The most to run today is shown, and with it what else holds: easy only when the rules allow no quality run, walking breaks, no hills. With nothing known the most is `run_cap_floor_km`, the smallest there is.
- **The first day back** is easy only and says so. After an emergency sign the most is also no more than the easy run would be, because a long easy run is still a long one.
- **A sore spot to mind** is named with its pain limit, also a `managed` one.
- **On race day** the race is offered by the rules for a race chosen by hand. If it wouldn't be the pick, because the user is ill, on the first day back or has a spot in `worse`, that is said first, as advice.
- When a run or a lift isn't possible, the reason is the first firm rule that rules it out. After one, that one is the reason, unless being ill or a sore spot is.

### The usual week, from the past

`History.usualWeek` guesses how many runs, long runs, lifts, rides and walks the user's weeks hold, on which weekdays, and how long each is. The app plans with it, so that nobody has to fill in a form or promise anything. It is made anew for each week, so it follows what they really do, and it never replaces a part that they set themselves ([how](architecture.md#the-guessed-week)).

- **A week** is Monday to Sunday, up to the last Sunday. So what is done in a week changes nothing before the next one, unless older workouts come in late. Before there is any week to plan with, it is 7 days in a row that end yesterday, so that nobody waits for a Monday. The last 8 are looked at, as far back as every day is known. One with nothing in it, such as a holiday, is left out.
- **Not enough to say:** fewer than 4 weeks with something in them, nothing at all in the last 2, or no kind that most weeks have. This is an answer of its own, never a week of zeros.
- **How many:** the middle one of the weeks, and of two the lower. A long run is one at least 1.2 times as long as the user's usual run, at most one a week.
- **More than the app plans by itself:** it starts with 5 days a week and one workout a day. If the middle one of the weeks has more days, or days with two workouts, Settings says so, and only the user turns it on, with one day off at least. How many workouts there are can grow with what they do, but they share those 5 days until then.
- **A weekday** is named if the kind is on it in at least half of the weeks. The plan prefers it for that kind, but only between weeks that are as good in every other way: no limit, no day off, no level and no wish of the user gives way to it.
- **Days off:** the weekdays with a run, a lift, a ride or a walk rated 7 or more in at most one of these weeks, if there are one or two of them. Nothing is planned there, and the user can open them in Settings. They close only while as many days stay open as the week may have, and the long run keeps one. With a third such weekday no more are closed, and one that was closed stays so while it is still unused. On Aggressive they are usual rest days, because there the recovery score opens those.
- **Two lifts:** whoever lifts at all has 2 in the guessed week, also if the last weeks had 1, as long as no run or ride has to go for the second. If the week had 2 or more, a new guess never has fewer than 2, and if it had 1, that one stays. More than 2 follow what they do, up and down. Otherwise a few weeks without a lift would take lifting out of the plan, and nothing would bring it back. The first guess has nothing to keep, and what the user sets can be lower. If the week then holds more than its days, something is left out, [the least protected first](#laying-out-the-week).
- **Short walks take no day:** for someone who also runs or rides, walks aren't in the guessed week, unless one is usually over 90 minutes (`long_walk_min`). A daily walk is a habit that fits on any day, also on one with a workout, and a week full of them would hide which days are free. Someone without a run or a ride keeps their walks. In Settings anyone can add them.
- **When something was in the way,** how many of each kind, the days off and the day of the long run stay exactly as they were. That is so while any of these is in the 8 weeks: a sore spot, being ill or a warning sign, the level Relaxed, or rides instead of runs. What someone couldn't do, or held back from, says nothing about what they usually do. The very first guess has nothing to keep, so it takes what is there.
- **One kind in place of another:** if the kinds add up to fewer workouts than the middle one of the weeks had in all, how many of each kind stays as it was, until the weeks agree.
- **A yes to an old question doesn't count.** The app once asked "Keep that?" about the week, and a yes made that part the user's own for good. Such a part follows them again, once, and only when their past shows a usual week. What they changed by hand stays, and so do the level, what they like, the most days a week, two workouts a day, units, the heart rate limit, whether lifts train legs, and rides instead of runs. A day that they keep free, and not as a usual rest day, is never opened by this, and a day with less time than the app gives by itself keeps its time.
- **What it can't know, it doesn't say:** the time on the days, and whether a fast run was meant to be one.

## Override

**The pick is a suggestion.** One tap does something else, and the app never asks why. If a rule is against it, it says so in one plain line, once, and the user decides.

- **Easier**, **swap** (up to 2 alternatives), **something else**, **their own**, or **not today**. On a quality day, something else includes [other kinds of hard sessions](running.md#another-kind-today) (step 46).
- **Their own** is there on a day of rest too, and after today's workout is done. Without runs in the week or in the last 28 days there is no run in it:
  - **a run without a plan,** as far as they like, unless no run is better today;
  - **one of up to 3 runs of the last 14 days again,** each length once, no race or quality run. A run that nobody named, such as one from another app, is the kind that it looks like;
  - **a lift in full,** when the list has none or only a light one;
  - **the quality run in full,** when something that only advises against it (R1, R3, R5 to R9) leaves the list with a light one, and quality is [due](#starting-something-new).
- **Today's limits are advice for a run or a lift of their own.** Pain rules, the distance cap, spacing, caution points, being ill, a break, the limits from a visit: the line says the first one that is against it, those of the body first. A lift or a quality run in full always has a line, also "You've already trained today." or "There's no lift in today's plan." A second hard run on one day has the first of these too, unless the body has something against it. The app's own picks keep every limit.
- **On a run without a plan the most km for today is said once on the way.** It holds on every day, also when no run is better: then the run shows that distance and nothing about going as far as they like, and the line says "Your shin is getting worse. It's better not to run today." Where R4 leaves a short run, that is the most: "Keep it short, and stop if it hurts."
- **One more run on the same day gets what is left.** Every limit on how far (R1, R4, R10, R11 and R12: the short first run after being sick, the cap, a visit's longest run, a joint's share of the week, the short first run after `worse`, the week of a break or a bone) is what it was this morning, less all that was run today. So a run never lifts or restarts a limit for the next one that day, not walking breaks and hills either. That goes for a run of their own and for one that the app writes. After a run without a distance nobody knows what is left, so the app writes no other. A race isn't shortened by its warm-up, except by a visit's [longest run](#after-seeing-someone): what someone qualified said wins. That the day is done is no reason against one more, but every other line still shows. (Judgment.)
- **What the app puts into its own runs is said for theirs:** "Your shin is still settling. Take walking breaks and skip hills." The same goes for a run that should be shorter than usual, and for "no speed" from a visit, on a run without a plan.
- **Three things hold for their own too:** no training after [an emergency sign](#check-in) or with a possible blood clot, and the easy day after it as the app gives it (R0), only easy ones [while a doctor allows nothing more](#only-easy), no run and no exercise that loads the area with a spot in `stop` (R2), and no run before a new sore spot is described, because it could be one to stop for. A sore spot also still says what a lift leaves out. (Judgment.)
- Harder than suggested is allowed too, with the reason shown once. That covers rest days, spacing, caution points, being ill, the days after a race and an old `derived` (R1, R3, R5 to R9).
- **What protects a sore spot or limits distance holds for a workout that the app writes, also when it is chosen by hand:** R0 and R2 allow no run at all. The easy day after an emergency sign stays easy, also for someone who is ill by then, and has one workout. The first run [after being sick](#after-being-sick) for 3 days or more is a short one. R4 leaves one short easy run a day, and none on a bone, in the first 5 days after a strain, when walking hurts, after limping on a run, before a new sore spot is described, or when a doctor's runs for the week are used up. R10, R11, R12 and R14 keep their kinds, distances and minutes, and a bone its one quality run in 7 days. The quality run in full keeps all of these but the minutes. A lift on a day without one is light, next to the full one under their own. (Judgment.)
- **What is missing has a line.** If one of these takes a kind of run out of the list, Change today says which and why, once: "No quality runs today. Your knee isn't ready for hard running yet." On race day that goes for the race too, until it is done: "No race today. You were told not to run fast on your knee yet." With a new sore spot it also offers to describe it.
- A race is offered until it is done. One chosen by hand is stopped only by R0 with the easy day after it, R2, a new sore spot that isn't described yet, a healing bone and [limits from a visit](#after-seeing-someone). The rest is advice.
- **During a run** the most km for today is said once and never stops the recording. One more repeat is offered only if the run still fits under it ([details](running.md#following-the-steps)).
- What the user did replaces the plan, and the week is laid out again. It counts in full for load, spacing and the distance cap, whoever thought of it. A run without a plan has no kind, so it counts as hard until it is rated. One more after today's workout says nothing about what the day was for.
- **Days taken from [a suggestion of Claude's](planning.md#what-is-used)** are choices too, made ahead. They hold the week like "Keep my days", and never go past what the app would write itself: every limit here counts, and the strictest wins.
- Three overrides the same way in 14 days: suggest a setting ("You've made 3 long runs shorter. Move the long run to Sunday?" or "You've swapped 3 runs for rides. Change your week?"). Never change it silently.

## Output

| Field | Content |
| --- | --- |
| `date`, `engine_version`, `config_version`, `inputs_hash` | To repeat an answer of the last 30 days, while [its inputs are kept](architecture.md#where-each-result-lives) |
| `pick` | Kind, title, steps, minutes. Run: km, the most km for today, heart rate ceiling, effort, and for each step its [role and target](running.md#kinds-of-runs). Lift: below |
| `second` | Optional second session, with the order and hours between |
| `optional` | Something easy on top that nobody owes: on a day off, and on [Aggressive](#how-much-to-train) after a lift |
| `reason` | One sentence |
| `facts` | Recovery with its three parts, what the week has done of its mix. With runs: 7-day km, usual week, longest in 30 days, cap |
| `rules_fired` | Rule IDs with the values that triggered them |
| `would_change` | Up to 2 lines: "If your knee is swollen tomorrow, no run" |
| `alternatives` | Up to 2, inside the same limits |
| `something_else`, `your_own`, `left_out` | The rest of [Change today](#override): what the app writes, what is the user's own, and the kinds that are missing, each with its line |
| `confidence`, `missing` | High, medium or low, and why |
| `made_room` | The hard run that [moved for a missed lift](#a-missed-day) or was left out for [the first one in two weeks](#two-weeks-without-a-lift), with its day and where it went |
| `missed_day` | After [a missed day](#a-missed-day): which one, the usual rest day after it, whether that is open, and with "Keep my days" the extra |
| `week` | Monday to Sunday: what was done, and the rest as laid out. A day without a workout is a day of rest, and nothing is missing then |
| `goal` | Verdict and weeks to go |

**A lift pick** has the workout name, estimated minutes, and for each exercise: warm-ups; sets with kind (top, back-off, work), weight, reps and rest; plates per side; last time's date and sets; why this weight ("+2.5 kg: all sets done last time"); and any swap, light or trim note.

### Lift days before the app logs lifts

In releases 1 and 2 the user lifts in another app. The engine doesn't know the exercises, so it can't choose a workout, swap, trim or set a weight. A lift pick then has only:

| Field | Content |
| --- | --- |
| `title` | "Lift" |
| `mode` | `normal`, or `light` when R8, R13 or an old `derived` asks for it, or there were fewer than 2 lifts in the last 28 days. Light in words: "About 10% lighter, a third fewer sets, nothing harder than 6 out of 10" |
| `legs` | `as usual`, or `light` when it's the week's only lift and a quality or long run is tomorrow (the W2 exception) |
| `most_sets` | 6 when lifts are [only what's needed](#what-you-like-and-what-is-only-needed), else nothing |
| `avoid` | Areas with an issue in `stop` or `worse`: "Skip anything that works your knee" |
| `go_easy` | Areas in `watch`: "Go lighter on your calf, and don't add weight" |
| `minutes` | The time the user has for lifting today. Not an estimate |

A `managed` area isn't listed; its pain limit shows in the check-in as usual. `reason`, `would_change` and the rest of the output don't change.

**Afterwards** the lift arrives as [a strength workout from another app](#lifting-load). "Did you train legs?" sets `heavy_legs`, unless the user said that lift days always train legs. While an issue is open, the evening check-in follows every lift, because the app can't tell whether it loaded the area.

## Config

Marks: **E** supported by a study cited below, **S** StrongLifts' default, **J** judgment. "E/J" means the idea has evidence but the exact number is ours.

**The settings behind the pain rules, the caution points, `run_step`, `run_cap`, breaks and races can only be made stricter than their default.** A saved config with a looser one is refused with an error. The one exception is `tendon_pain_max`, which can go up to the studied 5. Loosening another takes a change of the code. (Judgment.)

| Setting | Default | |
| --- | --- | --- |
| `run_step` | 10% (5% with a managed issue; up to 20% with `risk_accepted`) | E/J |
| `race_ratio_advise` | 2 for a half or longer, 3 for shorter | E/J |
| `derived_ok_days` / `derived_max_days` | 3 / 7 | J |
| `run_cap_floor_km` | 3 | J |
| `race_asks_above` / `race_asks_from_km` | 1.25 times the next longest / 4.5 km | J |
| `longest_run_asks_again_km`: above this the app asks once more whether the longest run is right | 45 | J |
| Smallest old week to take a share of | 1 km | J |
| First run after `worse` | 50% of the last fine one, at least 1.5 km | J |
| Growth back after a stop of 7 days or more | 20% a week. Bone edge and healing bone: 10% | J |
| `week_step` | 10%, or 1.5 km if more | J |
| `long_share_max` | 60% of the week | J |
| `easy_over_usual` | 1.15 times the median easy run of 30 days | J |
| `cutback_every`, size | 4 weeks; 75% week, 70% long | J |
| `acwr_high` | 1.5, one caution point, for running and for all training | J |
| `load_min_usual` | 300, about an hour a week at effort 5 | J |
| `easy_hr_ceiling` | 70% of heart rate reserve | J |
| `mix` | [The usual week](#the-usual-week-from-the-past), or what the user says. The Running mix in the examples | J |
| `run_min` / `no_long_max_min` | 15 / 60 minutes | J |
| Pace until the user has one | 8 minutes a km | J |
| `ride_min` / `walk_min` | What the past shows, or 45 / 30 minutes. Changed in Settings | J |
| Ride start and step | 20 and 5 minutes | J |
| Run-walk start: weeks, `start_runs_per_week` | Table above, 3 | J |
| Quality due | 4 of the last 6 weeks with 2 or more runs | J |
| Lifts are light until | 2 in the last 28 days | J |
| `rides_for_runs` | Off | J |
| `free_days`, sessions a day | Every day, 1 | J |
| `rest_days`, `days_can_move` | None, yes | J |
| `long_run_days` (preferred) | Saturday, Sunday | J |
| `max_train_days` / `max_days_in_row` | 5 / 6 | J; one rest day a week E. Settings has up to 6 |
| `level` | Normal. What each one does is in [its table](#how-much-to-train) | J |
| `liked`, `only_needed` | None | J |
| Work sets of a lift that is only needed | 6 | E/J |
| `rest_activity`, `rest_ride_max_min` | none, 60 | J |
| `long_walk_min`: a longer walk is training, however easy | 90 | J |
| `counts_from_min`: a ride, walk or run that nobody planned is one of the week's, and another workout is training | 15 | J |
| Recovery weights, center, z limits | 0.6 / 0.4, 0.52, −3 to +1.5 | J |
| `sleep_weight`, weights of the nights, z limits | 0.25; 2, 1, 1, 1; −3 to 0 | J |
| Smallest spread of sleep | 0.75 h | J |
| Called a short night | 30 minutes under usual | J |
| Recovery bands | 35, 55 | E/J |
| Baseline | 60 days, at least 14 nights | J |
| `hrv_trend_sd` | 0.5 below baseline, 7 nights | E |
| `sleep_short_h` | 6, only until the usual sleep is known | E |
| `min_night_h`, `short_night_ends_before` | 3 hours, or ended before 12 noon: [what counts as a night](learnings.md#sleep-nights) | J |
| `missed_sleep_h` | 2 hours more from another source | J |
| `caution_easy` / `caution_rest` | 2 / 4 | J |
| `key_move_days` | 2 | J |
| `fast_finish` | on: [a long run ends with a few quick parts](running.md#kinds-of-runs) | J |
| `tendon_pain_max` | 4 (studied: 5) | E/J |
| `muscle_pain_max`, `joint_pain_max` | 2 | J; joint E |
| `muscle_strain_days` | 5 | E/J |
| `bone_edge_pain_max` | 3 (trial: under 4) | E |
| Bone edge: first week, way back, rest between runs | 50%, 10% a week, 1 day | E/J; way back J |
| Bone edge: `quality_after_days` | 21 managed | J |
| `worse_days_to_stop` / `watch_days_to_stop` | 14 / 21 | J |
| `better_by` | 0.5, over the 7-day averages | J |
| `managed_suggest_days` | 42, never blocks | J |
| `settled_mornings` | 2 | J |
| `known_min_days`, `known_min_runs` | 14 days; 2 runs in each of the last 2 weeks | J |
| `known_hold_days`, `known_min_checkins` | 7, 3 | J |
| `review_quiet_days`, extra pain | 28, 2 points | J |
| `emergency_undo_min` | 10 | J |
| Race needs, taper sizes, days after a race | Tables above | E/J |
| `target_gain` | 0.3% a week, 5% at most | E/J |
| Runs a race adds | Table above | J |
| `lift_floor_per_week` | 2, for a week that follows the past, if 2 were in it. With 1 in it, 1. What the user sets can be lower | E/J |
| `min_sets_per_group` | 4 a week | E |
| `minutes_per_set`, `unknown_lift_sets`, `lift_max_min` | 3, 15, 60 | J |
| `lift_minutes` | 40. What the week is planned with. It never shortens a workout | J |
| `step` | 2.5 kg or 5 lb barbell; next dumbbell or pin; 1.25 kg or 2.5 lb added to bodyweight | S / J |
| `successes_per_step` | 1 | S |
| `miss_limit`, `deload` | 3, 10% | S |
| `big_step_pct`, extra reps | 10%, 2 | E/J |
| `backoff_drop` / after a top miss / max | 10% / 15% / 20% | S / J / J |
| `backoff_from` | actual | J |
| `track_scope` | auto | J |
| Lift gap bands | 21, 35, 56 days: 10, 15, 25% | J |
| Rest after a good set / a miss / smaller exercises | 180 / 300 / 120 s | S / S / J |
| `workout_done_share` | 50% of work sets | J |
| `light_cut` | 10% weight, a third of sets | J |
| Food and weight | In [food-and-weight.md](food-and-weight.md#settings) | |
| Records | In [records.md](records.md#settings) | |
| Recording runs, kinds of sessions and paces | In [running.md](running.md). All J | |

## Worked examples

All people, numbers and injuries are invented. Each is a test case. `swift run pick ../../vectors/days.json` in `packages/Core` prints the day examples 1 to 8 and 12 to 14.

Day examples use the [defaults](#config) and the Running mix (1 long, 1 quality and 1 easy run, 2 lifts) unless they say otherwise: at most 5 training days, long run on Saturday or Sunday, every day free, one session a day, and at least 2 runs and a lift in each of the last 6 weeks. Weeks start on Monday, and "so far" lists this week's finished days in order.

### Days

**1. Normal quality day.** Wen, target-time 10K. Tuesday; Saturday was the long run, Sunday a lift, Monday rest. HRV 47 against a baseline of 45 (sd of ln 0.16), sleeping heart rate 57 against 58 (sd 2.2), slept 7 h 20, as usual. ACWR 1.09. So far: rest. The week owes 1 quality, 1 long, 1 easy, 2 lifts.
→ z +0.27 and +0.45, score **81**. No caution. Pick: **quality**, 6 × 2 min. Week: quality, lift, easy, rest, long on Saturday, lift on Sunday (5 training days). Reason: "You're recovered, and this is your quality day."

**2. A low morning after a short night.** Priya, half marathon, just finish. Wednesday, quality planned. So far: lift, rest. HRV 30 against 35 (0.20), heart rate 63.5 against 62 (1.8), slept 5 h 25 against a usual 7 h (sd 1 h).
→ The heart measures alone give 39, and the short night takes it to **28**: very low (2), R8. Pick: **easy run**. Quality moves to Thursday, then lift, rest, long on Sunday. Reason: "Recovery is very low after a short night, so today is easy. Quality moves to tomorrow." After a normal night: 39, one point, and quality stays.

**3. Very low two mornings running.** Tomás, no goal. Thursday, quality planned. So far: lift, easy, rest. Yesterday 19, today 12 (HRV 49 against 70 (0.22), heart rate 52.5 against 49 (2.0)). Slept 6 h 40, as usual.
→ 2 + 2 = 4, R7. Pick: **rest or a walk**. Week: lift on Friday, rest, long on Sunday. Quality is dropped: with 5 training days it doesn't fit beside the 2nd lift, which counts for more without a goal. Would change it: "One normal night brings back easy running."

**4. A managed niggle keeps the long run.** Noor, half marathon. Kneecap tendon, `managed` for 3 weeks: 2–3 during runs, 1 by morning. Saturday, long run planned. So far: lift, easy, lift, easy, rest; no quality this week. Longest in 30 days 12 km. Score 63.
→ No caution points: a managed issue adds none. Cap 12 × 1.05 = 12.6. Pick: **long run, 12.5 km easy**, no hills. Reason: "Your knee has settled by each morning, so the long run stays, growing slowly." Would change it: "Over 4 out of 10 during the run, or sore tomorrow morning."

**5. Getting worse.** Luca, 10K target. Outer knee (joint), 4 during yesterday's run, 4 this morning, slightly swollen. Tuesday, quality planned. So far: easy run.
→ `worse`, R4. Pick: **lift**, with squats swapped for the first substitute that doesn't load the knee high, or skipped. In releases 1 and 2: lift, normal, avoid the knee. If it is back to 2 or less on the next two mornings and the swelling is gone: easy run at half the last comfortable distance.

**6. Stop and see someone.** Imani, 10K target in 8 weeks. Top of the foot, one sore spot on the bone, aches at night. Wednesday. So far: lift, easy run.
→ `stop`, R2, goal **on hold**. No run offered, no override. Pick: **rest**, because Monday's lift was too short ago for another one. The next one is on Thursday, **upper body**, seated. By hand it is possible today. In releases 1 and 2: lift, normal, avoid the foot. No runs for the rest of the week. Text: "This pattern can be a bone stress injury. Please see a doctor or physio before you run again."

**7. A high ratio alone doesn't block; the single-run cap does.** Kofi, no goal, wants 12 km. Sunday, long run planned. So far: easy, quality, lift, rest, lift, rest. Longest in 30 days 8.0 km, two weeks ago. Last six days 15 km, usual week 15 km. Score 80.
→ Cap 8.8, rounded down to **8.5 km**. ACWR about 1.6, one caution point, no effect. Reason: "8.5 km today: a little past your longest run this month."

**8. Crowded week.** Mei, half marathon target. **Settings: 2 easy runs, so 4 runs a week; free only Tuesday, Thursday (two sessions fine), Saturday and Sunday.** Tuesday; Sunday was the long run. So far: rest. Owes 1 quality, 1 long, 2 easy, 2 lifts.
→ Tuesday **quality**, Thursday **lift then easy run**, Saturday **long**, Sunday **lift**. One easy run dropped. With "just finish" instead, quality is dropped and both easy runs stay: easy, lift + easy, long, lift. With the default 3 runs nothing is dropped.

**9. Too little time.** Dana runs 14 km a week, longest 6 km, and wants to finish a half marathon in 8 weeks.
→ 6 build weeks (week/long): 15.5/6.6, 17.1/7.2, 18.8/7.9, cutback 14.1/5.5, 20.6/8.6, 22.7/9.4. Needs 25/15. **Too tight.** The race would be 2.2× the longest run. Offers: a race 16 weeks out (14 build + 2 taper) or 18 for "good"; a 10K the same day, **on track**; or go ahead. **Best-effort plan:** 15.5/7.2, 17.1/8.6, 18.8/10.3, cutback 14.1/7.2, 20.6/12.3, 22.7/13.6, then taper weeks of 16 and 10 km with a 9.5 km long run in the first. The race is 1.55× the longest run, so every long run and the race are run 2 min, walk 1. No quality; 3 runs and 2 lifts a week.

**10. Cold start.** Sam has a new watch, runs 8 km a week, longest 4.5 km, wants to finish a 10K in 10 weeks. First Monday, no lift before and first workout on every one.
→ No score, no ACWR, confidence low. Verdict **thin** (9 build weeks reach 18.8/8.2; least is 15/7.5). Pick: **lift**, finding starting weights (in releases 1 and 2 just: lift, light). No quality yet, so an easy run takes its place. Week: lift, easy, rest, lift, easy, rest, long.

**11. A strain breaks the plan.** Jonas, half marathon, just finish, 12 weeks out, 28 km a week, longest 12 km: was **on track**. Pulled a hamstring on Monday's run; today is Thursday. So far: easy, rest, rest.
→ `worse`, muscle: hold 2 weeks, restart at 50%, cutback every 3rd week. The long run reaches 13.2 km: now **too tight**. Three more weeks gives **thin** (15.9 km). Pick: **lift** without hamstring exercises (in releases 1 and 2: lift, normal, avoid the back of the thigh). Week: lift, rest, rest, lift. No runs.

**12. Override.** Ravi, 10K target. Wednesday, lift planned. So far: rest, then a lift yesterday that wasn't planned, done in another app, legs question unanswered. So today's lift is too soon (W3) and goes to Friday, and R9 allows no hard run: **easy** today, then quality, lift, rest, long on Sunday. Ravi picks quality anyway.
→ Allowed, with one line: "Legs may still be tired from yesterday." Rest of the week: easy, lift, rest, long.

**13. Lifts only.** Bea, Strength mix (3 lifts), has never run. Wednesday. So far: lift, rest. Recovery 44 and feels tired.
→ Low (1) + tired (1) = 2, R8. Pick: **light lift**. Week: rest, lift on Friday, rest, rest. Reason: "Recovery is low and you feel tired, so today's lift is light." No line about running anywhere, and no question about a longest run. At 4 points it would be rest or a walk, with the two lifts on Thursday and Saturday. A run added by hand would be run-walk, 3 km at most.

**14. Rides, and a crowded week.** Hugo, "a bit of both" with rides (2 rides, 2 lifts, 1 walk), no goal. This week only Thursday and Saturday are free. Today is Thursday, with nothing done so far. The longest ride in 30 days was 35 minutes, 9 days ago.
→ Two days for five sessions. The walk goes first, then a ride, then the 2nd lift. The last ride stays: a crowded week keeps a bit of both. Pick: **lift**, and on Saturday a **ride of 40 minutes**, 5 more than the longest, not the usual setting of 45. If a knee is swollen on Saturday (joint, `worse`): no ride, and Thursday's lift was too short ago for the 2nd one, so it is a **walk**.

**15. A first 5K, without a long run.** Farah walks, "get moving" mix (2 lifts, 3 walks), has never run or lifted, and wants to finish a 5K in 12 weeks. Monday.
→ A 5K adds 2 easy runs, which replace 2 walks. 11 build weeks and 1 taper week. Four weeks of run-walk, then (week/longest) 6.0/3.0, 6.6/3.3, 7.2/3.6, cutback 5.4/2.5, 7.8/3.9, 8.4/4.2, 9.2/4.6. Needs 8/4: **thin**. "Good" is 12/5, which takes a third run and one more week, and the app says so. Pick: **lift**, finding starting weights (in releases 1 and 2: lift, light). Week: lift, run-walk (7 rounds of 1 minute run, 2 walk), walk, lift, run-walk, rest, rest. No quality and no long run.

**16. Another sport.** Sofia, no goal. Tuesday, quality planned. Nothing done of the week yet.
→ *a.* A swim of 45 minutes yesterday that nobody rated: it counts as a hard one, R9. Pick: **lift**, and the week has quality, the 2nd lift and the long run after it. With the swim that makes five training days, as many as `max_train_days` allows, so the easy run goes. Reason: "Yesterday's workout may have been a hard one, so lift today. Quality moves to Thursday." Rated 5, the quality run stays. *b.* A match this morning: **done for today**, and quality is tomorrow. The easy run goes here too.

**17. A big week, but not of running.** Ivo, no goal. Tuesday, quality planned. Usual week: a long, a quality and an easy run and two lifts, a load of about 1,180. This Saturday also had 150 minutes of tennis at effort 5.
→ With today's plan the last 7 days come to 1.6 times the usual week, one point. *a.* Tired too: 2 points, R8. Pick: **easy run**. Reason: "You feel tired and you've trained more than usual this week, so today is easy. Quality moves to tomorrow." *b.* Fine: one point changes nothing, and the quality run stays.

**18. What can still be chosen.** Mila, no goal. Thursday, easy run planned. So far: rest, quality, lift. Usual week: a long run of 12 km, a quality and an easy run and two lifts, so the cap is 13.2 km. Each version says everything that is under Change today, and what is missing.
→ *a.* 8 km are done: 5.2 are left. An easy run of **5 km**, the light quality run and no long run; "Just run" says 5.2 km at most; 6 km again has the line about distance, and a lift in full "You've already trained today." *b.* The knee is swollen (joint, `worse`) and the one short run is done: **no more runs** that the app writes, and on their own ones it says that it's better not to run. *c.* A new sore spot that isn't described yet: **no run at all**, and why. *d.* The easy day after an emergency sign, with its easy run done: **only a walk**. *e.* Sick: everything is there, and "Just run" says 13.2 km at most. Runs and lifts have "You're sick. With a fever, don't run, lift hard or race.", a ride and a walk "You're sick, and rest is the better choice." *f.* The inner edge of the shin is swollen (bone edge, `worse`): no short run either, and nothing says to keep one short. *g.* The knee has calmed down (joint, `watch`) and the short first run of 3 km is done: **no more runs** that the app writes, and on their own ones "You've already run about as far as your knee is ready for." *h.* The same line after 5 km, when a physio said no run over 5 km. *i.* A calm knee (joint, `managed`): "Just run" says 9.6 km at most, 40% of the week, and 12 km again has a line. *j.* The first run on a healed shin bone: "Just run" says to take walking breaks and skip hills. *k.* A 5K race today, a physio said no run over 5 km, and a warm-up of 1 km is saved: **no race**, and 4 km are left. *l.* The same limit after 3 km and a run without a distance: nobody knows what is left, so **no more runs** that the app writes.

**19. The day after a warning sign.** Nadia, no goal. Thursday, with a lift and an easy run planned. Free on Tuesday, Thursday and Sunday, with room for two on Thursday. Chest pain on Monday, and yesterday a doctor said that training is OK.
→ *a.* One easy day comes first, and it has one workout. Pick: **light lift**, and no run after it. *b.* The easy run is done instead: **done for today**, and only a walk is left to choose. *c.* Another week, with a sign 9 days ago after which a doctor allowed only easy training: the hard run of today is an **easy run** of 6.5 km, "Your doctor said only easy for now, so today is easy.", the long run on Sunday is an easy one too, and "Just run" says 6.5 km at most.

**20. A possible blood clot.** Lea, no goal. Wednesday, lift planned. One calf is sore and swollen since this morning.
→ R0. Pick: **rest**, nothing to choose, and nothing on the days ahead. "This can be a blood clot. Call a doctor now. Short of breath or chest pain: call 911 or your local emergency number." Once a visit has looked at it, the calf is a sore spot in `watch`, and the week comes back.

**21. After being sick.** Mila again, no goal. Sick from Monday to Wednesday, 3 days, and it has passed.
→ *a.* Thursday, easy run planned. Three easy days come first. Pick: **light lift**. An easy run instead is **2.5 km**, 18 minutes, and "Just run" says 2.9 km. The long run is an easy one and comes on Saturday. The 2nd lift goes: until Saturday it is too soon for it, and a day whose hard run is ruled out after being sick gets no lift. *b.* Sunday, after an easy run and a light lift: "You're only just back from being sick, so rest today."

**22. A car ride that was recorded as a run.** The same week as in 18, on Thursday, and ten days ago "a run" of 38 km in 35 minutes.
→ Nobody runs that fast, so how far that was is unknown, and nobody is asked about a race. "Just run" says **13.2 km at most**, from the real long run of 12 km. As a run of 38 km it would have been 41.8.

**23. The day after a hike.** Mila again, no goal. Tuesday, quality planned. Monday was a rest day, with a hike of 3 hours.
→ Rated 8, it was a hard day. Pick: **lift**, and quality moves to Thursday. Not rated, it was a long easy one: **quality** stays, and the week keeps all it had. On Wednesday morning, a walk of 80 minutes: the **lift** stays.

**24. A short jog before the lift.** Mila again, on Friday, with the 2nd lift planned. So far: rest, lift, quality, easy. So far today: an easy jog of 1.5 km in 10 minutes.
→ Pick: **lift**, as planned. The 1.5 km count for every distance limit: "Just run" says **11.7 km at most**, instead of 13.2. Without an effort it may have been a hard one, so it counts as a run: **done for today**, the lift moves to Saturday, and that is the fifth training day, so the long run goes.

**A second hard run that is too much.** Tessa, no goal, runs 20 km a week: a long run, two quality runs and an easy one. Monday, nothing done yet.
→ The runs would come to 8 + 5.4 + 6.4 + 2.5 = 22.3 km, and the week may have 22. So the second quality run is **5.4 km instead of 6.4**, quick and relaxed, and the week has 21.3. With 15 km a week it would be an easy run of 2.5 km.

### Sleep in the score

Usual sleep is 7 h 30 (sd 1 h), quality is planned and nothing else is wrong. "Normal heart" is HRV and heart rate exactly as usual, which gives 70. "Somewhat low" is HRV 40 against 45 (0.16) and heart rate 58.5 against 58 (2.2), which gives 49. Nights are listed oldest first.

| # | Last night, and what else is known | Result |
| --- | --- | --- |
| **Z1** | 5:30 after normal nights. Normal heart | 56, ready. **As planned** |
| **Z2** | 4:18 after normal nights. Normal heart | 47, low, one point. **As planned**: one short night is one sign, and the heart measures show no strain. If they feel tired, or a spot is sore: **easy** |
| **Z3** | 6:18, 6:12, 6:24, 6:00. Somewhat low | 26, very low. **Easy**: "Recovery is very low after four short nights, so today is easy." |
| **Z4** | The same nights. Normal heart | 46, low, one point. **As planned** |
| **Z5** | 10 or 11 hours, four nights running. Normal heart | 70. Long sleep adds nothing |
| **Z6** | A new baby, 4:48 to 5:30 every night for three months. Normal heart | That is the usual now: ready, **as planned**, and nothing about sleep. In the first weeks the score is often low, and more days are easy when the heart measures are down too |
| **Z7** | 3:00, no watch at night, usual known | 35, partial, one point. Fine: **as planned**. Tired: **easy**. No answer: no quality run |
| **Z8** | 5:00 in the second week with the app | No score yet, one point. The same three answers as Z7 |
| **Z9** | Hours unknown. Normal heart | 70, from the heart measures alone |
| **Z10** | 6:18 with a nap of 1 h 12 on the same day. Normal heart | Counts as 7:30: 70 |
| **Z11** | Z3 two mornings running | **Easy** both times. The heart measures alone are low, not very low, so it isn't rest |

### Pain states

Short check-in histories and the state they must give. Numbers are pain during the last session / next morning.

| # | Issue and history | State |
| --- | --- | --- |
| P1 | Kneecap tendon, 3/1 every other day for 7 days | managed |
| P2 | The same for 100 days | managed, with a suggestion on days 42 and 84 |
| P3 | Tendon at 2/1, then one check-in in 7 days | managed; with none, watch |
| P4 | Knee joint 4/4, swollen | worse |
| P5 | P4, then mornings of 2 and 1 | watch |
| P6 | Knee joint, mornings stay at 3 for 14 days | stop |
| P7 | Knee joint alternating 3/2 and 2/2 for 3 weeks | stop: not improving |
| P8 | P7, but down to 1/1 in the third week | not stopped |
| P9 | One `worse` day, then no check-ins | worse, and the app asks |
| P10 | Strained thigh, day 3 | worse; watch from day 5 if settled |
| P11 | Foot, one sore spot on the bone | stop, even if the next 2 weeks are calm |
| P12 | P11, visit on day 40 "OK to run", pain-free check-ins | watch, then managed on day 47 |
| P13 | P12, then 1/0 on a run | worse |
| P14 | Tendon 5/2, physio allows 5 | managed a week after the visit |
| P15 | Knee checked, then gives way | stop |
| P16 | "No running until day 20" | stop until day 19, then watch |
| P17 | Calf, hurts to walk, no other sign | worse |

Opened as "had it a while". Unless noted: 3 weeks, steady, 2/1, 3 runs in each of the last 2 weeks.

| # | Answers and history | State |
| --- | --- | --- |
| P18 | Kneecap tendon, as above | managed from day 0 |
| P19 | P18, then 3 check-ins within limits by day 7 | managed, growth allowed |
| P20 | P18, but 2 check-ins by day 7 | managed to day 6, watch from day 7 |
| P21 | Had it 13 days | watch |
| P22 | Says steady, 1 run last week | watch |
| P23 | Knee joint, getting worse | worse |
| P24 | Tendon 5/2; tendon 5/3 | watch; worse |
| P25 | Knee gives way; foot hurts at night | stop; stop |
| P26 | P18 on a knee joint, then 3/1 on day 3; 3/3 on day 3 | watch; worse |
| P27 | Had it 60 days: speed allowed? | Not on day 0; after 3 logged runs within limits |
| P28 | Last two weeks 26 and 22 km, longest run 9 km | First week: up to 24 km, no run over 9 km |

In someone who has never run:

| # | Issue and history | State |
| --- | --- | --- |
| P29 | P11, visit on day 40 "OK to run", check-ins at 0 throughout | watch, managed on day 47, closed on day 68 |
| P30 | P18, lifting 3 times a week | watch: no runs to check it against |

### Just finish vs. target time

Same runner, 24 km a week, longest 10 km, half marathon in 14 weeks (12 build weeks, week/long in km, C = cutback):

| Week | 1 | 2 | 3 | 4 C | 5 | 6 | 7 | 8 C | 9 | 10–12 |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| Finish | 26.4/11.0 | 29.0/12.1 | 31.9/13.3 | 24.0/9.3 | 32/14.6 | 32/16.0 | 32/17.6 | 24.0/12.3 | 32/18 | 32/18 |
| Target | 26.4/11.0 | 29.0/12.1 | 31.9/13.3 | 24.0/9.3 | 35.1/14.6 | 38.7/16.0 | 42.5/17.6 | 31.9/12.3 | 45/19.3 | 45/21 |

Finish has no quality until week 5 and then one light session. Target has one quality run a week throughout.

### Lifting

**L1. Straight sets.** Press 3 × 5 at 40 kg: 5, 5, 5 → next **42.5 kg**. With 0.5 kg plates and the step set to 1 kg → **41 kg**.

**L2. Misses.** Squat 3 × 5 at 80 kg: 5, 5, 3 → 80 again, miss 1. 5, 4, 4 → 80, miss 2. 5, 5, 4 → miss 3 → 72 → **72.5 kg**, misses 0.

**L3. Rep range, big step.** Dumbbell press 3 × 8–12 at 16 kg, next pair 18 kg (12.5% heavier). 12, 12, 12 → stay at 16 and aim for **14s**. 14, 14, 14 → **18 kg, aim 8**.

**L4. Top set and back-off.** Front squat, top 1 × 5 at 185 lb, back-off 2 × 8. Planned back-off 166.5 → **165**.
- Top hits 5 → next top 190, back-off 171 → 170.
- User loads 195 instead and gets 5 → back-off updates to **175**; next top 200.
- Top at 190 gets 3 of 5 → drop is 15%: 161.5 → **160**. Next top 190 again, miss 1. Back-off results don't matter.

**L5. Fewer sets.** Same plan, top set hit, one back-off set of two done for lack of time → next top still goes up. For 3 × 5 straight sets, doing 5, 5 and stopping → same weight next time, miss count unchanged.

**L6. Skipped exercise.** Workout A has squat, bench, row. The row station is taken, so row is skipped; the rest is done (6 of 9 sets). → A counts as done, B is next. The next time row shows the same weight as before, and "last time" shows the session before the skip.

**L7. Added weight.** Rosa, body weight 160 lb, pull-ups 3 × 5–8 with +10 lb: 8, 8, 8 → next **+12.5 lb, aim 5 or more**. Then 7, 6, 6 → stay at +12.5, aim 8, 7, 7. For that second session the chart shows +12.5 lb, estimated max 172.5 × (1 + 7 ÷ 30) = 212.8 lb, volume 172.5 × 19 = 3,277.5 lb.

**L8. Same lift in A and B.** Bench 3 × 5 in both: shared, so 60 kg done in A makes B 62.5. If B has 3 × 10, each keeps its own weight, and B's screen says "In A, 4 days ago: 3 × 5 at 60 kg".

**L9. Time budget 40 min (2,400 s).** Five exercises, 3 straight sets each. Default rests, nothing marked optional.

| Exercise | Warm-ups | Work sets | Rests | Seconds |
| --- | --- | --- | --- | --- |
| Front squat, 80 kg (main) | 4 × 40 | 3 × 45 | 3 × 180 | 835 |
| Bench, 70 kg (main) | 4 × 40 | 3 × 45 | 3 × 180 | 835 |
| Cable row | 2 × 40 | 3 × 45 | 3 × 120 | 575 |
| Machine calf raise | 2 × 40 | 3 × 45 | 3 × 120 | 575 |
| Cable curl (the row already warmed it up) | 1 × 40 | 3 × 45 | 3 × 120 | 535 |
| 4 changes of exercise | | | 4 × 120 | 480 |
| **Total** | | | | **3,835 = 64 min** |

| Step | Cut | Saves | Left |
| --- | --- | --- | --- |
| 1 | Rests of the three smaller exercises to 90 s | 9 × 30 = 270 | 3,565 = 59 min |
| 3 | Curl to 2 sets | 45 + 90 = 135 | 3,430 = 57 min |
| 3 | Calf raise to 2 sets | 135 | 3,295 = 55 min |
| 3 | Row to 2 sets | 135 | 3,160 = 53 min |
| 4 | Drop curl | 310 + 120 = 430 | 2,730 = 46 min |
| 4 | Drop calf raise | 350 + 120 = 470 | **2,260 = 38 min**, fits |

The row stays: it's the only pull. With 25 minutes instead, step 6 takes bench to 2 sets (2,035), then squat (1,810), and the app says "This needs about 30 minutes."

**L10. Back after a break.** Row last done 30 days ago at 70 kg → 63 → **62.5 kg**. Next successes add 5 kg until 70, then 2.5.

**L11. Key run tomorrow.** Long run Saturday, only Friday free to lift, both workouts have squats. → Order stands. Squat goes light: 2 sets at the back-off weight instead of a top set and 2 back-off sets. Everything else as planned. The squat's weight and count don't change.

**L12. Partial workout.** Workout B, 10 planned work sets. 4 done → B is still next. 5 done → A is next.

**L13. Leaving the order.** Lower-body and upper-body workouts, Lower is next, long run tomorrow. → **Upper**. Next lift day: **Lower**, even if a key run follows again (then light). With a `worse` knee that blocks 4 of Lower's 7 sets: **Upper**, each time until the knee settles.

**L14. Three workouts.** Last done A, then C, because the user picked C over B. → **B** is next.

## Evidence

Opened and read, as full text or the abstract (many are behind a paywall). Evidence is about groups; the thresholds are starting points for one person.

**Running load.** Runners whose single run was 10–30% longer than any in 30 days had 1.64× the injury rate, over 100% longer 2.28×; ACWR ran the other way ([Frandsen 2025](https://pmc.ncbi.nlm.nih.gov/articles/PMC12421110/)). It is observational and mostly men; steps of 1–10% weren't clearly different from none. Higher ACWR went with fewer injuries, uncoupled told runners apart best, EWMA was not significant ([Nakaoka 2021](https://pubmed.ncbi.nlm.nih.gov/34052983/)). ACWR critiques: [Impellizzeri 2020](https://pubmed.ncbi.nlm.nih.gov/32502973/), [2021](https://pubmed.ncbi.nlm.nih.gov/33332011/). ACWR-managed training didn't reduce problems ([Dalen-Lorentsen 2021](https://pubmed.ncbi.nlm.nih.gov/33036995/)). A 10%-a-week program didn't cut injuries in beginners ([Buist 2008](https://pubmed.ncbi.nlm.nih.gov/17940147/)). Effort × minutes as load: [Foster 2001](https://pubmed.ncbi.nlm.nih.gov/11708692/); it's reliable for lifting too ([Day 2004](https://pubmed.ncbi.nlm.nih.gov/15142026/)). No trial was found for cutback weeks.

**HRV and recovery.** HRV-guided training gives small gains at best in performance ([Manresa-Rocamora 2021](https://pmc.ncbi.nlm.nih.gov/articles/PMC8507742/), [Düking 2021](https://pubmed.ncbi.nlm.nih.gov/34489178/)) but often with fewer hard sessions ([Vesterinen 2016](https://pubmed.ncbi.nlm.nih.gov/26909534/)). The closest to our design used overnight HRV and how people felt, with ±0.5 SD limits, in recreational runners ([Nuuttila 2022](https://pmc.ncbi.nlm.nih.gov/articles/PMC9473708/)). Averages beat single days, and very high HRV can also be a bad sign ([Plews 2013](https://pubmed.ncbi.nlm.nih.gov/23852425/), [Buchheit 2014](https://pmc.ncbi.nlm.nih.gov/articles/PMC3936188/)). How people feel tracks load better than measurements ([Saw 2016](https://pubmed.ncbi.nlm.nih.gov/26423706/)). Apple Watch HRV read low by 8.3 ms on average while resting heart rate was accurate ([O'Grady 2024](https://pmc.ncbi.nlm.nih.gov/articles/PMC11478500/)), which is one more reason to compare only with yourself. Six hours or less was the review's line for sleep loss ([Craven 2022](https://pmc.ncbi.nlm.nih.gov/articles/PMC9584849/)).

**Short nights.** Read as abstracts. *It adds up:* with 4 or 6 hours in bed, attention got worse day after day for two weeks, and people hardly noticed ([Van Dongen 2003](https://pubmed.ncbi.nlm.nih.gov/12683469/), 48 adults). Three nights of 8 hours didn't undo a week of 7 or less ([Belenky 2003](https://pubmed.ncbi.nlm.nih.gov/12603781/), 66 adults). *Training:* after 3 nights of about 4.8 hours, 9 endurance athletes were slower in a one-hour time trial ([Roberts 2019](https://pubmed.ncbi.nlm.nih.gov/31246714/)). Lifts were worse from the second night of 3 hours ([Reilly 1994](https://pubmed.ncbi.nlm.nih.gov/8112265/), 8 men), and a review found the same for big lifts, from weak to moderate studies ([Knowles 2018](https://pubmed.ncbi.nlm.nih.gov/29422383/)). *Injury:* in 95 endurance athletes, under 7 hours went with 1.5 times the new injuries two weeks later ([Johnston 2020](https://pubmed.ncbi.nlm.nih.gov/31862338/)). In 339 runners, sleep quality went with injuries and hours didn't ([Goldberg 2025](https://pubmed.ncbi.nlm.nih.gov/41239840/)). *Naps* of 30 to 60 minutes help ([Mesas 2023](https://pubmed.ncbi.nlm.nih.gov/36690376/)), and split sleep worked as well as one block in a lab ([Jackson 2014](https://pubmed.ncbi.nlm.nih.gov/25222346/)). *Parents* sleep less for up to six years ([Richter 2019](https://pubmed.ncbi.nlm.nih.gov/30649536/)), so a rule against a fixed number of hours would rule their lives. Seven hours is also the [CDC's](https://www.cdc.gov/sleep/about/index.html) lower line for adults. **The other side:** most of these nights were far shorter than ours, and hard intervals during 5 nights of 4 hours kept up muscle building ([Saner 2020](https://pubmed.ncbi.nlm.nih.gov/32078168/)). We found no trial showing that easier days after short nights prevent injuries or lead to more progress. So sleep is only a part of the score, and its weight, the four nights and the 30 minutes are judgment. *Night to night,* healthy sleepers vary by 67 to 86 minutes from night to night ([Messman 2022](https://pubmed.ncbi.nlm.nih.gov/35811092/)). In a simulation with 78 minutes, the rule was on for about 13 days in an ordinary year, and caught a week of 6 h 15 a night in 3 of 4 cases. With 48 minutes it was 5 days, and 9 of 10. Whether Apple Watch records every nap isn't confirmed. A missed nap can only make a day easier.

**Pain.** Running on with Achilles pain under a monitoring rule did no harm ([Silbernagel 2007](https://pubmed.ncbi.nlm.nih.gov/17307888/), 38 people); the 0–5 and next-morning wording is in [Sprague 2021](https://pmc.ncbi.nlm.nih.gov/articles/PMC7905015/); complete rest can hurt ([Silbernagel 2020](https://pmc.ncbi.nlm.nih.gov/articles/PMC7249277/)). Exercise into some pain is acceptable for long-lasting pain ([Smith 2017](https://pmc.ncbi.nlm.nih.gov/articles/PMC5739826/)). Knee: manage load, pain to 2 of 10 ([review](https://pmc.ncbi.nlm.nih.gov/articles/PMC7740062/), [Esculier 2018](https://pubmed.ncbi.nlm.nih.gov/28476901/)). Bone edge (medial tibial stress syndrome): the graded running trial moved people on while pain stayed under 4 during, after and the next day, 3 runs a week with a day between ([Moen 2012](https://pmc.ncbi.nlm.nih.gov/articles/PMC3352296/), 74 athletes). It compared add-ons, **not running against rest**, so it doesn't show that running on is better. Cutting distance, frequency and intensity by half is advice from a narrative review ([Galbraith 2009](https://pmc.ncbi.nlm.nih.gov/articles/PMC2848339/)). Reviews found no clearly best treatment ([Winters 2013](https://pubmed.ncbi.nlm.nih.gov/23979968/), [Teles 2026](https://pubmed.ncbi.nlm.nih.gov/42462658/)). Telling it from a stress fracture: tenderness over at least 5 cm defines it ([Moen 2009](https://pubmed.ncbi.nlm.nih.gov/19530750/)); in 429 recruits, stress fractures had tenderness over 10 cm or less and a positive hop test, while pain scores didn't help ([Milgrom 2021](https://pubmed.ncbi.nlm.nih.gov/33298373/), a very wide margin of error); pain in daily walking and one tender spot went with worse bone injury ([Fredericson 1995](https://pubmed.ncbi.nlm.nih.gov/7573660/), 14 runners). Whether the two are stages of one problem is unsettled ([Najim 2026](https://pubmed.ncbi.nlm.nih.gov/42969581/)). Those tests were done by clinicians, not by people at home. More careful advice: [NHS](https://www.nhs.uk/conditions/shin-splints/), [AAOS](https://orthoinfo.aaos.org/en/diseases--conditions/shin-splints/). How common: [Kakouris 2021](https://pmc.ncbi.nlm.nih.gov/articles/PMC8500811/). Suspected bone stress: [return-to-running review](https://pmc.ncbi.nlm.nih.gov/articles/PMC11393297/), [Warden 2021](https://pmc.ncbi.nlm.nih.gov/articles/PMC8316280/), [AAOS](https://orthoinfo.aaos.org/en/diseases--conditions/stress-fractures/); hip stress fractures are among the slowest to heal ([Hoenig 2023](https://pubmed.ncbi.nlm.nih.gov/36720584/)). Muscle: [calf strain experts](https://pmc.ncbi.nlm.nih.gov/articles/PMC8761182/), [Hickey 2020](https://pubmed.ncbi.nlm.nih.gov/32005093/). Warning signs: [AHA](https://www.heart.org/en/health-topics/heart-attack/warning-signs-of-a-heart-attack), NHS on [running injuries](https://www.nhs.uk/live-well/exercise/knee-pain-and-other-running-injuries/), [DVT](https://www.nhs.uk/conditions/deep-vein-thrombosis-dvt/), [sprains](https://www.nhs.uk/conditions/sprains-and-strains/) and [back pain](https://www.nhs.uk/conditions/back-pain/). The day limits, the state definitions, the sorting questions outside the shin and the visit rules are ours.

**Race preparation.** Half: over 32 km a week and a longest run over 21 km went with faster times; marathon: under 40 km a week or longest under 25 km went with slower ([Fokkema 2020](https://pmc.ncbi.nlm.nih.gov/articles/PMC7496388/)). Under 30 km a week before a marathon, about twice the injury risk ([Rasmussen 2013](https://pubmed.ncbi.nlm.nih.gov/23593549/)). First marathons: a longer longest run went with fewer race-day injuries, 4 or more runs a week with more injuries ([Toresdahl 2022](https://pubmed.ncbi.nlm.nih.gov/33750264/)). A week or more off costs time ([Feely 2023](https://pmc.ncbi.nlm.nih.gov/articles/PMC9871827/)). Taper: 2 weeks, 41–60% less volume, same intensity ([Bosquet 2007](https://pubmed.ncbi.nlm.nih.gov/17762369/)); a strict 3-week marathon taper went with faster times ([Smyth 2021](https://pmc.ncbi.nlm.nih.gov/articles/PMC8506252/)). Race predictions: [Vickers 2016](https://pmc.ncbi.nlm.nih.gov/articles/PMC5000509/). Run-walk gave similar marathon times with less muscle pain ([Hottenrott 2016](https://pubmed.ncbi.nlm.nih.gov/25467199/)); our run-walk patterns and the 2× line for not starting are judgment, the latter leaning on the jump in injuries past 100% in Frandsen 2025. Mostly easy running: [Seiler 2010](https://pubmed.ncbi.nlm.nih.gov/20861519/), [Muniz-Pumares 2025](https://pubmed.ncbi.nlm.nih.gov/39616560/). Fixed heart rate percentages fit poorly: [Jamnick 2020](https://pubmed.ncbi.nlm.nih.gov/32729096/).

**The fastest run.** The world record over 5 km on the track was 12:35.36, 2:31 a km ([World Athletics](https://worldathletics.org/news/press-releases/cheptegei-5000m-world-record-ratified)).

**Lifting with running.** Doing both doesn't cost size or maximum strength, mostly explosive strength when in the same session ([Schumann 2022](https://pmc.ncbi.nlm.nih.gov/articles/PMC8891239/)). Lift before running in one session ([Eddens 2018](https://pmc.ncbi.nlm.nih.gov/articles/PMC5752732/)), leave 6 hours ([Robineau 2016](https://pubmed.ncbi.nlm.nih.gov/25546450/)). Lifting hurts running for hours to days ([Doma 2017](https://pubmed.ncbi.nlm.nih.gov/28702901/)). Strength work helps running economy ([Blagrove 2018](https://pmc.ncbi.nlm.nih.gov/articles/PMC5889786/)).

**How little lifting is enough.** Strength held up to 32 weeks on one session and one set per exercise if the weight stayed the same; older people may need two sessions ([Spiering 2021](https://pubmed.ncbi.nlm.nih.gov/33629972/)). At least 4 weekly sets per muscle group, one leg, one push, one pull; exercise-specific warm-ups ([Iversen 2021](https://pmc.ncbi.nlm.nih.gov/articles/PMC8449772/)). WHO: strength work on 2 or more days ([2020](https://pmc.ncbi.nlm.nih.gov/articles/PMC7719906/)). Counting helper muscles as half fit the data best ([Pelland 2026](https://pubmed.ncbi.nlm.nih.gov/41343037/)).

**Weight progression.** Add 2–10% once 1–2 reps over the target are possible ([ACSM 2009](https://pubmed.ncbi.nlm.nih.gov/19204579/)). Adding reps works as well as adding weight ([Plotkin 2022](https://pubmed.ncbi.nlm.nih.gov/36199287/)). Strength gains were similar however close to failure sets went ([Robinson 2024](https://pubmed.ncbi.nlm.nih.gov/38970765/)), so repeating a weight costs little. People misjudge reps left by about 1 ([Halperin 2022](https://pubmed.ncbi.nlm.nih.gov/34542869/)). A week off mid-program cost some strength ([Coleman 2024](https://pubmed.ncbi.nlm.nih.gov/38274324/)). Strength lost in a 10-week break came back fast ([Halonen 2024](https://pubmed.ncbi.nlm.nih.gov/39364857/)); across studies about 14.5% was lost in 7 weeks ([McMaster 2013](https://pubmed.ncbi.nlm.nih.gov/23529287/), elite players). Rest over 2 minutes for trained lifters ([Grgic 2018](https://pubmed.ncbi.nlm.nih.gov/28933024/)); little gain beyond 90 s for size ([Singer 2024](https://pubmed.ncbi.nlm.nih.gov/39205815/)). Pairing exercises saves time with similar results ([Zhang 2025](https://pubmed.ncbi.nlm.nih.gov/39903375/)). Estimated max is reliable to about 10 reps ([Reynolds 2006](https://pubmed.ncbi.nlm.nih.gov/16937972/)). No trials were found for the 3-miss rule, the 10% cut or the 10% back-off drop; they come from StrongLifts' [progression](https://support.stronglifts.com/article/71-increments), [rest](https://support.stronglifts.com/article/25-rest-timer) and [back-off](https://stronglifts.com/stronglifts-5x5/top-back-off-sets/) pages.

**Lighter sets of a fast lift.** The evidence is thin. In sets of 6 power cleans at 80% of the best single, the last rep went less high than the first and its path had moved forward; with a pause between reps the height held ([Hardee 2013](https://pubmed.ncbi.nlm.nih.gov/23121475/), 10 recreational weightlifters, read as the abstract). That speaks for short sets, but no trial tested 3 reps against more, or how much lighter the sets after a top set should be. The 10% fits a coach's example, a power clean at 94% and then two sets of 2 at 86%, so about 9% lighter ([BarBend](https://barbend.com/back-off-sets/)). The rest is judgment.

**Heat, and lifting alone.** Confusion, slurred speech or passing out in the heat is an emergency: call for help, and cool the person ([NIOSH](https://www.cdc.gov/niosh/heat-stress/about/illnesses.html), [Mayo Clinic](https://www.mayoclinic.org/first-aid/first-aid-heatstroke/basics/art-20056655)). People have died under a bar that they couldn't lift off their neck or chest, alone and without safety bars ([case report](https://www.mdpi.com/2673-6756/2/1/1/htm), [another](https://ojp.gov/ncjrs/virtual-library/abstracts/traumatic-asphyxia-weightlifters)).

**Warning signs and illness.** *A possible blood clot:* the NHS asks people with these signs to see a doctor the same day, and to call an ambulance with breathlessness or chest pain ([DVT](https://www.nhs.uk/conditions/deep-vein-thrombosis-dvt/)). We found nothing on training with one, so no training until someone has looked at it is judgment. *The heart:* pain can be in the arms, back, neck, jaw or stomach, and a rapid heartbeat and lightheadedness are signs too ([American Heart Association](https://www.heart.org/en/health-topics/heart-attack/warning-signs-of-a-heart-attack)). Angina is often brought on by exercise, stops after a few minutes of rest, and can be felt in the shoulders and arms ([NHS](https://www.nhs.uk/conditions/angina/)). That is why a sore arm, shoulder or upper back asks about it, and why "It has passed" isn't the end. *After being sick:* the IOC's consensus on acute respiratory infections in athletes calls more than 7 days severe, and strongly recommends a physician before the return to sport then. Its first session back takes 10 to 20 minutes at an easy effort ([Schwellnus 2022](https://doi.org/10.1136/bjsports-2022-105759)). Three easy days, and counting unknown days as sick, are ours.
