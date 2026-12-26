import { expect, it } from "vitest";
import { DATA_KEY } from "./sealed";
import {
  call,
  errorsThatLeft,
  fail,
  inventedOne,
  newChanges,
  OPERATOR_KEY,
  operate,
  Phone,
  runAlarm,
  server,
  userOf,
} from "./support";

it("logs IDs, counts and times, and nothing that a device or operator sent", async () => {
  const marker = "INVENTED-MARKER";
  const from = "203.0.113.99";
  const secrets = [marker, from, OPERATOR_KEY, DATA_KEY];

  // Everything that works.
  const { code } = await operate("POST /v1/ops/pairing-codes", {});
  const paired = await call("POST /v1/pair", { body: { code, name: marker }, from });
  const phone = new Phone(paired.body.token, paired.body.device_id, paired.body.store_id);
  secrets.push(code, phone.token);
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
  await call(`DELETE /v1/ops/devices/${marker}`, { key: OPERATOR_KEY });
  await call("GET /v1/ops/status", { key: marker, from });
  await call("POST /v1/pair", { body: { code: marker, name: marker }, from });
  await call("POST /v1/pair", { body: marker, from });
  await fail("put", marker);
  expect((await operate("POST /v1/ops/backups")).failed).toBe(1);
  await fail("head", `${marker}\n${marker}`);
  const body = { backup: backups[0].backup, store_id: crypto.randomUUID() };
  const failed = await call("POST /v1/ops/restores", { key: OPERATOR_KEY, body });
  expect([failed.status, failed.body]).toEqual([500, { error: "internal" }]);

  await phone.call("DELETE /v1/account");
  await runAlarm();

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
    "store_deleted",
    "user_deleted",
  ]) {
    expect(events.map((e) => e.event)).toContain(event);
  }
});
