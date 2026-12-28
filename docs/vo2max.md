# A steadier VO2 max

VO2 max is how much oxygen the body can use at full effort, in ml/kg/min. Apple Watch estimates it from walks, runs and hikes outdoors. The estimate also moves for reasons that aren't fitness: a hot day, a big meal, an evening walk instead of a morning one.

This page describes a second line that only compares like with like. It takes the walk or run that a person does regularly, and follows the heart rate at the usual pace over six weeks. If the same walk takes fewer beats, the line goes up.

**It isn't a medical value.** It changes no limit and no safety rule, and nothing that picks a workout reads it.

Only the calculation exists so far, in `packages/Core/Sources/Core/VO2`. No screen shows it, and nothing fills it from Apple Health yet. Every number here is invented or from the sources named.

## Where the line comes from

There is no fixed source, because not everyone walks, and not everyone who does walks in the morning. The app looks at the outdoor walks and runs of the last 42 days:

1. **Similar** means the same kind, a start within 90 minutes of the usual time, and a speed within 15% of the middle one.
2. **A habit** is at least 10 such walks or 5 such runs, in at least 3 different weeks. With several habits, the one with the most workouts is suggested. On a tie, it is the run.
3. **No usual time,** as with shift work: walks or runs at any time of day count together, and the line is less sure.
4. **Too little for that:** no figure. Apple's own number is all there is. What would help is the same easy 20 minutes, twice a week, at about the same time.

The user can always choose another habit. The choices come with how many workouts each has, never with the figure it would give.

## What counts

Each workout counts, or has one reason why not:

