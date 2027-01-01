// Who gets in with Claude, and what they get: the connector at /v1/mcp, and the yes and the switches at
// /v1/claude. Every person, key and record here is invented. What each tool may say is tested in crates/tools.
import { afterEach, expect, it } from "vitest";
import { createTestHarness } from "wrangler";
import { newClientId } from "./access";
import {
  access,
  call,
  errorsThatLeft,
  fail,
  guarded,
  hold,
  type Item,
  invented,
  type Loose,
  OPERATOR_KEY,
  operate,
  Phone,
  resetWorld,
  root,
  rows,
  server,
  setClock,
  setVars,
  shipped,
  userOf,
} from "./support";

const MCP = "POST /v1/mcp";
const SIGNS_IN = "GET /.well-known/oauth-protected-resource";
const REFUSED = [401, { error: "unauthorized" }];
const UNSURE = [503, { error: "try_again" }];
const NOBODY = [403, { error: "nobody_here" }];
const SLEEP = "sleep_and_heart";
const PAIN = "pain_and_illness";
/** A Wednesday, in the week of the invented records. */
const NOON = Date.UTC(2026, 2, 4, 12);

/** What comes with Claude's requests for this person. It is good at `NOON` and today. */
const signedIn = (sub: string, claims = {}, ...more: Loose[]) =>
  access.claudeToken(sub, { iat: NOON / 1000, nbf: NOON / 1000, ...claims }, ...more);
const message = (method: string, params: object = {}) => ({
  jsonrpc: "2.0",
  id: 1,
  method,
  params,
});
const LOOK = message("tools/call", { name: "sore_spots", arguments: {} });

const ask = async (token: string | undefined, body: unknown = LOOK, more = {}) => {
  const answer = await call(MCP, { ...(token !== undefined && { token }), body, ...more });
  return [answer.status, answer.body];
};
/** Uses a tool: whether it did what was asked, and all that Claude reads. */
async function use(token: string, name: string, args: object = {}) {
  const [status, body] = await ask(token, message("tools/call", { name, arguments: args }));
  expect(status, name).toBe(200);
  return { told: body.result?.isError === false, text: String(body.result?.content[0].text) };
}
/** What a tool needs to look anything up. The others need nothing. */
const needs = (name: string) => (name === "before" ? { of: "runs" } : {});
const tools = async (token: string): Promise<Loose[]> =>
  (await ask(token, message("tools/list")))[1].result.tools;

const link = (user_id: string, sub: string) =>
  call(`PUT /v1/ops/users/${user_id}/person`, { key: OPERATOR_KEY, token: access.token({ sub }) });

/** Somebody with a phone, records on the server, and a sign-in that the operator linked. No yes yet. */
async function newPerson(records = invented()) {
  const phone = await Phone.register();
  await phone.fill(records);
  const { user_id } = await userOf(phone);
  const sub = crypto.randomUUID();
  expect((await link(user_id, sub)).status).toBe(200);
  const { list } = (await phone.call("GET /v1/claude")).body;
  return {
    ...{ phone, user_id, sub, list, store_id: phone.store_id, token: signedIn(sub) },
    sayYes: async (...share: string[]) => {
      const { since } = (await phone.call("GET /v1/claude")).body;
      const { status, body } = await phone.call("PUT /v1/claude", { list, share, since });
      expect([status, body.on, body.share]).toEqual([200, true, share]);
    },
    records: async (): Promise<Item[]> => JSON.parse(await phone.export()).records,
  };
}
/** The invented records, with a sore spot only here. */
const soreAt = (area: string) =>
  invented().filter(({ kind, body }) => kind !== "pain_issue" || body?.area === area);

afterEach(async () => {
  access.answer = null;
  await resetWorld();
});

