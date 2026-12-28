import { expect, it } from "vitest";
import { newClientId } from "./access";
import { DATA_KEY } from "./sealed";
import {
  access,
  asOperator,
  call,
  errorsThatLeft,
  fail,
  inventedOne,
  newChanges,
  OPERATOR_KEY,
  operate,
  Phone,
  resetWorld,
  runAlarm,
  server,
  setClock,
  userOf,
} from "./support";

it("logs IDs, counts and times, and nothing that a device or operator sent", async () => {
  const marker = "INVENTED-MARKER";
  const from = "203.0.113.99";
  const token = access.token();
  const secrets = [marker, from, OPERATOR_KEY, DATA_KEY, access.email, access.team, access.aud];
  secrets.push(...token.split("."));

  // Everything that works.
  const client_id = newClientId();
  const { device_id, store_id: first } = await operate("POST /v1/ops/devices", {
    client_id,
    name: marker,
  });
  const phone = new Phone(client_id, device_id, first);
  // As the phone sends them. Access may or may not take them out.
  const headers = { "cf-access-client-id": client_id, "cf-access-client-secret": marker };
  expect((await call("GET /v1/devices", { token: phone.token, headers, from })).status).toBe(200);
  secrets.push(client_id, ...phone.token.split("."));
  const answer = inventedOne("answer");
  const record = { ...answer, body: { ...answer.body, value: marker } };
  secrets.push(record.id, record.edited_at, String(answer.body?.question));
  await phone.sync(newChanges([record]));
  expect(await phone.export()).toContain(marker);
  const { user_id } = await userOf(phone);
  const { backups } = await operate("POST /v1/ops/backups");
  const store_id = crypto.randomUUID();
  await operate("POST /v1/ops/restores", { backup: backups[0].backup, store_id });

  // Everything that is refused or fails.
  await phone.sync([
    { base_version: 9, record: { ...record, edited_at: "2020-01-01T00:00:00.000Z" } },
  ]);
  await phone.sync([{ base_version: 0, record: { ...record, body: { [marker]: marker } } }]);
  await phone.call("POST /v1/sync", `{"${marker}`);
  await phone.call("POST /v1/sync", marker.repeat(400_000));
  await call(`POST /v1/${marker}?${marker}`, { key: marker, body: marker, from });
  await asOperator(`DELETE /v1/ops/devices/${marker}`);
  await call("GET /v1/ops/status", { key: marker, token, from });
  await call("GET /v1/ops/status", { key: OPERATOR_KEY, token: `${token}${marker}`, from });
  await call("GET /v1/devices", { token: `${phone.token}${marker}`, headers, from });
  await call("GET /v1/devices", { token: access.phoneToken(marker), headers, from });
  await asOperator("POST /v1/ops/devices", { client_id: marker, name: marker });
  await asOperator("POST /v1/ops/devices", { client_id, name: marker });
  await asOperator("POST /v1/ops/devices", marker);
  await fail("put", marker);
  expect((await operate("POST /v1/ops/backups")).failed).toBe(1);
  await fail("head", `${marker}\n${marker}`);
  const body = { backup: backups[0].backup, store_id: crypto.randomUUID() };
  const failed = await asOperator("POST /v1/ops/restores", body);
  expect([failed.status, failed.body]).toEqual([500, { error: "internal" }]);

  await phone.call("DELETE /v1/account");
  await runAlarm();

  // Access's keys are too old by then, and it answers nonsense.
  await setClock(Date.now() + 2 * 60 * 60_000);
  access.answer = (response) => response.end(marker);
  expect((await call("GET /v1/ops/status", { key: OPERATOR_KEY, token, from })).status).toBe(401);
  await resetWorld();

  const lines = server.getLogs().map(({ message }) => message);
  const events = lines.map((line) => JSON.parse(line));
  const text = [...lines, ...(await errorsThatLeft())].join("\n");
  for (const secret of secrets) expect(text).not.toContain(secret);
  // There is a line for each kind of thing that happened, and it says who.
  expect(events).toContainEqual({
    event: "request",
    route: "POST /v1/sync",
    device_id: phone.device_id,
    store_id: phone.store_id,
    bytes: expect.any(Number),
    saved: 1,
    stale: 0,
    refused: 0,
    sent: 0,
    status: 200,
    ms: expect.any(Number),
  });
  expect(events).toContainEqual({
    event: "operator",
    action: "restore",
    backup: backups[0].backup,
    store_id,
    as_copy: false,
  });
  expect(events).toContainEqual(expect.objectContaining({ event: "backup", user_id, records: 1 }));
  for (const event of [
    "backup_failed",
    "UserStore.backUp_failed",
    "Directory.restore_failed",
    "request_failed",
    "access_keys_failed",
    "store_deleted",
    "user_deleted",
  ]) {
    expect(events.map((e) => e.event)).toContain(event);
  }
});
