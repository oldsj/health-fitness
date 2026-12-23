import { runDurableObjectAlarm, runInDurableObject } from "cloudflare:test";
import { env } from "cloudflare:workers";
import { afterEach, expect, it, vi } from "vitest";
import { OPERATOR_KEY } from "./invented";
import {
  call,
  directory,
  exportFile,
  isEmpty,
  type Loose,
  operate,
  Phone,
  slowWipe,
  userOf,
} from "./support";

const DAY = 24 * 60 * 60_000;
const backupsOf = async (user_id: string) =>
  (await env.BACKUPS.list({ prefix: user_id })).objects.length;
const rowsAbout = (user_id: string) =>
  runInDurableObject(directory(), (_, { storage }) =>
    ["user", "store", "device", "pairing_code", "notice", "user_deletion"].filter(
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
  const copy = crypto.randomUUID();
  const { user_id: copyUser } = await operate("POST /v1/ops/restores", {
    backup,
    store_id: copy,
    as_copy: true,
  });
  const guest = await Phone.pair({ user_id: copyUser });
  const { code } = await operate("POST /v1/ops/pairing-codes", { user_id });

  const { status, body } = await phone.call("DELETE /v1/account");
  expect(status).toBe(200);
  expect(body).toEqual({ records_deleted: true, backups_deleted: true, backups_delete_at: null });

  for (const store_id of [phone.store_id, restored, copy]) {
    expect(await isEmpty(store_id)).toBe(true);
  }
  expect(await backupsOf(user_id)).toBe(0);
  for (const id of [user_id, copyUser]) expect(await rowsAbout(id)).toEqual([]);
  for (const { token } of [phone, second, guest]) {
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
    // Everything to undo it with is in the status, for someone who kept no notes.
    const status = await operate("GET /v1/ops/status");
    const left = status.users.find((u: Loose) => u.user_id === user_id);
    expect(left).toMatchObject({ store_id: null, stores: [], devices: [] });
    expect(Date.parse(left.delete_at)).toBeGreaterThan(Date.now() + 6 * DAY);
    const { backup } = left.backups[0];
    const store_id = crypto.randomUUID();
    await operate("POST /v1/ops/restores", { backup, store_id });
    await operate(`PUT /v1/ops/users/${user_id}/store`, { store_id, replaces: null });
    expect(await (await Phone.pair({ user_id })).export()).toBe(exportFile);

    // The operator restored the other one's data too, but only to look. It goes with the backups.
    const goneBackup = backups.find((b: Loose) => b.user_id === goneUser).backup;
    const [spare, copy] = [crypto.randomUUID(), crypto.randomUUID()];
    await operate("POST /v1/ops/restores", { backup: goneBackup, store_id: spare });
    const body = { backup: goneBackup, store_id: copy, as_copy: true };
    const { user_id: copyUser } = await operate("POST /v1/ops/restores", body);
    const guest = await Phone.pair({ user_id: copyUser });
    expect(await guest.export()).toBe(exportFile);

    vi.useFakeTimers({ toFake: ["Date"], now: Date.now() + 6 * DAY });
    await runDurableObjectAlarm(directory());
    expect(await backupsOf(goneUser)).toBe(1);
    vi.setSystemTime(Date.now() + 2 * DAY);
    await runDurableObjectAlarm(directory());
    expect(await backupsOf(goneUser)).toBe(0);
    for (const store_id of [spare, copy]) expect(await isEmpty(store_id)).toBe(true);
    expect(await rowsAbout(goneUser)).toEqual([]);
    expect((await guest.sync()).status).toBe(401);
    expect(await backupsOf(user_id)).toBeGreaterThan(0);
  } finally {
    env.BACKUP_DAYS_AFTER_DELETE = 0;
  }
});