it("lets in only a person who signed in with Access for Claude", async () => {
  const { phone, sub, token, store_id, sayYes } = await newPerson();
  await sayYes(PAIN);
  expect((await ask(token))[0]).toBe(200);

  const opened = await fail(`store ${store_id}`, "down", 1000);
  const refused = {
    ...access.refused((claims, ...more) => signedIn(sub, claims, ...more)),
    "a phone": phone.token,
    "a program, for Claude": access.phoneToken(newClientId(), { aud: [access.claudeAud] }),
    "a program with a person's ID": signedIn(sub, { common_name: newClientId() }),
    "nobody's address": signedIn(sub, { email: "" }),
    "nobody's ID": signedIn(""),
    "no ID": signedIn(sub, { sub: undefined }),
  };
  for (const [why, wrong] of Object.entries(refused)) {
    // A key that nobody knows may be new, so it can also hear that we couldn't ask just now.
    const isUnknown = why === "an unknown key" || why === "a key of its own";
    expect(isUnknown ? [REFUSED, UNSURE] : [REFUSED], why).toContainEqual(await ask(wrong));
  }
  // Not even what is the same for everybody, or whether a message makes sense.
  for (const body of [message("initialize"), message("tools/list"), "{"]) {
    expect(await ask(undefined, body)).toEqual(REFUSED);
  }
  // What anyone can send says nothing, even with a good token in it.
  for (const headers of [
    { "cf-access-authenticated-user-email": access.email },
    { "cf-access-token": token },
    { authorization: `Bearer ${token}` },
    { cookie: `CF_Authorization=${token}` },
    { "x-person": sub },
  ]) {
    expect(await ask(undefined, LOOK, { headers }), Object.keys(headers)[0]).toEqual(REFUSED);
  }
  expect(await opened.met()).toBe(0);
});

it("lets only the person's own phone see or change the yes", async () => {
  const [ann, ben] = [await newPerson(), await newPerson()];
  await ann.sayYes(PAIN);
  const before = (await ann.phone.call("GET /v1/claude")).body;
  const { client_id } = ann.phone;
  const revoked = await Phone.register({ user_id: ann.user_id });
  await operate(`DELETE /v1/ops/devices/${revoked.device_id}`);
  const refused = {
    ...access.refused((claims, ...more) => access.phoneToken(client_id, claims, ...more)),
    "an unknown phone": access.phoneToken(newClientId()),
    "a revoked phone": revoked.token,
    Claude: ann.token,
    "the operator": access.token({ sub: ann.sub }),
  };
  for (const route of ["GET /v1/claude", "PUT /v1/claude", "DELETE /v1/claude"]) {
    const body = route.startsWith("PUT")
      ? { list: ann.list, share: [SLEEP], since: null }
      : undefined;
    for (const [why, token] of Object.entries(refused)) {
      const sent = { key: OPERATOR_KEY, body, ...(token !== undefined && { token }) };
      const answer = await call(route, sent);
      const isUnknown = why === "an unknown key" || why === "a key of its own";
      expect(isUnknown ? [REFUSED, UNSURE] : [REFUSED], `${route} ${why}`).toContainEqual([
        answer.status,
        answer.body,
      ]);
    }
  }
  // Somebody else's phone switches only its own.
  await ben.sayYes(SLEEP);
  expect((await ben.phone.call("DELETE /v1/claude")).body.on).toBe(false);
  expect((await ann.phone.call("GET /v1/claude")).body).toEqual(before);
});

it("opens no other door with Claude's sign-in, and Claude's with no other", async () => {
  const { phone, user_id, sub, token, sayYes } = await newPerson();
  await sayYes(PAIN);
  const before = [(await phone.call("GET /v1/claude")).body, await phone.export()];
  // With the operator's key too, and where it could do harm.
  for (const id of [user_id, phone.device_id, phone.store_id]) {
    for (const route of guarded(id)) {
      const { status, body } = await call(route, { key: OPERATOR_KEY, token });
      expect([status, body], route).toEqual(REFUSED);
    }
  }
  expect([(await phone.call("GET /v1/claude")).body, await phone.export()]).toEqual(before);

  // The same person, signed in for the operator's routes, and their phone.
  const key = OPERATOR_KEY;
  expect(await ask(access.token({ sub }), LOOK, { key })).toEqual(REFUSED);
  expect(await ask(phone.token, LOOK, { key })).toEqual(REFUSED);
  expect(await ask(signedIn(sub, { aud: [access.phoneAud] }))).toEqual(REFUSED);
  expect((await ask(token))[0]).toBe(200);
});

