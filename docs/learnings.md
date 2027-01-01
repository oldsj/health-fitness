# What the old dashboard taught us

The old dashboard (a web app fed by exports from Apple Health) got the *method* right and paid heavily for the *transport*. Keep its sleep-night rules, its habit of comparing each morning with your own recent nights, and its run-effort math. Drop almost all of its ingest code: an iPhone app that reads HealthKit directly does not have those problems, but it has new ones (locked phone, hidden permissions, deleted samples).

This file holds methods only. It has no readings, baselines or personal details, and nothing here should be filled in with real ones. All numbers below are algorithm settings.

How the app uses these ideas each morning is in [recommendation.md](recommendation.md).

| Part | Keep | Change |
| --- | --- | --- |
| Sleep nights | Gap-based sessions, longest one wins, dated by the local wake day, one source per night | Write one definition and use it everywhere |
| HRV | Only readings taken during sleep; also computed from beat-to-beat data | Use filtered RMSSD as the main number, SDNN as the fallback, never mixed |
| Resting heart rate | Own sleeping heart rate, not Apple's daily resting value | Average in 5-minute bins so uneven sampling doesn't skew it |
| Recovery score | Each input against its own recent baseline; "calibrating" until enough nights | New weights, sleep over four nights that can only lower it, floors and caps on the math (see recommendation.md) |
| Ingest | Idempotent writes, raw data kept until parsed, source stored with every sample | Read HealthKit with anchored queries; no export files, no upload tokens |
| Run efforts | Best stretches from 1 km to the marathon, from distance samples; Riegel predictions | Read samples from HealthKit; same checks on sample quality |
| Lifting history | One row per set | One-time private import, then lifts are logged in the app |

## Sleep nights

Everything else hangs off "which night was this?", so it needs one careful definition.

