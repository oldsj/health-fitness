# Security

What this project protects, from whom, and the rules that follow. The design is in [architecture.md](architecture.md), and the steps are in [plan.md](plan.md).

**Status:** early. The personal-data check and the CI rules work today. The server works on a Mac with invented data and isn't deployed. Everything marked with a step number below is planned, not built.

## Report a problem

Please report privately, not in an issue or pull request. On GitHub, open this repo's **Security** tab, then **Advisories**, and choose **Report a vulnerability**. Say what you did, what happened, and what someone could gain. Use invented data, never anyone's real health data. One person maintains this in spare time, so there is no promised response time and no bounty.

Only the newest version on `main` is supported.

## What we protect

In this order:

1. **Health data.** Sleep, heart data, workouts, pain and injuries, how the user feels, goals, and every pick, because a pick gives away the rest. Also video of the user, and of anyone behind them.
   **Where the user runs** is part of it. A route shows where someone lives and when they are out.
2. **Safe advice.** If a stop for pain is lost or changed, the app could offer a run on an injury.
3. **The only copy.** Pain check-ins and lifts can't be rebuilt from Apple Health. Losing them is a security problem too.
4. **The keys to all of that.** The phones' service tokens, the operator key, the data key, the release key and the signing keys.
5. **The owner's identity.** This repo is public, or will be, and one person's real data must never show in it.

## Who we protect it from

| Who | What they might do |
|---|---|
| Anyone on the internet | Call the server without a sign-in, guess a key, or send broken data |
| Another user, once there is one | Read or change data that isn't theirs |
| Someone with a lost or stolen phone or watch | Read the data on it, or use its service token |
| Someone who gets a copy of a token, key or backup | Read everything, or delete it |
| Someone in the person's Claude account, or a text that gives Claude orders | Read what is shared with Claude, or write a proposal |
| A bad dependency, action or pull request | Run code on the build machine, or steal a key |
| Ourselves | Commit real data, log it, restore over good data, or ship a rule that ignores pain |

## What we accept