it("gives each person only their own store, and somebody else not even a hint", async () => {
  const [ann, ben] = [await newPerson(soreAt("knee")), await newPerson(soreAt("shin"))];
  const strangers = {
    "nobody we know": signedIn(crypto.randomUUID()),
    "a known address with another ID": signedIn(crypto.randomUUID(), { email: access.email }),
    "a user's ID": signedIn(ann.user_id),
    "a store's ID": signedIn(ann.store_id),
  };
  const messages = [LOOK, message("tools/list"), message("initialize"), message("nonsense"), "{"];
  const turnedAway = async () => {
    for (const [who, token] of Object.entries(strangers)) {
      for (const body of messages) expect(await ask(token, body), who).toEqual(NOBODY);
    }
  };
  // The same answer whether or not somebody else said yes.
  await turnedAway();
  await ann.sayYes(PAIN);
  await ben.sayYes(PAIN);
  await turnedAway();

  // Nobody can be linked to a second user, so this changes nothing.
  expect((await link(ben.user_id, ann.sub)).status).toBe(409);
  const named = { user_id: ben.user_id, store_id: ben.store_id };
  await setClock(NOON);
  for (const [token, own, other] of [
    [ann.token, "knee", "shin"],
    [ben.token, "shin", "knee"],
  ] as const) {
    const { told, text } = await use(token, "sore_spots");
    expect([told, text.includes(own), text.includes(other)], own).toEqual([true, true, false]);
  }
  const asked = await use(ann.token, "sore_spots", named);
  expect([asked.told, asked.text.includes("shin")]).toEqual([false, false]);

  // Without the link, and without the account, they are nobody too.
  await setClock(null);
  await operate(`DELETE /v1/ops/users/${ben.user_id}/person`);
  expect(await ask(ben.token)).toEqual(NOBODY);
  expect((await ann.phone.call("DELETE /v1/account")).status).toBe(200);
  expect(await ask(ann.token)).toEqual(NOBODY);
});

