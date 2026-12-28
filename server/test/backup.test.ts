import { afterEach, expect, it, vi } from "vitest";
import { SEALED_PART, sealBackup } from "./sealed";
import {
  asOperator,
  backups,
  call,
  crashDirectory,
  exportFile,
  fail,
  hold,
  invented,
  inventedOne,
  isEmpty,
  type Loose,
  loseStore,
  operate,
  Phone,
  resetWorld,
  restartObjects,
  rows,
  runAlarm,
  send,
  setClock,
  userOf,
} from "./support";

const DAY = 24 * 60 * 60_000;
const backUp = async (phone: Phone) => {
  const { backups, failed } = await operate("POST /v1/ops/backups");
  expect(failed).toBe(0);
  return backups.find((b: Loose) => b.store_id === phone.store_id);
};
const restore = (backup: string, store_id: string, as_copy = false) =>
  asOperator("POST /v1/ops/restores", { backup, store_id, as_copy });
const change = (record: unknown, base_version = 0) => ({ base_version, record });
/** Waits until a restore that nobody waits for has written this many records. */
const arrived = (store: string, records: number) =>
  vi.waitFor(
    async () => expect(await rows({ store }, "SELECT version FROM record")).toHaveLength(records),
    {
      timeout: 30_000,
    },
  );
const listed = backups.list;

afterEach(resetWorld);

it("gives the same file from export, backup and restore", async () => {
  const phone = await Phone.register();
  await phone.fill();
  const { backup, user_id, records, bytes } = await backUp(phone);
  expect([records, bytes]).toEqual([invented().length, Buffer.byteLength(exportFile)]);
  expect(await backups.text(backup)).toBe(exportFile);

  // The store is lost, with everything in it.
  await loseStore(phone.store_id);
  expect((await phone.call("GET /v1/export")).status).toBe(401);

  const store_id = crypto.randomUUID();
  const restored = await restore(backup, store_id);
  expect(restored.body).toEqual({ user_id, store_id, records, bytes });
  // Nothing changes for the user before the switch.
  expect((await userOf(phone)).store_id).toBe(phone.store_id);
  await operate(`PUT /v1/ops/users/${user_id}/store`, { store_id, replaces: phone.store_id });
  await restartObjects(store_id);
  expect(await phone.export()).toBe(exportFile);

  // The phone's cursor is from the lost store, so it starts over.
  const { status, body } = await phone.sync();
  expect([status, body]).toEqual([409, { error: "store_changed", user_id, store_id }]);
  phone.cursor = 0;
  phone.store_id = store_id;
  expect((await phone.sync()).body.changes).toHaveLength(records);
});

it("refuses to restore into a store that has data", async () => {
  const [phone, other, lost] = [
    await Phone.register(),
    await Phone.register(),
    await Phone.register(),
  ];
  await phone.fill();
  await other.fill(invented().slice(0, 3));
  await lost.fill(invented().slice(0, 3));
  const before = await other.export();
  const { backup } = await backUp(phone);

  // Its own current store, another user's, and one the directory doesn't know but that has data.
  await rows("directory", "DELETE FROM store WHERE id = ?", lost.store_id);
  for (const { store_id } of [phone, other, lost]) {
    const { status, body } = await restore(backup, store_id);
    expect([status, body]).toEqual([409, { error: "store_not_empty" }]);
  }

  expect(await phone.export()).toBe(exportFile);
  expect(await other.export()).toBe(before);
  expect(await lost.export()).toBe(before);

  // Two at once.
  const store_id = crypto.randomUUID();
  const both = await Promise.all([restore(backup, store_id), restore(backup, store_id)]);
  expect(both.map(({ status }) => status).sort()).toEqual([200, 409]);
});

it("tells a restore that failed on the way from a bad backup, and leaves nothing of it", async () => {
  const phone = await Phone.register();
  await phone.fill();
  const { backup, records } = await backUp(phone);
  const store_id = crypto.randomUUID();
  await fail(`get ${backup}`);
  const { status, body } = await restore(backup, store_id);
  expect([status, body]).toEqual([503, { error: "restore_failed" }]);
  expect(await isEmpty(store_id)).toBe(true);
  expect((await restore(backup, store_id)).body.records).toBe(records);
});

