import { readdirSync, readFileSync } from "node:fs";
import { join } from "node:path";
import { afterAll, beforeAll, expect, it } from "vitest";
import { main } from "../live/cloud";
import type { Loose } from "../live/world";
import { COMMIT, NEWER, StandIns, sha256, TOKEN } from "./cloud-stand-ins";

// The release script, against stand-ins for the owner's accounts. In the order of the first day, because
// each test goes on from where the one before it stopped.
let all: StandIns;
beforeAll(async () => {
  all = await StandIns.start();
});
afterAll(() => all.close());

const run = (...args: string[]) => main(all.world(), args);
const LAB = "app-server-lab";
const LIVE = "app-server-live";
const text = () => all.said.join("\n");
const invented = readFileSync(
  new URL("../../vectors/store/export-10.json", import.meta.url),
  "utf8",
);

/** What the app takes out of the text that is pasted into it (ServerKey.swift in the app). */
function phoneOf(name: string, label = ""): Record<string, string> {
  const pasted = all.secret(`${name} phone, ${label}`, "key");
  const text = pasted.replaceAll(/cf-access-client-(id|secret)/gi, " ");
  const [id = ""] = text.match(/[0-9A-Za-z]{1,64}\.access/) ?? [];
  const [secret = ""] = text.replace(id, " ").match(/[0-9A-Za-z_-]{32,256}/) ?? [];
  return { "cf-access-client-id": id, "cf-access-client-secret": secret };
}
const visit = (
  headers: Record<string, string>,
  name: string,
  path: string,
  init: RequestInit = {},
) => all.world().fetch(`https://${name}.invented.workers.dev${path}`, { ...init, headers });

it("changes nothing before the owner says yes, or for a commit that GitHub didn't pass", async () => {
  const passed = { name: "apps", status: "completed", conclusion: "success" };
  for (const bad of [{ conclusion: "cancelled" }, { status: "queued" }, { head_sha: NEWER }]) {
    all.checks.push({ ...passed, ...bad });
    await expect(run("deploy", "lab")).rejects.toThrow("haven't all passed");
    all.checks.pop();
  }
  all.allChecks = 2; // and it lists one
  await expect(run("deploy", "lab")).rejects.toThrow("haven't all passed");
  all.allChecks = undefined;

  all.answers["Type yes"] = "y";
  await expect(run("setup")).rejects.toThrow("nothing was changed");
  all.answers["Type yes"] = "yes";
  expect(all.changes).toEqual([]);
});

it("puts nothing on live that lab hasn't proved", async () => {
  await expect(run("deploy", "live")).rejects.toThrow("restore test");
  await expect(run("restore-test", "live")).rejects.toThrow("in lab and nowhere else");
  await expect(run("restore-test", "lab")).rejects.toThrow("deploy lab");
  expect(all.changes).toEqual([]);
});

it("takes the place of an empty app, but not when the real one was there before", async () => {
  // Somebody took the name for later, with an app that has no secret and no storage.
  const empty = { id: "empty", tag: "", config: { vars: { EMPTY_APP: "1" } }, secrets: {} };
  const real = { ...empty, id: "real", secrets: { DATA_KEYS: "invented" } };
  all.workers.set(LIVE, { versions: [empty, real], about: {} });
  await expect(run("verify", "live")).rejects.toThrow("the real one was there before");
  all.workers.get(LIVE)?.versions.pop();
  await expect(run("verify", "live")).rejects.toThrow("nothing is live");
  expect(all.changes).toEqual([]);
});

it("sets up lab, proves a restore there, and then live, empty and closed", async () => {
  await run("setup");
  // The Worker refused everybody by itself, before Access was there. Then the same for live.
  const bucket = "POST /r2/buckets";
  const app = "POST /access/apps";
  const upTo = all.changes.filter((change) => !change.includes("service_tokens"));
  const steps = (name: string) => [bucket, `deploy ${name}`, app, app, `deploy ${name}`];
  expect(upTo).toEqual([...steps(LAB), ...steps(LIVE)]);
  expect(text()).toContain("every byte is the same");
  expect(text()).toContain(`Takes the place of the app ${LIVE}`);

  // Each has keys of its own, the Worker has what 1Password has, and nobody is let in.
  for (const name of [LAB, LIVE]) {
    const { secrets, tag } = all.workers.get(name)?.versions[0] ?? {};
    expect(tag).toBe(COMMIT);
    expect(secrets).toEqual({
      OPERATOR_KEY_HASH: sha256(all.secret(`${name} keys`, "operator-key")),
      DATA_KEYS: all.secret(`${name} keys`, "data-keys"),
    });
  }
  const keys = all.items.flatMap(({ fields }) => fields.slice(1).map(({ value }) => value));
  expect(new Set(keys).size).toBe(5); // two for each, and the token
  expect(all.serviceTokens).toEqual([]);
});