it("gives nothing without a yes, then only what is switched on, and nothing once it is taken back", async () => {
  const { phone, user_id, store_id, token, list, sayYes } = await newPerson();
  const names = (await tools(token)).map(({ name }) => name);
  const isOff = async (why: string) => {
    const opened = await fail(`store ${store_id}`, "down", 1000);
    for (const name of names) {
      const { told, text } = await use(token, name);
      expect([told, text], `${why} ${name}`).toEqual([
        false,
        expect.stringContaining("Claude is switched off in the Training app"),
      ]);
    }
    // No record was even opened.
    expect(await opened.met()).toBe(0);
    await opened.release();
  };
  const change = async (body: unknown) => {
    const answer = await phone.call("PUT /v1/claude", body);
    return [answer.status, answer.body.error];
  };
  const wrong = async () => {
    expect(await change({ list: list + 1, share: [PAIN] })).toEqual([409, "other_list"]);
    expect(await change({ list: list - 1, share: [PAIN] })).toEqual([409, "other_list"]);
    expect(await change({ share: [PAIN] })).toEqual([409, "other_list"]);
    // The page doesn't offer weight and food yet.
    const groups = ["all", ["everything"], [PAIN, PAIN], [PAIN, 1], ["weight_and_food"]];
    const { since } = (await phone.call("GET /v1/claude")).body;
    for (const share of [undefined, ...groups]) {
      expect(await change({ list, share, since }), String(share)).toEqual([400, "bad_request"]);
    }
    for (const since of [undefined, 1, ""]) {
      const refused = since === "" ? [409, "changed"] : [400, "bad_request"];
      expect(await change({ list, share: [PAIN], since }), String(since)).toEqual(refused);
    }
  };
  await setClock(NOON);
  await isOff("no yes");
  await wrong();
  await isOff("a yes that wasn't one");

  const closed = { nights: { not_shared: [SLEEP] }, sore_spots: { not_shared: [PAIN] } };
  const looked = async () => ({
    nights: JSON.parse((await use(token, "nights")).text),
    sore_spots: JSON.parse((await use(token, "sore_spots")).text),
  });
  const night = { hours_asleep: expect.anything(), sleeping_heart_rate: expect.anything() };
  const spots = { spots: expect.arrayContaining([expect.objectContaining({ where: "knee" })]) };
  const open = {
    nights: expect.objectContaining(night),
    sore_spots: expect.objectContaining(spots),
  };
  await sayYes(SLEEP, PAIN);
  expect(await looked()).toEqual(open);
  await sayYes(PAIN);
  expect(await looked()).toEqual({ ...open, nights: closed.nights });
  await sayYes(SLEEP);
  expect(await looked()).toEqual({ ...open, sore_spots: closed.sore_spots });
  // The last yes counts, also if it shares less, and one that is refused changes nothing.
  await sayYes();
  await wrong();
  expect(await looked()).toEqual(closed);
  for (const name of names) {
    // There is an exercise called "Hanging knee raise".
    const closed = /heart_rate|hours_asleep|(?<!Hanging )knee|shin|tired|feels|felt/;
    expect((await use(token, name, needs(name))).text, name).not.toMatch(closed);
  }

  // A yes to an older list is none.
  await sayYes(SLEEP, PAIN);
  await rows("directory", "UPDATE claude SET list = list - 1 WHERE user_id = ?", user_id);
  await isOff("an older list");

  // The token stays the same all the time. Taking the yes back counts from the next message, and a
  // backup from before doesn't bring it back.
  await sayYes(SLEEP, PAIN);
  expect(await looked()).toEqual(open);
  await setClock(null);
  await operate("POST /v1/ops/backups");
  const { backups } = await userOf(phone);
  expect((await phone.call("DELETE /v1/claude")).body.on).toBe(false);
  await isOff("taken back");
  const restored = crypto.randomUUID();
  await operate("POST /v1/ops/restores", { backup: backups[0].backup, store_id: restored });
  const to = { store_id: restored, replaces: store_id };
  await operate(`PUT /v1/ops/users/${user_id}/store`, to);
  expect((await use(token, "nights")).text).toContain("switched off");
});

it("takes a yes only if nothing changed since the phone looked, and a no always", async () => {
  const { phone, token, list } = await newPerson();
  const look = async () => (await phone.call("GET /v1/claude")).body;
  const yes = async (since: string | null) => {
    const { status, body } = await phone.call("PUT /v1/claude", { list, share: [PAIN], since });
    return [status, status === 200 ? body.on : body.error];
  };
  const changed = [409, "changed"];
  const first = (await look()).since;
  expect(await yes(first)).toEqual([200, true]);
  const second = (await look()).since;
  // The same request once more, as after a lost answer, and a page that never saw a yes.
  for (const since of [first, null]) expect(await yes(since)).toEqual(changed);
  expect((await look()).on).toBe(true);

  expect((await phone.call("DELETE /v1/claude")).body.on).toBe(false);
  for (const since of [first, second, null]) expect(await yes(since)).toEqual(changed);
  expect(await look()).toEqual({ on: false, list, linked: true, since: expect.any(String) });
  expect((await use(token, "nights")).text).toContain("switched off");
  expect((await phone.call("DELETE /v1/claude")).status).toBe(200);
  expect(await yes((await look()).since)).toEqual([200, true]);

  // Each time is later than the one before, also when the clock was set back and stands still.
  await setClock(NOON);
  const seen = [(await look()).since];
  for (let turn = 0; turn < 3; turn += 1) {
    await phone.call("DELETE /v1/claude");
    seen.push((await look()).since);
    expect(await yes(seen.at(-1))).toEqual([200, true]);
    seen.push((await look()).since);
  }
  expect([...new Set(seen)].sort()).toEqual(seen);
  expect(await yes(seen.at(-3))).toEqual(changed);
});

