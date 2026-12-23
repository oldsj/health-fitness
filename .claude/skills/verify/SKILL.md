---
name: verify
description: Prove that a change works end to end by running the real thing on invented data. Use after changing the server, rules or storage, before calling a step done or asking for a merge, when reviewing someone else's change, and whenever asked to run, try, check or verify the app or the Worker. Passing tests alone are not proof.
---

# Verify a change

Run the changed thing the way its user would, then try to break it. A proof has three parts: it does what the step's "Done when" in [docs/plan.md](../../../docs/plan.md) says, it refuses what it must refuse, and the logs show nothing they shouldn't.

- Use invented data only. Nothing here touches Cloudflare, a login, a real device or anyone's exports.
- The Mac is shared. Run builds with `nice -n 10`, and only one full `make check` at a time across all worktrees.

## The Worker

Run each block from `server/` in **your own** worktree. If your shell resets between calls, `cd` there by full path each time. Everything the run writes goes in `server/.wrangler/verify/`, which git ignores, and the system picks free ports, so worktrees don't clash.

**1. Tests and types.** This also installs the packages.

```sh
make -C .. server types
```

**2. Start it and wait until it answers.** This prints the address and `{"ok":true}`, or the log if it fails.

```sh
run=.wrangler/verify
if [ -f $run/pid ] && kill -0 "$(cat $run/pid)" 2>/dev/null; then
  echo "Already running at $(cat $run/url). Stop it first."
else
  mkdir -p $run && rm -f $run/url && touch $run/vars
  WRANGLER_SEND_METRICS=false WRANGLER_HIDE_BANNER=true \
  WRANGLER_LOG_PATH=$run/wrangler.log WRANGLER_REGISTRY_PATH=$run/registry \
    nohup "$PWD/node_modules/.bin/wrangler" dev --local --ip 127.0.0.1 --port 0 --inspector-port 0 \
    --env-file $run/vars --persist-to $run/state --show-interactive-dev-session=false \
    >$run/out.log 2>&1 </dev/null &
  echo $! >$run/pid
  for _ in $(seq 60); do
    url=$(sed -n 's/.*Ready on \(http[^ ]*\).*/\1/p' $run/out.log)
    [ -n "$url" ] && curl -fsS "$url/v1/health" && echo "$url" >$run/url && break
    sleep 0.5
  done
  echo; cat $run/url || cat $run/out.log
fi
```

`--local` turns off remote bindings; never use `--remote` or `--tunnel`. If the code needs a secret, put an invented `NAME=value` in `.wrangler/verify/vars` before starting. That file is used instead of `.dev.vars`, which may hold real values: don't open it.

**3. Send real requests.** One that must work, and one that must be refused. Look at the status and the body.

```sh
url=$(cat .wrangler/verify/url)
curl -sS -i "$url/v1/health"
curl -sS -i -X POST "$url/v1/sync" -H 'content-type: application/json' -d '{"note":"invented-marker"}'
```

Today the second gives `404`, because only the health route exists. Replace both with requests for what you changed. For a refusal, also show that it changed nothing: read the data back through a public route.

**4. Read the logs.** There should be a line for each request you sent, no errors, and nothing from a request body.

```sh
sed -n '/Ready on/,$p' .wrangler/verify/out.log
grep -c invented-marker .wrangler/verify/out.log   # must print 0
```

**5. Stop only what you started.** Never use `pkill` or `killall`: other worktrees run the same program.

```sh
pid=$(cat .wrangler/verify/pid)
if ps -o command= -p "$pid" | grep -qF "$PWD/node_modules/.bin/wrangler"; then
  kill "$pid"
  while kill -0 "$pid" 2>/dev/null; do sleep 0.2; done
  echo stopped
fi
```

The data is still there, so run step 2 again to prove that something survives a restart. When you are done, stop it and delete the folder:

```sh
rm -r .wrangler/verify
```

Step 16 adds pairing, sync, delete, backup and restore. Add their requests here then.

## The rules and storage

Run from the root of your worktree:

```sh
nice -n 10 swift test --jobs 3 --package-path packages/Core
nice -n 10 swift test --jobs 3 --package-path packages/Store
```

Add `--filter <test name>` to run one test. Then go past "the tests pass":

- **Rules.** Take a worked example from [docs/recommendation.md](../../../docs/recommendation.md) or `vectors/`, work out the answer by hand from the doc, and compare it with what the public function returns. Change one input so that a limit or a stop applies, and show that the answer gets stricter. From step 3, `swift run pick` prints a pick as text: add its command here then.
- **Storage.** Use a database file on disk, never in memory. Write through the public functions, close it, open it again and compare. For a schema change, open a file made by the version before. For export or import, export, import into an empty database, export again, and compare the two files.
- **Show that the test can fail.** Break the rule on purpose, see its test fail, and put the rule back. `git diff` must then show only your change.

## The iPhone simulator

Not written yet. Step 6 adds it with the phone app.

## The watch simulator

Not written yet. Step 7 adds it with the watch app.

## What only a real watch can prove

Never report these as verified from a test or a simulator. Say "needs the watch" and name the test. The questions are in [docs/architecture.md](../../../docs/architecture.md#real-device-tests).

| Needs the watch, with the phone where it matters | Test |
|---|---|
| Start hands the run to the Workout app, and how many taps it takes | S1 |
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