it("cleans up a restore that was cut off halfway", async () => {
  const phone = await Phone.register();
  await phone.fill();
  const { backup, records } = await backUp(phone);
  // The directory restarts, so nobody is left to finish it.
  const slow = await hold(`get ${backup}`);
  const cutOff = crypto.randomUUID();
  const failed = restore(backup, cutOff);
  await slow.reached();
  await crashDirectory();
  expect((await failed).status).toBe(500);
  await slow.release();
  await arrived(cutOff, records);
  await setClock(Date.now() + 61 * 60_000);
  await runAlarm();
  expect(await isEmpty(cutOff)).toBe(true);
  expect((await userOf(phone)).stores.map((s: Loose) => s.id)).not.toContain(cutOff);
});

it("leaves nothing of a restore whose store is deleted before its records arrive", async () => {
  for (const how of ["account", "copy", "store", "restart"]) {
    const phone = await Phone.register();
    await phone.fill();
    const { backup, records } = await backUp(phone);
    const store_id = crypto.randomUUID();
    const slow = await hold(`store ${store_id}`);
    const restoring = restore(backup, store_id, how === "copy");
    await slow.reached();
    if (how === "store") await operate(`DELETE /v1/ops/stores/${store_id}`);
    else await phone.call("DELETE /v1/account");
    if (how === "restart") {
      // Nobody waits for the records any more, but they still arrive.
      await crashDirectory();
      expect((await restoring).status).toBe(500);
      await slow.release();
      await arrived(store_id, records);
      await setClock(Date.now() + 61 * 60_000);
      await runAlarm();
    } else {
      await slow.release();
      const { status, body } = await restoring;
      expect([status, body], how).toEqual([404, { error: "no_such_store" }]);
    }
    expect(await isEmpty(store_id), how).toBe(true);
    const { users } = await operate("GET /v1/ops/status");
    expect(JSON.stringify(users), how).not.toContain(store_id);
    const user_id = backup.split("/")[0];
    expect((await listed(user_id)).length, how).toBe(how === "store" ? 1 : 0);
  }
});

it("leaves nothing of a restore that took more than an hour", async () => {
  const phone = await Phone.register();
  await phone.fill();
  const { backup } = await backUp(phone);
  const store_id = crypto.randomUUID();
  const slow = await hold(`store ${store_id}`);
  const restoring = restore(backup, store_id);
  await slow.reached();
  await setClock(Date.now() + 61 * 60_000);
  await runAlarm();
  await slow.release();
  expect((await restoring).status).toBe(404);
  expect(await isEmpty(store_id)).toBe(true);
  expect((await userOf(phone)).stores).toHaveLength(1);
});

it("refuses a backup that was changed, cut off or moved, and leaves nothing of it", async () => {
  const phone = await Phone.register();
  const answer = inventedOne("answer");
  const long = { ...answer.body, value: "x".repeat(300_000) };
  await phone.fill([
    ...invented(),
    ...[1, 2].map(() => ({ ...answer, id: crypto.randomUUID(), body: long })),
  ]);
  const { backup, user_id } = await backUp(phone);
  const facts = (await backups.facts(backup)) ?? {};
  const whole = await backups.read(backup);
  const [a, b, c, ...none] = [0, 1, 2, 3].flatMap((i) => {
    const part = whole.subarray(i * SEALED_PART, (i + 1) * SEALED_PART);
    return part.length ? [part] : [];
  });
  if (!a || !b || !c) throw new Error("it should have three parts");
  expect(none).toEqual([]);
  const changed = (at: number) => {
    const copy = Buffer.from(whole);
    copy.writeUInt8(copy.readUInt8(at) ^ 1, at);
    return copy;
  };
  const text = await backups.text(backup);
  const key = `${user_id}/20260101T000000000Z.sealed`;
  const damaged: [string, string, Buffer][] = [
    ["a byte of the text", backup, changed(SEALED_PART + 1000)],
    ["a byte of the nonce", backup, changed(5)],
    ["the last byte", backup, changed(whole.length - 1)],
    ["cut off", backup, whole.subarray(0, -1)],
    ["cut off after a part", backup, Buffer.concat([a, b])],
    ["without its start", backup, Buffer.concat([b, c])],
    ["another order", backup, Buffer.concat([b, a, c])],
    ["a part twice", backup, Buffer.concat([a, a, b, c])],
    ["empty", backup, Buffer.alloc(0)],
    ["under another name", key, whole],
    // Sealed with the right key, but not what a store writes.
    ["a record less", key, sealBackup(key, text.replace(/\n.*,\n/, "\n"))],
    ["half a file", key, sealBackup(key, text.slice(0, 5000))],
    ["not an export", key, sealBackup(key, "{}")],
  ];
  const refused = async (name: string, bytes: Buffer, what: string) => {
    await backups.put(name, bytes, facts);
    const store_id = crypto.randomUUID();
    const { status, body } = await restore(name, store_id);
    expect(await isEmpty(store_id), what).toBe(true);
    return [status, body.error];
  };
  for (const [what, name, bytes] of damaged)
    expect(await refused(name, bytes, what), what).toEqual([422, "bad_backup"]);
  // Nothing says which key this would need.
  expect(await refused(key, Buffer.from(text), "not sealed")).toEqual([422, "unknown_key"]);
  expect((await userOf(phone)).stores).toHaveLength(1);
  const missing = await restore(`${user_id}/20260102T000000000Z.sealed`, crypto.randomUUID());
  expect(missing.status).toBe(404);

  // The one that nobody touched is still good.
  await backups.put(backup, whole, facts);
  expect((await restore(backup, crypto.randomUUID())).status).toBe(200);
});