it("ends the yes when another person is linked, or nobody", async () => {
  const { phone, user_id, sub, token, sayYes } = await newPerson();
  const isOn = async () => (await phone.call("GET /v1/claude")).body.on;
  await sayYes(PAIN);
  await link(user_id, sub);
  expect(await isOn()).toBe(true);

  const other = crypto.randomUUID();
  expect((await link(user_id, other)).status).toBe(200);
  expect(await isOn()).toBe(false);
  expect(await ask(token)).toEqual(NOBODY);
  expect((await use(signedIn(other), "sore_spots")).text).toContain("switched off");

  await sayYes(PAIN);
  await operate(`DELETE /v1/ops/users/${user_id}/person`);
  expect(await isOn()).toBe(false);
  await link(user_id, other);
  expect(await isOn()).toBe(false);
});

it("saves no yes from a phone that was removed, or for a deleted account, while it was under way", async () => {
  const ways = {
    "the phone": ({ device_id }: Phone) => operate(`DELETE /v1/ops/devices/${device_id}`),
    "the account": (phone: Phone) => phone.call("DELETE /v1/account"),
  };
  for (const [what, remove] of Object.entries(ways)) {
    const { phone, user_id, list } = await newPerson();
    const { since } = (await phone.call("GET /v1/claude")).body;
    // After the directory said whose phone it is.
    const slow = await hold("directory", { skip: 1 });
    const late = phone.call("PUT /v1/claude", { list, share: [PAIN], since });
    await slow.reached();
    await remove(phone);
    await slow.release();
    const { status, body } = await late;
    expect([status, body], what).toEqual(REFUSED);
    const saved = "SELECT list FROM claude WHERE user_id = ? AND list != 0";
    expect(await rows("directory", saved, user_id), what).toEqual([]);
  }
});

it("lets Claude only read and propose, and only for that person", async () => {
  const [ann, ben] = [await newPerson(), await newPerson()];
  await ann.sayYes(SLEEP, PAIN);
  await ben.sayYes(SLEEP, PAIN);
  const [before, bens] = [await ann.records(), await ben.records()];
  await setClock(NOON);

  const all = await tools(ann.token);
  const writes = all.filter(({ annotations }) => !annotations.readOnlyHint);
  expect(writes.map(({ name }) => name)).toEqual(["propose_changes", "propose_week"]);
  for (const { name } of all) await use(ann.token, name, needs(name));
  expect(await ann.records()).toEqual(before);

  const { version } = JSON.parse((await use(ann.token, "week")).text);
  const workouts = [{ day: "2026-03-06", kind: "easy run", km: 4 }];
  const week = { week_version: version, workouts };
  // What it can't ask for, and tools that there aren't.
  for (const more of [
    { accepted: true },
    { store_id: ben.store_id },
    { user_id: ben.user_id },
    { workouts: [{ ...workouts[0], weight: 100 }] },
    { workouts: [{ ...workouts[0], done: true }] },
    { workouts: [{ ...workouts[0], day: "2026-03-03" }] },
  ]) {
    const { told } = await use(ann.token, "propose_week", { ...week, ...more });
    expect(told, JSON.stringify(more)).toBe(false);
  }
  for (const name of ["accept_proposal", "sync", "proposal", "claude", ""]) {
    const [, body] = await ask(ann.token, message("tools/call", { name, arguments: week }));
    expect(body.error?.message, name).toBe("There is no such tool.");
  }
  expect(await ann.records()).toEqual(before);

  // One proposal takes the place of the older one, and is all that is new, also after a second one. Nobody has
  // answered it.
  const proposed = async () => {
    const after = await ann.records();
    const others = (all: Item[]) => all.filter(({ kind }) => kind !== "proposal");
    expect(others(after)).toEqual(others(before));
    return after.filter(({ kind }) => kind === "proposal");
  };
  expect((await use(ann.token, "propose_week", { ...week, why: "More rest" })).told).toBe(true);
  expect(await proposed()).toMatchObject([{ body: { from: "claude", says: "More rest" } }]);
  const changes = [{ change: "take_off", day: "2026-03-06" }];
  const second = await use(ann.token, "propose_changes", { week_version: version, changes });
  expect(second.told, second.text).toBe(true);
  expect(await proposed()).toHaveLength(1);
  expect(await ben.records()).toEqual(bens);
});

