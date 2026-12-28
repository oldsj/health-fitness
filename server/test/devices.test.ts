import { generateKeyPairSync } from "node:crypto";
import type { ServerResponse } from "node:http";
import { afterEach, expect, it, vi } from "vitest";
import { createTestHarness } from "wrangler";
import { newClientId } from "./access";
import {
  access,
  asOperator,
  call,
  invented,
  type Loose,
  newChanges,
  OPERATOR_KEY,
  operate,
  Phone,
  resetWorld,
  root,
  rows,
  setClock,
  setVars,
  shipped,
  userOf,
} from "./support";

const MINUTE = 60_000;
const DEVICES = "GET /v1/devices";
const REFUSED = [401, { error: "unauthorized" }];
/** Someone who signed in guesses the operator's key. */
const guess = (from: string) =>
  call("GET /v1/ops/status", { key: "wrong", token: access.token(), from });
const register = (client_id: string, more = {}) =>
  asOperator("POST /v1/ops/devices", { client_id, name: "Phone", ...more });
/** What a phone gets with this token from Access. */
const ask = async (token?: string) => {
  const { status, body } = await call(DEVICES, token === undefined ? {} : { token });
  return [status, body];
};

afterEach(resetWorld);

// Everywhere else the tests put something around the Worker. This one is as it ships, and the runtime
// refuses to start it if its main file exports anything but its handler and its classes.
it("starts with the settings that ship", async () => {
  const alone = createTestHarness({ root, workers: [{ config: shipped() }] });
  try {
    await alone.listen();
    const health = await alone.fetch("/v1/health");
    expect([health.status, await health.json()]).toEqual([200, { ok: true, last_backup_at: null }]);
    const headers = { "cf-access-jwt-assertion": access.phoneToken(newClientId()) };
    const phone = await alone.fetch("/v1/devices", { headers });
    expect([phone.status, await phone.json()]).toEqual(REFUSED);
    const steered = await alone.fetch("/world", { method: "POST", body: '{"command":"alarms"}' });
    expect([steered.status, await steered.json()]).toEqual([404, { error: "not_found" }]);
  } finally {
    await alone.close();
  }
});

it("answers health without a sign-in, and nothing else", async () => {
  const health = await call("GET /v1/health");
  expect(health.body).toEqual({ ok: true, last_backup_at: null });
  expect(health.headers.get("cache-control")).toBe("no-store");

  const id = crypto.randomUUID();
  const guarded = [
    "POST /v1/sync",
    "GET /v1/export",
    "GET /v1/devices",
    `DELETE /v1/devices/${id}`,
    "DELETE /v1/account",
    "GET /v1/ops/status",
    "POST /v1/ops/devices",
    "POST /v1/ops/backups",
    "POST /v1/ops/restores",
    `PUT /v1/ops/users/${id}/store`,
    `DELETE /v1/ops/stores/${id}`,
    `DELETE /v1/ops/devices/${id}`,
  ];
  const phone = await Phone.register();
  for (const [index, route] of guarded.entries()) {
    // From another place each time, so that the limit on guesses doesn't answer.
    const from = `198.51.100.${index}`;
    expect((await call(route, { from })).status, route).toBe(401);
    // A phone's sign-in opens no operator route, also with the key. A person's opens no other route.
    const token = route.includes("/ops/") ? phone.token : access.token();
    expect((await call(route, { key: OPERATOR_KEY, token, from })).status, route).toBe(401);
    // Neither the key nor a sign-in is enough by itself.
    expect((await call(route, { key: OPERATOR_KEY, from })).status, route).toBe(401);
    expect((await call(route, { token: access.token(), from })).status, route).toBe(401);
  }
  for (const route of ["GET /", "GET /v1/sync", "POST /v1/pair", "GET /v1/ops/users"]) {
    expect((await call(route)).status, route).toBe(404);
  }
});