1. **Asleep** means Core, Deep, REM or unspecified asleep. Awake and In Bed do not count. In Bed overlaps the stages, so adding it up double counts.
2. Asleep segments no more than **2 hours** apart belong to the same sleep session. A longer gap starts a new one.
3. The **night** is the session with the most time asleep. Naps lose. A session with less than **3 hours** asleep is a night only if it ended before **noon** local time, so an afternoon nap never stands in for a missing night, and a 2.5-hour night that ended at 5 AM still counts. The other sessions of that date, from the same source, are kept as nap time. Only [the sleep part of the score](recommendation.md#recovery-score) uses it.
4. The night belongs to the **local date you woke up**, using the time zone at the wake time.
5. Start and end are the first and last asleep moments. Awake time before falling asleep and after the final wake is not part of the night's stages.
6. Use **one source per night**: the watch if it recorded that night, otherwise the next source in a fixed order. Never merge two sources' stages. The watch recorded that night if one of its sessions overlaps the longest one; a watch nap at another time doesn't count. If another source has at least **2 hours** more asleep for the same night, the one used missed part of it, for example because its battery died: keep its HRV and heart rate, but the hours asleep are unknown.
7. The window for HRV and heart rate runs from the start of sleep to the end, plus a short **wake grace** (a configured value), cut short if another sleep session starts.

Pitfalls we hit:

- **Two definitions lived side by side.** An older tile put stages on a date by checking whether they started before noon in UTC. Newer code used the local wake date. The two disagreed for late sleepers and while traveling. Write one function and call it from everywhere.
- **The wake grace was tuned on a handful of nights** to match another app's numbers. The doc and the code then drifted apart. The new app has nothing to match, so start with 0 and only add grace if short nights lose too many readings.
- **Watch source names contain a non-breaking space**, so a plain string compare fails. In the app, tell the watch by the sample's device or product type, not its name. Source names also often include the owner's first name: never log them or send them to the server.
- Travel makes one local day longer or shorter than 24 hours. Day math has to use calendar functions, not 24-hour steps.
- No night, or no readings in the window, must give "no data", never yesterday's value under today's date.

## HRV

Two numbers were tried.

| | SDNN (Apple's stored value) | RMSSD (computed from beats) |
| --- | --- | --- |
| Where from | `heartRateVariabilitySDNN` samples | `HKHeartbeatSeriesSample` beat times |
| Night value | Mean of readings in the window | **Median** of the readings' RMSSD |
| Why chosen | Easy, and closest to what another app showed | Standard in training research, less moved by one odd reading |
| Weakness | One noisy reading shifts the night | Needs clean-up of missed beats |

RMSSD steps, for each beat series:

1. Turn beat times into intervals.
2. Drop intervals outside 300–2,000 ms.
3. Drop an interval that differs by more than 20% from the last good one.
4. Never take a difference across a dropped interval or a marked gap.
5. Need at least 10 successive differences, or skip the reading.
6. RMSSD is the square root of the mean squared difference.

Then take the median across the night's readings.

Notes for the new app:

- **Apple has an RMSSD type too, and we don't use it.** `heartRateVariabilityRMSSD` came with iOS 27 and watchOS 27, in milliseconds. [Apple's page](https://developer.apple.com/documentation/healthkit/hkquantitytypeidentifier/heartratevariabilityrmssd) has only its name: not which watches fill it, when, or how it is worked out (looked up on 2026-12-23). So RMSSD comes from the beats, by the steps above, and SDNN is the fallback. To use it later, compare it with our own number on a real watch first. It would need its own read permission and its own baseline.
- Apple's older HRV value is SDNN, not RMSSD ([docs](https://developer.apple.com/documentation/healthkit/hkquantitytypeidentifier/heartratevariabilitysdnn)). The two are on different scales. Keep a separate baseline for each and never fill a gap in one with the other.
- The old app chose SDNN because it was trying to reproduce another app's figures. It matched most nights but not all, and no variant explained the rest. Don't spend time on that again.
- HealthKit gives the gap flag directly (`precededByGap`). The old code had to guess gaps from an export that left it out.
- The watch takes only a few readings a night, so a single night is noisy. Show the 7-night trend next to it.

## Sleeping heart rate

The old app used heart rate samples taken during asleep segments only, and kept three numbers: the mean, the lowest 30-minute mean, and the minimum. The mean fed the score.

- Don't use Apple's `restingHeartRate` for a morning decision. It is an estimate that is revised through the day, and the watch may delete and replace earlier values for today and yesterday ([docs](https://developer.apple.com/documentation/healthkit/hkquantitytypeidentifier/restingheartrate)). It is fine as a chart.
- One heart rate sample can hold a whole series of readings, and its own value is then only their average ([docs](https://developer.apple.com/documentation/healthkit/hkquantityseriessamplequerydescriptor)). Read the series, or a night looks like a handful of readings.
- The watch samples more often when you move. A plain mean of samples leans toward restless periods. Average inside 5-minute bins first, then average the bins.

## The old recovery score

In short: how far were last night's HRV, sleeping heart rate and sleep from your own recent normal, blended into 1–100.

1. Baseline: the last 60 **nights with data**, not counting today.
2. For each input, z = (today − baseline mean) ÷ baseline standard deviation. HRV used its natural log. Heart rate had its sign flipped, so higher is better for all three. A standard deviation of 0 gave z = 0. Each z was cut off at ±3.
3. Composite = 0.5 × HRV + 0.3 × heart rate + 0.2 × sleep hours. If sleep was missing, the other weights were scaled up.
4. Score = 100 × Φ(composite + 0.52), kept within 1–100, where Φ is the normal curve's cumulative value. The 0.52 puts a normal night near 70.
5. Fewer than 14 baseline nights: "calibrating". No HRV or no heart rate: "no data".
6. Green from 67, amber from 34, red below that.

What was good: it compares you with yourself, excludes today from the baseline, and is a pure function that is easy to test.

What was weak:

- The weights and the 0.52 were stated guesses, meant to be tuned until they matched another app.
- Red needed a composite of about −0.93. Averaging three inputs that don't move together keeps the composite small, so red is rare by design.
- A very high HRV could cancel out a raised heart rate.
- "60 nights with data" could reach back many months after a break in wearing the watch.
- With a very steady baseline, a tiny standard deviation turned a small change into a large z.
- Sleep length was hidden inside the score, so a low number didn't say why.
- The tiles on the page used a baseline from the nights in view, and the score used its own. The same night could look normal in one place and low in the other.

The replacement and the reason for each change are in [recommendation.md](recommendation.md#recovery-score).

## Getting the data in

The old app received JSON pushes from a third-party exporter plus a full Apple Health export file. Most of its code dealt with that. The lessons that still apply:

| Lesson | In the iPhone app |
| --- | --- |
| Save the raw payload before parsing, so a parser bug can be fixed and replayed | HealthKit is the archive. Keep enough of our own derived data to rebuild, and version the derivation |
| The same samples arrive more than once | Key on the HealthKit UUID; writes must be safe to repeat |
| Later partial-day exports overwrote full-day totals | Never store a day total from a partial read. Recompute the whole day |
| Steps, energy and distance from phone and watch overlap | Use `HKStatisticsCollectionQuery`, which merges sources as the Health app does. Never add sources yourself |
| One exporter labeled miles as kilometers | Ask HealthKit for the unit you want; keep one unit per metric in storage |
| Day buckets assumed whole-hour time zones | Use calendar and time zone functions |
| Loading a full export into memory got the process killed | Page the first import by month, newest first, and make it resumable |
| Logs must stay clean | Log counts and durations, never values or source names |

Problems that vanish with direct HealthKit access: bearer tokens for uploads, a separate ingest process, guessing units, inferring gaps, workouts without IDs, placeholder rows dated decades ago, and beat times that were a whole hour off.

New ones to plan for (all from Apple's documentation):

- **The app can't tell that read permission was refused.** It just sees no data ([docs](https://developer.apple.com/documentation/healthkit/protecting-user-privacy)). Say "No sleep data found. Check Health permissions", not "You didn't sleep".
- **Samples get deleted.** `HKAnchoredObjectQuery` returns both new and deleted objects ([docs](https://developer.apple.com/documentation/healthkit/hkanchoredobjectquery)). Handle both and recompute the affected days.
- **The Health store is encrypted while the phone is locked**, so a background read can fail. Treat it as "try again later", not as missing data.
- **Background delivery is limited.** It needs an entitlement, some types arrive at most hourly, and observer queries must be set up at launch and must call their completion handler ([docs](https://developer.apple.com/documentation/healthkit/hkhealthstore/enablebackgrounddelivery(for:frequency:withcompletion:))). The morning answer must also compute when the app opens.
- Watch data can reach the phone minutes after waking. Show "waiting for last night's data" and update once.
- `workoutEffortScore` and `estimatedWorkoutEffortScore` exist from iOS 18. Apple's page gives no detail on them, so check the range on a device.

## Run efforts

Worth reusing for race predictions and records.

- For each run, find the fastest 1 km, mile, 5K, 10K, half and marathon from distance samples, interpolating between samples and using elapsed time. If samples are too coarse, there is no result. Shorter distances are only [typed in](records.md#runs).
- Trust the samples only if they add up to within 3% of the run's distance and no more than 2% of the distance sits in gaps over 100 m. Some older runs have one sample every few minutes and give false records.
- The same 2% goes for each stretch by itself. No stretch includes a sample that overlaps another or is faster than 2:10 a km. That limit is only for stretches of 1 km and more. A typed sprint has [its own](records.md#settings).
- When in doubt, take the slower time. Interpolate only in samples of up to 10 seconds, and count longer ones whole. After more than 10 seconds without samples, a stretch can't start in the next one, because it may hold distance from before. If the samples add up to more than the run, scale them down. Use one device's samples, never a mix.
- Predict one distance from another with Riegel (time × (distance ratio)^1.06), only between distances within about 3.2× of each other, and only from the last 84 days.
- Trend: best per month over about six months, needing at least three months with data.

## StrongLifts history

Lifting moves into the app, so the old importer is only useful as a guide to reading the exported file. The file has personal data in it. Parse it on the phone, show a preview, save the sets, and don't upload or keep the file. Tests use a made-up file, never a real one.

**What the old importer reads.** A CSV or tab-separated file with one row per exercise per workout:

| Column | Meaning |
| --- | --- |
| `Date (yyyy/mm/dd)` | Date only |
| `Workout` | Running number of the workout |
| `Workout Name` | For example the A or B name |
| `Program Name` | Optional |
| `Exercise` | Name as shown in StrongLifts |
| `Set 1 (Reps)`, `Set 1 (LB)` … `Set 5 …` | Reps and weight per set |
| `Set n (Time)` | Optional, for timed sets; seconds, `m:ss` or `h:mm:ss` |
| `e1RM (LB)`, `Notes`, `Body Weight (LB)` | Optional |

It strips the byte-order mark, works out the separator from the header line, turns each row into one record per filled set, and replaces a whole workout (same date, number and name) when the file is loaded again, so edits and removed sets come through.

**Pitfalls to fix in the new importer:**

| Pitfall | What to do |
| --- | --- |
| Only sets 1–5 are read; more are dropped silently | Read every `Set n` column in the header, and report anything skipped |
| Weights only from `LB` columns; a kg file fails with "missing columns" | Read the unit from the header |
| Header names are matched in English | Say which columns are missing in plain words |
| The same exercise twice in one workout overwrites itself | Include the row position in the key |
| Rows with an unreadable date vanish | Count them and show them |
| A comma in a weight or a note without quotes moves every cell after it | Refuse a row with more cells than the header, with its line |
| A file that was cut off inside a quote reads as one long note | Refuse the file, with the line where the quote began |
| A deleted workout gives the later ones other numbers | Look at the day and the content before the number |
| Start times have no time zone, so after a trip they don't match Health | See if the same shift fits most of the lifts. Ask about those that still fit nothing |
| Reps like `5.0` crash the parser | Parse as a number, then check it is whole |
| Exercise names vary in spelling and case | Match ignoring case, spaces and punctuation, then let the user confirm the mapping to the app's exercises |
| A weight of 0 can mean bodyweight or an empty entry | Bodyweight exercise with reps: added weight 0. Otherwise flag it |
| Date only; the old importer ignored start and end times even where the export had them | Import times if present. Without them mark the time unknown, and don't use the workout for hour-based spacing |
| `e1RM` is one value for the whole exercise, copied to every set | Ignore it and compute our own |
| Body weight is in the file | Skip it by default; Apple Health already has it |
| Files were shared by hand, so data went stale | A later file adds only what is new |

**What the file can't tell us**, so the importer must not guess:

- Planned sets and reps. A row of 5, 5, 3 may be a miss or a plan. Never import misses.
- Warm-ups, effort, rest times, and whether a lighter set was a planned back-off set.
- Skipped exercises. A row with no sets may be one; the old importer dropped it. Count it in the preview.

**After the import**, each exercise in the user's workouts starts with: working weight = the heaviest weight in its latest imported session, "last time" = that session, zero misses. The user confirms or edits these on one screen, and from then on they are the user's own. If one heavier set is followed by lighter ones in most recent sessions, *offer* the top set and back-off setup, don't assume it. If the last session was weeks ago, the normal rule for returning after a gap applies to a weight that the user didn't confirm.

Records from imported history are kept, marked as imported.

## A race that didn't happen

Not from the old dashboard, but from going through invented weeks of this app: a race day without a race counts as a day of rest, and nobody makes up for a race. But the race had taken the place of that week's long run, so the day after it can have a long run that wasn't in the plan. Every limit holds for it, so it stays this way for now. Who missed the race because of being ill or sore has the rules for that first.

## A watch that is first opened a day later

After a missed day the plan that holds the week comes from the phone, as it was when it last sent its day. A watch that is first opened a day after that can show other days than the phone, until the phone sends again. It's rare, and never outside the limits, so it stays this way.

## The rest between sets

- The time of a set is when it was **logged**, not when it began. So a rest has the next set in it, and it is only for the eye.
- A time is only known for a set that was logged during the lift. One that was filled in or put back later has none, and then the set after it doesn't have a rest either: the time since the set before that would be a made-up one.
- Two taps within seconds are two sets that were logged afterwards, not a rest of 3 seconds.
- A lift that nobody finishes must still count the next morning. The watch only runs while it measures or is looked at, so the phone ends such a lift too.

## Choices for `ViewThatFits`

SwiftUI ends the app when two choices of a `ViewThatFits` have the same ID: "child view IDs must be unique". That happened on the watch with `ForEach([loading, short], id: \.self)` as the choices, for an exercise without plates, where both words were the same. So write the choices out. A `ForEach` inside one choice, such as the plates in a row, is fine.

## Test data

Write new made-up data. **Copy nothing from the old repo.** Include:

- a night split by a long wake-up, a nap, a night across midnight, a daylight-saving night, a night while changing time zones, and two sources for one night;
- a beat series with dropped beats and gaps;
- a baseline with no variation, one with 13 nights and one with 14;
- a deleted sample that changes a past night;
- a StrongLifts-style file with six sets, a repeated exercise, kg headers, a bad date, a comma too many and an empty weight.