- **Cloudflare could read what is on the server.** Data is encrypted on the way and at rest, and also [with our own key](architecture.md#encryption-with-our-own-key). But the Worker that Cloudflare runs has to hold that key. Encrypting on the phone would mean that a lost key is lost data. We upload less instead.
- **An unlocked phone or watch shows the data.** The app has no lock of its own. After the first unlock its files stay readable to the app, so that sets can be saved with the screen locked.
- **The operator can reach everything.** Whoever has the operator key, can sign in as the operator and has a service token can register a phone and read everything that way. None is enough alone.
- **Cloudflare says who the operator is, which phone it is, and who uses Claude.** Its Access signs them in, and we trust that. We decide only whose records they get.
- **What Claude read stays with Anthropic,** in the person's chats, also after Claude is switched off here. [The page that asks](questions.md#a-new-yes-for-the-connector) has to say so. Whoever can open the person's Claude account can ask about what they share, until they switch it off.
- **An exported file is not encrypted.** The user decides where it goes, and the app says what is in it. That holds for a copy saved by hand, for [the one that is saved every night](architecture.md#before-the-server-ships) and for the [files for a spreadsheet](architecture.md#files-for-a-spreadsheet). Whoever can open the folder can read them: other people on a shared server, whoever runs that server, and anyone who has the unlocked phone. The copies have everything in them, also sore spots. The spreadsheet files have no sore spots, but they do have notes, how the user felt, sleep, heart rate and HRV.
- **A copy that is only on this phone is lost with the phone.** Settings says so, and it doesn't count for the reminder to save a copy, whether it was saved every night or by hand.
- **What is changed or deleted in the app stays on the server for 90 days,** encrypted, so that a mistake can be undone. It is in no export or backup, and deleting the account removes it at once. A reading from Apple Health has no such copy: when it is deleted there, it is gone from the server too once the app has read Apple Health again, and from the backups 30 days later.
- **A deleted account leaves its backups for 30 days,** encrypted, so that a mistake can be undone. The app says so before the delete. Then they are deleted, and if that fails, the server tries again every hour. We haven't confirmed whether Cloudflare's own restore history goes sooner.
- **We don't defend against** a phone, a Mac or a Cloudflare or Apple account that someone else already controls, or against a government with a court order.

## The rules

"Now" means it is in the repo and working. A step number means that step builds it, and it isn't done before then.

### Health data

These rows say what is sent today and what guards it. The app itself never promises that data stays on a device: the [server is to be the home](architecture.md#what-the-server-is-for) of the whole record.

| Rule | Enforced by |
|---|---|
| The rules that pick a workout run on the devices. The server may read records to answer [questions](questions.md), and never makes or changes a pick | Now, by design: `packages/Core` has no network code, `core/crates/rules` can't have any (`no_std`), and `server/crates/tools` can only read |
| An [answer to a question](questions.md) holds only what is on a list of what may go out. Sleep and heart, pain and illness, and weight and food each have a switch, off by default. All of it is off until the person says yes on [the page that asks](questions.md#the-page-that-asks), and off again with one switch. Never typed text, IDs or clock times | Now: `server/crates/tools` with its tests. Only [Claude's route](architecture.md#claude) calls it. No server is live, so no answer goes to anybody yet |
| The server gives Claude nothing before [the person's yes](questions.md#a-new-yes-for-the-connector) came from their own phone, and nothing from the next message on after it was switched off. A yes counts for one list of what may go out, for the person who is linked, and only if nothing changed since the phone looked. A phone that was removed meanwhile saves none. It is in no export or backup, so a restore can't bring it back | Now on the server, which isn't live: `server/crates/worker/src/claude.rs` and `directory.rs`, with `server/test/claude.test.ts`. On the phone `ClaudeAccess.swift`, off in release builds: it asks for a yes only with what the server said a moment ago, and never shows off while the server may say yes (`ClaudeAccessTests.swift`) |
| Upload daily numbers, one value a day of the other readings from Apple Health, summaries, best times and typed results, check-ins, goals, plans and lift logs. Single samples, such as raw heart rate, and GPS routes aren't uploaded | Now: `server/crates/records` takes only kinds that have a schema, and `server/test/sync.test.ts` checks it |
| The app reads [pretty much everything in Apple Health](health.md), and keeps one value a day of it, no single sample. It is sent to the user's own server, and not to the watch, the server's tools, a log or a spreadsheet file. A saved copy has only those that Apple Health doesn't have and the user chose to keep. Doctor's records, medications, cycle and sexual health, and mood aren't asked for | Now: the watch's database refuses it, the copies leave it out, and `server/crates/tools/src/listed.rs` lists it as never going out, and `rows.rs` in the Worker doesn't even open it for Claude. `HealthDayTests.swift`, `DayTests.swift` and `server/test/claude.test.ts` |
| What the user deletes in Apple Health is deleted on the server too, without an older version, once the app has read Apple Health again. It goes there before any other reading. It never comes back by itself from there, nor from another phone whose Health still has it. A phone whose Health never had it deletes nothing. If much is missing at once, nothing is deleted before the user says so | Now: `HealthDayTests.swift`, `DayTests.swift`, `ServerTests.swift` and `server/test/history.test.ts` |
| A new phone that still has to hear of sore spots, lifts or answers from the server suggests no workout, and neither does its watch. New is one where the app was installed less than a day ago, whatever Health, the watch or a saved copy has brought back by then. The sore spots come before the readings. An older phone goes on with the sore spots that it knows. Recording never waits | Now: `Known.waitsForServer`, with `aNewPhoneHearsOfASoreSpotFirst`, `aNewPhoneAndItsWatchRecordWhileItWaits`, `aClockThatIsAheadMakesNoPhoneOld` and `aPhoneInUseNeverWaits` in `ServerTests.swift`, `onlyAPhoneYoungerThanADayWaitsForTheServer` in `UpgradeTests.swift` and `server/test/sync.test.ts` |
| Two people's data isn't brought together unasked. If this phone and the server both have data, also only a sore spot, an answer or a goal, and share no lift or workout, the user is asked whose it is | Now: `ServerSync.canBeOwn`, with `ServerTests.swift` |
| Nothing is sent that wasn't on the list the user said yes to. With more on it, the new part waits for a new yes. A test has the name of every reading that the list covers, so a new one can't slip in | Now: `Kind.serverList` in `packages/Store`, with `ServerTests.swift` |
| [Routes](running.md#where-the-route-is-kept) are only in Apple Health. The app asks for location only while in use and only on the watch, hands each point to Health, and never writes one to its database, the run log, the snapshot, sync, a backup, the export or a log. It draws no map | Now in `apple/RunRecorder`: a line of the log has no field for a position, and `LiveRun.swift` hands on each point without keeping it. Step 44 for the watch app |
| [Video, and raw motion of anything but a lift](measuring.md#video-and-motion-data), are read only to work out a path, a speed or a jump, on the device that recorded them or on the user's own phone. Our recordings are deleted once the result is worked out, unless the user keeps the video in their own Photos, and leftovers go at the next start. Never in sync, a backup, the export or a log. Video has no sound | Both apps clear `LiftClips` at launch. The app deletes a recording once it is measured, refused or canceled, before it shows anything (`LiftClips.using`). `LiftClipsTests.swift` checks both and the backup exclusion. One frame is held in memory to check the plate, until the result is closed, and is never written. The app asks for the camera at a tap on "Film a set", and for Photos after a video is picked: it reads only that one, and copies none. Only the test app can save to Photos |
| [Raw motion of lifts](measuring.md#raw-motion-of-lifts) may be kept, and once the user's own server is live it may be synced there, and nowhere else. Only for the speed of the bar, and only after the user switched it on. Decided by the owner on January 2, 2027. It is recorded only during a lift, only the sets of squats, bench presses and deadlifts are kept, and at most 200 MB on the phone and 50 MB on the watch. One button deletes all of it on both. It isn't in the export, a device backup, a spreadsheet, a log or an answer to Claude. All other health data keeps its rules | Now: `MotionFile.swift` and `MotionUse.swift` in `apple/AppLogic`, `WristMotion.swift` in `apple/WatchApp` and `WristSpeed.swift` in `apple/App/Bar`, with `MotionTests.swift`. Nothing sends it to a server yet |
| Training a model on one's own clips is a separate choice. It copies them only to the user's own computer. The clips, and any model trained on them, never go into the repo | Step 37, by the file rules and review |
| Body weight isn't sent, and neither is [what gives it away](health.md#what-gives-the-weight-away): body mass index, lean mass, body fat, waist, hips, resting and active energy, physical effort and running power. Sync and the server refuse them by name, in any spelling, and any reading in kilograms. No copy has them, also if the user chose to keep them | Now: `weight_day` in `packages/Store` is no `Kind`, and `is_weight` in `server/crates/records`. `HealthDayTests.swift`, `ServerTests.swift` and `vectors/records.json`, which both sides read. [What replaces this](plan.md#body-weight-the-guards-that-replace-the-old-ones) is planned, not built |
| Weight goals, food answers and the [daily log](food-and-weight.md#optional-logs) aren't sent. Sync and the server refuse them. Only the copies have them that the user saves by hand, or every night in a folder they picked | Step 41, with a test |
| Words typed in the daily log are read only by Apple's model on the phone, never by one on a server | Step 43, kept by review |
| No iCloud, and the database stays out of device backups. Database files use iOS file protection | Now, on the phone and the watch: `apple/Shared/DataFolder.swift` |
| The nightly copy goes nowhere until the user picks a folder. One in iCloud is refused, when it's picked and before each copy, and so is one where asking the system fails. Each copy is left out of device backups, as far as the folder allows that | Now: `apple/AppLogic/Sources/AppLogic/NightlyCopy.swift`, with `NightlyCopyTests.swift`. That iCloud Drive is refused on a real phone is checked by hand |
| The files for a spreadsheet are made only when the user asks, and go to the system's share sheet. That offers iCloud Drive too, and where they go is the user's choice. Their text can't run as a formula | Now: `apple/AppLogic/Sources/AppLogic/Spreadsheets.swift`, with `SpreadsheetTests.swift` |
| The app switcher shows a plain cover in place of the app | Now on the phone: `Cover` in `apple/App/Look.swift` |
| The test copy never reads or saves to Health on a real device | Now: `apple/App/TestData.swift`, `apple/Shared/HealthKitLifts.swift` and `apple/WatchApp/WatchModel.swift` |
| Health data goes to a [place of the user's own](metrics.md#health-data-to-a-place-of-your-own) only after they typed its address and switched on each kind. HTTPS only, no redirect to another host, the key only in the Keychain. The one way that raw heart rate and body weight can leave the phone | Step 55, with tests and a review |
| The metrics widget shows no numbers on a locked phone, and never a sore spot or an illness | Step 54, by hand on a real phone |
| [Claude can only propose](planning.md). Nothing counts before the person accepts it on the phone, and the rules check every day of it then and each morning. No proposal can touch a weight, a limit, a sore spot, a setting or the past | Now for what can be proposed: `server/crates/tools/src/propose.rs`, with `tests/proposals.rs`. `server/test/claude.test.ts` checks that no tool changes any other record, or anything of somebody else. On the phone, `SuggestionTests.swift`: nothing counts without a tap and a word for each day, an older suggestion never lands on another week, no limit gets wider, and a stop that comes later wins. Claude's sentence is plain text, in no pick, override, copy or log, and not on the watch. Off in release builds. The check itself: step 58 |
| Never log a request body, a record or its ID, or a sender's address or place. Log only store, user and device IDs, counts and timings | Now: only `server/crates/worker/src/log.rs` can log, which `make lint-rust` checks. It gets the place of an error and never its text, also when the code panics. With `server/test/logs.test.ts`, and `claude.test.ts` for what Claude asks and is told. Cloudflare's request log and traces are off in `server/wrangler.jsonc`. `npm run restore-check` in `server/` also searches everything a running Worker prints |
| Health data is never sold, used for ads, or sent to anyone else. There is no analytics code | Now: there is none. Kept by review |
| Records and backups on the server are encrypted with a key that only this Worker has, plus a copy the owner keeps. [What stays readable](architecture.md#encryption-with-our-own-key) is listed. Without the right key the server fails, and never writes or answers anything else | Now: `server/crates/worker/src/seal.rs`, `rows.rs` and `backup.rs`, with `server/test/sealing.test.ts` and `backup.test.ts`. `npm run restore-check` in `server/` also searches the files on the disk. Step 21 for the real key |
| Each person's records are in a store of their own, with keys of their own, and can be exported and deleted alone | Now: `server/crates/worker/src/rows.rs`, with `server/test/sealing.test.ts` and `delete.test.ts` |
| Delete removes the user's stores, copies, devices and backups, and nobody else's | Now: `server/test/delete.test.ts` |

### Getting in

| Rule | Enforced by |
|---|---|
| Every route for a device needs a phone that signed in with Cloudflare Access for this app's phones, and that the operator registered for a user. Only health and the page that says where Claude signs in do without, and they say nothing about users. A person's sign-in opens no device route, and a phone's opens no operator route | Now: `server/crates/worker/src/routes.rs` and `sign_in.rs`, with `server/test/devices.test.ts` |
| Claude's route needs a person who signed in with Cloudflare Access for that application, and whom the operator linked to a user. Its token opens no other route, and no other token opens this one. Somebody who isn't linked gets the same answer whatever they ask, and whether or not anybody uses Claude. A web page can't ask. What Claude can ask is limited for each hour | Now on the server: `server/crates/worker/src/sign_in.rs`, `claude.rs` and `directory.rs`, with `server/test/claude.test.ts`. A real sign-in with Claude can only be tried once the server is live |
| Wrong operator keys are limited. The limit never refuses the right one | Now: `server/crates/worker/src/directory.rs`, with `server/test/devices.test.ts` |
| Each phone has a service token of its own, made by the owner, never built into the app and kept in the Keychain on that phone only. The server knows only its Client ID, and never reads, stores or logs the Client Secret. Any device can be revoked, and a registered one can't be moved to another user | Now: `server/test/devices.test.ts` and `logs.test.ts`, and on the phone `KeychainVault` in `apple/App/ServerModel.swift`. That the key is in no request body, file, export or printed text is in `ServerTests.swift` |
| The phone sends nothing before its user pasted the key and tapped the button that says what goes where. Then over HTTPS only, to the one address in the build, and no redirect is followed. The key goes only to the route that needs it. After "Stop sending", or with another key or address, nothing of an older try goes on. Then the key is forgotten. In a build with Claude in it, it stays until the server has said that Claude is off, or that it doesn't take this key. It is used for that request alone, never with another address, and never if it is another key by then | Now: `ServerCall.swift` and `ServerSync.swift` in `apple/AppLogic`, with `ServerTests.swift`. For Claude `ClaudeAccess.swift`, with `ClaudeAccessTests.swift` |
| Nothing on the phone is deleted, overwritten or taken as sent because an answer was odd, empty or a refusal | Now: `apple/AppLogic/Tests/AppLogicTests/ServerTests.swift` |
| The watch holds no service token. It syncs through the phone | Now: only the phone's app has a place for it, `KeychainVault` in `apple/App/ServerModel.swift`, and `Store` lets only a phone turn sending on |
| Each user has a separate store, and a request reaches only the store of the user its phone is registered for. A phone whose service token now belongs to another user hears that, so it can stop instead of sending its records there. A phone that knows no user yet asks its own user, if both sides have lifts and share none. It can't recognize an empty store of someone else | Now: `server/test/sync.test.ts` and `devices.test.ts`, and for the phone `apple/AppLogic/Tests/AppLogicTests/ServerTests.swift` |
| A backup that is restored to look at gets a user of its own. Nothing leads from there to the real one | Now: `server/test/backup.test.ts` |
| Operator jobs need a person who signed in with Cloudflare Access for this app, and also a key that no device, repo or CI job holds. Neither is enough alone, and a refusal doesn't say which was wrong. The server stores a hash of the key and logs each use, but never who signed in | Now on the server: `server/crates/worker/src/sign_in.rs`, with `server/test/operator.test.ts`, `devices.test.ts` and `logs.test.ts`. Step 21 for Access itself and the keys |
| No sign-in code of our own. A proven service says who somebody is, and a maintained library checks its token. Without its settings or its keys nobody gets in, and there is no other way in for tests or a developer's machine | Now on the server, for the operator, for phones and for Claude: `server/crates/worker/src/sign_in.rs`, with `server/test/operator.test.ts`, `devices.test.ts` and `claude.test.ts` |
| The Worker has no public address except the one it is given on purpose | Now: in `server/wrangler.jsonc`, `workers_dev` is on for lab and live, which need an address, and off for everything else. `preview_urls` is off everywhere. `server/test/settings.test.ts` checks both. Behind that address every route but health is shut until the release passes the settings of Access |

### Not losing or changing data

| Rule | Enforced by |
|---|---|
| Nothing gets around a stop for pain, except a recorded visit or correcting a mis-tap | Now: `packages/Core`, and `apple/AppLogic/Tests/AppLogicTests/WatchTests.swift` for a stop on either device that reaches the other. Trying it on a real phone and watch is part of step 7 |
| Every record that comes in is checked against its schema, whether from a device, a sync or a file | Step 4 for files. Now for sync: `server/test/sync.test.ts` |
| A sign report, and a saved visit, set or answer, can't be lost to another version of the record, whether from the server, the other device or a file | Now: `packages/Store/Sources/Store/Record.swift` and `server/crates/records/src/merge.rs`. The tests of both read `vectors/records.json` |
| Nightly backups, kept for 30 days, never overwritten. A store that lost its data doesn't count as backed up | Now on the server: `server/test/backup.test.ts`. Live in step 21 |
| A version that was replaced or deleted is kept for 90 days, encrypted, except for the readings from Apple Health. It can be put back as a new edit, but [never if that could take a stop or a limit away](architecture.md#server). A first plan, a notice, a started pick and an event of a merged lift are kept too when an earlier version replaces them, and can't be put back | Now on the server, but no route offers it yet: `server/crates/records/src/undo.rs` and `server/crates/worker/src/history.rs`, with `server/crates/records/tests/undo.rs` and `server/test/history.test.ts` |
| A restore only fills a new, empty store. Switching to it is a separate step, which needs words that the owner types | Now: `server/test/backup.test.ts` and `live.test.ts`. Tested on real backups before gate 3 |
| The nightly copy removes only files that it saved itself and that are still the same, and never the last 7 | Now: `apple/AppLogic/Sources/AppLogic/NightlyCopy.swift`, with `NightlyCopyTests.swift` |
| Until the server is live, the app exports everything to a file and reminds the user | Now: `apple/App/SettingsScreen.swift`, and the reminder on Today after 14 days |

### The repo and the builds

| Rule | Enforced by |
|---|---|
| Nothing private in the repo, its history, or its pull requests. Everything is invented | Now: the [personal-data check](plan.md#personal-data-check) refuses the push, and a reviewer looks at each example. CI repeats all of it except the private word list |
| No real route, start or place of a run. Invented routes lie around latitude 0, longitude 0 | Now: the check refuses route files outside `vectors/`. A reviewer looks at each one there |
| Real IDs and secrets live only in files that git ignores | Now: `.gitignore` and the same check |
| Dependencies are pinned to exact versions, and npm install scripts don't run | Now: the lock files and `server/.npmrc`. A new version of a Rust crate has to be a week old: `.cargo/config.toml` in `server/` and `core/` |
| GitHub actions are pinned to commits, CI can only read the repo, and `pull_request_target` is never used | Now: `.github/workflows/ci.yml`, kept by review |
| The server is released only by the owner, from `main`: the first time by hand, later by a yes with Face ID to one version. No key for it is on GitHub, and no pull request can reach a release | Now: there is no key. `release.yml` runs only for a push to `main`, and what it sends isn't live before the yes. `server/live/cloud.ts` takes only a commit of `main` that passed every check, with `server/test/live.test.ts` |
| Lab has only invented data, and shares no key, storage or sign-in with live. The first version of live gets only the files that passed a restore in lab, and so does every later one that the owner puts there by hand. The restore test can't run on live | Now: `server/live/`, with `server/test/live.test.ts` and `settings.test.ts` |
| The keys of the server and its phones are made by a script, and are only in the owner's password manager and at Cloudflare. No secret is shown, or in a command's arguments. The only one in a file is the sign-in of the browser, in a folder of its own that is deleted right after it. A lost key is never replaced by a new one on its own | Now: `server/live/`, with `server/test/live.test.ts` |
| The token that sets the servers up can do more, so it ends after a day. A key for later releases can change only this app's Workers, and can't create or delete any | Now: `server/live/cloud.ts` takes no token without an end. The key for later releases comes with them |
| The Worker binds only to its own storage, never to another app's | Now: `server/test/settings.test.ts` names every binding of each environment, and fails with any other |
| The owner's Cloudflare login has a passkey, recovery codes kept safe, no other members and a billing alert | Step 21, before real data |
| Only a build from `main` or a release tag can read the Apple upload key. No pull request can. Uploads need no approval, because each build can only reach the owner's own testers. There is no certificate or profile to steal: Apple keeps them | Now: `.github/workflows/ios-release.yml`, and the GitHub environment `testflight` |

## When something leaks

1. Treat it as public from that moment. Deleting it doesn't take it back.
2. Revoke the device, delete its service token at Cloudflare, or replace the key first. Then tell the owner, then clean up.
3. After an operator key leak, also check the list of devices and revoke any that isn't known.
4. Add a test or a check that would have caught it.

## Keeping this true

A change to sign-in, storage, logging, backup or deletion updates this file in the same pull request. Steps 16 and 21 are checked against it line by line. When a step is done, change its row to "Now" and name the file or test. This file is public: a weakness that isn't fixed yet goes in a private report, not here.