it("lets in only a registered phone that signed in with Access for phones", async () => {
  const { client_id, token, device_id } = await Phone.register();
  const [status, body] = await ask(token);
  expect([status, body.devices.map((d: Loose) => d.id)]).toEqual([200, [device_id]]);

  const other = generateKeyPairSync("rsa", { modulusLength: 2048 }).privateKey;
  const now = Math.floor(Date.now() / 1000);
  const [head, , signature] = access.phoneToken(newClientId()).split(".");
  const refused = {
    "no token": undefined,
    empty: "",
    "an unknown phone": access.phoneToken(newClientId()),
    "no phone": access.phoneToken(client_id, { common_name: undefined }),
    "a phone without a name": access.phoneToken(""),
    "a person": access.token(),
    "a person, for phones": access.token({ aud: [access.phoneAud] }),
    "a person with a phone's ID": access.phoneToken(client_id, { email: access.email }),
    "somebody with a phone's ID": access.phoneToken(client_id, { sub: "invented" }),
    "the operator's application": access.phoneToken(client_id, { aud: [access.aud] }),
    "another application": access.phoneToken(client_id, { aud: ["another-application"] }),
    "no application": access.phoneToken(client_id, { aud: undefined }),
    "another team": access.phoneToken(client_id, { iss: "https://another.example.com" }),
    "another key": access.phoneToken(client_id, {}, {}, other),
    "changed after signing": `${head}.${token.split(".")[1]}.${signature}`,
    expired: access.phoneToken(client_id, { exp: now - 30 }),
    "no end": access.phoneToken(client_id, { exp: undefined }),
  };
  for (const [why, token] of Object.entries(refused)) {
    expect(await ask(token), why).toEqual(REFUSED);
  }
  // What anyone can send says nothing, even with a good token in it.
  for (const headers of [
    { "cf-access-client-id": client_id, "cf-access-client-secret": "invented" },
    { authorization: `Bearer ${token}` },
    { cookie: `CF_Authorization=${token}` },
  ] as Record<string, string>[]) {
    expect((await call(DEVICES, { headers })).status, Object.keys(headers)[0]).toBe(401);
  }
});

it("lets no phone in before Access is set up for phones", async () => {
  const { client_id, token } = await Phone.register();
  for (const [team, aud] of [
    ["", access.phoneAud],
    [access.team, ""],
  ] as const) {
    await setVars({ ACCESS_TEAM: team, ACCESS_PHONE_AUD: aud });
    const empty = access.phoneToken(client_id, { iss: team, aud: [aud] });
    expect(await ask(empty), `${team} ${aud}`).toEqual(REFUSED);
    expect(await ask(token)).toEqual(REFUSED);
  }
});

it("keeps a registered phone with its user, whoever asks", async () => {
  const [phone, other] = [await Phone.register(), await Phone.register()];
  const { user_id } = await userOf(other);
  for (const more of [{ user_id }, { user_id: (await userOf(phone)).user_id }, {}]) {
    const { status, body } = await register(phone.client_id, more);
    expect([status, body]).toEqual([409, { error: "already_registered" }]);
  }
  expect((await phone.sync()).status).toBe(200);

  // Also when it is asked several times at once.
  const client_id = newClientId();
  const answers = await Promise.all([1, 2, 3].map(() => register(client_id)));
  expect(answers.map(({ status }) => status).sort()).toEqual([200, 409, 409]);
  const nobody = await register(newClientId(), { user_id: crypto.randomUUID() });
  expect([nobody.status, nobody.body]).toEqual([404, { error: "no_such_user" }]);
});

it("takes no Client Secret for a Client ID", async () => {
  const secret = "a1".repeat(32);
  for (const wrong of [secret, `cfast_${secret.slice(16)}`, `${secret}.access.x`, ".access", ""]) {
    const { status, body } = await register(wrong);
    expect([status, body], wrong).toEqual([400, { error: "bad_request", at: "#/client_id" }]);
  }
  const more = await register(newClientId(), { client_secret: secret });
  expect([more.status, more.body.at]).toEqual([400, "#/client_secret"]);
});

it("limits wrong keys by where they come from, and never the right one", async () => {
  const from = "203.0.113.7";
  const guesses = [];
  for (let i = 0; i < 12; i++) guesses.push((await guess(from)).status);
  expect(guesses).toEqual([...Array(10).fill(401), 429, 429]);
  expect((await guess(from)).headers.get("retry-after")).toBe("600");

  // The same place, over its limit.
  const token = access.token();
  expect((await call("GET /v1/ops/status", { key: OPERATOR_KEY, token, from })).status).toBe(200);
  // Another place has its own limit, whatever goes on elsewhere.
  await Promise.all(Array.from({ length: 100 }, (_, i) => guess(`invented ${i % 10}`)));
  const counted = "SELECT * FROM wrong_guess WHERE source LIKE 'invented%' AND guesses = 10";
  expect(await rows("directory", counted)).toHaveLength(10);
  await rows(
    "directory",
    `INSERT INTO wrong_guess (source, since, guesses)
     SELECT source || ' ' || value, since, guesses FROM wrong_guess, json_each(?)
     WHERE source LIKE 'invented%'`,
    JSON.stringify(Array.from({ length: 100 }, (_, i) => i)),
  );
  expect((await guess("203.0.113.8")).status).toBe(401);
  // And 10 minutes later all is forgotten.
  await setClock(Date.now() + 10 * MINUTE);
  expect((await guess(from)).status).toBe(401);
});

