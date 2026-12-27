# Product

An iPhone and Apple Watch app that says what to do today and why, then records it. It is called "Training" under its icon, and every example in this repo is invented.

## Who it's for

Someone who runs and lifts around a normal life, wears an Apple Watch, and doesn't want to plan each week or build workouts by hand. It works without a goal, on any number of days a week. It is made for one person first.

## What it does

1. **Picks today's workout** and gives one plain sentence of why, from recent training, last night's recovery, sore spots and the goal, if there is one.
2. **Guides and records it on the watch.** Runs come from the plan with their steps. Lifts come with the next weight.
3. **Shows progress** toward a race, or in personal bests without one.
4. **Lets people plan the week with Claude,** if they want to. Claude proposes, the app's rules check each day, and one tap puts it on the watch.

## What makes it good

- **It works without the phone.** The watch has the pick, the lift and the run, and sends them later.
- **It loses nothing.** A set or a run survives a crash, a dead battery and a phone left at home.
- **It is careful with pain.** A stop holds everywhere, and the app never makes a day harder than the plan. The user may.
- **It says what it doesn't know.** Missing is not zero.
- **It starts from the past.** Advice opens in steps, as soon as there is enough to go by, and imported days count ([what opens when](recommendation.md#what-opens-when)). Recording, check-ins, stops and limits never wait for it.
- **People own their data.** Everything it saved for someone, also what they typed, comes out as one file in an [open format](../schemas/README.md), offline and without an account. Tables for a spreadsheet, an API and MCP follow, with keys that each person makes and cuts off. A key never ends a pain stop or loosens a limit.
- **It stays out of the way.** No streaks, no guilt, and only the questions that change the answer.

## What it isn't

- Not medical advice, and it never names an injury.
- Not a social network, a coach's tool or a calorie counter.
- Not a black box: fixed rules pick the workout, and every pick lists the ones it used.

## Two speeds that matter

| Speed | Target | How to measure |
|---|---|---|
| A set done as planned | One tap, saved within 100 ms and before the haptic | The app logs the time from each tap to disk. How to read it is in the [verify skill](../.claude/skills/verify/SKILL.md) |
| Raise the wrist during a lift | The current set is already on the screen | By hand, on a real watch |

## More

The rules are in [recommendation.md](recommendation.md), the design principles and screens in [ui.md](ui.md#principles), what we protect in [SECURITY.md](SECURITY.md), and the order of work in [plan.md](plan.md).