it("never opens a reading from Apple Health, whatever is switched on", async () => {
  const { phone, store_id, token, sayYes } = await newPerson();
  expect(await phone.export()).toContain("OxygenSaturation");
  await sayYes(SLEEP, PAIN);
  await setClock(NOON);
  // Whoever opens one of these now fails.
  const spoil = "UPDATE record SET sealed = x'00' WHERE is_reading = 1 RETURNING version";
  expect((await rows({ store: store_id }, spoil)).length).toBeGreaterThan(2);
  expect((await phone.call("GET /v1/export")).text).not.toContain("OxygenSaturation");

  for (const { name, annotations } of await tools(token)) {
    const { told, text } = await use(token, name, needs(name));
    if (annotations.readOnlyHint) expect(told, text).toBe(true);
    expect(text, name).not.toMatch(/StepCount|Oxygen|6200|97\.5|71\.25/);
  }
});

it("takes nothing from a web page, and only so much in an hour", async () => {
  const { user_id, token, sayYes } = await newPerson();
  await sayYes();
  for (const headers of [
    { origin: "https://example.com" },
    { "sec-fetch-site": "cross-site" },
    { "sec-fetch-site": "same-origin" },
  ]) {
    const refused = [403, { error: "not_from_a_page" }];
    expect(await ask(token, LOOK, { headers }), JSON.stringify(headers)).toEqual(refused);
  }
  expect((await ask(token, "x".repeat(65 * 1024)))[0]).toBe(413);

  const count = (messages: string, proposals: string) => {
    const set = "UPDATE claude_count SET messages = ?, proposals = ? WHERE user_id = ?";
    return rows("directory", set, messages, proposals, user_id);
  };
  await use(token, "week");
  const tooMuch = { told: false, text: expect.stringContaining("too much for one hour") };
  await count("299", "0");
  expect((await use(token, "week")).told).toBe(true);
  expect(await use(token, "week")).toEqual(tooMuch);
  expect(await ask(token, message("tools/list"))).toEqual([429, { error: "slow_down" }]);
  await count("0", "30");
  expect(await use(token, "propose_week")).toEqual(tooMuch);
  expect((await use(token, "week")).told).toBe(true);
});

