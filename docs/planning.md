# Planning a week with Claude

Some people like to talk their week through: what they want, what is in the way, what went well. For them this is the main way to plan, and the app's own week is what they start from. For everybody else the app plans by itself, as before. Every example here is invented.

**Claude proposes, the app's rules check, the person decides.** Nothing that Claude writes changes a week, a limit or the watch before the person taps "Use this week".

## From an idea to the wrist

1. **Ask.** "I'm away Thursday, and I'd like a hard run early in the week."
2. **Claude looks things up** with the [read-only tools](questions.md#the-tools): the week, the last runs and lifts, the goal, and what the person [shares](questions.md#what-the-person-shares).
3. **It writes one proposal** for this week or the next, or for several weeks up to a race.
4. **The app checks every day** and shows the week with a word beside each day.
5. **One tap: "Use this week".** Or "Not now", or change a day first.
6. **It lands on the watch** like any other plan, with the steps of each run.

## What a proposal can say

| It can | It can't |
| --- | --- |
| What each day holds: a kind from the [mix](recommendation.md#the-mix), with minutes or distance, or rest | Change a setting, a limit, the goal or the [level](recommendation.md#how-much-to-train) |
| The steps of a run, from the [kinds that the app knows](running.md#kinds-of-runs), such as 3 × 8 min threshold with 2 min easy | End or loosen anything about a sore spot or being ill |
| Which of the person's own lift workouts, and whether it is a short one | Set a weight for a lift. The [lifting rules](recommendation.md#lifting) do that |
| One sentence for each day, and one for the week, shown as "Claude says" | Mark something as done, or change the past |

**`propose_week` is the only tool that writes,** and a proposal is all it can write. There is one at a time: a new one takes the place of the one that waits. After 7 days without an answer it is gone. It has no way to accept its own proposal, and its answer to Claude says only that the person has to look at it.

## What the check says

The rules that pick a workout check each day of the proposal in order, as if the days before it had been done. So the distance of Saturday's run counts what Tuesday adds.

| Beside the day | When |
| --- | --- |
| **Fits** | Every rule holds |
| **Fits, but** | It is more than the app would advise, such as a hard run on tired legs or a week far over the usual load. One line says why. It can be used as it is, as with [any other choice](recommendation.md#override) |
| **Made smaller** | It is over a limit that protects a sore spot or limits distance. The app shows its own version for that day, and only that one can be used |
| **Not possible** | No run of any kind is allowed, or the app doesn't know what the line means. The day stays open, and the app says what is missing |

- **It is checked again each morning.** A plan is made for days that nobody knows yet. If recovery is low or something hurts, today gets easier or free as always, with the reason. The rest of the week keeps its shape as far as the rules allow.
- **Accepting never makes a limit wider,** also not later that week.
- **What isn't known counts as the careful answer,** as everywhere.
- **The usual week stays what it was.** A week from Claude holds for its own days. The mix in Settings doesn't change.
- **A day that was missed** is handled by [the same rule](recommendation.md#a-missed-day). The app doesn't ask Claude by itself.

## Three ways to it

| | How | Needs | Step |
| --- | --- | --- | --- |
| **Copy and paste** | "Plan with Claude" puts the last weeks and how to answer into one text, to share with the Claude app. The answer is copied back with "Paste a plan" | **No server and no key** | 58 |
| **Inside our app** | The same talk on a page of ours. The tools run on the phone, and the phone calls Claude with the person's own key | No server. The person's key, the rules in Rust on the phone, and [the page that asks](questions.md#the-page-that-asks) | 59 |
| **From the Claude app, by itself** | A connector (MCP) with the same tools. The proposal is in our app the next time it has a connection | **The server, live** with real data, so OK 4 and OK 5 | 60 |

### Copy and paste

**The first half is built, but not shown yet:** the page that asks and the text, only in debug builds with invented data. "Paste a plan" and the check come next, in the Rust core.

- **"Plan with Claude"** is on the Plan tab once the person turned Claude on, on [the page that asks](questions.md#the-page-that-asks). It shows the whole text before anything is shared. It holds the last 28 days, what is planned for the rest of this week, the race, days that aren't free, the groups that are switched on, and how to answer. The same rules decide [what never goes out](questions.md#what-never-goes-out).
- **What isn't known is said,** and so is which groups aren't shared. If one of them had a part in today's pick, the text says only that a limit may be on.
- **A lift is just "lift" in the text's own example.** The names of the workouts are typed, so they don't go out. Whether the answer can say which one, as "lift A" below, is open until "Paste a plan" is built.
- **"Paste a plan"** is there for everybody, because it sends nothing.
- **The format is plain lines** that a person can read and write too:

```text
Week of 2026-03-02
Mon rest
Tue run threshold: 15 min easy, 3 x 8 min threshold / 2 min easy, 10 min easy
Wed lift A short
Thu rest
Fri run easy 40 min
Sat ride 60 min
Sun run long 12 km
```

### A plan that somebody already has

Any text can be pasted: from a chat, a book or a message. The app reads the days, kinds, lengths and repeats that it is sure of, without any AI. **What it isn't sure of it doesn't guess.** The line stays beside the day, and the person picks the kind with a tap. For a text that is too free for that, "Plan with Claude" can take it along and give it back in the lines above.

Up to 16 weeks can be pasted at once. They are accepted together and checked together, and each week is checked again when it begins, with what was really done until then.

### From the Claude app

- **Signing in:** Cloudflare Access can [do the whole sign-in](https://developers.cloudflare.com/cloudflare-one/access-controls/applications/http-apps/managed-oauth/) between Claude and the server, so there is none of our own. The server checks the token of Access, and its own code only decides whose records it opens. To be tried with invented data first.
- **The connector is added once on claude.ai.** It should then work on the phone too. That is a test, because the pages we found don't agree on it.
- **The check runs on the phone,** so Claude can't say at once whether a week fits. `week` tells it later what was used and what the app changed.
- **Cutting it off** is one switch in our app, and one in Claude's settings.

## Text from outside

A pasted text and a proposal are data. They can only become the fields above. A sentence in them is shown as text, never as a link and never as the app's own words, with at most 200 characters. If it speaks of pain or illness, the app's own state still counts, and its line stands above it.