it("makes the same keys only once, and none in place of a lost one", async () => {
  const [before, changes] = [all.items.length, all.changes.length];
  await run("deploy", "lab");
  expect(all.changes.slice(changes)).toEqual([`deploy ${LAB}`]);
  expect(all.items).toHaveLength(before);
  expect(all.calls.at(-1)?.input).toBeUndefined();

  const { items } = all;
  all.items = items.filter(({ title }) => title !== `${LIVE} keys`);
  await expect(run("deploy", "live")).rejects.toThrow("never makes new ones");
  // A vault that seems empty, and isn't.
  all.items = items;
  all.listsNothing = true;
  await expect(run("deploy", "live")).rejects.toThrow("doesn't say clearly");
  all.listsNothing = false;
  expect(all.items).toHaveLength(before);
});

it("doesn't put another commit live on the strength of an older proof", async () => {
  all.commit = "d".repeat(40);
  await expect(run("deploy", "live")).rejects.toThrow("restore test");
  await run("deploy", "lab");
  await expect(run("deploy", "live")).rejects.toThrow("restore test");
  all.commit = COMMIT;
  await run("deploy", "lab");
});

it("lets a phone in on live only for the owner's own word, and into nothing else", async () => {
  await expect(run("phone", "live")).rejects.toThrow("nobody answers"); // "yes" isn't enough
  expect(all.serviceTokens).toEqual([]);
  all.answers["Type real data"] = "real data";
  await run("phone", "live");

  const status = async (name: string, path: string) =>
    (await visit(phoneOf(LIVE), name, path)).status;
  expect(await status(LIVE, "/v1/devices")).toBe(200);
  expect(await status(LIVE, "/v1/ops/status")).toBe(403);
  expect(await status(LAB, "/v1/devices")).toBe(403);
});

/** What the last phone that was let in gets. */
const exported = async (label?: string) =>
  (await visit(phoneOf(LIVE, label), LIVE, "/v1/export")).text();
const sync = async (body: Loose) => {
  const init = { method: "POST", body: JSON.stringify(body) };
  return (await (await visit(phoneOf(LIVE), LIVE, "/v1/sync", init)).json()) as Loose;
};

it("goes back to a backup only for the owner's own word, and then to exactly that", async () => {
  const { store_id } = await sync({ store_id: "", cursor: 0, changes: [] });
  const { records } = JSON.parse(invented);
  const changes = records.map((record: Loose) => ({ base_version: 0, record }));
  await sync({ store_id, cursor: 0, changes });
  expect(await exported()).toBe(invented);
  await run("deploy", "live"); // which makes a backup first

  await all.breakStore(LIVE, store_id);
  await expect(run("deploy", "live")).rejects.toThrow("nobody answers: Go ahead? Type without a");
  all.answers["Which backup"] = "1";
  await expect(run("restore", "live")).rejects.toThrow("nobody answers: Go ahead? Type go back");
  expect(text()).toContain("COULDN'T BE BACKED UP");
  expect(await exported()).not.toBe(invented);
  all.answers["Type go back"] = "go back";
  await run("restore", "live");
  expect(await exported()).toBe(invented);
});

it("can go back to what was in use just before it went back", async () => {
  const { store_id } = await sync({ store_id: "", cursor: 0, changes: [] });
  const { cursor, changes } = await sync({ store_id, cursor: 0, changes: [] });
  const { version, record } = changes.find((one: Loose) => one.record.kind === "workout");
  const { body: _, ...workout } = record;
  const gone = { ...workout, edited_at: new Date().toISOString(), deleted: true };
  await sync({ store_id, cursor, changes: [{ base_version: version, record: gone }] });
  const newer = await exported();
  expect(newer).not.toBe(invented);

  // No answer to the switch: once it was done, and once it wasn't.
  all.silent = "not done";
  await expect(run("restore", "live")).rejects.toThrow("uses what it used before");
  expect(await exported()).toBe(newer);
  all.answers["Which backup"] = "2"; // the first one is of what is in use, from the try before
  all.silent = "done";
  await run("restore", "live");
  all.silent = undefined;
  expect(await exported()).toBe(invented);
  all.answers["Which backup"] = "1";
  await run("restore", "live");
  expect(await exported()).toBe(newer);
});

it("brings somebody back after the whole server was lost, and never mixes up two people", async () => {
  const before = await exported();
  await run("deploy", "live");
  await all.loseServer(LIVE);
  await run("setup");
  expect(all.said.at(-1)).toContain("restore live");

  // A new phone would be a new person, beside the lost one.
  all.answers["A name for this phone"] = "Second";
  await expect(run("phone", "live")).rejects.toThrow("nobody answers: Go ahead? Type somebody new");
  all.answers["Type somebody new"] = "somebody new";
  await run("phone", "live");
  await run("restore", "live");
  expect(text()).toContain("Somebody else is in use now: the person with Second");

  all.answers["A name for this phone"] = "Third";
  all.answers["Whose phone"] = () =>
    /(\d)\. the person with no phone/.exec(all.said.at(-1) ?? "")?.[1] ?? "none";
  await run("phone", "live");
  expect(await exported("Third")).toBe(before);
  expect(await exported("Second")).not.toBe(before);
});

