---
name: verify
description: Prove that a change works end to end by running the real thing on invented data. Use after changing the server, rules or storage, before calling a step done or asking for a merge, when reviewing someone else's change, and whenever asked to run, try, check or verify the app or the Worker. Passing tests alone are not proof.
---

# Verify a change

Do this once, at the end of a feature. Run the changed thing the way its user would, then try the one thing it must refuse. A proof has three parts: it does what the step's "Done when" in [docs/plan.md](../../../docs/plan.md) says, it refuses what it must refuse, and the logs show nothing they shouldn't.

- Check what you changed and what depends on it. The "Go through" lists below are to pick from, not to do in full each time.
- Use invented data only. Nothing here touches Cloudflare, a login, a real device or anyone's exports.
- The Mac is shared. Run builds with `nice -n 15`, one heavy job at a time across all worktrees, and none while the 1-minute load is 60 or more. At most one phone and one watch simulator may be on. Shut them down when you are done.

## The Worker

Run each block from `server/` in **your own** worktree. If your shell resets between calls, `cd` there by full path each time. Everything the run writes goes in `server/.wrangler/verify/`, which git ignores, and the system picks free ports, so worktrees don't clash.

**1. Tests and types.** This also installs the packages and builds the Worker, which takes a minute the first time. [README.md](../../../README.md#build) says what it needs. If your commands run on a machine that stops everything when a command ends, put the blocks you need in one script.

```sh
make -C .. server types
```

**2. Start it and wait until it answers.** This prints the address and `{"ok":true}`, or the log if it fails.

```sh
run=.wrangler/verify
if [ -f $run/pid ] && kill -0 "$(cat $run/pid)" 2>/dev/null; then
  echo "Already running at $(cat $run/url). Stop it first."
else
  mkdir -p $run && rm -f $run/url $run/access-vars
  if [ ! -f $run/operator-key ]; then
    openssl rand -hex 32 | tr -d '\n' >$run/operator-key
    openssl rand -hex 32 >$run/data-key
  fi
  nohup node scripts/access.mjs $run >$run/access.log 2>&1 </dev/null &   # stands in for Cloudflare Access
  echo $! >$run/access-pid
  for _ in $(seq 50); do [ -s $run/access-vars ] && break; sleep 0.1; done
  { echo "OPERATOR_KEY_HASH=$(shasum -a 256 <$run/operator-key | cut -d' ' -f1)"
    echo "DATA_KEYS=$(cat $run/data-key)"
    cat $run/access-vars; } >$run/vars
  touch $run/out.log && from=$(wc -l <$run/out.log)   # a restart adds to the log
  WRANGLER_SEND_METRICS=false WRANGLER_HIDE_BANNER=true \
  WRANGLER_LOG_PATH=$run/wrangler.log WRANGLER_REGISTRY_PATH=$run/registry \
    nohup "$PWD/node_modules/.bin/wrangler" dev --local --ip 127.0.0.1 --port 0 --inspector-port 0 \
    --env-file $run/vars --persist-to $run/state --show-interactive-dev-session=false \
    >>$run/out.log 2>&1 </dev/null &
  echo $! >$run/pid
  for _ in $(seq 120); do   # it builds the Worker first
    url=$(tail -n "+$((from + 1))" $run/out.log | sed -n 's/.*Ready on \(http[^ ]*\).*/\1/p')
    [ -n "$url" ] && curl -fsS "$url/v1/health" && echo "$url" >$run/url && break
    sleep 0.5
  done
  echo; cat $run/url || cat $run/out.log
fi
```

`--local` turns off remote bindings; never use `--remote` or `--tunnel`. The operator key and the data key are made up here. The Worker gets a hash of the first and the second itself, in `.wrangler/verify/vars`. Every route but health wants a sign-in with Cloudflare Access, a person's or a phone's, so `scripts/access.mjs` plays its part, with a key that is new at each start. The Worker trusts it only because `vars` names its address. If the code needs another secret, put an invented `NAME=value` there before starting. That file is used instead of `.dev.vars`, which may hold real values: don't open it.

**3. Send real requests.** First write these helpers. Each block below starts by reading them, and every request prints its status. What the phone knows is in a file, so it is still there after a restart.

```sh
cat >.wrangler/verify/ask.sh <<'EOF'
run=.wrangler/verify
records=../vectors/store/export-10.json   # invented, one of every kind
# ask <method> <path> <token from Access> [body] [operator key]
ask() { curl -sS -w '%{stderr}\n%{http_code}\n' -X "$1" "$(cat $run/url)/v1/$2" -H "cf-access-jwt-assertion: $3" -d "${4-}" -H "authorization: Bearer ${5-}"; }
ops() { ask "$1" "ops/$2" "$(cat $run/access-token)" "${3-}" "$(cat $run/operator-key)"; }
phone() { ask "$1" "$2" "$(cat $run/phone-token)" "${3-}"; }
copy_phone() { ask "$1" "$2" "$(cat $run/copy-phone-token)" "${3-}"; }
# register <file with its Client ID> [user ID]
register() { ops POST devices "$(jq -nc --arg id "$(cat "$1")" --arg user "${2-}" '{client_id:$id,name:"Phone"} + if $user == "" then {} else {user_id:$user} end')"; }
# send_changes <jq filter that makes the changes from the invented file>
send_changes() { phone POST sync "$(jq -c --slurpfile p $run/phone "{store_id:\$p[0].store_id,cursor:0,changes:[$1]}" $records)"; }
EOF
```

Registering a phone. Without a sign-in, with a wrong key, as a phone, before, right, and twice:

```sh
. .wrangler/verify/ask.sh
ask GET ops/status "" "" "$(cat $run/operator-key)" # 401
ask GET ops/status "$(cat $run/access-token)" "" wrong-key   # 401, the same answer
ask GET ops/status "$(cat $run/phone-token)" "" "$(cat $run/operator-key)"   # 401
phone GET devices                                   # 401
register $run/phone-id >$run/phone                  # 200
register $run/phone-id                              # 409 already_registered
phone GET devices                                   # 200
```

Sync and export. The same twice, a stale change, one that breaks its schema, and a person in place of a phone:

```sh
. .wrangler/verify/ask.sh
all='.records[]|{base_version:0,record:.}'
one='first(.records[]|select(.kind=="availability" and .body))'
count='{cursor, results: (.results|group_by(.status)|map({(.[0].status):length})|add)}'
send_changes "$all" | jq -c "$count"                # 200, all saved
send_changes "$all" | jq -c "$count"                # 200, the same cursor
send_changes "$one|.edited_at=\"2020-01-01T00:00:00.000Z\"|{base_version:0,record:.}" | jq -c '.results[0]|{status,version}'
send_changes "$one|.body.invented=1|{base_version:0,record:.}" | jq -c '.results[0]'
phone GET export | cmp - $records && echo "same file"   # so the stale and the refused one changed nothing
ask GET export "$(cat $run/access-token)"           # 401
```

Backup and restore. First a copy to look at: a second phone deletes it, and the real user keeps everything. Then a restore for the user, which gives the same file and can't be filled again:

```sh
. .wrangler/verify/ask.sh
ops POST backups >$run/backup && jq -c '.backups[0]|{records,bytes}' $run/backup
wc -c <$records                                     # the same as the backup's bytes
user=$(jq -r '.backups[0].user_id' $run/backup); file=$(jq -r '.backups[0].backup' $run/backup)
copy=$(node -p 'crypto.randomUUID()')
ops POST restores "{\"backup\":\"$file\",\"store_id\":\"$copy\",\"as_copy\":true}" >$run/copy   # 200
register $run/copy-phone-id "$(jq -r .user_id $run/copy)"   # 200
copy_phone DELETE account                           # 200, all of the copy
copy_phone GET export                               # 401
phone GET export | cmp - $records && echo "still the same file"
old=$(jq -r .store_id $run/phone); new=$(node -p 'crypto.randomUUID()')
restore="{\"backup\":\"$file\",\"store_id\":\"$new\"}"
ops POST restores "$restore"                        # 200, the same records and bytes
ops POST restores "$restore"                        # 409 store_not_empty
ops PUT "users/$user/store" "{\"store_id\":\"$new\",\"replaces\":\"$new\"}"   # 409, it names the wrong old store
ops PUT "users/$user/store" "{\"store_id\":\"$new\",\"replaces\":\"$old\"}"   # 200
send_changes empty                                  # 409 store_changed, with the new store's ID
phone GET export | cmp - $records && echo "same file"
```

Delete. Do it last, and look at what is left:

```sh
. .wrangler/verify/ask.sh
phone DELETE account                                # 200, records and backups deleted
phone GET export                                    # 401
ops GET status | jq -c .users                       # empty
```

If you changed something else, send requests for that too: one that must work, and one that must be refused. For a refusal, also show that it changed nothing: read the data back through a public route.

**One command does "fill, back up, wipe, restore, compare"** on a Worker of its own, where the wipe removes the stores' files from the disk. Run it after any change to storage, sync or backup. Add `-- --days 1500 --kb 70` for 107 MB, or `-- --days 2920 --readings 40 --kb 1` for years of readings from Apple Health.

```sh
nice -n 15 npm run restore-check
```

**4. Read the logs.** There should be a line for each request you sent, no errors, and nothing from a request: no text, no record's ID, no token, Client ID or key.

```sh
. .wrangler/verify/ask.sh
sed -n '/Ready on/,$p' $run/out.log
{ jq -r '.records[]|.id,.edited_at' $records; cat $run/data-key; for file in operator-key access-token phone-token phone-id copy-phone-token copy-phone-id; do cat $run/$file; echo; done; echo operator@example.com; } >$run/secrets
wc -l <$run/secrets                                 # what it looks for: must not be 0
grep -cFf $run/secrets $run/out.log                 # must print 0
```

**5. Stop only what you started.** Never use `pkill` or `killall`: other worktrees run the same program.

```sh
stop() {   # <file with its number> <what it runs>
  pid=$(cat ".wrangler/verify/$1")
  if ps -o command= -p "$pid" | grep -qF "$2"; then
    kill "$pid"
    while kill -0 "$pid" 2>/dev/null; do sleep 0.2; done
    echo stopped
  fi
}
stop pid "$PWD/node_modules/.bin/wrangler"
stop access-pid "scripts/access.mjs .wrangler/verify"
```

The data is still there, so run step 2 again to prove that something survives a restart. When you are done, stop it and delete the folder:

```sh
rm -r .wrangler/verify
```

What this can't show is anything about Cloudflare itself: limits on CPU and memory, alarms that run at night, the sender's real address, and what Cloudflare's own logs hold. That needs the lab deploy in step 21.

## The rules and storage

Run from the root of your worktree:

```sh
nice -n 15 swift test -Xswiftc -O --jobs 3 --package-path packages/Core
nice -n 15 swift test -Xswiftc -O --jobs 3 --package-path packages/Store
```

Add `--filter <test name>` to run one test. Then go past "the tests pass":

- **Rules.** Take a worked example from [docs/recommendation.md](../../../docs/recommendation.md) or `vectors/`, work out the answer by hand from the doc, and compare it with what the public function returns. Change one input so that a limit or a stop applies, and show that the answer gets stricter. `swift run --package-path packages/Core pick vectors/days.json [id ...]` prints the picks of the invented days as text.
- **Storage.** Use a database file on disk, never in memory. Write through the public functions, close it, open it again and compare. For a schema change, open a file made by the version before. For export or import, export, import into an empty database, export again, and compare the two files.
- **Show that the test can fail.** Break the rule on purpose, see its test fail, and put the rule back. `git diff` must then show only your change.

## The iPhone simulator

Use a simulator of your own and invented data. Never a real device, an account or a team: the signing below runs on this Mac only, and Health needs it even in the simulator.

```sh
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
phone=$(xcrun simctl create my-check "iPhone 17" iOS27.3) && xcrun simctl boot $phone
xcodegen generate --quiet --spec apple/project.yml
nice -n 15 xcodebuild build -quiet -jobs 4 -project apple/App.xcodeproj -scheme App \
  -destination 'generic/platform=iOS Simulator' -derivedDataPath apple/DerivedData \
  CODE_SIGN_IDENTITY=- CODE_SIGNING_ALLOWED=YES CODE_SIGNING_REQUIRED=NO DEVELOPMENT_TEAM= \
  BUNDLE_ID_PREFIX=com.example   # also when Local.xcconfig names the real one
xcrun simctl install $phone apple/DerivedData/Build/Products/Debug-iphonesimulator/App.app
xcrun simctl launch $phone com.example.app.dev -invented runner   # or lifter, newRunner, nothing
xcrun simctl ui $phone appearance dark
xcrun simctl ui $phone content_size accessibility-extra-extra-extra-large
xcrun simctl io $phone screenshot <file in your scratch folder>.png
```

- **Without `-invented`** the app asks the simulator's Health, which is empty: "No data found. Check permissions."
- **`-lastNight poor`** (or `short`, `missing`, `batteryRanOut`, `withoutHeart`) changes the last invented night. `SIMCTL_CHILD_TZ=<zone>` before `xcrun simctl launch`, with a zone where it is 5 to 10 AM now, shows "Waiting for last night's sleep".
- **`-pastRace 9`** adds a half marathon 9 days ago that nobody named as a race, so Today asks about it first.
- **`-records YES`** with `-invented runner` adds an invented history of bests, once: a new best in a lift yesterday and in a 5K two days ago, and a mile four days ago that looks too fast. `-recordYears 6` with it adds six years of runs and lifts, some of a place that nobody knows.
- **`-lifts invented`** adds two invented workouts, so that a lift has sets and weights. `-watch ready` (or `noApp`, `none`) says which watch there is, for the button on Today.
- **Settings, "Test copy"** switches the invented person and last night, loads a sore spot from `vectors/pain.json`, does today's workout after 4 seconds, so that you can watch the piece go in, or starts over.
- **A race:** the Plan tab sets one. Settings, "Test copy", "Set an invented race" has race day, race week, best effort and the days after a race.
- **To tap through it,** use a small UI test project in your scratch folder, not in the repo.
- **The opening:** `-invented little` has a week of history. `-slowHealth 1` makes each part of the past take a second, to see it come in, or to terminate the app halfway: the next launch goes on without the first page.
- **Go through:** the opening up to Today, and each question there. "There is nothing older" with `-invented little`, and then each mix: only Running mentions a long run. Fine, Tired and back, Change today with Undo, "Not today" and back, the week, and the last 30 mornings. Today's workout done, once from the menu and once saved to Health by another app. A sore spot opened, checked in, corrected, stopped and looked at. Each emergency sign. A copy saved, everything deleted, and the copy brought in again. Last night of each kind, on Today and Body. An update: the version from before, set up on nights in the simulator's Health, and the new one installed over it. Light, dark and the largest text.
- **Clean up:** `xcrun simctl delete $phone`. Delete only your own.

## The watch simulator

The build above holds the watch app too. Use a phone and watch of your own, paired with each other. The smallest and the largest watch show most layout mistakes.

```sh
phone=$(xcrun simctl create my-phone "iPhone 17" iOS27.3)
watch=$(xcrun simctl create my-watch "Apple Watch SE 3 (40mm)" watchOS27.3)   # and "Apple Watch Ultra 4 (49mm)"
xcrun simctl pair $watch $phone && xcrun simctl boot $phone && xcrun simctl boot $watch
products=apple/DerivedData/Build/Products
xcrun simctl install $phone $products/Debug-iphonesimulator/App.app
xcrun simctl install $watch $products/Debug-watchsimulator/WatchApp.app
link=<an empty folder in your scratch folder>
xcrun simctl launch $phone com.example.app.dev -invented runner -link $link   # tap Use Apple Health, or there is no day to send
xcrun simctl launch $watch com.example.app.dev.watchkitapp -invented YES -link $link   # YES leaves its Health alone
```

- **`-link` stands in for WatchConnectivity,** which doesn't work here: the phone's simulator has no `appconduitd`, so its session never activates. The files in the folder are what would be sent, and they wait until the other app runs. So this proves what is sent and what each side does with it, never the sending itself. Shut down any other watch that uses the folder, or it takes the messages.
- **With the phone off:** terminate the phone's app, answer on the watch, and launch it again. The answer has to be there once.
- **An old day:** Settings, "Test copy", "The watch's day". 4 days old says "Last update" with the weekday, 8 days old offers only easy, light or rest.
- **Start** plays an invented run, so nothing goes to Health: countdown, parts, cues, every button, the end and the record that goes to the phone. Add `-replay 20` to the watch's launch for 20 times the speed. Kill the app in the middle only without `-invented` and `-replay`: a replay leaves no log to go on from.
- **A real session** needs the watch's own Health. Launch it without `-invented`, after `xcrun simctl privacy $watch grant location com.example.app.dev` (and the same with `.watchkitapp`), because the watch's simulator doesn't ask for location without the phone's app. The simulator makes up a heart rate and a distance. `xcrun simctl location $watch run "City Run"` moves it. To crash or fail at a bad moment, use [the launch options](../../../docs/running.md#trying-it-in-the-simulator), and count the workouts in Health afterwards: one for each run. If Health is refused once, only `xcrun simctl erase $watch` makes it ask again.
- "Do today's workout in 4 seconds" on the phone finishes the day too.
- **Go through:** the watch before the phone's opening, then each kind of day, Steps, each feel, a check-in with None, with a sign that stops and with one that doesn't, Change today with Undo, a new sore spot, and each emergency sign up to "A doctor says I can train". Do each stop once on the watch and once on the phone, and look at both.
- **A lift:** make workouts on the phone under Lift, or start the watch with `-lifts invented` for two invented ones. That alone isn't enough: without a day from the phone a fresh watch only says "No plan yet". So launch the phone first with `-invented lifter -link $link`, tap Use Apple Health and "Not now", and wait until today is there. The watch deletes the day when it reads it, so keep a copy of `$link/to-watch` for the next fresh install. `-rest 5` makes every rest 5 seconds. Choose Lift under Change today if it isn't a lift day. Close the app with `simctl terminate` in the middle: the next launch has to show the same set or rest. Without `-invented` it records with this simulator's Health, which should end up with one workout. `xcrun simctl spawn $watch log show --last 5m --predicate 'subsystem == "lift"'` has the time from each tap until it was on disk.
- **Clean up:** `xcrun simctl delete $watch $phone`.

## What only a real watch can prove

Never report these as verified from a test or a simulator. Say "needs the watch" and name the test. The questions are in [docs/architecture.md](../../../docs/architecture.md#real-device-tests).

| Needs the watch, with the phone where it matters | Test |
|---|---|
| Start hands the run to the Workout app if ours can't save to Health, and how many taps it takes | S1 |
| A run of ours: distance next to Apple's, cues with the wrist down, Auto-Pause in a timed part, going on after a crash with its route, End while paused, battery, both-button pause, Water Lock | S10 |
| The finished run carries our plan ID and its steps | S2 |
| Runs listed ahead arrive and are removed, and how big a snapshot can be | S3 |
| Last night's sleep and heart data is there at waking, with the phone locked | S4 |
| Rest haptics on time with the wrist down, also in Low Power Mode | S5 |
| Double Tap and the Action button log a set, wrist up and down | S6 |
| Phone and watch in one session: delay, order, reconnecting, phone locked | S7 |
| A crash or force-quit in a lift loses no set | S8 |
| Background delivery, real heart rate, Always On timing | By hand |

S9 needs a real StrongLifts export on the phone, which only the owner opens. Agents never copy data, logs or screenshots off the owner's devices.

## The proof report

Short, and written so that someone else can repeat it:

1. **Claim:** what works now, in one sentence, and the commit it was tested on.
2. **Proof:** each command or request with its actual result, trimmed, including the one that was refused.
3. **Logs:** what they showed, errors included.
4. **Not proved:** what you skipped or couldn't run, and what needs the simulator, the watch or the owner.
5. **Cleanup:** what you started is stopped, and `git status` is clean.

If something failed, lead with that. "Should work" is not a result. Before posting any of it in a pull request, run `make check-text FILE=path`.
