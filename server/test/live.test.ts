import { readdirSync, readFileSync } from "node:fs";
import { join } from "node:path";
import { afterAll, beforeAll, expect, it } from "vitest";
import { main } from "../live/cloud";
import { COMMIT, StandIns, sha256, TOKEN } from "./cloud-stand-ins";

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

it("changes nothing before the owner says yes, or for a commit that GitHub didn't pass", async () => {
  all.checks.push({ name: "apps", status: "completed", conclusion: "failure" });
  await expect(run("deploy", "lab")).rejects.toThrow("haven't all passed");
  all.checks.pop();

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
  await expect(run("check")).rejects.toThrow("the real one was there before");
  all.workers.get(LIVE)?.versions.pop();
  await run("check");
  expect(text()).toContain("an empty app at https://app-server-live.invented.workers.dev");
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
  all.items = items;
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

  // What the app takes out of the pasted text (ServerKey.swift in the app).
  const pasted = all
    .secret(`${LIVE} phone`, "key")
    .replaceAll(/cf-access-client-(id|secret)/gi, " ");
  const [id = ""] = pasted.match(/[0-9A-Za-z]{1,64}\.access/) ?? [];
  const [secret = ""] = pasted.replace(id, " ").match(/[0-9A-Za-z_-]{32,256}/) ?? [];
  const headers = { "cf-access-client-id": id, "cf-access-client-secret": secret };
  const visit = async (name: string, path: string) =>
    (await all.world().fetch(`https://${name}.invented.workers.dev${path}`, { headers })).status;
  expect(await visit(LIVE, "/v1/devices")).toBe(200);
  expect(await visit(LIVE, "/v1/ops/status")).toBe(403);
  expect(await visit(LAB, "/v1/devices")).toBe(403);
});

it("sees when a server is open, or not as the repo says", async () => {
  await run("verify", "live");
  const [phones, operator] = all.apps.filter(({ name }) => name.startsWith(LIVE));
  const live = all.workers.get(LIVE);

  phones.service_auth_401_redirect = false;
  await expect(run("verify", "live")).rejects.toThrow("GET /v1/devices answered 302");
  phones.service_auth_401_redirect = true;
  operator.policies[0].include = [{ everyone: {} }];
  await expect(run("verify", "live")).rejects.toThrow(`${operator.name} policies include`);
  all.apps = all.apps.filter((app) => app !== operator);
  await expect(run("verify", "live")).rejects.toThrow(`"${operator.name}" isn't in Access`);
  all.apps.push(operator);
  all.apps.push({ ...phones, name: "Another", domain: `${phones.domain}/sync` });
  await expect(run("verify", "live")).rejects.toThrow('another application in Access, "Another"');
  all.apps.pop();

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
