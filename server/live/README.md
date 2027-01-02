# Putting the server on Cloudflare

For the owner, at their own Mac. One script does the work, and this page has the clicks around it.

- **First sitting, 30 to 40 minutes:** lab goes live with invented data, a restore is tested there, and then the real server goes live, empty and closed to everybody.
- **Second sitting, about 5 minutes, on another day:** your iPhone is let in, and real data starts.

**If lab shows that something doesn't work at Cloudflare, the sitting ends there.** Nothing is live then, and nothing is lost. Give the last lines to the agent, and go on another day.

The script changes nothing at Cloudflare before you type `yes`, and says first what will happen. You can stop it with Control-C at any point and run it again: it sees what is there and goes on. It makes the keys, and saves them in 1Password before it uses them. No secret is ever shown.

Real names and addresses never go in this repo. The script asks for them once and keeps them in `~/.config/health-fitness/server-live.json`, without any secret.

## First sitting

### 1. Tools (5 minutes)

In Terminal:

```sh
brew install node rustup cloudflared 1password-cli
```

In the 1Password app, open **Settings > Developer** and turn on **Integrate with 1Password CLI** ([1Password](https://developer.1password.com/docs/cli/app-integration/)). If you want the keys in a vault of their own, make it now.

### 2. Start the script (2 minutes)

The agent names the commit to use, after every check on GitHub passed for it. The script asks GitHub again, and takes no other. In your clone of this repo:

```sh
git fetch && git switch --detach <commit>
./server/live/cloud.ts setup
```

First it builds the server from a fresh copy. That takes 3 to 10 minutes and needs nobody, so do steps 3 and 4 meanwhile.

### 3. The account at Cloudflare (8 minutes)

Be sure that the right account is open. Everything here is free up to its limits, but Cloudflare asks for a way to pay in a and b.

| | What | Where |
|---|---|---|
| a | Storage for the backups | **[R2 > Overview](https://dash.cloudflare.com/?to=/:account/r2/overview)**, and finish the checkout. Make no bucket ([Cloudflare](https://developers.cloudflare.com/r2/get-started/)) |
| b | The sign-in | **Zero Trust**, choose a team name, the **Free** plan, and the way to pay. Add no application and no login method ([Cloudflare](https://developers.cloudflare.com/cloudflare-one/setup/)). Take a name that says nothing about you: whoever finds the server's address can see it |
| c | The account's name on `workers.dev` | **[Workers & Pages](https://dash.cloudflare.com/?to=/:account/workers-and-pages)**. If it shows **Your subdomain**, it is done ([Cloudflare](https://developers.cloudflare.com/workers/configuration/routing/workers-dev/)) |

### 4. A token for one day (4 minutes)

It lets the script do the rest. Open [this form](https://dash.cloudflare.com/?to=/:account/api-tokens&permissionGroupKeys=%5B%7B%22key%22%3A%22workers_scripts%22%2C%22type%22%3A%22edit%22%7D%2C%7B%22key%22%3A%22workers_r2%22%2C%22type%22%3A%22edit%22%7D%2C%7B%22key%22%3A%22access%22%2C%22type%22%3A%22edit%22%7D%2C%7B%22key%22%3A%22access_acct%22%2C%22type%22%3A%22read%22%7D%5D&name=app-server-setup), which has most of it filled in ([Cloudflare](https://developers.cloudflare.com/fundamentals/api/how-to/account-owned-token-template/)). If it opens empty: **Manage account > Settings > Access management > Account API tokens > Create token > Start from scratch** ([Cloudflare](https://developers.cloudflare.com/fundamentals/api/get-started/account-owned-tokens/)).

1. The scope is **Entire Account**, with exactly these permissions. **You add the last one by hand:**

   | Permission | Level | What for |
   |---|---|---|
   | Workers Scripts (or **Workers**, level **Admin**) | Edit | Puts the two servers there, and compares their settings |
   | Workers R2 Storage | Edit | Makes the two buckets, and reads one invented backup in lab |
   | Access: Apps and Policies | Edit | Makes the two applications in front of each server |
   | Access: Organizations, Identity Providers, and Groups | Read | Reads the team's name and its login method |
   | Access: Service Tokens | Edit | Makes a key for each phone, and deletes the test's |

2. **Token expiration > Custom:** tomorrow.
3. **Review token > Create token.** Copy it, and paste it only into the script.

### 5. Back to the script (12 minutes, mostly waiting)

It asks, once:

- the vault in 1Password;
- the account's ID, which is in the address bar of the dashboard ([Cloudflare](https://developers.cloudflare.com/fundamentals/account/find-account-and-zone-ids/));
- the token, which doesn't show while you paste it;
- whether this is the right account. It shows the apps that are in it;
- the email address you sign in to Cloudflare with.

Then it says three times what will happen, and waits for `yes`:

1. **Lab.** It puts the server there, sees it refuse everybody by itself, and only then puts the sign-in in front.
2. **The restore test.** Your browser opens once for the sign-in. An invented phone syncs invented records, they are backed up, one is deleted, and the backup brings it back. It also opens the backup on your Mac with the key from 1Password. Then it cleans up.
3. **Live.** The same files that lab just proved, with keys of its own. If an empty app holds the name already, the list says that it is replaced. Live stays empty, and no phone gets in.

Claude stays shut out of both servers, and the script makes no application for it. Its address is tried signed out too, and `verify` says so if somebody switched it on.

It ends with `All done`, or with `Stopped:` and what to do.

### 6. Afterwards (2 minutes)

- Delete the token on the page of step 4, unless you do the second sitting today. It ends tomorrow anyway.
- The next morning, open `https://<address of live>/v1/health`. `last_backup_at` has a time from last night, after 08:00 UTC, so the nightly backup runs.

## Before real data

From then on Cloudflare holds a copy of your training data, encrypted, and of a value a day for the readings from Apple Health that you say yes to in the app. So first, in about 10 minutes:

- **Your login** gets a passkey (Touch ID), and the backup codes go in 1Password: [Dashboard](https://dash.cloudflare.com/), your profile icon > **My Profile > Authentication > Security Key Authentication > Add** ([Cloudflare](https://developers.cloudflare.com/fundamentals/user-profiles/2fa/)).
- **Nobody else is in the account:** **Manage account > Members** shows only you ([Cloudflare](https://developers.cloudflare.com/fundamentals/manage-members/manage/)). A member could read what the server can.
- **An email when it starts to cost money,** for example at $5: **[Billing](https://dash.cloudflare.com/?to=/:account/billing) > Billable Usage > Create budget alert** ([Cloudflare](https://developers.cloudflare.com/billing/manage/budget-alerts/)). It warns and stops nothing.
- **Backups stay for 30 days after somebody deletes everything,** so for that long a delete can be undone. That is `BACKUP_DAYS_AFTER_DELETE` in [wrangler.jsonc](../wrangler.jsonc). The lab has 0, because its restore test checks that a delete takes the backups with it. A change needs a commit, then `deploy lab`, `restore-test lab` and `deploy live`.
- **Your yes to real data** ([OK 5](../../docs/plan.md#points-that-need-the-owners-explicit-ok)). The script asks for the words `real data`.

## Second sitting: the iPhone

You need a build of the app that knows the address of live, which is `SERVER_HOST_LIVE` in `apple/Config/Local.xcconfig`. If the token has ended, make one as in step 4.

1. Run `./server/live/cloud.ts phone live` (3 minutes). It tries the server signed out, asks for a name for the phone, and your browser opens once. Then type `real data`.
2. On the iPhone, open the new item in 1Password, copy its key, and paste it in the app under **Settings > Your server**. The button there says what goes where (1 minute).
3. Delete the token at Cloudflare.

The key is good for one phone and one year. To shut a phone out, delete it in the app's list of devices, or delete its token at Cloudflare: **[Service tokens](https://dash.cloudflare.com/?to=/:account/access/service-auth/service-tokens)** ([Cloudflare](https://developers.cloudflare.com/cloudflare-one/access-controls/service-credentials/service-tokens/)).

## Going back to a backup

**Only the phone is lost? Don't restore. Run `phone live`** for the new one, and shut the lost one out [as above](#second-sitting-the-iphone).

A restore is for when the server lost something, or its data is broken. It needs no phone. About 5 minutes, and 4 more if the token has ended (step 4).

1. Run `./server/live/cloud.ts restore live`. Your browser opens once.
2. It says whom it brings back. If several people have backups, it asks whose first.
3. It lists the backups of the last 30 days, with the time and the number of records. Take the newest one from before the number of records dropped. Type its number, and then `yes`. It restores that one beside what is there now, compares it, and backs up what is in use.
4. Type `go back`. From then on the server uses the restored copy. What it used before is in the list too, so you can go back to that as well. If it couldn't be backed up, the question says so.

A phone that is still let in then sends again what it has. So this brings back what was lost, and doesn't undo a mistake that is still on the phone.

**If the whole server is gone from Cloudflare,** but its storage is still there: `setup`, then `restore live`, and only then `phone live`. The other way around, the phone would start as somebody new.

## At any time

`./server/live/cloud.ts` alone lists what it can do. `verify live` tries the server signed out, and compares what is live with this repo. It changes nothing at Cloudflare. It needs a token that hasn't ended.

## When something is different

| What you see | What to do |
|---|---|
| The checks haven't all passed | Use exactly the commit that the agent named (step 2). If it is that one, tell the agent |
| The build failed | Run it again. If it fails twice, give the agent the last lines. Nothing was sent |
| Cloudflare refused something, and it isn't allowed | A permission is missing. Compare the token with the list in step 4. You can edit it and run the script again |
| `the team has no login method "Cloudflare"` | An older team can lack it: **Zero Trust > Integrations > Identity providers > Add new identity provider > Cloudflare** ([Cloudflare](https://developers.cloudflare.com/cloudflare-one/integrations/identity-providers/cloudflare/)) |
| The browser says that you have no access | The address you gave isn't the one you sign in with. Delete `~/.config/health-fitness/server-live.json` and run `setup` again: it asks everything again, and sets the right address |
| It is the wrong account, or the wrong vault | Answer `no`, or stop with Control-C, delete the same file, and run it again |
| The browser doesn't open | The address is in the Terminal window. Open it yourself within 10 minutes |
| `answered 302` for `/v1/devices` | A phone would get a login page. The setting "401 Response for Service Auth policies" isn't on. Run the deploy again, which sets it |
| `answered 403` with error 1010 | Cloudflare takes the script for a bot. Give it to the agent |
| `isn't as it should be`, with a setting | Somebody changed it in the dashboard, or Cloudflare calls it something else than we expected. Run the deploy again. If it stays, give the line to the agent, and let no phone in |
| Somebody changed it by hand | A change in the dashboard, or of one secret, makes a version that this script didn't put there. The deploy puts the repo's version back, and names the last commit from here. It asks for the words `replace it` if there is none |
| It wants to go on `without a backup` | The backup before a new version failed, for example because nobody can sign in. Type it only if the phone still has everything |
| The keys aren't in 1Password, but the server has some | Look in your other vaults, and in 1Password under **Recently Deleted** and **Archive**. The script never makes new ones, because what the old ones sealed would be lost. If they are gone for good, the phone still has everything: ask the agent for a clean start |
| Keys are in 1Password twice | The right ones are those that the server answers to. Rename one of the two items, and run `phone lab` or `phone live` up to `Go ahead?`. If it gets there, the item that kept its name is right, and `no` ends it. If it stops with a 401, swap the names and try again. Archive the wrong one, and delete none |
| You stopped `phone` halfway | Run it again with another name for the phone. Then delete what has the first name, in 1Password and under Service tokens at Cloudflare |
| `the server refused to …: 401`, or `the phone's key got 401` | Something isn't everywhere yet. Run the same command again after 5 minutes. If it stays, give the line to the agent |
| `this backup is damaged` | Nothing was changed. Run it again, and take the one before |
| `the server doesn't have the key of this backup` | Nothing was changed. The server has another data key than the one that sealed it. Look in 1Password for a second item with keys, also in the archive, and give this to the agent |
| `the server refused to restore this backup`, with a number | Nothing was changed. **503:** something went wrong on the way, so run it again. **404:** the backup is gone, because it was too old or its owner deleted everything. Take another one. **409:** run it again |
| `the switch was refused`, or `got no answer` | The line says what the server uses now. Run it again. With 409, somebody else switched meanwhile |
| `Nobody is there, but there are backups` | Stop with Control-C, and run `restore live` first. Type `somebody new` only for a person who was never there before |
| The restore test stopped | Nothing goes live. Run it again: it cleans up what the first try left. If it stops at the same place, give the line to the agent |

## What Cloudflare's docs don't confirm

Lab shows each of these first, with invented data only:

- That an application for a path, with a [public path](https://developers.cloudflare.com/cloudflare-one/access-controls/applications/http-apps/self-hosted-public-app/) in it, works on a `workers.dev` address. The docs have each, but not both together.
- That `cloudflared`, which opens your browser, can sign in to an application for a path on `workers.dev`.
- That the filled-in form of step 4 has all four permissions. The docs list the names, but not what each one selects.