| Condition | Limit | Why |
| --- | --- | --- |
| Place | Outdoors | Speed indoors is a guess |
| Time since another workout | 3 hours | Heart rate stays up for a while. (Judgment.) |
| Length | 20 minutes or more | It takes minutes to settle. (Judgment.) |
| Temperature | 22 °C (72 °F) or cooler | [Garmin](https://www8.garmin.com/manuals/webhelp/forerunner945/EN-US/GUID-70386BCC-5682-4C5C-9A87-C32AF9B6473B.html) starts correcting for heat there |
| Hills | Up to 15 m of climb for each km, and 5 m between start and end | That changes the effort by a few percent at most ([Minetti 2002](https://pubmed.ncbi.nlm.nih.gov/12183501/)) |
| Standing still | 10% of the time or less | (Judgment.) |
| Heart rate | Known for 90% of the minutes | (Judgment.) |
| Time of day | Within 90 minutes of the usual | Heart rate at the same effort is higher [later in the day](https://pubmed.ncbi.nlm.nih.gov/37026733/) and [after a meal](https://pubmed.ncbi.nlm.nih.gov/2106910/) |

If the temperature or the climb isn't known, the workout doesn't count. Unknown isn't the same as fine.

**Conditions decide, never results.** Leaving out "bad" walks would make everyone look fitter. In a simulation, dropping what read 5% too low raised the figure by about 4. So the code that picks the workouts is given a type without heart rate or VO2 max. All it can see is whether a heart rate is missing.

## The figure

**1. The share of a workout.** How much of the range between resting and maximum heart rate it took, turned into what it would have been at the usual pace:

`share = (heart rate − resting) / (maximum − resting) × cost(usual speed) / cost(this speed)`

| Cost, in ml/kg/min | Formula | Source |
| --- | --- | --- |
| Walk | `3.5 + 3.85 + 5.97 × speed² / height` (m/s, m) | [Ludlow and Weyand 2016](https://pubmed.ncbi.nlm.nih.gov/26679617/) |
| Run | `3.5 + 0.2 × speed` (m/min) | ACSM, as quoted in [Koutlianos 2013](https://pubmed.ncbi.nlm.nih.gov/24376318/) |

The heart rate is the average of minutes 5 to 60 of a walk or 10 to 30 of a run. If only the average of the whole workout is known, those workouts get a line of their own. The resting heart rate is the middle one of 28 days. The maximum is measured, or `208 − 0.7 × age` ([Tanaka 2001](https://pubmed.ncbi.nlm.nih.gov/11153730/)). It is never learned from the workouts, because it could then only rise. All of them, and the usual speed, stay the same for the life of a line.

**2. The middle.** Drop the highest and the lowest quarter and average the rest. One odd day hardly matters then.

**3. The level, set once.** Easy walks can't say how high someone's VO2 max is: published formulas make anything from 33 to 68 of the same invented walk. So the level comes from Apple. `k` is the middle of Apple's value × share, over the counted workouts of the last 90 days that have one. It takes 10 walks or 5 runs. After that, new or deleted Apple values don't move the line. The user can have the level set again.

Without Apple's values, a run line uses `k = cost(usual speed)`. A walk line then shows only the heart rate at the usual pace.

**4. The result:** `VO2 max = k / middle share of the last 42 days`.

**An example:** resting 55, maximum 180, and walks at 97 beats. The share is 42 / 125 = 0.336. Apple's values are around 44, so `k` is 14.8. Six weeks later the same walks take 101 beats: 46 / 125 = 0.368, and 14.8 / 0.368 is 40.

## How far off it can be

There are two different errors:

- **The level** can be off by about 6 to either side for two people in three. That is Apple's own error against a lab ([Apple 2026](https://www.apple.com/health/pdf/Using_Apple_Watch_and_iPhone_to_estimate_Cardio_Fitness_with_VO2_max.pdf)), and we take it over. A level from the running formula is off by at least as much.
- **The movement** is surer, usually within 1 to 2. The band is `figure × √(1.2 × s² / n + q²)`. `n` is the number of workouts, and `s` is how much they scatter, at least 0.05. `q` stands for slow swings such as sleep and season. It is a guess: 0.02, or 0.04 without a usual time.

"Up" or "down" compares with six weeks earlier, and only for a change of more than twice both bands together. That is about 4 points. Everything else is "steady".

**Too unsteady:** if single workouts scatter by more than 12%, there is no figure of ours. Once there is one, it stays up to 16%, so that it doesn't come and go. Apple's values of the same workouts stand in, as their middle over the 42 days. This is checked for each line, and looks only at the scatter, never at whether the result is high or low.

## Breaks and new habits

- **No counted workout for more than 14 days:** the figure turns gray. After more than 21 days it is gone, and counting starts afresh. Trained people lost [7% in three weeks off](https://pubmed.ncbi.nlm.nih.gov/6511559/), so old workouts would hide the loss.
- **A line stays as long as it gives a figure.** When it no longer does and there is another habit, a new line starts with its own level. Two lines are never joined: moving from mornings to lunch can add five beats at the same fitness, which would look like a loss. If the old habit comes back, its line goes on.
- **A usual time, once found,** replaces a line without one.
- **If the user chose the habit,** the app only suggests another.
- **Slower walks at the same time are not a new habit.** People who lose fitness slow down, and a new line would hide that.

## Deleted values

An Apple value that was deleted in Health is gone here too, and nothing takes its place. The workout still counts for the movement, which never uses Apple's values. The level stays until the user has it set again.

## What we don't know

- **That easy heart rate follows VO2 max is an assumption.** We found no study that followed one person's daily walks. For runs, a similar index followed real changes only loosely ([Vesterinen 2014](https://pubmed.ncbi.nlm.nih.gov/24345970/)). After eight very hard days, heart rate fell without a link to performance ([Ten Haaf 2019](https://pubmed.ncbi.nlm.nih.gov/30763148/)). For the idea speaks a study of 51 people, in which heart rate at one walking speed in daily life improved a fitness estimate ([Altini 2016](https://pubmed.ncbi.nlm.nih.gov/26940653/)).
- **Whether it is better than Apple's line.** Apple's was tested on 221 people, ours on nobody. Both belong side by side.
- **How much real walks scatter.** The simulations assumed 4 beats. The limits marked as judgment, 12%, 16% and `q` are ours.
- **Whether 12% and 16% are the right limits.** With one limit of 12%, 110 of 200 simulated walkers whose walks differ by 4 beats crossed it at least once in 14 weeks. That is why there are two.
- **It is slow.** A sudden change is half visible after three weeks. In a simulation, a real loss of 8% was called "down" in 40% of cases, and one of 12% in 74%.

**How well we read the sources.** Apple's paper and Garmin's page: in full. Minetti: the abstract and the formula. For the rest we read **only the abstract**: Ludlow and Weyand (the cost of walking), Tanaka (the maximum by age), the time of day, meals, three weeks off, Vesterinen, Ten Haaf and Altini. The ACSM formula is quoted from another paper, not from ACSM.