it("switches only from the store that the operator named, and can switch back", async () => {
  const [phone, other] = [await Phone.register(), await Phone.register()];
  await phone.fill();
  const { backup, user_id } = await backUp(phone);
  const store_id = crypto.randomUUID();
  await restore(backup, store_id);
  const put = (body: object) => asOperator(`PUT /v1/ops/users/${user_id}/store`, body);

  const wrong = await put({ store_id, replaces: other.store_id });
  expect([wrong.status, wrong.body]).toEqual([
    409,
    { error: "not_the_current_store", store_id: phone.store_id },
  ]);
  expect((await put({ store_id: other.store_id, replaces: phone.store_id })).status).toBe(404);
  expect((await put({ store_id, replaces: phone.store_id })).status).toBe(200);

  const drop = (id: string) => asOperator(`DELETE /v1/ops/stores/${id}`);
  expect((await drop(store_id)).body).toEqual({ error: "is_the_current_store" });
  expect((await put({ store_id: phone.store_id, replaces: store_id })).status).toBe(200);
  expect(await phone.export()).toBe(exportFile);
  expect((await drop(store_id)).body).toEqual({ deleted: true });
  expect((await userOf(phone)).stores).toMatchObject([{ id: phone.store_id, delete_at: null }]);
  // The backups are the user's and not the store's.
  expect(await listed(user_id)).toEqual([backup]);
});

it("doesn't count a store as backed up because the one before it was", async () => {
  const phone = await Phone.register();
  await phone.fill();
  const { backup, user_id } = await backUp(phone);
  const { last_backup_at } = (await call("GET /v1/health")).body;
  const store_id = crypto.randomUUID();
  await restore(backup, store_id);

  // The switch comes while the old store is being backed up.
  // Never ahead: a backup made now would have the name of a later one, which is then refused.
  await setClock(Date.now());
  const slow = await hold(`put ${user_id}`);
  const saving = operate("POST /v1/ops/backups");
  await slow.reached();
  await operate(`PUT /v1/ops/users/${user_id}/store`, { store_id, replaces: phone.store_id });
  await slow.release();
  const saved = await saving;
  expect(saved.failed).toBe(0);
  expect(saved.backups.map((b: Loose) => b.user_id)).not.toContain(user_id);
  expect((await call("GET /v1/health")).body.last_backup_at).toBe(last_backup_at);
  Object.assign(phone, { cursor: 0, store_id });
  expect((await phone.sync()).body.last_backup_at).toBe(null);

  // The next hour does it, though this night's backup of the old store is there.
  await setClock(Date.now());
  await runAlarm();
  expect((await phone.sync()).body.last_backup_at).not.toBe(null);
  const { backups } = await userOf(phone);
  expect(backups.map((b: Loose) => b.store_id)).toContain(store_id);
});