it("deletes the copies of a user whose last day ends while the hourly job runs", async () => {
  env.BACKUP_DAYS_AFTER_DELETE = 7;
  try {
    const [phone, other] = [await Phone.pair(), await Phone.pair()];
    await phone.fill();
    await other.fill();
    const { user_id } = await userOf(phone);
    const { backups } = await operate("POST /v1/ops/backups");
    const backupOf = (p: Phone) => backups.find((b: Loose) => b.store_id === p.store_id).backup;
    const [slow, copy] = [crypto.randomUUID(), crypto.randomUUID()];
    await operate("POST /v1/ops/restores", { backup: backupOf(other), store_id: slow });
    const { backups_delete_at } = (await phone.call("DELETE /v1/account")).body;
    const body = { backup: backupOf(phone), store_id: copy, as_copy: true };
    const { user_id: copyUser } = await operate("POST /v1/ops/restores", body);
    const guest = await Phone.pair({ user_id: copyUser });

    // Someone else's old store is due just before, and takes a while.
    const end = Date.parse(backups_delete_at);
    await runInDurableObject(directory(), (_, { storage }) => {
      const due = new Date(end - 1000).toISOString();
      storage.sql.exec("UPDATE store SET delete_at = ? WHERE id = ?", due, slow);
    });
    slowWipe(slow);
    vi.useFakeTimers({ toFake: ["Date"], now: end - 500 });
    const hourly = runDurableObjectAlarm(directory());
    await scheduler.wait(300);
    vi.setSystemTime(end + 500);
    await hourly;
    vi.setSystemTime(end + 60 * 60_000);
    await runDurableObjectAlarm(directory());
    expect(await backupsOf(user_id)).toBe(0);
    expect((await guest.sync()).status).toBe(401);
    expect(await isEmpty(copy)).toBe(true);
    expect(await rowsAbout(user_id)).toEqual([]);
  } finally {
    env.BACKUP_DAYS_AFTER_DELETE = 0;
  }
});

it("never says that backups of a copy stay, also if two phones delete it at once", async () => {
  env.BACKUP_DAYS_AFTER_DELETE = 7;
  try {
    const phone = await Phone.pair();
    await phone.fill();
    const { backups } = await operate("POST /v1/ops/backups");
    const { backup } = backups.find((b: Loose) => b.store_id === phone.store_id);
    const store_id = crypto.randomUUID();
    const body = { backup, store_id, as_copy: true };
    const { user_id } = await operate("POST /v1/ops/restores", body);
    const guests = [await Phone.pair({ user_id }), await Phone.pair({ user_id })];
    slowWipe(store_id);
    const answers = await Promise.all(guests.map((guest) => guest.call("DELETE /v1/account")));
    const gone = { records_deleted: true, backups_deleted: true, backups_delete_at: null };
    expect(answers.map((answer) => answer.body)).toEqual([gone, gone]);
    // One whose token was still good when it was checked, but that comes in after the delete.
    expect(await directory().deleteAccount(user_id)).toEqual(gone);
    expect(await rowsAbout(user_id)).toEqual([]);
    expect(await phone.export()).toBe(exportFile);
  } finally {
    env.BACKUP_DAYS_AFTER_DELETE = 0;
  }
});

it("leaves nothing of a restore that starts while the account is deleted", async () => {
  const phone = await Phone.pair();
  await phone.fill();
  const { backups } = await operate("POST /v1/ops/backups");
  const { backup, user_id } = backups.find((b: Loose) => b.store_id === phone.store_id);
  slowWipe(phone.store_id);
  const deleting = phone.call("DELETE /v1/account");
  await scheduler.wait(200);
  for (const as_copy of [false, true]) {
    const store_id = crypto.randomUUID();
    const body = { backup, store_id, as_copy };
    const { status } = await call("POST /v1/ops/restores", { key: OPERATOR_KEY, body });
    expect(status).toBe(404);
    expect(await isEmpty(store_id)).toBe(true);
  }
  expect((await deleting).body.records_deleted).toBe(true);
  expect(JSON.stringify((await operate("GET /v1/ops/status")).users)).not.toContain(user_id);
});

it("never deletes a store that was put back in use a moment ago", async () => {
  const phone = await Phone.pair();
  await phone.fill();
  const { backups } = await operate("POST /v1/ops/backups");
  const { backup, user_id } = backups.find((b: Loose) => b.store_id === phone.store_id);
  const switchTo = (store_id: string, replaces: string) =>
    operate(`PUT /v1/ops/users/${user_id}/store`, { store_id, replaces });
  const stores = [phone.store_id];
  for (let i = 0; i < 2; i++) {
    const store_id = crypto.randomUUID();
    await operate("POST /v1/ops/restores", { backup, store_id });
    await switchTo(store_id, stores.at(-1) as string);
    stores.push(store_id);
  }
  // Two old stores are due, and the first takes a while.
  vi.useFakeTimers({ toFake: ["Date"], now: Date.now() + 31 * DAY });
  const [first, second] = await runInDurableObject(directory(), (_, { storage }) =>
    storage.sql
      .exec<{ id: string }>("SELECT id FROM store WHERE delete_at <= ?", new Date().toISOString())
      .toArray()
      .map(({ id }) => id),
  );
  slowWipe(first as string);
  const hourly = runDurableObjectAlarm(directory());
  await scheduler.wait(200);
  await switchTo(second as string, stores[2] as string);
  await hourly;
  expect(await isEmpty(first as string)).toBe(true);
  expect(await phone.export()).toBe(exportFile);
});