it("logs nothing that Claude sent or was told, and not who it was", async () => {
  const marker = "INVENTED-MARKER";
  const from = "203.0.113.98";
  const email = "invented.person@example.com";
  const { phone, sub, store_id, sayYes } = await newPerson();
  await sayYes(SLEEP, PAIN);
  const token = signedIn(sub, { email, name: marker });
  const secrets = [marker, from, email, sub, access.team, access.claudeAud, phone.client_id];
  secrets.push(...token.split("."), "hours_asleep", "knee", "waits in the Training app");

  await setClock(NOON);
  const said = async (body: unknown, more = {}) =>
    JSON.stringify(await ask(token, body, { from, ...more }));
  const tool = (name: string, args: unknown) =>
    said(message("tools/call", { name, arguments: args }));
  // Everything that works.
  expect(await tool("nights", {})).toContain("hours_asleep");
  expect(await tool("sore_spots", {})).toContain("knee");
  const { version } = JSON.parse((await use(token, "week")).text);
  const workouts = [{ day: "2026-03-06", kind: "easy run", km: 4 }];
  const proposal = { week_version: version, workouts, why: marker };
  expect(await tool("propose_week", proposal)).toContain("waits in the Training app");
  expect(await phone.export()).toContain(marker);

  // Everything that is refused or fails.
  await tool("nights", { [marker]: marker });
  await tool("propose_week", { ...proposal, week_version: marker });
  await tool(marker, { marker });
  await said(message(marker));
  await said(`{"${marker}`);
  await said(marker.repeat(10_000));
  await said(LOOK, { headers: { "mcp-protocol-version": marker, "mcp-name": marker } });
  await said(LOOK, { headers: { origin: marker } });
  await ask(`${token}${marker}`, LOOK, { from });
  await ask(signedIn(marker), LOOK, { from });
  await phone.call("PUT /v1/claude", { list: marker, share: [marker] });
  await phone.call("PUT /v1/claude", { [marker]: marker });
  await fail(`store ${store_id}`, `${marker} ${token}`);
  expect(await ask(token, LOOK, { from })).toEqual([500, { error: "internal" }]);
  await phone.call("DELETE /v1/claude");
  await tool("nights", {});

  const lines = server.getLogs().map(({ message }) => message);
  const text = [...lines, ...(await errorsThatLeft())].join("\n");
  for (const secret of secrets) expect(text).not.toContain(secret);
  // A line says which tool it was and for which store, and no more.
  expect(lines.map((line) => JSON.parse(line))).toContainEqual({
    event: "request",
    route: "POST /v1/mcp",
    bytes: expect.any(Number),
    store_id,
    tool: "sore_spots",
    told: true,
    status: 200,
    ms: expect.any(Number),
  });
});

it("checks the team and the application that the settings name, and is shut without them", async () => {
  const { sub, token, sayYes } = await newPerson();
  await sayYes();
  for (const end of ["", "/v1/mcp"]) {
    const { status, body } = await call(`${SIGNS_IN}${end}`);
    // Nothing about a user is in it.
    const says = {
      resource: expect.stringMatching(/^https?:\/\/[^/]+\/v1\/mcp$/),
      authorization_servers: [access.team],
      bearer_methods_supported: ["header"],
    };
    expect([status, body]).toEqual([200, says]);
  }
  await setVars({ ACCESS_CLAUDE_AUD: "another-application" });
  expect(await ask(token)).toEqual(REFUSED);
  expect((await ask(signedIn(sub, { aud: ["another-application"] })))[0]).toBe(200);

  for (const [team, aud] of [
    ["", access.claudeAud],
    [access.team, ""],
    ["", ""],
  ] as const) {
    await setVars({ ACCESS_TEAM: team, ACCESS_CLAUDE_AUD: aud });
    const empty = signedIn(sub, { iss: team, aud: [aud] });
    expect(await ask(empty), `${team} ${aud}`).toEqual(REFUSED);
    expect(await ask(token)).toEqual(REFUSED);
    expect((await call(SIGNS_IN)).status).toBe(404);
  }

  // The same if the setting isn't there at all, while the operator does get in.
  const { vars, ...config } = shipped();
  const { ACCESS_CLAUDE_AUD: _, ...others } = vars;
  const set = { ...others, ACCESS_TEAM: access.team, ACCESS_AUD: access.aud };
  const alone = createTestHarness({ root, workers: [{ config: { ...config, vars: set } }] });
  try {
    await alone.listen();
    const get = async (path: string, token: string, init = {}) => {
      const headers = {
        authorization: `Bearer ${OPERATOR_KEY}`,
        "cf-access-jwt-assertion": token,
      };
      const answer = await alone.fetch(path, { headers, ...init });
      return [answer.status, await answer.json()];
    };
    expect((await get("/v1/ops/status", access.token()))[0]).toBe(200);
    const look = { method: "POST", body: JSON.stringify(LOOK) };
    for (const aud of [[access.claudeAud], [""], [], undefined]) {
      expect(await get("/v1/mcp", signedIn(sub, { aud }), look), `${aud}`).toEqual(REFUSED);
    }
    expect((await get(SIGNS_IN.slice(4), ""))[0]).toBe(404);
  } finally {
    await alone.close();
  }
});