it("counts all addresses of one IPv6 network as one place", async () => {
  for (let i = 1; i <= 10; i++) await guess(`2001:db8::${i}`);
  expect((await guess("2001:db8:0:0:ffff::1")).status).toBe(429);
  expect((await guess("2001:db8:0:1::1")).status).toBe(401);
});

it("stops a revoked device, and tells the others that a device was added", async () => {
  const phone = await Phone.register();
  const { user_id } = (await operate("GET /v1/ops/status")).users.find(
    (u: Loose) => u.store_id === phone.store_id,
  );
  const second = await Phone.register({ user_id });
  expect(second.store_id).toBe(phone.store_id);

  const { body } = await phone.sync();
  expect(body.notices).toEqual(
    [phone, second].map(({ device_id }) => ({
      id: expect.any(String),
      at: expect.any(String),
      kind: "device_added",
      device_id,
    })),
  );
  const { devices } = (await phone.call("GET /v1/devices")).body;
  expect(devices).toMatchObject([
    { id: phone.device_id, name: "Phone", this_device: true },
    { id: second.device_id, name: "Phone", this_device: false },
  ]);

  expect((await phone.call(`DELETE /v1/devices/${second.device_id}`)).status).toBe(200);
  expect((await second.sync()).status).toBe(401);
  expect((await second.call("GET /v1/export")).status).toBe(401);
  expect((await phone.sync()).status).toBe(200);

  await operate(`DELETE /v1/ops/devices/${phone.device_id}`);
  expect((await phone.sync()).status).toBe(401);
});

it("tells a phone when its service token now belongs to another user", async () => {
  const [phone, other] = [await Phone.register(), await Phone.register()];
  await phone.fill();
  const [{ user_id }, { user_id: otherUser }] = [await userOf(phone), await userOf(other)];
  const again = async (user_id: string) => {
    const { devices } = (await phone.call(DEVICES)).body;
    const { id } = devices.find((d: Loose) => d.this_device);
    await operate(`DELETE /v1/ops/devices/${id}`);
    expect((await phone.sync()).status).toBe(401);
    expect((await register(phone.client_id, { user_id })).status).toBe(200);
  };

  // For the same user it goes on where it was.
  await again(user_id);
  expect((await phone.sync()).status).toBe(200);
  // For another it hears who that is, and what it sent is nowhere.
  await again(otherUser);
  const { status, body } = await phone.sync(newChanges(invented()));
  const changed = { error: "store_changed", user_id: otherUser, store_id: other.store_id };
  expect([status, body]).toEqual([409, changed]);
  expect(JSON.parse(await other.export()).records).toEqual([]);
});

// Last, because they change Access's keys and the clock.
it("tells a phone to try again when it can't check its sign-in, and not that it is unknown", async () => {
  const phone = await Phone.register();
  const start = Date.now();
  const at = (minutes: number) => setClock(start + minutes * MINUTE);
  const unsure = [503, { error: "try_again" }];
  try {
    // The keys we have still count while Access is down, for an hour.
    access.answer = (response) => response.writeHead(500).end();
    await at(30);
    expect((await phone.sync()).status).toBe(200);
    await at(120);
    expect(await ask(phone.token)).toEqual(unsure);
    expect(await ask()).toEqual(REFUSED);
    expect((await call("GET /v1/health")).status).toBe(200);

    access.answer = null;
    await at(130);
    expect((await phone.sync()).status).toBe(200);
    // A new key, and no good answer from Access. The keys from before stay.
    const before = phone.token;
    access.changeKey();
    for (const [minutes, text] of [
      [132, "nonsense"],
      [134, '{"keys":[]}'],
      [136, '{"keys":[{"kid":"1","kty":"unknown"}]}'],
    ] as const) {
      access.answer = (response) => response.end(text);
      await at(minutes);
      const { asked } = access;
      expect(await ask(phone.token), text).toEqual(unsure);
      expect((await ask(before))[0], text).toBe(200);
      // Made-up keys don't make us ask again.
      for (let i = 0; i < 5; i++)
        await ask(access.phoneToken(phone.client_id, {}, { kid: `${i}x` }));
      expect(access.asked - asked, text).toBe(1);
    }

    // While one request asks, another one isn't told no.
    const waiting: ServerResponse[] = [];
    access.answer = (response) => waiting.push(response);
    await at(138);
    const first = ask(phone.token);
    await vi.waitFor(() => expect(waiting).toHaveLength(1));
    expect(await ask(phone.token)).toEqual(unsure);
    waiting[0]?.end(access.certs());
    expect((await first)[0]).toBe(200);
    // Only now is it sure that there is no other key.
    access.answer = null;
    const madeUp = access.phoneToken(phone.client_id, {}, { kid: "made up" });
    await at(140);
    expect(await ask(madeUp)).toEqual(REFUSED);
  } finally {
    access.answer = null;
  }
});
