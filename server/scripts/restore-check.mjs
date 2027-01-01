#!/usr/bin/env node
// Fill, back up, wipe, restore, compare: against the real Worker on this Mac, with invented records.
//
//   npm --prefix server run restore-check
//   npm --prefix server run restore-check -- --days 1000 --kb 70
//
// --days     also fill in this many days of made-up history (default 60)
// --kb       how big one record of each day is (default 5)
// --readings how many readings from Apple Health each day has (default 5)
//
// It starts its own Worker, on free ports and in a folder of its own, and removes both at the end.
// Nothing here can reach Cloudflare.

import assert from "node:assert/strict";
import { spawn } from "node:child_process";
import { createHash, randomBytes, randomUUID } from "node:crypto";
import { existsSync, mkdtempSync, readdirSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { parseArgs } from "node:util";
import { Access, newClientId } from "../test/access.ts";

const { values: options } = parseArgs({
  options: {
    days: { type: "string", default: "60" },
    kb: { type: "string", default: "5" },
    readings: { type: "string", default: "5" },
  },
});
const server = new URL("..", import.meta.url).pathname;
const invented = readFileSync(join(server, "../vectors/store/export-10.json"), "utf8");
const folder = mkdtempSync(join(tmpdir(), "restore-check-"));
const operatorKey = randomBytes(32).toString("base64url");
const dataKey = randomBytes(32).toString("hex");
const sha256 = (data) => createHash("sha256").update(data).digest("hex");

/** Stands in for Cloudflare Access, which signs the operator and the phone in. */
const access = await Access.start();
const signedIn = access.token();

let worker;
let url;
let output = "";

async function main() {
  const examples = JSON.parse(invented).records;
  const records = [...examples, ...history(examples, Number(options.days))];
  await start();

  // Fill
  const client_id = newClientId();
  const token = access.phoneToken(client_id);
  const device = await operate("POST", "devices", { client_id, name: "Invented phone" });
  const phone = { ...device, client_id, token };
  const filled = await timed(() => push(phone, records));
  const before = await timed(() => call("GET", "export", phone.token));
  assert.equal(JSON.parse(before.result).records.length, records.length);
  step("fill", `${records.length} records, ${size(before.result)}`, filled.ms);

  // Back up
  const saved = await timed(() => operate("POST", "backups"));
  const [{ backup, user_id, ...facts }] = saved.result.backups;
  assert.equal(facts.records, records.length);
  assert.equal(facts.bytes, Buffer.byteLength(before.result));
  step("back up", `${facts.records} records, ${size(before.result)}`, saved.ms);

  await stop();
  checkDisk(phone, records);

  // Wipe: the files of every store are gone, and only the backups are left.
  const stores = findFolder(folder, /UserStore$/);
  assert.ok(stores, "the stores' files are not where they were expected");
  rmSync(stores, { recursive: true });
  await start();
  assert.equal((await send("GET", "export", phone.token)).status, 401);
  step("wipe", "deleted the stores' files, and the phone gets nothing");

  // Restore, look, and only then switch
  const store_id = randomUUID();
  const restored = await timed(() => operate("POST", "restores", { backup, store_id }));
  assert.equal(restored.result.records, facts.records);
  assert.equal(restored.result.bytes, facts.bytes);
  const twice = await send("POST", "ops/restores", signedIn, { backup, store_id }, operatorKey);
  assert.equal(twice.status, 409);
  await operate("PUT", `users/${user_id}/store`, { store_id, replaces: phone.store_id });
  step("restore", "into a new store, and a second restore into it was refused", restored.ms);

  // Compare
  const after = await timed(() => call("GET", "export", phone.token));
  assert.equal(after.result, before.result, "the restored export differs");
  const pulled = await timed(() => pull(phone));
  assert.deepEqual(sorted(pulled.result), JSON.parse(before.result).records);
  step("compare", "export before = backup = export after = what a phone gets", pulled.ms);

  await stop();
  await checkRedirect();
  checkLog(phone, records);
}

/**
 * A Worker that has no keys of Access yet is sent on to somebody else's. Not in the tests, because
 * their runtime follows a redirect whatever the Worker says.
 */
async function checkRedirect() {
  const forged = await Access.start();
  try {
    await start();
    const { asked } = access;
    access.answer = (response) =>
      response.writeHead(302, { location: `${forged.team}/cdn-cgi/access/certs` }).end();
    const token = forged.token({ iss: access.team, aud: [access.aud] });
    const { status } = await send("GET", "ops/status", token, undefined, operatorKey);
    assert.equal(access.asked - asked, 1);
    assert.equal(forged.asked, 0, "the Worker asked somebody else for Access's keys");
    assert.equal(status, 401);
    await stop();
  } finally {
    forged.close();
  }
  step("sign-in", "forged keys behind a redirect were never asked for, and let nobody in");
}

/** The files of the database and of R2, as they lie on the disk. */
function checkDisk({ token, store_id }, records) {
  const secrets = [
    ...token.split("."),
    ...signedIn.split("."),
    operatorKey,
    dataKey,
    "xxxxxxxxxxxxxxxx",
  ];
  for (const { id, edited_at, body } of records.slice(0, 100))
    secrets.push(id, edited_at, ...texts(body));
  const files = readdirSync(join(folder, "state"), { recursive: true, withFileTypes: true })
    .filter((entry) => entry.isFile())
    .map((entry) => readFileSync(join(entry.parentPath, entry.name)));
  const has = (text) => files.some((file) => file.includes(text));
  assert.ok(has(store_id), "these are not the files");
  const found = [...new Set(secrets)].filter(has).length;
  assert.equal(found, 0, `${found} things on the disk that must not be readable`);
  const bytes = files.reduce((sum, file) => sum + file.length, 0);
  step("disk", `${files.length} files, ${(bytes / 1e6).toFixed(1)} MB, nothing readable in them`);
}

/** The Worker's whole output, which has lines from the runtime too. */
function checkLog(phone, records) {
  assert.ok(output.includes('"route":"POST /v1/sync"'), "there is no log to check");
  const secrets = [phone.client_id, operatorKey, dataKey, "Invented phone", access.email];
  secrets.push(...phone.token.split("."), ...signedIn.split("."));
  for (const { id, edited_at, body } of records) secrets.push(id, edited_at, ...texts(body));
  const found = [...new Set(secrets)].filter((secret) => output.includes(secret)).length;
  assert.equal(found, 0, `${found} things in the log that must not be there`);
  const lines = output.split("\n").filter((line) => line.includes('{"event"')).length;
  step("log", `${lines} lines, none with a record, its ID, a token or a key`);
}

// The phone

async function push({ token, store_id }, records) {
  let cursor = 0;
  for (const batch of batches(records)) {
    const changes = batch.map((record) => ({ base_version: 0, record }));
    const answer = await call("POST", "sync", token, { store_id, cursor, changes });
    for (const { status, ...more } of answer.results) assert.equal(status, "saved", more.reason);
    cursor = answer.cursor;
  }
}

/** Starts over from nothing, as after a restore. */
async function pull({ token, store_id: old }) {
  const changed = await send("POST", "sync", token, { store_id: old, cursor: 0, changes: [] });
  assert.equal(changed.status, 409);
  const { error, store_id } = JSON.parse(changed.text);
  assert.equal(error, "store_changed");
  const records = [];
  for (let cursor = 0, more = true; more; ) {
    const answer = await call("POST", "sync", token, { store_id, cursor, changes: [] });
    records.push(...answer.changes.map(({ record }) => record));
    ({ cursor, more } = answer);
  }
  return records;
}

/** At most 500 changes and 4 MB in one request. */
function batches(records) {
  const result = [[]];
  let bytes = 0;
  for (const record of records) {
    const length = JSON.stringify(record).length + 50;
    if (result.at(-1).length === 500 || bytes + length > 3_900_000) {
      result.push([]);
      bytes = 0;
    }
    result.at(-1).push(record);
    bytes += length;
  }
  return result;
}

function sorted(records) {
  const key = ({ kind, id }) => `${kind} ${id}`;
  return records.toSorted((a, b) => (key(a) < key(b) ? -1 : 1));
}

/** Days of records like the invented ones, with new IDs. The numbers mean nothing. */
function history(examples, days) {
  const filler = "x".repeat(Number(options.kb) * 1000);
  // Kinds whose IDs are random. The server checks any other against the body.
  const daily = ["workout", "run_session", "pick", "user_override", "answer"].map((kind) =>
    examples.find((record) => record.kind === kind && record.body),
  );
  return Array.from({ length: days }, (_, index) => {
    const edited_at = new Date(Date.UTC(2020, 0, 1 + index)).toISOString();
    const day = edited_at.slice(0, 10);
    const records = daily.map(({ body, ...record }) => ({
      ...record,
      edited_at,
      id: randomUUID(),
      body: { ...body, day, ...(record.kind === "answer" && { value: filler }) },
    }));
    const { body, ...reading } = examples.find((one) => one.kind === "health_day" && one.body);
    for (let i = 0; i < Number(options.readings); i++) {
      const kind = `Invented${i}`;
      const id = madeID("health_day", kind, day);
      records.push({
        ...reading,
        edited_at,
        id,
        body: { ...body, kind, day, value: index + i / 8 },
      });
    }
    return records;
  }).flat();
}

/** The ID that these parts always give, as `RecordID.made` in packages/Store has it. */
function madeID(...parts) {
  const text = parts.map((part) => `${part.length}:${part}`).join("");
  const bytes = createHash("sha256").update(text).digest().subarray(0, 16);
  bytes[6] = (bytes[6] & 0x0f) | 0x80;
  bytes[8] = (bytes[8] & 0x3f) | 0x80;
  return bytes.toString("hex").replace(/^(.{8})(.{4})(.{4})(.{4})/, "$1-$2-$3-$4-");
}

/** Every text in a value that is long enough to be found by accident nowhere else. */
function texts(value) {
  if (typeof value === "string") return value.length < 12 ? [] : [value];
  return value && typeof value === "object" ? Object.values(value).flatMap(texts) : [];
}

// The Worker

async function start() {
  const vars = join(folder, "vars");
  const settings = {
    OPERATOR_KEY_HASH: sha256(operatorKey),
    DATA_KEYS: dataKey,
    ACCESS_TEAM: access.team,
    ACCESS_AUD: access.aud,
    ACCESS_PHONE_AUD: access.phoneAud,
  };
  const lines = Object.entries(settings).map(([name, value]) => `${name}=${value}\n`);
  writeFileSync(vars, lines.join(""));
  const from = output.length;
  worker = spawn(
    join(server, "node_modules/.bin/wrangler"),
    [
      ...["dev", "--local", "--ip", "127.0.0.1", "--port", "0", "--inspector-port", "0"],
      ...["--env-file", vars, "--persist-to", join(folder, "state")],
      "--show-interactive-dev-session=false",
    ],
    {
      cwd: server,
      stdio: ["ignore", "pipe", "pipe"],
      env: {
        ...process.env,
        WRANGLER_SEND_METRICS: "false",
        WRANGLER_HIDE_BANNER: "true",
        WRANGLER_LOG_PATH: join(folder, "wrangler.log"),
        WRANGLER_REGISTRY_PATH: join(folder, "registry"),
      },
    },
  );
  for (const stream of [worker.stdout, worker.stderr]) {
    stream.setEncoding("utf8").on("data", (text) => {
      output += text;
    });
  }
  for (let tries = 0; tries < 240; tries++) {
    url = /Ready on (http\S+)/.exec(output.slice(from))?.[1];
    if (url || worker.exitCode !== null) break;
    await new Promise((resolve) => setTimeout(resolve, 250));
  }
  assert.ok(url, "the Worker didn't start");
}

async function stop() {
  if (!worker || worker.exitCode !== null) return;
  const gone = new Promise((resolve) => worker.once("exit", resolve));
  worker.kill();
  await gone;
}

/** A request with what Access adds for whoever sends it, and the operator's key if it has one. */
async function send(method, path, token, body, key) {
  const response = await fetch(`${url}/v1/${path}`, {
    method,
    headers: {
      ...(key && { authorization: `Bearer ${key}` }),
      "cf-access-jwt-assertion": token,
    },
    ...(body && { body: JSON.stringify(body) }),
  });
  return { status: response.status, text: await response.text() };
}

/** The answer to a request that has to work. An export stays text, to compare every byte. */
async function call(method, path, token, body, key) {
  const { status, text } = await send(method, path, token, body, key);
  assert.equal(status, 200, `${method} ${path.split("/")[0]} answered ${status}`);
  return path === "export" ? text : JSON.parse(text);
}

function operate(method, path, body) {
  return call(method, `ops/${path}`, signedIn, body, operatorKey);
}

// Small things

function findFolder(parent, name) {
  const found = readdirSync(parent, { recursive: true, withFileTypes: true }).find(
    (entry) => entry.isDirectory() && name.test(entry.name),
  );
  return found && join(found.parentPath, found.name);
}

async function timed(job) {
  const started = performance.now();
  return { result: await job(), ms: Math.round(performance.now() - started) };
}

function size(text) {
  return `${(Buffer.byteLength(text) / 1e6).toFixed(1)} MB`;
}

function step(name, what, ms) {
  console.log(`ok  ${name.padEnd(8)} ${what}${ms === undefined ? "" : `  (${ms} ms)`}`);
}

try {
  await main();
  console.log("The restored copy is the same.");
} catch (error) {
  // The log can hold only what the check above allows, but it may be what failed. So keep it local.
  const log = join(tmpdir(), "restore-check-failed.log");
  writeFileSync(log, output);
  console.error(`FAILED: ${error.message}\nThe Worker's output is in ${log}`);
  process.exitCode = 1;
} finally {
  await stop();
  access.close();
  if (existsSync(folder)) rmSync(folder, { recursive: true });
}
