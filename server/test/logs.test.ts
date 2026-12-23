import { runDurableObjectAlarm, runInDurableObject } from "cloudflare:test";
import { env } from "cloudflare:workers";
import { expect, it, vi } from "vitest";
import { OPERATOR_KEY } from "./invented";
import { call, directory, inventedOne, newChanges, operate, Phone, userOf } from "./support";

it("logs IDs, counts and times, and nothing that a device or operator sent", async () => {
  const lines: string[] = [];
  for (const level of ["debug", "log", "info", "warn", "error"] as const) {
    vi.spyOn(console, level).mockImplementation((...parts) => {
      lines.push(parts.map(String).join(" "));
    });
  }
  const marker = "INVENTED-MARKER";
  const from = "203.0.113.99";
  const secrets = [marker, from, OPERATOR_KEY];

  // Everything that works.
  const { code } = await operate("POST /v1/ops/pairing-codes", {});
  const paired = await call("POST /v1/pair", { body: { code, name: marker }, from });
  const phone = new Phone(paired.body.token, paired.body.device_id, paired.body.store_id);
  secrets.push(code, phone.token);
  const issue = inventedOne("pain_issue");
  const record = { ...issue, body: { ...issue.body, note: marker } };
  const { area } = issue.body as { area: string };
  secrets.push(record.id, area, record.edited_at);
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
  vi.spyOn(env.BACKUPS, "put").mockRejectedValueOnce(new Error(marker));
  expect((await operate("POST /v1/ops/backups")).failed).toBe(1);
  vi.spyOn(env.BACKUPS, "head").mockRejectedValueOnce(new SyntaxError(`${marker}\n${marker}`));
  const body = { backup: backups[0].backup, store_id: crypto.randomUUID() };
  const failed = await call("POST /v1/ops/restores", { key: OPERATOR_KEY, body });
  expect([failed.status, failed.body]).toEqual([500, { error: "internal" }]);

  // The runtime logs what leaves an object, and this can't see that. So nothing in it may leave.
  vi.spyOn(env.BACKUPS, "put").mockRejectedValueOnce(new Error(marker));
  const store = env.STORES.getByName(phone.store_id);
  await runInDurableObject(store, async (instance) => {
    const saving = instance.backUp(`${user_id}/new.json`, phone.store_id);
    await expect(saving).rejects.toThrow(/^internal$/);
  });

  await phone.call("DELETE /v1/account");
  await runDurableObjectAlarm(directory());

  const events = lines.map((line) => JSON.parse(line));
  const text = lines.join("\n");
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
  });
  expect(events).toContainEqual(expect.objectContaining({ event: "backup", user_id, records: 1 }));
  for (const event of [
    "backup_failed",
    "UserStore.backUp_failed",
    "Directory.restore_failed",
    "request_failed",
    "store_deleted",
    "backups_deleted",
  ]) {
    expect(events.map((e) => e.event)).toContain(event);
  }
});
