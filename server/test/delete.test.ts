import { runDurableObjectAlarm, runInDurableObject } from "cloudflare:test";
import { env } from "cloudflare:workers";
import { afterEach, expect, it, vi } from "vitest";
import { call, directory, exportFile, type Loose, operate, Phone, userOf } from "./support";

const DAY = 24 * 60 * 60_000;
const backupsOf = async (user_id: string) =>
  (await env.BACKUPS.list({ prefix: user_id })).objects.length;
/** Whether anything at all is left in a store's object. */
const isEmpty = (store_id: string) =>
  runInDurableObject(env.STORES.getByName(store_id), async (_, { storage }) => {
    const tables = storage.sql.exec("SELECT * FROM sqlite_schema").toArray();
    return tables.length === 0 && (await storage.list()).size === 0;
  });
const rowsAbout = (user_id: string) =>
  runInDurableObject(directory(), (_, { storage }) =>
    ["user", "store", "device", "pairing_code", "notice", "backup_deletion"].filter(
      (table) =>
        storage.sql
          .exec(`SELECT * FROM ${table} WHERE ${table === "user" ? "id" : "user_id"} = ?`, user_id)
          .toArray().length,
    ),
  );

afterEach(() => {
  vi.useRealTimers();
  vi.restoreAllMocks();
});

it("deletes one user's stores, tokens and backups, and nobody else's", async () => {
  const [phone, other] = [await Phone.pair(), await Phone.pair()];
  await phone.fill();
  await other.fill();
  const { user_id } = await userOf(phone);
  const others = await userOf(other);
  const second = await Phone.pair({ user_id });
  await operate("POST /v1/ops/backups");
  const { users } = await operate("GET /v1/ops/status");
  const [{ backup }] = users.find((u: Loose) => u.user_id === user_id).backups;
  const restored = crypto.randomUUID();
  await operate("POST /v1/ops/restores", { backup, store_id: restored });
  const { code } = await operate("POST /v1/ops/pairing-codes", { user_id });

  const { status, body } = await phone.call("DELETE /v1/account");
  expect(status).toBe(200);
  expect(body).toEqual({ records_deleted: true, backups_deleted: true, backups_delete_at: null });

  for (const store_id of [phone.store_id, restored]) expect(await isEmpty(store_id)).toBe(true);
  expect(await backupsOf(user_id)).toBe(0);
  expect(await rowsAbout(user_id)).toEqual([]);
  for (const { token } of [phone, second]) {
    expect((await call("GET /v1/export", { key: token })).status).toBe(401);
  }
  const reused = await call("POST /v1/pair", { body: { code, name: "Phone" } });
  expect(reused.status).toBe(401);

  expect(await other.export()).toBe(exportFile);
  expect(await backupsOf(others.user_id)).toBe(1);
});

it("leaves nothing behind when a sync or a backup is under way", async () => {
  const phone = await Phone.pair();
  await phone.fill();
  const { user_id } = await userOf(phone);
  // R2 is slow, so the backup would land after the delete if that didn't wait for it.
  const put = env.BACKUPS.put.bind(env.BACKUPS) as (...values: unknown[]) => Promise<Loose>;
  let started = false;
  vi.spyOn(env.BACKUPS, "put").mockImplementation(async (...values: unknown[]) => {
    if (String(values[0]).startsWith(user_id)) {
      started = true;
      await scheduler.wait(500);
    }
    return put(...values);
  });
  const backingUp = operate("POST /v1/ops/backups");
  await vi.waitFor(() => expect(started).toBe(true), { timeout: 30_000 });
  const deleted = await phone.call("DELETE /v1/account");
  await backingUp;
  expect(deleted.body.backups_deleted).toBe(true);
  expect(await backupsOf(user_id)).toBe(0);

  // A sync whose token was still good when it was checked, but that comes in after the delete.
  const { store_id } = phone;
  const store = env.STORES.getByName(store_id);
  const extras = { store_id, last_backup_at: null, notices: [] };
  const late = await store.sync(JSON.stringify({ store_id, cursor: 0, changes: [] }), extras);
  expect(late).toBeNull();
  expect(await store.backUp(`${user_id}/20260101T000000000Z.json`, store_id)).toBeNull();
  expect(await isEmpty(store_id)).toBe(true);
});

it("tries again every hour if something could not be deleted", async () => {
  const phone = await Phone.pair();
  await phone.fill();
  const { user_id } = await userOf(phone);
  await operate("POST /v1/ops/backups");
  vi.spyOn(env.BACKUPS, "delete").mockRejectedValueOnce(new Error("down"));
  const { body } = await phone.call("DELETE /v1/account");
  expect(body).toMatchObject({ records_deleted: true, backups_deleted: false });
  expect(await backupsOf(user_id)).toBe(1);
  expect((await phone.sync()).status).toBe(401);

  expect(await runDurableObjectAlarm(directory())).toBe(true);
  expect(await backupsOf(user_id)).toBe(0);
  expect(await rowsAbout(user_id)).toEqual([]);
});

it("can keep the backups for some days, to undo a delete", async () => {
  env.BACKUP_DAYS_AFTER_DELETE = 7;
  try {
    const [undone, gone] = [await Phone.pair(), await Phone.pair()];
    const users = [];
    for (const phone of [undone, gone]) {
      await phone.fill();
      users.push((await userOf(phone)).user_id);
    }
    const { backups } = await operate("POST /v1/ops/backups");
    for (const phone of [undone, gone]) {
      const { body } = await phone.call("DELETE /v1/account");
      expect(body).toMatchObject({ records_deleted: true, backups_deleted: false });
      expect(await isEmpty(phone.store_id)).toBe(true);
    }
    const [user_id, goneUser] = users;
    const { backup } = backups.find((b: Loose) => b.user_id === user_id);
    const store_id = crypto.randomUUID();
    await operate("POST /v1/ops/restores", { backup, store_id });
    await operate(`PUT /v1/ops/users/${user_id}/store`, { store_id, replaces: null });
    expect(await (await Phone.pair({ user_id })).export()).toBe(exportFile);

    // The operator only looked at a copy of the other one's data. It goes with the backups.
    const copy = crypto.randomUUID();
    const goneBackup = backups.find((b: Loose) => b.user_id === goneUser).backup;
    await operate("POST /v1/ops/restores", { backup: goneBackup, store_id: copy });
    const guest = await Phone.pair({ store_id: copy });
    expect(await guest.export()).toBe(exportFile);

    vi.useFakeTimers({ toFake: ["Date"], now: Date.now() + 6 * DAY });
    await runDurableObjectAlarm(directory());
    expect(await backupsOf(goneUser)).toBe(1);
    vi.setSystemTime(Date.now() + 2 * DAY);
    await runDurableObjectAlarm(directory());
    expect(await backupsOf(goneUser)).toBe(0);
    expect(await isEmpty(copy)).toBe(true);
    expect(await rowsAbout(goneUser)).toEqual([]);
    expect((await guest.sync()).status).toBe(401);
    expect(await backupsOf(user_id)).toBeGreaterThan(0);
  } finally {
    env.BACKUP_DAYS_AFTER_DELETE = 0;
  }
});
