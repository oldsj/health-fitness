import { createHmac, generateKeyPairSync } from "node:crypto";
import { afterEach, beforeEach, expect, it } from "vitest";
import { createTestHarness } from "wrangler";
import type { Access } from "./access";
import {
  access,
  call,
  OPERATOR_KEY,
  Phone,
  resetWorld,
  root,
  rows,
  setClock,
  setVars,
  shipped,
} from "./support";

const MINUTE = 60_000;
const STATUS = "GET /v1/ops/status";
const REFUSED = [401, { error: "unauthorized" }];
/** A request with the right key, and with this token. */
const ask = async (token?: string, key = OPERATOR_KEY) => {
  const { status, body } = await call(STATUS, { key, ...(token !== undefined && { token }) });
  return [status, body];
};
const seconds = () => Math.floor(Date.now() / 1000);

beforeEach(async () => {
  expect((await ask(access.token()))[0]).toBe(200);
});
afterEach(async () => {
  access.answer = null;
  await resetWorld();
});

it("lets in only a person who signed in with Access for this app, whatever the key", async () => {
  const other = generateKeyPairSync("rsa", { modulusLength: 2048 });
  const [head = "", , signature = ""] = access.token().split(".");
  const [, elsewhere = ""] = access.token({ email: "ben@example.com" }).split(".");
  const [unsafe] = access.token({}, { alg: "HS256" }).split(".");
  const text = `${unsafe}.${elsewhere}`;
  const pem = access.publicKey.export({ type: "spki", format: "pem" });
  const refused = {
    "no token": undefined,
    empty: "",
    "not a token": "x.y.z",
    "another key": access.token({}, {}, other.privateKey),
    "an unknown key": access.token({}, { kid: "unknown" }, other.privateKey),
    "no key's ID": access.token({}, { kid: undefined }),
    "a key of its own": access.token(
      {},
      { jwk: { ...other.publicKey.export({ format: "jwk" }), kid: "own" }, kid: "own" },
      other.privateKey,
    ),
    "no signature": `${head}.${elsewhere}.`,
    "no algorithm": access.token({}, { alg: "none" }),
    "the public key as a secret": `${text}.${createHmac("sha256", pem).update(text).digest("base64url")}`,
    "the right key with another algorithm": access.token({}, { alg: "RS512" }, undefined, "sha512"),
    "changed after signing": `${head}.${elsewhere}.${signature}`,
    "another app": access.token({ aud: ["another-application"] }),
    "no app": access.token({ aud: undefined }),
    "another team": access.token({ iss: "https://another.example.com" }),
    "no team": access.token({ iss: undefined }),
    expired: access.token({ exp: seconds() - 30 }),
    "no end": access.token({ exp: undefined }),
    "not valid yet": access.token({ nbf: seconds() + 60 }),
    // As Access makes them for a service token.
    "a program": access.token({ email: undefined, common_name: "invented.access", sub: "" }),
    "nobody's address": access.token({ email: "" }),
  };
  for (const [why, token] of Object.entries(refused)) {
    expect(await ask(token), why).toEqual(REFUSED);
  }
  // Our clocks may differ a little.
  expect((await ask(access.token({ exp: seconds() - 2 })))[0]).toBe(200);

  // What anyone can send says nothing, even with a good token in it.
  const token = access.token();
  for (const headers of [
    { "cf-access-authenticated-user-email": access.email },
    { "cf-access-token": token },
    { cookie: `CF_Authorization=${token}` },
    { "x-dev-user": access.email },
  ] as Record<string, string>[]) {
    const { status } = await call(STATUS, { key: OPERATOR_KEY, headers });
    expect(status, Object.keys(headers)[0]).toBe(401);
  }
});