it("lets a phone look at a copy, from where nothing leads to the real user", async () => {
  const phone = await Phone.register();
  await phone.fill();
  const { backup, user_id } = await backUp(phone);
  const copyOf = async () => {
    const store_id = crypto.randomUUID();
    const { body } = await restore(backup, store_id, true);
    expect(body.user_id).not.toBe(user_id);
    const guest = await Phone.register({ user_id: body.user_id });
    return { store_id, user_id: body.user_id, guest };
  };
  // A misspelled field must not turn it into a restore for the real user.
  const body = { backup, store_id: crypto.randomUUID(), as_a_copy: true };
  const misspelled = await asOperator("POST /v1/ops/restores", body);
  expect([misspelled.status, misspelled.body.at]).toEqual([400, "#/as_a_copy"]);

  const copy = await copyOf();
  expect(copy.guest.store_id).toBe(copy.store_id);
  expect(await copy.guest.export()).toBe(exportFile);

  // The phone changes only the copy, and sees no other device.
  const extra = { ...inventedOne("answer"), id: crypto.randomUUID() };
  await copy.guest.fill([extra]);
  expect((await copy.guest.call("GET /v1/devices")).body.devices).toHaveLength(1);
  expect((await copy.guest.call(`DELETE /v1/devices/${phone.device_id}`)).status).toBe(404);

  // Neither can be put in the place of the other, and a copy isn't backed up.
  for (const [user, store_id, replaces] of [
    [user_id, copy.store_id, phone.store_id],
    [copy.user_id, phone.store_id, copy.store_id],
  ]) {
    const body = { store_id, replaces };
    const answer = await asOperator(`PUT /v1/ops/users/${user}/store`, body);
    expect([answer.status, answer.body]).toEqual([404, { error: "no_such_store" }]);
  }
  await backUp(phone);
  expect(await listed(copy.user_id)).toEqual([]);

  // It goes when the operator says so, or the phone, or after 30 days.
  const [byPhone, forgotten] = [await copyOf(), await copyOf()];
  expect(await operate(`DELETE /v1/ops/stores/${copy.store_id}`)).toEqual({ deleted: true });
  const gone = { records_deleted: true, backups_deleted: true, backups_delete_at: null };
  expect((await byPhone.guest.call("DELETE /v1/account")).body).toEqual(gone);
  expect((await forgotten.guest.sync()).status).toBe(200);
  await setClock(Date.now() + 31 * DAY);
  await runAlarm();
  const { users } = await operate("GET /v1/ops/status");
  for (const { store_id, user_id, guest } of [copy, byPhone, forgotten]) {
    expect(await isEmpty(store_id)).toBe(true);
    expect((await guest.sync()).status).toBe(401);
    expect(users.map((u: Loose) => u.user_id)).not.toContain(user_id);
  }
  expect(await phone.export()).toBe(exportFile);
  expect((await userOf(phone)).store_id).toBe(phone.store_id);
  expect(await listed(user_id)).not.toEqual([]);
});

it("doesn't count a store that lost its data as backed up", async () => {
  const phone = await Phone.register();
  await phone.fill();
  await backUp(phone);
  const { last_backup_at } = (await call("GET /v1/health")).body;
  await loseStore(phone.store_id);
  const later = Date.now() + 2 * DAY;
  await setClock(later);
  await runAlarm();
  await setClock(later + 1000);
  expect((await operate("POST /v1/ops/backups")).failed).toBe(1);
  expect((await call("GET /v1/health")).body.last_backup_at).toBe(last_backup_at);
  await phone.call("DELETE /v1/account");
});

it("ends a backup or a download that can't go on, so nothing waits for it", async () => {
  const phone = await Phone.register();
  const answer = inventedOne("answer");
  const body = { ...answer.body, value: "x".repeat(200_000) };
  await phone.fill(
    Array.from({ length: 15 }, () => ({ ...answer, id: crypto.randomUUID(), body })),
  );
  const { user_id } = await userOf(phone);
  const store = { store: phone.store_id };
  const [slowBackup, slowDownload] = [await hold(`put ${user_id}`), await hold("answer")];
  const download = await send("GET /v1/export", { token: phone.token });
  await slowDownload.reached();
  const saving = operate("POST /v1/ops/backups");
  await slowBackup.reached();
  // Stands for any error while the records are read.
  await rows(store, "ALTER TABLE record RENAME TO broken");
  await slowBackup.release();
  await slowDownload.release();
  expect((await saving).failed).toBe(1);
  await expect(download.text()).rejects.toThrow();
  await rows(store, "ALTER TABLE broken RENAME TO record");
  expect(await listed(user_id)).toEqual([]);
  expect((await phone.call("DELETE /v1/account")).body.records_deleted).toBe(true);
}, 20_000);

