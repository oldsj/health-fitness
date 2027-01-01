#!/usr/bin/env node
// Puts the server on Cloudflare, from the owner's own Mac. README.md, beside this file, has the steps
// around it.
//
//   cloud.ts setup               everything of the first day: lab with invented data, the restore test
//                                there, then live, empty and closed. It is the next three in a row
//   cloud.ts deploy lab|live     puts the commit in this folder there. Live only after the restore test
//   cloud.ts restore-test lab    fills, backs up, restores and compares, with invented records
//   cloud.ts phone lab|live      makes a key for one phone, and lets it in
//   cloud.ts restore lab|live    goes back to one of the backups. What is there now stays beside it
//   cloud.ts verify lab|live     tries it signed out, and compares the live settings. Changes nothing
//
// Each can be stopped and run again at any point. Nothing changes at Cloudflare before you type "yes".
//
// Where the secrets are: in 1Password, and in this script's memory until it ends. The Cloudflare token is
// in the environment of one command at a time. No secret is ever printed, or in a command's arguments,
// which other programs can see. Only one is in a file: Cloudflare's program writes the sign-in of the
// browser to a folder of its own, which is deleted right after it.
import { createHash, randomBytes } from "node:crypto";
import { readFileSync, realpathSync, writeFileSync } from "node:fs";
import { join } from "node:path";
import { fileURLToPath } from "node:url";
import {
  Cloudflare,
  look,
  lookAtAccess,
  messageFor,
  type Seen,
  tagOf,
  varsOf,
} from "./cloudflare.ts";
import { askFor, facts, keep, Safe } from "./owner.ts";
import {
  build,
  checkedCommit,
  commitHere,
  isBefore,
  type Place,
  type Release,
  type Settings,
  settingsOf,
} from "./release.ts";
import { describeBackup, describePerson, everybody, type Person, restore } from "./restore.ts";
import { restoreTest } from "./restore-test.ts";
import { checkPhone, done, eventually, signedOut, signIn } from "./server.ts";
import { agree, type Loose, need, parse, realWorld, Stop, stop, type World } from "./world.ts";

type Session = { world: World; safe: Safe; cloud: Cloudflare; email: string };

/** What this script can do, and whether that needs a place. */
const COMMANDS: Record<string, boolean> = {
  ...{ setup: false, deploy: true, "restore-test": true, restore: true, phone: true, verify: true },
};

export async function main(world: World, args: string[]): Promise<void> {
  const [command = "", to, ...more] = args;
  const place: Place | undefined = to === "lab" || to === "live" ? to : undefined;
  const needsPlace = COMMANDS[command];
  if (needsPlace === undefined || more.length || needsPlace !== (to !== undefined))
    stop("it doesn't know that. Without anything behind it, this script says what it can do.");
  if (needsPlace && !place) stop("it knows lab and live, and no other place.");
  // The test itself has no way to live either: see restore-test.ts.
  if (command === "restore-test" && place !== "lab") stop("that runs in lab and nowhere else.");

  await tools(world);
  // These two put no code there. A restore mustn't have to wait for GitHub.
  if (place && (command === "verify" || command === "restore")) {
    const commit = await commitHere(world);
    const session = await start(world, commit);
    if (command === "restore") return goBack(session, commit, place);
    await check(session, commit, place);
    return;
  }
  const commit = await checkedCommit(world);
  if (command === "phone" && place) return letIn(await start(world, commit), commit, place);

  // The build comes first: it needs nobody, and there is no secret yet that it could read.
  const release = await build(world, commit);
  const session = await start(world, commit);
  if (command === "deploy" && place) {
    if ((await deploy(session, release, place)) === "lost") world.say(`\n${afterLoss(place)}`);
    return;
  }
  if (command === "restore-test") return prove(session, release);
  if (await isProved(session, release)) world.say("\nLab has passed the restore test already.");
  else {
    world.say("\n1 of 3: lab, for invented data.");
    await deploy(session, release, "lab");
    world.say("\n2 of 3: the restore test.");
    await prove(session, release);
  }
  world.say("\n3 of 3: live, empty and closed.");
  const next = {
    new: "No phone is let in yet: README.md, the second sitting.",
    used: "For another phone: phone live",
    lost: afterLoss("live"),
  };
  world.say(`\nAll done. ${next[await deploy(session, release, "live")]}`);
}

// MARK: Before anything

