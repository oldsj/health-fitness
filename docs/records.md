# Records and progress

How the app shows that training is going somewhere, also for someone with no race and no goal. The part down to [Settings](#settings) takes about ten minutes. After it come details for builders, worked examples and the evidence.

1. **Your best** at each lift, each running distance and each jump you care about, with its date and how it was measured.
2. **How you've changed** over the last weeks, up or down, in one plain sentence.
3. **One next mark** within reach, worked out from your own numbers. Nothing to set up.

**Training makes the records. Records never pick the workout,** never make a day harder, and never get around a limit.

[recommendation.md](recommendation.md) has the training rules, and its terms are used here.

## Progress without a goal

For each thing the user does or picks, a card with at most three lines:

| Line | What it says | Example |
| --- | --- | --- |
| **Best** | The best ever, its date and how it was measured. If it's over a year old, the best of the past year comes first | "Mile 7:31, May, from your watch" |
| **Lately** | Now against about 8 weeks earlier, in words. "About the same" is a normal answer | "Easy runs are 4% faster at the same heart rate" |
| **Next** | The next mark, if there is one | "Next: 7:25" |

**A race takes the place of the next mark** while there is one. Nothing says that a goal is missing when there isn't.

### Lately

| What | Now | Before | "About the same" |
| --- | --- | --- | --- |
| A lift | Best estimated max of the last 28 days | The same, 8 weeks earlier (days 57 to 84) | Within 3% |
| Easy runs, and walks | Middle pace of the last 28 days, from at least 3 of 20 minutes or more | The same, 8 weeks earlier, if the middle heart rates are within 5 beats | Within 2% |
| A running distance | Best of the last 84 days | Best of the 84 days before | Within 2% |
| A jump, one way of measuring | Best of the last 28 days | The same, 8 weeks earlier | Within 5% |
| Walks and rides together | Minutes a week over the last 28 days | The same, 8 weeks earlier | Two amounts, no verdict |

- With a shorter history, the first result that is at least 28 days old stands in for "before". Until there is one, the line is left out.
- **Easy pace is the line for someone who runs and never races.** Records come rarely then, but the same effort getting faster shows within weeks. Heat and hills change it too, and the page says so.

### The next mark

| What | Next mark |
| --- | --- |
| **A lift** | The next weight the lifting rules plan anyway, if it's heavier than last time. There is no second number to chase |
| **1 km, mile, 5K, 10K** | The next round time at least 0.5% faster than the best of the *last 84 days*, not the best ever. Steps: 5 s, 5 s, 15 s, 30 s |
| **Half and marathon** | None. Those come from races |
| **A walk or a ride** | The next 5 minutes above the longest of the last 28 days |
| **A run-walk start** | Next week's pattern from the plan: "Run 2, walk 1" |
| **A jump** | None. A sensible step is smaller than the normal scatter |

It is on the card and nowhere else: not on Today, not on the watch, never as a message. Passing it brings the next one, without a word if the user doesn't look.

**It goes away** while its area is `stop` or `worse`, when ill, in the first 28 days back after 14 days or more off, and for lifts during a [cut](food-and-weight.md#a-cut-or-a-gain). It comes back by itself, from what the user does then.

### When nothing goes up

| Time | What the card says |
| --- | --- |
| **Beginner, no records** | The first result is "Your starting point". From the third day with a result, a better one is a new best. "First 5K here" is said once for each distance |
| **A cut** | "Holding 80 kg for 5 is the job right now." Holding within 3% is shown as the good result it is |
| **Sore spot** | "Paused while your knee settles." No comparison for anything that loads that area |
| **Back after a break** | The old best stays on top, with its date. "Lately" starts again from the first result after the break |
| **Years later** | Past year comes first and gets its own new bests: "Best in a year". The best ever stays below it and is never the comparison |
| **Just lower** | "Lower than in October." One neutral line, with a reason only if the app knows one: "You ran less in November." No color |

### Working on one thing

The user can pin one card: "the squat", "a faster mile", "more walking". **A pin is only shown first. It never changes the plan.** What the plan already does for it is said once, with a way to change it:

| Pinned | What is said |
| --- | --- |
| A lift | "It goes up by itself each time you make your sets. It's in workout A only. Put it in B too to do it twice as often" |
| A mile or 5K, no date | "Your weekly quality run is what helps most." With none in the week: "One quality run a week would help. Change your week?" |
| A distance, with a date | Add it as a [race](recommendation.md#goals-and-the-race-plan). A time trial on your own counts as one. That is the only way to a build-up |
| A jump | "Leg lifts help. Nothing is planned for it" |

So there is one goal engine, the one for races, and it isn't copied here.

## Lifts

- **Every exercise has its own records.** A front squat and a back squat are two exercises. Nobody is told which lifts are major: the cards start with the *main* exercises of the user's own workouts (the first two of each, as in [Time budget](recommendation.md#time-budget)), and the user can show or hide any.
- **What was lifted and what is estimated stay apart:**

| | What it is | Sets a record |
| --- | --- | --- |
| **Rep best** | The heaviest weight lifted for at least 1, 3, 5, 8 and 10 reps. A set of 5 counts for 3 and 1 too | Yes |
| **Reps at a weight** | The most reps at one weight | Yes |
| **Estimated max** | Weight × (1 + reps ÷ 30), from sets of up to 10 reps. For a line over time | No. The chart names the set it came from |

- **What counts:** work sets, top sets and back-off sets as logged. Not warm-ups, and not light days.
- **Added weight** is the record for pull-ups and dips, and less help is better for assisted ones. Dumbbells are per hand. A machine is only comparable with itself.
- **Imported lifts** count like any other and are marked. They never cause a "new best" message.
- **Left out on purpose:** the total of three lifts, which only helps people who compete, and strength for body weight, which would make losing weight look like getting stronger. It would also need body weight, which [stays on the phone](food-and-weight.md#privacy).

## Runs

**Distances:** 100, 200, 400 and 800 m, 1 km, mile, 5K, 10K, half and marathon. Only the ones with a result are shown.

| Where a time comes from | Distances | Label |
| --- | --- | --- |
| **Typed:** race clock, or timed by hand on a track | All | "Race" or "Timed by hand" |
| **Best stretch** inside any outdoor run, from the watch | 1 km to marathon | "From your watch" |
| **Treadmill,** typed or from the watch | 1 km and longer | "Treadmill". Its own list, never mixed with the road |

- **Under 1 km, only a typed time counts.** A position can be [about 5 m off](https://www.gps.gov/gps-accuracy) even under an open sky, at both ends, which is a lot of 100 m. Even whole laps of a track are measured badly unless the watch knows it's on one. A lap button or a stopwatch on a marked track is better than any of that.
- **A stretch uses the clock, not moving time.** A stop counts, so pausing can't make a record.
- **An official time wins for its own race.** A watch that measured a 10K as 10.15 km would claim a time 1.5% faster. From another run, a watch time only replaces a timed one if it is 2% faster.
- **A big step is asked about once.** If a stretch is more than 3% faster than the best of the past year: "7:05 for a mile, 26 s faster. Was it measured right? A track or a steep downhill can fool the watch." *It's right* or *Not a record*. Until then it isn't shown as a best. With no result in the past year, the best ever is the comparison. A run that Health doesn't mark as indoor or outdoor is asked about too, because it may be a treadmill.
- **Longest run** is shown as history, without a next mark and without a message, because more distance is what the [cap](recommendation.md#quantities) is for.
- **How far back:** every run Apple Health has, newest first, in the background, and only on the phone. The daily rules still use only the last 90 days. Runs with only a total and no samples give no stretches.

## Jumps

Three kinds. None is shown until the user picks one.

| Name in the app | What it is |
| --- | --- |
| **Jump, arms swinging** (Abalakov) | Dip and jump up, arms free. The original test also used a tape at the waist |
| **Jump, hands on hips** (countermovement jump, CMJ) | The same with the hands on the hips all the time |
| **Broad jump** | Forward from standing, two feet, from the line to the nearest heel |

- **Never compared with each other.** Swinging the arms adds roughly 20 to 40%.
- **Never compared across ways of measuring.** Each kind has one line for each method: phone app, mat, tape, reach on a wall. A new method starts a new line.
- **Typing one in is the main way:** kind, height, done. The last kind, unit and method are filled in. Two taps and a number.
- **From a file.** Some people measure with a phone app such as My Jump Lab, which can save its results as a CSV file. Its columns aren't documented, so [step 30](#steps) reads one only after someone has looked at a real file. Typing works without it.

**How to do it,** shown once and always there to read: warm up 5 minutes, then a few easy jumps. Three tries with about a minute between them. Same shoes, same floor, same way of measuring. Land with the legs as straight as at takeoff. The best one counts. The first two days are practice.

**What change is real.** The same person varies by about 2 to 5% from day to day. So the best is the best by any 1 cm, but "up" or "down" needs 5%: about 2 cm on a 40 cm jump, and 10 cm on a 2 m broad jump.

**Not a sign of tiredness here.** Teams use jump height that way, mostly the average of several tries on good equipment. In distance runners it doesn't work: a hard run often makes the next jump *higher*. So it never enters the [recovery score](recommendation.md#recovery-score) or any daily rule.

## Safety

**Most records come from ordinary training.** A heavier top set, a good stretch in a quality run, a race. Nothing has to be tested, ever, and the app never suggests a test by itself.

Someone who wants one can ask for a **test day**. It never adds a session. It takes the place of a hard thing that was planned, so distance, spacing and rest rules cover it as they are.

| Test | Needs first | Takes the place of |
| --- | --- | --- |
| **Rep test:** as many good reps as you can, leaving one, up to 10 | 8 sessions of that exercise, the last 2 without a miss | The top set, or the last set |
| **Time trial:** 1 km, mile, 5K or 10K | [Quality is due](recommendation.md#starting-something-new), and 2 quality runs in the last 28 days | The week's quality run. With the warm-up it has to fit `run_cap` |
| **Sprints:** 100 to 400 m, 4 at most, with full rest | The same, with quick 30-second parts in at least 3 runs of the last 28 days | The week's quality run. The first time at about 80%, the next at 90% |
| **Jumps:** 3 tries, 10 jumps at most in all | 2 or more runs or lifts in 4 of the last 6 weeks | Nothing. They come after the warm-up on a day with a leg lift or a quality run, which is already spaced |

- **At most one test in 28 days** of each kind.
- **No single as heavy as possible is ever planned.** A set of 3 to 10 tells the same story. A single the user does anyway is logged and counts.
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

**Set over a limit.** A run past the day's distance cap, a hard effort on an easy day, anything with the area at `stop` or `worse`, or with pain over its limit during it or the next morning: it's in the list, with its date. No message, no "new best", and no next mark is worked out from it. If it's the fastest or heaviest, it's still the best on the card, because it happened.

## What the app must never do

- Count days or weeks in a row, or count records.
- Remind anyone that a record is old, close or due.
- Compare with other people, with an age group or with "average".
- Show a lower result in red, or call it lost.
- Offer a test on its own, or a second try after a bad one.
- Let a record, a next mark or a pin change a pick, a weight, a distance or a limit.

## Where it shows

The look is designed separately. This is what each place says.

| Place | Content |
| --- | --- |
| **History, "Progress" on top** (the tab comes in release 2 with only this) | The cards: the pinned one first, then what was done most in the last 28 days. At most 6, then "All". "Add a result" |
| **One exercise or distance** | One sentence, the line over time, bests with dates, each point with how it was measured. A chart needs three points. Edit and delete for typed ones, "Not a record" for the others |
| **Add a result** | What, number, done. Behind "More": day, race or not, how measured, a note |
| **Phone, after a run or lift** | One line under the summary: "New best: 5 reps at 82.5 kg", or "Best mile in a year: 7:31" |
| **Watch, Run done and the lift summary** | The same line, in place of nothing else. No extra screen, tap or haptic |
| **Setup** | No question. Bests are found in Health. "Show jumps" and "Which cards" are in Settings |

**When the line appears:** only if the result beats the old one by its margin, there were results on at least 2 earlier days (or an older one was typed or imported, which doesn't apply to jumps, where the first two days are practice), and nothing was over a limit. One a workout, the biggest. The same exercise or distance at most once in 14 days, so that someone adding weight every week doesn't read it every time. The chart always has all of them. With an open sore spot, the check-in comes first and the line after it.

**In the stack.** The week's cells that pile up can carry a small mark on the cell of the workout in which a best was set, one at most. It's a note about that workout, like "race", and it says which one when tapped. A week without marks looks just as complete: no empty place for one, no count, no different size or color.

## Steps

| Step | Builds | Release | Size |
| --- | --- | --- | --- |
| [27](plan.md#27-record-rules) | The rules on this page as pure code: best stretch, what counts, lately, next mark | 2, can start today | 1 pull request |
| [28](plan.md#28-record-storage) | Two tables, sync rules, export | 2, can start today | 1 small one |
| [29](plan.md#29-records-on-the-phone) | Reading old runs, typing a result, the cards, the line after a run | 2 | 2 |
| [23](plan.md#23-history-charts-phone-view-of-a-lift) | Lift cards, now with rep bests from logged and imported sets | 3 | As planned, a little more |
| [30](plan.md#30-test-days-and-jump-files) | Test days, and jump results from a file | 4 | 2 small ones |

Until step 23, lift bests can be typed in.

## Settings

**E** is supported by a study below, **J** is judgment, and "E/J" means the idea has evidence but the number is ours.

| Setting | Default | |
| --- | --- | --- |
| `now_days`, `before_days` | 28; days 57 to 84 | J |
| `best_effort_days` | 84, as for race predictions | J |
| `same_lift` / `same_pace` / `same_time` / `same_jump` | 3% / 2% / 2% / 5% | E/J |
| `pace_hr_match`, `pace_min_runs` | 5 beats, 3 runs of 20 minutes | J |
| `next_min_gain`, steps | 0.5%; 5, 5, 15, 30 s | J |
| `next_walk_ride` | 5 minutes | J |
| `official_margin` | 2% | E/J |
| `ask_over` | 3% | J |
| `stretch_min_m` | 1,000 m | E/J |
| `fastest_pace` | 2:10 a km. Anything faster is an error | J |
| `watch_margin` / `jump_margin` | 1% / 1 cm | J |
| `est_max_reps` | 10 | E |
| `first_days` | A new best from the 3rd day with a result | E/J |
| `line_gap_days` | 14 | J |
| `test_gap_days` | 28 | J |
| `rep_test_sessions` | 8 | J |
| `leg_quiet_days` | 28 | J |
| `long_break_days`, `back_days` | 14, 28 | J |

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
| `result`, random ID. From a file: fixed ID from `source` and `source_key` | Phone, by hand or from a file | Later edit wins. Can be deleted |

- **`what`** is a fixed name: `run_100m`, `run_200m`, `run_400m`, `run_800m`, `run_1k`, `run_mile`, `run_5k`, `run_10k`, `run_half`, `run_marathon`, `jump_abalakov`, `jump_cmj`, `jump_broad`, or `lift_` and an exercise from the built-in list (`lift_squat`). From release 3, `exercise_id` links it to the user's own exercise, mapped once like an import.
- **`value_milli` and `unit`:** a whole number of thousandths of what was typed (`s`, `cm`, `in`, `kg`, `lb`), never converted in storage. 29:40 is `1780000, s`.
- **`method`:** `race_clock`, `hand_timed`, `watch`, `treadmill`, `tape`, `wall_reach`, `mat`, `phone_app`, `own_video`, `lifted`, `other`.
- **Bests are never stored.** They are worked out from `run_effort`, `result` and the lift log, so a correction anywhere is a correction everywhere.
- **"Not a record" and "It's right"** are an `answer`: question `not_a_record`, the workout, true or false. The last one counts, so it can be undone. A wrong lift set is corrected in the log.
- **Which cards, the pin, last unit and method** are settings in `config`. "Said once" is a `notice`.
- **A test day** is `spec` on a planned quality run or lift. There is no new kind of session.
- `decide` gets nothing from this page except a planned test in `spec`, and drops it by the list above. **Test that must hold:** a pick is the same with and without any records.

**Needed in storage version 1 (step 4),** because changing an existing kind later costs more than adding a new one:

| Field on `workout` | Type | From | Why |
| --- | --- | --- | --- |
| `indoor` | Optional true or false | [`HKMetadataKeyIndoorWorkout`](https://developer.apple.com/documentation/healthkit/hkmetadatakeyindoorworkout). Left out if Health doesn't say | A treadmill run never sets a road best |
| `active_min` | Optional number | The workout's [`duration`](https://developer.apple.com/documentation/healthkit/hkworkout/duration), without pauses | Easy pace over time. End minus start includes every red light |

The phone writes both in step 6. `run_effort` and `result` are new kinds, so they can come in their own migration without touching what exists.

### Reading runs

- The best stretch is the one in [learnings.md](learnings.md#run-efforts), for 1 km, mile, 5K, 10K, half and marathon. A stretch exists only if the run's own distance covers it, so a marathon measured as 42.1 km gives none, and the race time is typed.
- Permissions don't change: workouts and distance are already read. No routes, so the app can't see that a run was on a track, and asks instead.
- Runs older than 90 days get a `run_effort` row and no `workout` row. [Duplicates](architecture.md#duplicates-and-other-apps) are found the same way.
- One run at a time, newest first, safe to stop. A best that changes while old runs come in causes no message.

### Reading a jump file

Only after someone has looked at a real file, which takes a minute: save the CSV, open it, and note the names of the columns, the unit, how the date looks, and whether other people's results are in it.

- Next to the [StrongLifts reader](architecture.md#importing-stronglifts-history): preview, count of rows not read, undo as a batch.
- `source_key` is the date and time, the kind of jump and the height, so a second import adds nothing. A typed result of the same day, kind and height within 0.5 cm is shown as a likely duplicate, and left out by default.
- If the file holds other people, the user picks their own name once. Other rows are skipped and names are never stored.
- Unknown kinds of jump are listed and skipped, never guessed.

## Worked examples

All invented. Each is a test case.

**B1. Beginner, no records.** Priya starts squatting: 3 × 8 at 30, 32.5 and 35 kg on three days. → Day 1: "Your starting point: 8 at 30 kg". Day 2: nothing. Day 3: "New best: 8 reps at 35 kg". Next: 37.5 kg, the plan's own next weight. The week after, 37.5 is in the chart, with no line, because day 3 was under 14 days ago.

**B2. Lifter without a goal.** Best bench sets: 80 kg × 5 on day 70 before today, 82.5 × 5 last week. → Rep best 82.5 for 5, 3 and 1. Estimated 93.3 then and 96.3 now: up 3.1%, so "Up 3% since October". Then 85 × 3: estimated 93.5. → Rep best for 3 and 1 is 85, for 5 stays 82.5. "Now" stays 96.3, the best of 28 days.

**B3. Runner, no race.** 5K best of the last 84 days 29:40. → Next: 0.5% faster is 29:31, so **29:30**. A mile of 8:12 → 8:09.5 → **8:05**. All-time 5K 24:10 from six years ago: shown below, never as the next mark.

**B4. Easy runs only.** Middle pace of 7 easy runs 6:50 a km at 141 beats. Eight weeks earlier 7:08 at 143. → 4.2% faster, heart rates within 5: "Easy runs are 4% faster at the same heart rate". At 150 beats eight weeks earlier: the line is left out.

**B5. Walker.** Longest walk of the last 28 days 42 min → Next: **45 min**. After 45 → 50. Walks: "95 minutes a week, 70 in October". With a knee at `worse`: no next mark.

**B6. Track.** Best mile of the past year 7:31. A run of laps gives 7:09. → 4.9% faster, over 3%: asked. The user taps *Not a record*, and types 7:27, timed by hand. → Best mile **7:27, timed by hand**.

**B7. Race measured long.** 10K race, clock 50:20, watch 10.15 km. → The stretch says 49:35. Typing 50:20 as the race time replaces it. Two months later a training stretch of 49:50 → 1.0% faster, under 2%: the race stays the best.

**B8. Sore calf, wants to sprint.** Calf `managed`, mild. → No sprint and no jump test, and it says why: "Not yet. Sprints come back 28 days after your calf has settled." The user runs a 200 m anyway and types 33.4 s. → In the list, no line. The check-in that evening is over the limit: the pain rules act as always, and the result stays.

**B9. Only looks like a record.** Hands on hips, phone app: 37.6, 38.0, 37.2 cm on three days. Then 44.5 cm. → It was typed as arms swinging, so it starts its own line: "Your starting point". Two weeks later 38.6 with hands on hips → level with the best, because 0.6 cm is under 1 cm. Eight weeks later 40.2 → new best, and 5.8% over 38.0: "Up 6% since October".

**B10. Over the cap.** Cap 8.5 km. The user runs 12 km and passes 10K in 58:40, their fastest. → 58:40 is in the list with its date. No line, the 10K next mark stays as it was, and the longest run is 12 km as history. The daily rules treat the 12 km as they always do.

**B11. During a cut.** Squat 100 kg × 5 before it, 100 × 5 in week 6. → "Holding 100 kg for 5 is the job right now." No next mark, no rep test. The body weight is never mentioned.

**B12. A test that gives way.** Mile time trial planned on Thursday in place of the quality run. Slept 4 hours and recovery is low: 3 caution points. → Thursday is easy and the test is gone. If a day within 2 days fits, it holds a normal quality run, not the test.

## Evidence

Opened and read, as full text or the abstract, unless it says otherwise. **In short:** solid for how much lifts and jumps vary from day to day, and that watches measure short and curved distances badly. Fair for goals. Weak for what a single person at home can take from any of it. Nobody has tested cards like these.

**Moving toward something.** Setting goals helps people be more active, a medium effect over 45 studies ([McEwan 2016](https://pubmed.ncbi.nlm.nih.gov/26445201/)). A number isn't always better: in a 6-minute walk, people who weren't active yet went further with "see how far you can get" than with a set target, and active people the other way round ([Hawkins 2020](https://eld.bl.uk/catalog/100104469585_0x000001), abstract, 36 people). In a 6-week pilot, open goals raised steps about as much as set ones and felt better, but steps fell faster afterwards ([Goddard 2026](https://pubmed.ncbi.nlm.nih.gov/41197756/), 30 people). So beginners first see how far they've come, and the next mark is quiet.

**Lifts.** A tested one-rep max varies by a median of 4.2% from day to day, whatever the experience ([Grgic 2020](https://pubmed.ncbi.nlm.nih.gov/32681399/)). That is why "about the same" is 3% wide on the best of several sessions, and why one estimate proves little. Estimates hold up to about 10 reps ([Reynolds 2006](https://pubmed.ncbi.nlm.nih.gov/16937972/)). Testing a true max was mostly safe in 83 people of about 66, but the two who got hurt had never lifted before ([Shaw 1995](https://pubmed.ncbi.nlm.nih.gov/8542534/)).

**Getting older.** Forty runners who ran a marathon under 3 hours in five decades slowed by about 0.7% a year from their best ([Lepers 2021](https://pubmed.ncbi.nlm.nih.gov/33732172/)). A best ever becomes an unfair comparison within a few years.

**Watches.** On a 400 m track an older Apple Watch measured about 4% long, and in a forest it was off by about 7% ([Gilgen-Ammann 2020](https://pmc.ncbi.nlm.nih.gov/articles/PMC7381051/)). Ten newer watches over 4 km on a track were off by 0.8 to 12%, best in a track mode ([2024 comparison](https://www.mdpi.com/1424-8220/24/14/4675)). Apple's Workout app can recognize a running track in [some countries](https://www.apple.com/watchos/feature-availability/) ([guide](https://support.apple.com/HT210385)). It measures long on a track, so the pace looks too fast: that is why a big step is asked about.

**Jumps.**
- *Names and heights.* With arms swinging and a tape, heights had to be cut by about 25% to match hands on hips ([Slinde 2008](https://pubmed.ncbi.nlm.nih.gov/18550985/)). In elite volleyball players the swing added 38% ([Vaverka 2016](https://pubmed.ncbi.nlm.nih.gov/28149409/)).
- *Scatter.* 2.4 to 4.6% within a person over seven kinds of jump ([Markovic 2004](https://pubmed.ncbi.nlm.nih.gov/15320660/), 93 students), 1.5 to 4.8% in [Rodríguez-Rosell 2017](https://pubmed.ncbi.nlm.nih.gov/27172267/). Active men needed no practice days ([Moir 2004](https://pubmed.ncbi.nlm.nih.gov/15142028/)), but ordinary adults jumped 12 cm further at the second broad jump test ([Marin-Jimenez 2024](https://pmc.ncbi.nlm.nih.gov/articles/PMC11369318/), 410 people). So the first two days are practice for everyone.
- *Methods.* Valid devices still don't agree with each other, so stay with one ([Soler-López 2022](https://pubmed.ncbi.nlm.nih.gov/36501772/)).
- *Phone apps.* Over 21 studies, the My Jump apps agreed almost perfectly with lab equipment ([Gençoğlu 2023](https://pmc.ncbi.nlm.nih.gov/articles/PMC10656545/)). In 76 athletes, 95% of heights were between 3.3 cm under and 2.3 cm over a light-beam device ([Yang 2026](https://pubmed.ncbi.nlm.nih.gov/41586013/)). Several of the studies are by the app's own developer. Its [store page](https://apps.apple.com/us/app/my-jump-lab/id1554077178) says that it exports CSV.
- *Tiredness.* The average of several jumps shows fatigue better than the best one ([Claudino 2017](https://pubmed.ncbi.nlm.nih.gov/27663764/), 151 studies, mostly athletes). In distance runners jump height isn't a useful guide to load, and often goes up after a run ([García-Pinillos 2021](https://pubmed.ncbi.nlm.nih.gov/34868437/)).

**Sprints.** Age and an earlier strain are the strongest risks for hamstring injuries ([Green 2020](https://pubmed.ncbi.nlm.nih.gov/32299793/), 78 studies) and calf strains ([Green 2017](https://pubmed.ncbi.nlm.nih.gov/28259848/)). In professional football, less fast running in the weeks before went with more hamstring strains ([Moreno-Pérez 2024](https://pubmed.ncbi.nlm.nih.gov/36896682/)). So nobody goes from easy running to a flat-out 100 m here. How many weeks are enough is judgment.

**Not confirmed:**

- How often Apple Watch saves a distance sample during a run, and how exact current models are under 1 km or on a treadmill.
- Whether a Track workout leaves its lap length in Health. HealthKit has [a field for it](https://developer.apple.com/documentation/healthkit/hkmetadatakeylaplength). If it does, 400 and 800 m could come from laps later.
- The columns, units and date format of a My Jump Lab file, and whether that app writes to Apple Health or Shortcuts. HealthKit has no type for jump height, so Health isn't a way in.
- How small a change is real for one untrained person who jumps at home every few weeks. The studies are groups, mostly young and trained.
