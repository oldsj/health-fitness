# Records and progress

How the app shows that training is going somewhere, also for someone with no race and no goal. When it is built is in [plan.md](plan.md#steps).

1. **Your best** at each lift, running distance and jump, with its date and how it was measured.
2. **How you've changed** over the last weeks, up or down, in one plain sentence.
3. **One next mark** within reach, worked out from your own numbers. Nothing to set up.

**Training makes the records. Records never pick the workout,** never make a day harder, and never get around a limit.

## Progress without a goal

For each thing the user does or picks, a card with at most three lines:

| Line | What it says | Example |
| --- | --- | --- |
| **Best** | The best ever. If it's over a year old, the best of the past year comes first | "Mile 7:31, May" |
| **Lately** | Now against about 8 weeks earlier. "About the same" is a normal answer | "Easy runs are 4% faster at the same heart rate" |
| **Next** | The next mark, if there is one. A race takes its place | "Next: 7:25" |

Nothing says that a goal is missing.

### Lately

| What | Now | Before | "About the same" |
| --- | --- | --- | --- |
| A lift | Best estimated max of the last 28 days | The same, 8 weeks earlier (days 57 to 84) | Within 3% |
| Easy runs, and walks | Middle pace of the last 28 days, from at least 3 of 20 minutes or more | The same, 8 weeks earlier, if the middle heart rates are within 5 beats | Within 2% |
| A running distance | Best of the last 84 days | Best of the 84 days before | Within 2% |
| A jump, one way of measuring | Best of the last 28 days | The same, 8 weeks earlier | Within 5% |
| Walks and rides together | Minutes a week over the last 28 days | The same, 8 weeks earlier | Two amounts, no verdict |

With a shorter history, the first result at least 28 days old stands in for "before". Without one, the line is left out. For minutes a week only the whole 4 weeks do, and after a break they have to come after it. The page says that heat and hills change easy pace too.

### The next mark

| What | Next mark |
| --- | --- |
| **A lift** | The next weight the lifting rules plan anyway, if it's heavier than last time |
| **1 km, mile, 5K, 10K** | The next round time at least 0.5% faster than the best of the *last 84 days*, not the best ever. Steps: 5 s, 5 s, 15 s, 30 s |
| **A walk or a ride** | The next 5 minutes above the longest of the last 28 days |
| **A run-walk start** | Next week's pattern from the plan: "Run 2, walk 1" |
| **Half, marathon, a jump** | None. The first two come from races, and a sensible jump step is smaller than the normal scatter |

It is on the card and nowhere else: not on Today or the watch, never a message.

**It goes away** while its area is `stop` or `worse`, when ill, in the first 28 days back after 14 days or more off, and for lifts during a [cut](food-and-weight.md#a-cut-or-a-gain).

### When nothing goes up

| Time | What the card says |
| --- | --- |
| **Beginner** | "Your starting point". From the third day with a result, a better one is a new best. "First 5K here" is said once for each distance |
| **A cut** | "Holding 80 kg for 5 is the job right now." Holding within 3% is shown as the good result it is. Body weight is never mentioned |
| **Sore spot** | "Paused while your knee settles." No comparison for anything that loads that area |
| **After a break** | The old best stays, with its date. "Lately" starts again from the first result after it |
| **Years later** | The past year has its own new bests: "Best in a year". The best ever is never the comparison |
| **Just lower** | "Lower than in October." One neutral line, with a reason only if the app knows one. No color |

### Working on one thing

The user can pin one card. **A pin is only shown first. It never changes the plan.** The app says once what the plan already does for it, and how to change that: "Your weekly quality run is what helps most", or "It's in workout A only. Put it in B too to do it twice as often". A distance with a date is a [race](recommendation.md#goals-and-the-race-plan), and a time trial on your own counts as one.

## Lifts

- **Every exercise has its own records.** The cards start with the *main* exercises of the user's own workouts (the first two of each, as in [Time budget](recommendation.md#time-budget)). Any can be shown or hidden.

| | What it is | Sets a record |
| --- | --- | --- |
| **Rep best** | The heaviest weight lifted for at least 1, 3, 5, 8 and 10 reps. A set of 5 counts for 3 and 1 too | Yes |
| **Reps at a weight** | The most reps at one weight | Yes |
| **Estimated max** | Weight × (1 + reps ÷ 30), from sets of up to 10 reps. For a line over time | No. The chart names the set it came from |

- **What counts:** work sets, top sets and back-off sets as logged. Not warm-ups or light days.
- **Added weight** is the record for pull-ups and dips. For assisted ones, less help is better. Dumbbells are per hand. A machine is only comparable with itself.
- **Imported lifts** count, are marked, and never cause a "new best" message.
- **Left out:** the total of three lifts, and strength for body weight, which would make losing weight look like getting stronger.

## Runs

**Distances:** 100, 200, 400 and 800 m, 1 km, mile, 5K, 10K, half and marathon. Only the ones with a result are shown.

| Where a time comes from | Distances | Label |
| --- | --- | --- |
| **Typed:** race clock, or timed by hand on a track | All | "Race" or "Timed by hand" |
| **Best stretch** inside any outdoor run, from the watch | 1 km to marathon | "From your watch" |
| **Treadmill,** typed or from the watch | 1 km and longer | "Treadmill". Its own list, never mixed with the road |

- **Under 1 km, only a typed time counts.** A position can be [about 5 m off](https://www.gps.gov/gps-accuracy) at both ends.
- **A stretch uses the clock, not moving time,** so pausing can't make a record.
- **An official time wins for its own race.** From another run, a watch time only replaces a timed one if it is 2% faster.
- **A big step is asked about once.** If a stretch is more than 3% faster than the best of the past year: "7:05 for a mile, 26 s faster. Was it measured right? A track or a steep downhill can fool the watch." *It's right* or *Not a record*. Until then it isn't shown as a best. With no result in the past year, the best ever is the comparison. A new run that Health doesn't mark as indoor or outdoor is asked about too, because it may be a treadmill.
- **Old runs mostly answer it themselves.** Years of runs come in at once, and nobody remembers each one. So a big step in a run that was more than 7 days old when the app first read it counts without a question, if another run or a typed time within a year of it was about as fast. An error of the watch hardly ever comes twice. One that stands alone is still asked about, only on its own page in Progress.
- **Old runs of an unknown place are one question.** An older app may not have said whether a run was indoors. For all runs that were more than 7 days old when the app first read them, Progress asks once: "12 older runs don't say where they were. Were they outside?" with *Outside* and *Treadmill*, and neither is selected. Until then they don't count and aren't in any list. After *Outside* they follow the rule above, and after *Treadmill* they are in that list. Each of them has a button there to move it to the other one. Old runs that come in later are a new question.
- **Easy runs** are the easy and long ones, and those that nobody named and that weren't hard. One without a heart rate, a distance, or a known place isn't compared. Road and treadmill have a card each. With nothing to say, there is no card.
- **Walks and rides** are one card. For a break, walks count as training here, so that someone who only walks can have one too.
- **Longest run** is shown as history, without a next mark or a message. More distance is what the [cap](recommendation.md#quantities) is for.
- **How far back:** every run in Apple Health, newest first, in the background, only on the phone. The daily rules still use only the last 90 days.

## Jumps

None is shown until the user picks one.

| Name in the app | What it is |
| --- | --- |
| **Jump, arms swinging** (Abalakov) | Dip and jump up, arms free |
| **Jump, hands on hips** (countermovement jump, CMJ) | The same with the hands on the hips all the time |
| **Broad jump** | Forward from standing, two feet, from the line to the nearest heel |
| **Running jump,** off one foot or two ([step 51](plan.md#51-jumps-with-a-run-up)) | Up, after a run-up. Two kinds, by the highest touch minus the standing reach |

- **Never compared with each other, or across ways of measuring.** Each kind has one line for each method: phone app, mat, tape, reach on a wall. A new method starts a new line.
- **Typing one in is the main way:** kind, height, done. The last kind, unit and method are filled in.
- **How to do it,** always there to read: warm up 5 minutes, then a few easy jumps. Three tries with about a minute between them. Same shoes, floor and way of measuring. Land with the legs as straight as at takeoff. The best one counts. The first two days are practice.
- **What change is real.** The best is the best by any 1 cm, but "up" or "down" needs 5%.
- **Not a sign of tiredness.** In distance runners a hard run often makes the next jump *higher*. So jumps never enter the [recovery score](recommendation.md#recovery-score) or any daily rule.

## Safety

**Nothing has to be tested, ever, and the app never suggests a test by itself.** Most records come from ordinary training.

Someone who wants one can ask for a **test day**. It never adds a session. It takes the place of a hard thing that was planned, so distance, spacing and rest rules cover it as they are.

| Test | Needs first | Takes the place of |
| --- | --- | --- |
| **Rep test:** as many good reps as you can, leaving one, up to 10 | 8 sessions of that exercise, the last 2 without a miss | The top set, or the last set |
| **Time trial:** 1 km, mile, 5K or 10K | [Quality is due](recommendation.md#starting-something-new), and 2 quality runs in the last 28 days | The week's quality run. With the warm-up it has to fit `run_cap` |
| **Sprints:** 100 to 400 m, 4 at most, with full rest | The same, with quick 30-second parts in at least 3 runs of the last 28 days | The week's quality run. The first time at about 80%, the next at 90% |
| **Jumps:** 3 tries, 10 jumps at most in all | 2 or more runs or lifts in 4 of the last 6 weeks | Nothing. They come after the warm-up on a day with a leg lift or a quality run |

- **At most one test in 28 days** of each kind.
- **No single as heavy as possible is ever planned.** One the user does anyway is logged and counts.
- **The first sprint or jump test** shows one line: "If a doctor told you to avoid hard running or jumping, or your bones are thin, leave this out."

**Not offered, and taken out if already planned:**

- ill, or any emergency sign
- 2 caution points or more
- the 14 days before a race, and the easy days after it
- the first 28 days back after 14 days or more off
- **sprints and jumps:** any open sore spot in the back, hips, legs or feet, whatever its state, or one that settled less than 28 days ago. After a bone injury, not before the engine allows quality again. A visit that says "no speed" rules out both
- **time trial:** the same as for a quality run
- **rep test:** an open sore spot in an area that exercise loads high, a light day, a cut

A test that drops out is gone, like a missed easy run. The user can ask again.

**A result can always be typed in,** whatever the state, because it happened.

**Set over a limit.** This is a run past the day's distance cap, a hard effort on an easy day, anything with the area at `stop` or `worse`, or with pain over its limit during it or the next morning. It is in the list, with its date, and it is the best on the card if it was the fastest or heaviest. But there is no message and no "new best", and no next mark is worked out from it.

## What the app must never do

- Count days or weeks in a row, or count records.
- Remind anyone that a record is old, close or due.
- Compare with other people, with an age group or with "average".
- Show a lower result in red, or call it lost.
- Offer a test on its own, or a second try after a bad one.
- Let a record, a next mark or a pin change a pick, a weight, a distance or a limit.

## Where it shows

| Place | Content |
| --- | --- |
| **History, "Progress" on top** | The cards: the pinned one first, then what was done most in the last 28 days. At most 5, then "All". "Add a result". The pin is on the card's own page. "Show jumps" and "Which cards" are in Settings. Every card shows until the user hides it, and a jump once one was typed in. Adding a result to a hidden card shows it again |
| **One exercise or distance** | One sentence, the line over time, bests with dates, each point with how it was measured. A chart needs three points. Edit and delete for typed ones, "Not a record" for the others |
| **Add a result** | What, number, done. Behind "More": day, race or not, how measured, a note |
| **Phone, after a run or lift** | Under the summary, "New best: 5 reps at 82.5 kg" or "Best mile in a year: 7:31". Just below it, "Save as a record" starts on |
| **Watch, Run done and the lift summary** | Only the line. The phone asks. No extra screen, tap or haptic on the watch |

**Dates** show the year when it isn't this one. **A long list** starts with the newest 20 results and "Show all", and the chart has dots for up to 60 points. **Delete** asks once more.

**When the line appears:** only if the result beats the old one by its margin, nothing was over a limit, and there were results on at least 2 earlier days. One typed or imported result from an earlier day is enough history instead of the 2 days, but not for jumps, where the first two days are practice. One a workout, the biggest. It is under a workout for 7 days, so nothing old ever brings one. The same exercise or distance at most once in 14 days. One that was held back on every day of its week, by being ill or a sore spot, doesn't count for that. With an open sore spot, the check-in comes first.

**The switch is the choice,** however the page is left. Left alone, it counts as yes. Switched off, it gives the same answer as "Not a record" in Progress. On again, or "Undo" there, brings back what was said before, so a time that was called right isn't asked about again. The workout and its sets or time stay in the log. Progress lets you change the answer later.

**A time that looks too fast** gets only "Was it measured right?" Neither answer is selected. Leaving it unanswered keeps it out of the records, even after the app closes.

**In past weeks** the cell of that workout can carry one small mark. A week without marks looks just as complete: no empty place for one, no count, no different size or color.

## Settings

Every number on this page is judgment, except these:

- **Supported by a study below:** estimates only from sets of up to 10 reps.
- **The idea has evidence, the number is ours:** the "about the same" bands, the 2% for an official time, the 1 km minimum for a stretch, and the first two days as practice.

Three more: a new best has to win by 1% for a watch time and 1 cm for a jump, and a time that nobody can run is an error: faster than 2:10 a km from 1 km up, and for a typed time over less, faster than 1:30 a km. A sprint is much faster than any longer run, so it has a limit of its own, only against typing errors. The names are in `RecordConfig`.

## For builders

### Data

```sql
run_effort (id, workout_uuid, day, method_version, trusted, indoor, efforts_json)
           -- one row a run. efforts_json: [{what, seconds}], such as run_mile
result     (id, day, what, value_milli, unit, reps, method, race, workout_uuid,
            exercise_id, source, source_key, note)
```

| Kind | Written by | Merge |
| --- | --- | --- |
| `run_effort`, fixed ID from the workout | Phone, when it reads a run. Worked out again if the method changes | Later edit wins. Deleted when the run leaves Health |
| `result`, random ID. From a file: fixed ID from `source` and `source_key` | Phone, by hand or from a file. Later also from [video](measuring.md#jumps-from-video) | Later edit wins. Can be deleted |

- **`what`** is a fixed name: `run_100m`, `run_200m`, `run_400m`, `run_800m`, `run_1k`, `run_mile`, `run_5k`, `run_10k`, `run_half`, `run_marathon`, `jump_abalakov`, `jump_cmj`, `jump_broad`, or `lift_` and an exercise from the built-in list. From release 3, `exercise_id` links it to the user's own exercise.
- **`value_milli` and `unit`:** a whole number of thousandths of what was typed (`s`, `cm`, `in`, `kg`, `lb`), never converted in storage.
- **`method`:** `race_clock`, `hand_timed`, `watch`, `treadmill`, `tape`, `wall_reach`, `mat`, `phone_app`, `own_video`, `lifted`, `other`.
- **Bests are never stored.** They are worked out from `run_effort`, `result` and the lift log.
- **"Not a record" and "It's right"** are an `answer`: question `not_a_record`, true or false. For a run it is about the workout, with all its distances. For a lift it is about that exercise in that lift (the ID of the `session_exercise`), so the other exercises keep their bests. The last one counts, and any other value takes the answer back.
- **Where old runs were** is an `answer` too: question `run_place`, with `{place, runs}`. `place` is `outside` or `treadmill`, and anything else takes it back. `runs` has the IDs of the workouts, 200 at most in one answer. What Health says about a run always comes first.
- **Which cards and the pin** are an `answer` for good: question `progress_cards`, with `{pinned, hidden, jumps}`. `CardChoice` reads and writes it. `pinned` and `hidden` have names of cards, such as `run_5k`, `easy_runs` or `lift_` and the ID of an exercise. The last one counts.
- **Last unit and method** will be settings in `config`.
- **What was said in the last 14 days** isn't saved either. It follows from the results of the last 90 days, worked out again in their order, so it is the same after a restart. The day that counts is the first one of its week on which the line could be seen.
- **Nothing waits for records.** `RecordReading` reads what they come from in many short parts, so a set, a pick or a check-in gets in between. If something was saved meanwhile, it reads again. Until then a part of that can be missing on the screen, and only there: nothing is saved from it. There is one pass at a time and at most one more after it, and during a long read of Health one every 10 seconds.
- **A test day** is `spec` on a planned quality run or lift, not a new kind of session. `decide` gets nothing else from this page.
- **Test that must hold:** a pick is the same with and without any records.

**Needed in storage version 1 (step 4),** because changing an existing kind later costs more. The phone writes both in step 6:

| Field on `workout` | From | Why |
| --- | --- | --- |
| `indoor`, optional true or false | [`HKMetadataKeyIndoorWorkout`](https://developer.apple.com/documentation/healthkit/hkmetadatakeyindoorworkout). Left out if Health doesn't say | A treadmill run never sets a road best |
| `active_min`, optional number | The workout's [`duration`](https://developer.apple.com/documentation/healthkit/hkworkout/duration), without pauses | Easy pace over time |

### Reading runs

- The method is in [learnings.md](learnings.md#run-efforts). A stretch exists only if the run's own distance covers it.
- No new permission and no routes, so the app can't see that a run was on a track.
- Runs older than 90 days are [here too](architecture.md#everything-older), so they get their `run_effort` rows in the same way. [Duplicates](architecture.md#duplicates-and-other-apps) are found the same way.
- One run at a time, safe to stop. Old runs coming in cause no message.
- A run whose samples are missing or don't add up has no times. It is read again at each opening of the app on the first 3 days, then only when distances came in for its day, which is looked at once a day, and after "Read Apple Health again".
- A run that Health gives an error for, or doesn't have, is tried 3 times, after all the others. It holds up nothing: after the first try the other runs get their lines.
- Nothing is said about any run until every run in Health was looked at, because an older one may have been faster.
- A run that the user left out, or whose distance they called wrong, has no result.
- Best stretches come from the phone. The watch has no `run_effort`, so it shows no line about a record yet.

### Reading a jump file

Some jump apps save results as a CSV file with undocumented columns. So this is built only after someone has looked at a real file: names of the columns, unit, date format, and whether other people are in it.

- Next to the [StrongLifts reader](architecture.md#importing-stronglifts-history): preview, count of rows not read, undo as a batch.
- `source_key` is the date and time, the kind of jump and the height, so a second import adds nothing. A typed result of the same day, kind and height within 0.5 cm is shown as a likely duplicate, and left out by default.
- If the file holds other people, the user picks their own name once. Other rows are skipped and names are never stored.
- Unknown kinds of jump are listed and skipped, never guessed.

## Evidence

Read as full text or abstract. Solid for how much lifts and jumps vary from day to day, and that watches measure short and curved distances badly. Weak for one person at home. Nobody has tested cards like these.

- **Goals** help people be more active ([McEwan 2016](https://pubmed.ncbi.nlm.nih.gov/26445201/), 45 studies). For beginners, open goals work about as well as set ones, or better ([Hawkins 2020](https://eld.bl.uk/catalog/100104469585_0x000001), abstract; [Goddard 2026](https://pubmed.ncbi.nlm.nih.gov/41197756/), where steps then fell faster).
- **Lifts.** A tested max varies by a median of 4.2% from day to day ([Grgic 2020](https://pubmed.ncbi.nlm.nih.gov/32681399/)). Estimates hold up to about 10 reps ([Reynolds 2006](https://pubmed.ncbi.nlm.nih.gov/16937972/)). In 83 older people who tested a true max, the two who got hurt had never lifted before ([Shaw 1995](https://pubmed.ncbi.nlm.nih.gov/8542534/)).
- **Age.** Runners slowed by about 0.7% a year from their best ([Lepers 2021](https://pubmed.ncbi.nlm.nih.gov/33732172/)).
- **Watches.** An older Apple Watch measured 4% long on a track ([Gilgen-Ammann 2020](https://pmc.ncbi.nlm.nih.gov/articles/PMC7381051/)). Ten newer watches were 0.8 to 12% off ([2024 comparison](https://www.mdpi.com/1424-8220/24/14/4675)). Apple's Workout app knows a track in [some countries](https://www.apple.com/watchos/feature-availability/) ([guide](https://support.apple.com/HT210385)).
- **Jump heights.** Swinging the arms adds roughly 20 to 40% ([Slinde 2008](https://pubmed.ncbi.nlm.nih.gov/18550985/), [Vaverka 2016](https://pubmed.ncbi.nlm.nih.gov/28149409/)). One person varies by about 2 to 5% ([Markovic 2004](https://pubmed.ncbi.nlm.nih.gov/15320660/), [Rodríguez-Rosell 2017](https://pubmed.ncbi.nlm.nih.gov/27172267/)). Active men needed no practice ([Moir 2004](https://pubmed.ncbi.nlm.nih.gov/15142028/)), but ordinary adults jumped 12 cm further the second time ([Marin-Jimenez 2024](https://pmc.ncbi.nlm.nih.gov/articles/PMC11369318/), broad jump). Devices don't agree with each other ([Soler-López 2022](https://pubmed.ncbi.nlm.nih.gov/36501772/)).
- **Jump apps** agree well with lab equipment ([Gençoğlu 2023](https://pmc.ncbi.nlm.nih.gov/articles/PMC10656545/), 21 studies, several by the app's developer). 95% of heights were between 3.3 cm under and 2.3 cm over ([Yang 2026](https://pubmed.ncbi.nlm.nih.gov/41586013/)). My Jump Lab [exports CSV](https://apps.apple.com/us/app/my-jump-lab/id1554077178).
- **Jumps and tiredness.** An average of several jumps shows it better than the best one ([Claudino 2017](https://pubmed.ncbi.nlm.nih.gov/27663764/)). In distance runners it isn't a useful guide ([García-Pinillos 2021](https://pubmed.ncbi.nlm.nih.gov/34868437/)).
- **Sprints.** Age and an earlier strain are the strongest risks for hamstring ([Green 2020](https://pubmed.ncbi.nlm.nih.gov/32299793/)) and calf strains ([Green 2017](https://pubmed.ncbi.nlm.nih.gov/28259848/)). In football, less fast running before went with more hamstring strains ([Moreno-Pérez 2024](https://pubmed.ncbi.nlm.nih.gov/36896682/)). So nobody goes from easy running to a flat-out 100 m here. How many weeks are enough is judgment.

**Not confirmed:**

- How often Apple Watch saves a distance sample during a run, and how exact current models are under 1 km or on a treadmill.
- Whether a Track workout leaves its [lap length](https://developer.apple.com/documentation/healthkit/hkmetadatakeylaplength) in Health. If it does, 400 and 800 m could come from laps later.
- The format of a jump app's file. HealthKit has no type for jump height, so Health isn't a way in.