async function tools(world: World): Promise<void> {
  const [major] = process.versions.node.split(".");
  if (Number(major) < 24) stop(`node is ${process.version}, and has to be 24 or newer.`);
  const missing: string[] = [];
  for (const tool of ["git", "op", "cloudflared", "npm", "rustup", "curl"])
    if ((await world.run("/usr/bin/which", [tool])).code !== 0) missing.push(tool);
  // Homebrew doesn't put this one where others look.
  const rustup = missing.indexOf("rustup");
  if (rustup >= 0 && (await world.run("/opt/homebrew/opt/rustup/bin/rustup", ["-V"])).code === 0)
    missing.splice(rustup, 1);
  if (missing.length) stop(`${missing.join(" and ")} isn't installed. README.md, step 1.`);
}

/** The right account, a token that works, and the owner's 1Password. */
async function start(world: World, commit: string): Promise<Session> {
  const safe = await Safe.open(world);
  const known = facts(world);
  const question = "The account's ID, from the address bar: dash.cloudflare.com/<ID>";
  const account = known.account ?? (await askFor(world, question, /^[0-9a-f]{32}$/));
  const cloud = await withToken(
    world,
    safe,
    account,
    (await settingsOf(world, commit, "lab")).name,
  );

  if (!known.account) {
    const apps = (await cloud.ask("GET", "/workers/scripts")).map((app: Loose) => app.id);
    const { subdomain } = (await cloud.find("/workers/subdomain")) ?? {};
    world.say(`Its address: ${subdomain ? `${subdomain}.workers.dev` : "none yet"}`);
    world.say(`Apps in it:  ${apps.join(", ") || "none"}`);
    await agree(world, ["Remembers that this is the account of this app, and never uses another"]);
    keep(world, { account });
  }
  let { email } = known;
  if (!email) {
    const which = "Your address at Cloudflare. Only this one can sign in as the operator";
    email = (await askFor(world, which, /^[^\s@"]+@[^\s@"]+\.[^\s@"]+$/)).toLowerCase();
    keep(world, { email });
  }
  return { world, safe, cloud, email };
}

/** The token is made for one day. It stays in 1Password until it ends, so it is pasted only once. */
async function withToken(
  world: World,
  safe: Safe,
  account: string,
  lab: string,
): Promise<Cloudflare> {
  const title = `${lab.replace(/-lab$/, "")} setup token, until `;
  const until = (item: { title: string }) => item.title.slice(title.length);
  const [last] = (await safe.list())
    .filter((item) => item.title.startsWith(title) && Date.parse(until(item)) > Date.now())
    .sort((a, b) => (until(a) < until(b) ? 1 : -1));
  let token = last && (await safe.read(last.id, "token"));
  for (let tries = 0; tries < 3; tries++) {
    const isNew = !token;
    token ??= await askFor(
      world,
      "The Cloudflare token, from README.md, step 4 (it doesn't show)",
      /^[\w-]{20,200}$/,
      true,
    );
    world.hide(token);
    const cloud = new Cloudflare(world, account, token);
    const url = `https://api.cloudflare.com/client/v4/accounts/${account}/tokens/verify`;
    const answer = await world.fetch(url, { headers: { authorization: `Bearer ${token}` } });
    const { result } = parse(await answer.text(), "Cloudflare's answer about the token");
    if (answer.ok && result?.status === "active") {
      const ends = result.expires_on;
      if (!ends)
        stop("this token has no end. Delete it, and make one for a day: README.md, step 4.");
      const days = Math.ceil((Date.parse(ends) - Date.now()) / 86_400_000);
      world.say(
        `Account: ${account}\nToken:   works until ${new Date(ends).toLocaleString("en-US")}`,
      );
      if (days > 3)
        world.say(`That is ${days} days. Delete it at Cloudflare as soon as you are done.`);
      if (isNew) {
        const note =
          "Changes this app's server at Cloudflare. After its end it is good for nothing.";
        await safe.save(`${title}${ends}`, note, { token });
      }
      return cloud;
    }
    world.say("Cloudflare doesn't take this token for this account.");
    token = undefined;
  }
  return stop("it needs a token that works: README.md, step 4.");
}

const titleOf = (settings: Settings) => `${settings.name} keys`;

async function keysOf({ safe }: Session, settings: Settings) {
  const id = await safe.find(titleOf(settings));
  if (!id) stop(`"${titleOf(settings)}" isn't in 1Password. README.md, the table at the end.`);
  const operator = await safe.read(id, "operator-key");
  const data = await safe.read(id, "data-keys");
  if (!/^[\w-]{43}$/.test(operator) || !/^[0-9a-f]{64}( [0-9a-f]{64})*$/.test(data))
    stop(`"${titleOf(settings)}" in 1Password doesn't hold keys that this script made.`);
  return { operator, data };
}

// MARK: Deploying

// wrangler writes no log, reports nothing and asks nothing.
const QUIET = {
  CI: "true",
  WRANGLER_WRITE_LOGS: "false",
  WRANGLER_SEND_METRICS: "false",
  WRANGLER_SEND_ERROR_REPORTS: "false",
  WRANGLER_HIDE_BANNER: "true",
};

/** Hands the built files and their settings to Cloudflare. Secrets go in through a pipe. */
async function ship(
  { world, cloud }: Session,
  release: Release,
  settings: Settings,
  { vars, secrets, isDry }: { vars: Loose; secrets?: Record<string, string>; isDry?: true },
): Promise<void> {
  const file = join(release.server, `deploy.${settings.name}.json`);
  writeFileSync(file, JSON.stringify({ ...settings, vars: { ...settings.vars, ...vars } }));
  const { commit } = release;
  const message = messageFor(release.built);
  const args = ["deploy", "--config", file, "--tag", commit, "--message", message];
  if (secrets) args.push("--secrets-file", "/dev/stdin");
  if (isDry) args.push("--dry-run");
  const key = { CLOUDFLARE_API_TOKEN: cloud.token, CLOUDFLARE_ACCOUNT_ID: cloud.account };
  const why = isDry
    ? "wrangler can't use these files. Nothing was sent."
    : "wrangler didn't do it.";
  await need(world, why, join(release.server, "node_modules/.bin/wrangler"), args, {
    cwd: world.folder(), // an empty one, because it reads settings where it runs
    env: { ...QUIET, ...(!isDry && key) },
    ...(secrets && { input: JSON.stringify(secrets) }),
  });
}

const SECRETS = ["OPERATOR_KEY_HASH", "DATA_KEYS"];

/** What was there before: nothing, a server, or only the backups of one. */
type Before = "new" | "used" | "lost";

const afterLoss = (place: Place) =>
  `The backups of an earlier server are still there. Bring them back before you let a phone in: restore ${place}`;

async function deploy(session: Session, release: Release, place: Place): Promise<Before> {
  const { world, safe, cloud, email } = session;
  const settings = await settingsOf(world, release.commit, place);
  if (place === "live" && !(await isProved(session, release)))
    stop(
      "lab hasn't passed the restore test with this commit. Run: deploy lab, then restore-test lab",
    );
  const seen = await look(cloud, settings);
  const isOurs = seen.worker === "ours";
  const last = seen.commit ?? seen.before;
  if (last && !(await isBefore(world, last, release.commit)))
    stop(`${place} has a newer version than this folder, or an unknown one. Nothing was changed.`);
  const isUnknown = isOurs && !last;
  const access = await lookAtAccess(cloud, settings, seen, email);
  if (access.strange.length) stop(`${access.strange.join(", ")} is for this address too.`);

  const title = titleOf(settings);
  const hasKeys = (await safe.find(title)) !== undefined;
  // A new key would lock everybody out of what the old one sealed, for good.
  if (!hasKeys && (isOurs || seen.secrets.length || seen.bucket === "used"))
    stop(
      `"${title}" isn't in 1Password, but ${place} already has keys or backups. It never makes new ones then: README.md, the table at the end.`,
    );
  // Access comes only after the Worker itself was seen to refuse everybody.
  const isNew = access.applications.every((one) => !one.id);
  // Data can be there if anybody could ever get in, also when that is broken now. The backup then fails,
  // and the owner decides.
  const couldGetIn = Object.keys(seen.vars).length > 0 || !seen.commit || seen.bucket === "used";
  const isInUse = place === "live" && isOurs && couldGetIn;
  await ship(session, release, settings, { vars: {}, isDry: true });

  const changes = access.applications.flatMap(({ id, what, want, different }) => {
    if (!id) return [`Makes "${want.name}" in Cloudflare Access: ${what}`];
    return different.length ? [`Puts "${want.name}" in Access back to what the repo says`] : [];
  });
  const what = [
    ...(seen.worker === "empty"
      ? [`Takes the place of the app ${settings.name}, which is there now and holds nothing`]
      : []),
    ...(isUnknown
      ? [`REPLACES A VERSION THAT NOBODY CAN NAME: ${place} has none that came from here`]
      : []),
    ...(seen.before
      ? [`Puts the repo's version back. Somebody changed ${seen.before.slice(0, 7)} by hand there`]
      : []),
    ...(isInUse ? ["Makes a backup first. Your browser opens for that"] : []),
    ...(seen.bucket === "none" ? [`Makes the storage ${settings.r2_buckets[0].bucket_name}`] : []),
    ...(hasKeys ? [] : [`Makes two keys for ${place}, and saves them in 1Password as "${title}"`]),
    `Puts commit ${release.commit.slice(0, 7)} on ${place}, at https://${seen.host}`,
    ...(isNew ? ["Sees it refuse everybody by itself, and only then goes on"] : []),
    ...changes,
    `Backups stay ${settings.vars.BACKUP_DAYS_AFTER_DELETE} days after somebody deletes everything`,
    "Lets no phone in, and sends nobody's data",
  ];
  await agree(world, what, isUnknown ? "replace it" : "yes");

  if (isInUse) await backUp(session, settings, seen.host);
  if (seen.bucket === "none")
    await cloud.ask("POST", "/r2/buckets", { name: settings.r2_buckets[0].bucket_name });
  if (!hasKeys) {
    const note = `The only copy of the keys of ${settings.name}. Without the data key, everything on the server and all of its backups are lost. Never delete this.`;
    await safe.save(title, note, {
      "operator-key": randomBytes(32).toString("base64url"),
      "data-keys": randomBytes(32).toString("hex"),
    });
    world.say("  ok  the keys are in 1Password");
  }
  // What the server has already stays as it is.
  let secrets: Record<string, string> | undefined;
  if (!SECRETS.every((name) => seen.secrets.includes(name))) {
    const { operator, data } = await keysOf(session, settings);
    const hash = createHash("sha256").update(operator).digest("hex");
    const all = { OPERATOR_KEY_HASH: hash, DATA_KEYS: data };
    secrets = Object.fromEntries(
      Object.entries(all).filter(([name]) => !seen.secrets.includes(name)),
    );
  }

  if (isNew) {
    await ship(session, release, settings, { vars: {}, ...(secrets && { secrets }) });
    secrets = undefined;
    const wrong = await eventually(world, () => signedOut(world, seen.host));
    if (wrong.length) stop(`the server doesn't refuse everybody by itself: ${wrong.join(", ")}.`);
    world.say("  ok  the server refuses everybody by itself");
  }
  for (const { id, want, different } of access.applications) {
    if (!id) await cloud.ask("POST", "/access/apps", want);
    else if (different.length) await cloud.ask("PUT", `/access/apps/${id}`, want);
  }
  const vars = varsOf(await lookAtAccess(cloud, settings, seen, email));
  if (!Object.values(vars).every((value) => value)) stop("Access didn't name its applications.");
  await ship(session, release, settings, { vars, ...(secrets && { secrets }) });
  const { commit, built } = await check(session, release.commit, place);
  if (commit !== release.commit || built !== release.built)
    stop(`${place} doesn't have these files. Run it again.`);
  if (seen.bucket !== "used") return "new";
  return isOurs ? "used" : "lost";
}

async function backUp(session: Session, settings: Settings, host: string): Promise<void> {
  try {
    const { operator } = await keysOf(session, settings);
    const as = await signIn(session.world, host, operator);
    const { failed } = await done(as("POST", "backups"), "back up");
    if (failed) stop("a backup failed.");
    session.world.say("  ok  backed up");
  } catch (error) {
    if (!(error instanceof Stop)) throw error;
    // This release may be what repairs it.
    const how = `Goes on WITHOUT a fresh backup, because of this: ${error.message}`;
    await agree(session.world, [how], "without a backup");
  }
}

async function prove(session: Session, release: Release): Promise<void> {
  const { world, cloud } = session;
  const lab = await settingsOf(world, release.commit, "lab");
  await restoreTest(world, cloud, release, () => keysOf(session, lab));
  keep(world, { proved: { commit: release.commit, built: release.built } });
  world.say("The restore test passed. Live takes exactly these files, and no others.");
}

/** Whether lab has exactly these files now, and passed the restore test with them. */
async function isProved({ world, cloud }: Session, release: Release): Promise<boolean> {
  const { proved } = facts(world);
  if (proved?.commit !== release.commit || proved.built !== release.built) return false;
  const lab = await look(cloud, await settingsOf(world, release.commit, "lab"));
  return lab.commit === release.commit && lab.built === release.built;
}

// MARK: After it

/** Tries it signed out, and compares everything that Cloudflare says about it with the repo. */
async function check({ world, cloud, email }: Session, head: string, place: Place): Promise<Seen> {
  let settings = await settingsOf(world, head, place);
  let seen = await look(cloud, settings);
  if (seen.worker !== "ours") stop(`nothing is live in ${place} yet.`);
  if (seen.commit && seen.commit !== head) {
    settings = await settingsOf(world, seen.commit, place);
    seen = await look(cloud, settings);
  }
  const { host, vars } = seen;
  const access = await lookAtAccess(cloud, settings, seen, email);
  const isOpen = Object.keys(vars).length > 0;
  const wanted: Loose = isOpen ? varsOf(access) : {};
  const wrong = [
    ...(seen.commit ? [] : ["somebody changed it by hand at Cloudflare"]),
    ...seen.different,
    ...access.strange,
    ...access.applications.flatMap((one) =>
      isOpen && !one.id ? [`"${one.want.name}" isn't in Access`] : one.different,
    ),
    // Also one that has to be empty, such as Claude's.
    ...Object.keys({ ...wanted, ...vars }).filter((name) => wanted[name] !== vars[name]),
    ...(await eventually(world, () => signedOut(world, host, isOpen ? access.team : undefined))),
  ];
  if (wrong.length)
    stop(`${place} isn't as it should be: ${wrong.join(", ")}. README.md, the table at the end.`);
  const who = isOpen ? "Only you and registered phones get in" : "Nobody gets in yet";
  world.say(`Good. ${place} is at https://${host}, with the repo's settings. ${who}.`);
  return seen;
}

/** Makes a key for one phone. In live this is where real data starts, so it asks for that by name. */
async function letIn(session: Session, head: string, place: Place): Promise<void> {
  const { world, safe, cloud } = session;
  const { host, commit } = await check(session, head, place);
  const settings = await settingsOf(world, commit ?? head, place);
  const keys = await keysOf(session, settings);
  const label = await askFor(world, "A name for this phone, such as iPhone", /^\w[\w .-]{0,30}$/);
  const title = `${settings.name} phone, ${label}`;
  if (await safe.find(title)) stop(`"${title}" is already in 1Password. Take another name.`);

  const operator = await signIn(world, host, keys.operator);
  const all = await everybody(operator, cloud, settings.r2_buckets[0].bucket_name);
  const people = all.filter((one) => one.store_id);
  const lost = all.filter((one) => !one.store_id && one.backups.length);
  if (!people.length && lost.length) {
    const what = [
      `Nobody is there, but there are backups. To bring them back, stop here and run: restore ${place}`,
      ...lost.map((one) => `Leaves this where it is: ${describePerson(one)}`),
      "Goes on with this phone as somebody new, who has no data yet",
    ];
    await agree(world, what, "somebody new");
  }
  const person = people.length > 1 ? await choosePerson(world, "Whose phone", people) : people[0];
  const isLive = place === "live";
  await agree(
    world,
    [
      `Makes a key that is good for one phone and one year, and saves it in 1Password as "${title}"`,
      person
        ? "Lets this phone in for the person who is there already, with all of their data"
        : "Lets this phone in as somebody new, with no data yet",
      isLive
        ? "FROM THEN ON THIS PHONE SENDS REAL TRAINING DATA, with what you said yes to from Apple Health, and Cloudflare holds a copy, encrypted"
        : "This is lab: only for the test copy of the app, with invented data",
      `Backups stay ${settings.vars.BACKUP_DAYS_AFTER_DELETE} days after somebody deletes everything`,
    ],
    isLive ? "real data" : "yes",
  );
  const more = { duration: "8760h", tags: tagOf(settings.name) };
  const token = await cloud.ask("POST", "/access/service_tokens", { name: title, ...more });
  const { client_id, client_secret } = token;
  world.hide(client_secret);
  try {
    const both = `CF-Access-Client-Id: ${client_id} CF-Access-Client-Secret: ${client_secret}`;
    const note = "Open this on the iPhone, copy the key, and paste it into the app's settings.";
    await safe.save(title, note, { key: both });
    const user = person && { user_id: person.user_id };
    await done(operator("POST", "devices", { client_id, name: label, ...user }), "let it in");
    await checkPhone(world, host, token, keys.operator);
  } catch (error) {
    await cloud.ask("DELETE", `/access/service_tokens/${token.id}`);
    world.say(`The new key was deleted again. If "${title}" is in 1Password, delete it there.`);
    throw error;
  }
  world.say(`Done. On the iPhone, open "${title}" in 1Password and copy the key into the app.`);
}

/** For when the server lost something. It needs no phone, and nothing of what is in use now. */
async function goBack(session: Session, head: string, place: Place): Promise<void> {
  const { world, cloud } = session;
  const settings = await settingsOf(world, head, place);
  const { host, worker } = await look(cloud, settings);
  if (worker !== "ours")
    stop(`no server is live in ${place}. Run this first: deploy ${place}. The backups stay.`);
  const operator = await signIn(world, host, (await keysOf(session, settings)).operator);

  const all = await everybody(operator, cloud, settings.r2_buckets[0].bucket_name);
  const people = all.filter((one) => one.backups.length);
  if (!people[0]) stop("there is no backup.");
  const person = people.length > 1 ? await choosePerson(world, "Whose backups", people) : people[0];
  const others = all.filter((one) => one.store_id && one !== person);
  world.say(`\nWhom it brings back: ${describePerson(person)}`);
  for (const one of others) world.say(`Somebody else is in use now: ${describePerson(one)}`);
  const backup = await choose(world, "Which backup", person.backups.map(describeBackup));
  const chosen = person.backups[backup] as (typeof person.backups)[number];

  await agree(world, [
    `Restores the backup of ${describeBackup(chosen)}, into a new place beside what ${place} uses now`,
    "Compares it with the backup, and backs up what is in use",
    "Changes nothing else. Then it asks again",
  ]);
  const back = `${place.toUpperCase()} GOES BACK to ${describeBackup(chosen)}`;
  const phones =
    "Each phone of this person that is let in sends again what it has. So what is newer there comes back, and also a mistake that is still there";
  const kept = (isBackedUp: boolean | undefined) => {
    if (isBackedUp === undefined) return "This person is there again, and had nothing in use";
    return isBackedUp
      ? "What the server uses now was just backed up, so it is in the list too. It also stays beside this for 30 days"
      : "WHAT THE SERVER USES NOW COULDN'T BE BACKED UP, so you can't go back to it with this script. If it is broken, that is why. It stays beside this for 30 days, and is then gone";
  };
  world.say("Restoring. It can take up to 15 minutes, so leave this window open.");
  await restore(operator, person, chosen, (_, isBackedUp) => {
    const same = others.map((one) => `Nothing changes for somebody else: ${describePerson(one)}`);
    return agree(world, [back, kept(isBackedUp), phones, ...same], "go back");
  });
  world.say(`Done. ${place} is back at ${describeBackup(chosen)}.`);
  if (!person.devices.length) world.say(`They have no phone. To let one in: phone ${place}`);
}

const choosePerson = async (world: World, what: string, people: Person[]): Promise<Person> =>
  people[await choose(world, what, people.map(describePerson))] as Person;

/** Lets the owner choose by number, and returns its place in the list. */
async function choose(world: World, what: string, all: string[]): Promise<number> {
  world.say(`\n${all.map((one, at) => `  ${at + 1}. ${one}`).join("\n")}`);
  const numbers = all.map((_, at) => at + 1).join("|");
  const answer = await askFor(world, `${what}? Its number`, new RegExp(`^(${numbers})$`));
  return Number(answer) - 1;
}

// Only when it is run, not when a test loads it.
if (process.argv[1] && realpathSync(process.argv[1]) === fileURLToPath(import.meta.url)) {
  try {
    const args = process.argv.slice(2);
    if (args.length) await main(realWorld(), args);
    else
      console.log(
        readFileSync(fileURLToPath(import.meta.url), "utf8")
          .match(/(?:\/\/.*\n)+/)?.[0]
          .replaceAll(/^\/\/ ?/gm, ""),
      );
  } catch (error) {
    // Another error's own text could quote an answer, and that can hold a secret.
    const where =
      error instanceof Error ? error.stack?.split("\n").find((it) => /^ +at /.test(it)) : "";
    const isOurs = error instanceof Stop;
    console.error(`\nStopped: ${isOurs ? error.message : `a mistake in this script,${where}`}`);
    console.error("You can run it again.");
    process.exitCode = 1;
  }
}
