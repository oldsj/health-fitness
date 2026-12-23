import { afterEach, expect, it, vi } from "vitest";
import * as main from "../src/index";
import { OPERATOR_KEY } from "./invented";
import { call, directory, type Loose, operate, Phone } from "./support";

const MINUTE = 60_000;
const newCode = async (): Promise<string> => (await operate("POST /v1/ops/pairing-codes", {})).code;
const pair = (code: string, from?: string) =>
  call("POST /v1/pair", { body: { code, name: "Phone" }, ...(from && { from }) });

afterEach(() => vi.useRealTimers());

// The runtime refuses to start a Worker whose main file exports anything else. The tests still pass.
it("exports only its handler and its classes", () => {
  const { default: _, ...classes } = main;
  for (const type of Object.values(classes)) expect(type).toBeTypeOf("function");
});

it("answers health without a token, and nothing else", async () => {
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
    "POST /v1/ops/pairing-codes",
    "POST /v1/ops/backups",
    "POST /v1/ops/restores",
    `PUT /v1/ops/users/${id}/store`,
    `DELETE /v1/ops/stores/${id}`,
    `DELETE /v1/ops/devices/${id}`,
  ];
  const phone = await Phone.pair();
  for (const [index, route] of guarded.entries()) {
    // From another place each time, so that the limit on guesses doesn't answer.
    const from = `198.51.100.${index}`;
    expect((await call(route, { from })).status, route).toBe(401);
    // A device's token is no operator key, and the other way around.
    const key = route.includes("/ops/") ? phone.token : OPERATOR_KEY;
    expect((await call(route, { key, from })).status, route).toBe(401);
  }
  for (const route of ["GET /", "GET /v1/sync", "GET /v1/pair", "GET /v1/ops/users"]) {
    expect((await call(route)).status, route).toBe(404);
  }
});

it("takes a code once, however it was typed", async () => {
  const code = await newCode();
  expect(code).toMatch(/^[2-9A-HJ-NP-Z]{10}$/);
  const typed = ` ${code.slice(0, 5).toLowerCase()}-${code.slice(5)} `;
  const first = await pair(typed);
  expect(first.status).toBe(200);
  expect(first.body.token).toMatch(/^[\w-]{43}$/);
  expect(first.headers.get("cache-control")).toBe("no-store");

  const again = await pair(code);
  expect([again.status, again.body]).toEqual([401, { error: "wrong_code" }]);
});

it("gives a code to only one of two phones that send it at the same time", async () => {
  const code = await newCode();
  const answers = await Promise.all([pair(code), pair(code), pair(code)]);
  expect(answers.map(({ status }) => status).sort()).toEqual([200, 401, 401]);
});

it("refuses a code after 10 minutes", async () => {
  const [early, late] = [await newCode(), await newCode()];
  const start = Date.now();
  vi.useFakeTimers({ toFake: ["Date"], now: start + 9 * MINUTE });
  expect((await pair(early)).status).toBe(200);
  vi.setSystemTime(start + 10 * MINUTE + 1000);
  expect((await pair(late)).status).toBe(401);
});

it("limits wrong codes and keys by where they come from, and never a right one", async () => {
  const from = "203.0.113.7";
  const code = await newCode();
  const guesses = [];
  for (let i = 0; i < 6; i++) {
    guesses.push((await pair("AAAAAAAAAA", from)).status);
    guesses.push((await call("GET /v1/ops/status", { key: "wrong", from })).status);
  }
  expect(guesses).toEqual([...Array(10).fill(401), 429, 429]);
  expect((await pair("AAAAAAAAAA", from)).headers.get("retry-after")).toBe("600");

  // The same place, over its limit.
  expect((await call("GET /v1/ops/status", { key: OPERATOR_KEY, from })).status).toBe(200);
  expect((await pair(code, from)).status).toBe(200);
  // Another place has its own limit, whatever goes on elsewhere.
  for (let i = 0; i < 1000; i++) await directory().wrongGuess(`invented ${i % 100}`);
  expect((await pair("AAAAAAAAAA", "203.0.113.8")).status).toBe(401);
  // And 10 minutes later all is forgotten.
  vi.useFakeTimers({ toFake: ["Date"], now: Date.now() + 10 * MINUTE });
  expect((await pair("AAAAAAAAAA", from)).status).toBe(401);
});

it("counts all addresses of one IPv6 network as one place", async () => {
  for (let i = 1; i <= 10; i++) await pair("AAAAAAAAAA", `2001:db8::${i}`);
  expect((await pair("AAAAAAAAAA", "2001:db8:0:0:ffff::1")).status).toBe(429);
  expect((await pair("AAAAAAAAAA", "2001:db8:0:1::1")).status).toBe(401);
});

it("stops a revoked device, and tells the others that a device was paired", async () => {
  const phone = await Phone.pair();
  const { user_id } = (await operate("GET /v1/ops/status")).users.find(
    (u: Loose) => u.store_id === phone.store_id,
  );
  const second = await Phone.pair({ user_id });
  expect(second.store_id).toBe(phone.store_id);

  const { body } = await phone.sync();
  expect(body.notices).toEqual(
    [phone, second].map(({ device_id }) => ({
      id: expect.any(String),
      at: expect.any(String),
      kind: "device_paired",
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