it("never goes over real data without a backup, unless the owner says so", async () => {
  const deploys = () => all.changes.filter((change) => change === `deploy ${LIVE}`).length;
  const before = deploys();
  // Somebody removed one application, so nobody can sign in for the backup.
  const { apps } = all;
  all.apps = apps.filter(({ name }) => name !== `${LIVE} operator`);
  await expect(run("deploy", "live")).rejects.toThrow("nobody answers: Go ahead? Type without a");
  expect(deploys()).toBe(before);
  all.apps = apps;
  await run("deploy", "live");
  expect(text()).toContain("ok  backed up");
  expect(deploys()).toBe(before + 1);
});

it("goes on after a change by hand, but not back in time", async () => {
  const { versions = [] } = all.workers.get(LIVE) ?? {};
  const byHand = () => versions.unshift({ ...(versions[0] as Loose), id: "by-hand", tag: "" });
  byHand();
  await expect(run("verify", "live")).rejects.toThrow("changed it by hand");
  versions.splice(1, 0, { ...(versions[1] as Loose), id: "newer", tag: NEWER });
  await expect(run("deploy", "live")).rejects.toThrow("has a newer version");
  versions.splice(1, 1);
  await run("deploy", "live");
  expect(text()).toContain(`Somebody changed ${COMMIT.slice(0, 7)} by hand`);
  await run("verify", "live");

  const known = versions.splice(0);
  versions.push({ ...(known[0] as Loose), id: "unknown", tag: "" });
  await expect(run("deploy", "live")).rejects.toThrow("nobody answers: Go ahead? Type replace it");
  versions.splice(0, 1, ...known);
});

it("sees when a server is open, or not as the repo says", async () => {
  await run("verify", "live");
  const [phones, operator] = all.apps.filter(({ name }) => name.startsWith(LIVE));
  const live = all.workers.get(LIVE);

  phones.service_auth_401_redirect = false;
  await expect(run("verify", "live")).rejects.toThrow("GET /v1/devices answered 302");
  phones.service_auth_401_redirect = true;
  const { include } = operator.policies[0];
  operator.policies[0].include = [{ everyone: {} }];
  await expect(run("verify", "live")).rejects.toThrow(`${operator.name} policies include`);
  operator.policies[0].include = include;
  all.apps = all.apps.filter((app) => app !== operator);
  await expect(run("verify", "live")).rejects.toThrow(`"${operator.name}" isn't in Access`);
  all.apps.push(operator);
  for (const another of [
    { domain: `${phones.domain}/sync`, destinations: [{ type: "public" }] },
    { destinations: [{ type: "worker", worker_id: `id-of-${LIVE}` }] },
    { destinations: [{ type: "all_workers" }] },
    { destinations: [{ type: "public", uri: "*.invented.workers.dev/v1/sync" }] },
  ]) {
    all.apps.push({ name: "Another", policies: phones.policies, ...another });
    await expect(run("verify", "live")).rejects.toThrow('another application in Access, "Another"');
    all.apps.pop();
  }
  // Fields that nobody asked for, and that let more through.
  operator.destinations[0].overrides = [{ path_pattern: "/v1/ops/status", behavior: "public" }];
  await expect(run("verify", "live")).rejects.toThrow(`${operator.name} destinations`);
  operator.destinations[0].overrides = [];
  operator.policies[0].session_duration = "24h";
  await expect(run("verify", "live")).rejects.toThrow(`${operator.name} policies session_duration`);
  operator.policies[0].session_duration = "30m";

  Object.assign(live?.about.observability.logs, { invocation_logs: true });
  await expect(run("verify", "live")).rejects.toThrow("observability logs invocation_logs");
});

// Last, over everything that happened above.
it("never shows a secret, and gives each only to who needs it", () => {
  const values = all.items.flatMap(({ fields }) => fields.slice(1).map(({ value }) => value));
  const secrets = [...values.flatMap((value) => value.split(" ")), TOKEN];
  const { builds, kept } = all.world();
  const files = readdirSync(builds).flatMap((commit) => {
    const folder = join(builds, commit, "source/server");
    return readdirSync(folder, { withFileTypes: true })
      .filter((entry) => entry.isFile())
      .map((entry) => join(folder, entry.name));
  });
  expect(files.length).toBeGreaterThan(0);
  const own = readdirSync(all.folder).filter((name) => name.startsWith("empty-"));
  expect(own.flatMap((name) => readdirSync(join(all.folder, name)))).toEqual([]);
  const written = [kept, ...files].map((file) => readFileSync(file, "utf8"));
  for (const secret of secrets.filter(
    (secret) => secret.length > 30 && !secret.endsWith(".access"),
  )) {
    expect(text()).not.toContain(secret);
    for (const file of written) expect(file).not.toContain(secret);
    for (const { program, args, env, input } of all.calls) {
      expect(args.join(" ")).not.toContain(secret);
      const isWrangler = program.endsWith("/wrangler");
      if (!isWrangler) expect(Object.values(env ?? {})).not.toContain(secret);
      if (!isWrangler && program !== "op") expect(input ?? "").not.toContain(secret);
    }
  }
});