it("backs up each night by itself, and removes copies after 30 days", async () => {
  const phone = await Phone.register();
  await phone.fill();
  const { backup, user_id } = await backUp(phone);
  const files = async () => (await listed(user_id)).length;
  // 1 PM UTC, so the next backup hour is 19 hours away.
  const start = Math.floor(Date.now() / DAY) * DAY + DAY + 13 * 60 * 60_000;
  await setClock(start);

  expect(await runAlarm()).toBe(true);
  expect(await files()).toBe(2);
  expect(await runAlarm()).toBe(true);
  expect(await files()).toBe(2);
  await setClock(start + DAY);
  await runAlarm();
  expect(await files()).toBe(3);
  const last = (await call("GET /v1/health")).body.last_backup_at;
  expect(Date.parse(last)).toBe(start + DAY);
  expect((await phone.sync()).body.last_backup_at).toBe(last);

  // R2 is down for a month. The old copies stay until there is a new one.
  const down = await fail("put", "down", 1000);
  await setClock(start + 40 * DAY);
  await runAlarm();
  expect(await down.met()).toBeGreaterThan(0);
  expect(await files()).toBe(3);
  await down.release();
  await runAlarm();
  expect(await listed(user_id)).not.toContain(backup);
  expect(await files()).toBe(1);
});

it("goes on every hour, also after one that failed", async () => {
  await rows("directory", "ALTER TABLE notice RENAME TO broken");
  expect(await runAlarm()).toBe(true);
  await rows("directory", "ALTER TABLE broken RENAME TO notice");
  expect(await runAlarm()).toBe(true);
  expect(await runAlarm()).toBe(true);
});

it("says when a backup has fewer records than the one before", async () => {
  const phone = await Phone.register();
  const all = invented();
  await phone.fill(all.slice(0, 5));
  const { backup, user_id } = await backUp(phone);
  await phone.fill(all);
  await backUp(phone);
  const store_id = crypto.randomUUID();
  await restore(backup, store_id);
  await operate(`PUT /v1/ops/users/${user_id}/store`, { store_id, replaces: phone.store_id });
  Object.assign(phone, { cursor: 0, store_id });
  await backUp(phone);
  await backUp(phone);
  const { notices } = (await phone.sync()).body;
  expect(notices.filter((n: Loose) => n.kind === "records_dropped")).toEqual([
    {
      id: expect.any(String),
      at: expect.any(String),
      kind: "records_dropped",
      from: all.length,
      to: 5,
    },
  ]);
});

it("never replaces a backup, and keeps none that changed while it was written", async () => {
  const phone = await Phone.register();
  await phone.fill();
  // Two in the same millisecond would have the same name.
  const now = Date.now();
  await setClock(now);
  const { backup, user_id } = await backUp(phone);
  await phone.sync([change({ ...inventedOne("answer"), id: crypto.randomUUID() })]);
  const again = await operate("POST /v1/ops/backups");
  expect(again.failed).toBeGreaterThan(0);
  expect(again.backups.map((b: Loose) => b.user_id)).not.toContain(user_id);
  expect(await backups.text(backup)).toBe(exportFile);

  // Enough records for several parts, and one that changes before the last part is read.
  const workout = inventedOne("workout");
  const big = (n: number, source_bundle = "x".repeat(200_000)) => ({
    ...workout,
    id: `00000000-0000-4000-8000-${String(n).padStart(12, "0")}`,
    body: { ...workout.body, source_bundle },
  });
  const { results } = (await phone.sync(Array.from({ length: 12 }, (_, n) => change(big(n))))).body;
  await setClock(Date.now());
  const slowBackup = await hold(`put ${user_id}`);
  const saving = operate("POST /v1/ops/backups");
  await slowBackup.reached();
  await phone.fill([big(999, "small")]);
  await slowBackup.release();
  expect((await saving).failed).toBe(1);
  expect(await listed(user_id)).toEqual([backup]);

  // The same for a download, which has no R2 to check it. Here the size stays the same.
  const slowDownload = await hold("answer");
  const download = await send("GET /v1/export", { token: phone.token });
  await slowDownload.reached();
  const record = { ...big(11, "y".repeat(200_000)), edited_at: "2026-04-01T00:00:00.000Z" };
  const changed = await phone.sync([change(record, results[11].version)]);
  expect(changed.body.results[0].status).toBe("saved");
  await slowDownload.release();
  await expect(download.text()).rejects.toThrow();
});