it("needs the key too, and answers the same whichever is missing", async () => {
  const token = access.token();
  expect(await ask(token, "wrong")).toEqual(REFUSED);
  expect(await ask(token, "")).toEqual(REFUSED);
  expect(await ask(undefined, "wrong")).toEqual(REFUSED);

  // Access comes first: without it, nobody finds out anything about a key.
  const from = "203.0.113.20";
  for (let i = 0; i < 12; i++) {
    expect((await call(STATUS, { key: "wrong", from })).status).toBe(401);
  }
  expect(await rows("directory", "SELECT * FROM wrong_guess WHERE source = ?", from)).toEqual([]);
  expect((await call(STATUS, { key: OPERATOR_KEY, token, from })).status).toBe(200);
});

it("lets nobody in before Access is set up", async () => {
  for (const [team, aud] of [
    ["", access.aud],
    [access.team, ""],
    ["", ""],
  ] as const) {
    await setVars({ ACCESS_TEAM: team, ACCESS_AUD: aud });
    expect(await ask(access.token({ iss: team, aud: [aud] })), `${team} ${aud}`).toEqual(REFUSED);
    expect(await ask(access.token())).toEqual(REFUSED);
  }

  // And so it is in what ships.
  const alone = createTestHarness({ root, workers: [{ config: shipped() }] });
  try {
    await alone.listen();
    const headers = {
      authorization: `Bearer ${OPERATOR_KEY}`,
      "cf-access-jwt-assertion": access.token(),
    };
    const answer = await alone.fetch("/v1/ops/status", { headers });
    expect([answer.status, await answer.json()]).toEqual(REFUSED);
  } finally {
    await alone.close();
  }
});

it("lets a phone pair, sync and export without Access, also when Access is down", async () => {
  const phone = await Phone.pair();
  access.answer = (response) => response.writeHead(500).end();
  await setVars({ ACCESS_TEAM: "", ACCESS_AUD: "" });
  const asked = access.asked;
  await phone.fill();
  expect((await phone.sync()).status).toBe(200);
  expect(await phone.export()).toContain("records");
  expect(
    (await call("POST /v1/pair", { body: { code: "AAAAAAAAAA", name: "Phone" } })).body,
  ).toEqual({ error: "wrong_code" });
  expect((await call("GET /v1/health")).status).toBe(200);
  expect(access.asked).toBe(asked);
});

// Last, because it changes the keys.
it("asks only the team for its keys, seldom, and lets nobody in without them", async () => {
  const start = Date.now();
  const at = (minutes: number) => setClock(start + minutes * MINUTE);
  const unknown = () => ask(access.token({}, { kid: crypto.randomUUID() }));
  const flood = async () => {
    const { asked } = access;
    const answers = await Promise.all(Array.from({ length: 20 }, unknown));
    for (const answer of answers) expect(answer).toEqual(REFUSED);
    return access.asked - asked;
  };

  await at(10);
  expect(await flood()).toBe(1);
  expect(await flood()).toBe(0);
  expect((await ask(access.token()))[0]).toBe(200);
  await at(12);
  expect(await flood()).toBe(1);

  // A new key is found, and the old one is good for nothing any more.
  const old = access.token();
  access.changeKey();
  await at(14);
  expect((await ask(access.token()))[0]).toBe(200);
  expect(await ask(old)).toEqual(REFUSED);

  // While Access is down the keys we have still count, for an hour.
  for (const [minutes, answer] of [
    [100, (response) => response.writeHead(500).end()],
    [200, (response) => response.end("{")],
    // The right keys, and more than we read.
    [300, (response) => response.end(access.certs() + " ".repeat(1_100_000))],
  ] as [number, NonNullable<Access["answer"]>][]) {
    access.answer = null;
    await at(minutes);
    expect((await ask(access.token()))[0]).toBe(200);
    access.answer = answer;
    await at(minutes + 59);
    expect((await ask(access.token()))[0]).toBe(200);
    await at(minutes + 61);
    const { asked } = access;
    for (let i = 0; i < 3; i++) expect(await ask(access.token())).toEqual(REFUSED);
    expect(access.asked - asked).toBe(1);
  }
});
