import { setTimeout } from "node:timers/promises";
import { afterEach, expect, it } from "vitest";
import { newClientId } from "./access";
import {
  asOperator,
  backups,
  call,
  exportFile,
  fail,
  hold,
  isEmpty,
  type Loose,
  operate,
  Phone,
  resetWorld,
  rows,
  runAlarm,
  setClock,
  setVars,
  userOf,
} from "./support";

const DAY = 24 * 60 * 60_000;
const backupsOf = async (user_id: string) => (await backups.list(user_id)).length;
/** The tables of the directory that still say something about a user. */
const rowsAbout = async (user_id: string) => {
  const tables = ["user", "store", "device", "notice", "user_deletion"];
  const found = await Promise.all(
    tables.map((table) =>
      rows(
        "directory",
        `SELECT * FROM ${table} WHERE ${table === "user" ? "id" : "user_id"} = ?`,
        user_id,
      ),
    ),
  );
  return tables.filter((_, i) => found[i]?.length);
};

afterEach(resetWorld);

it("deletes one user's stores, devices and backups, and nobody else's", async () => {
  const [phone, other] = [await Phone.register(), await Phone.register()];
  await phone.fill();
  await other.fill();
  const { user_id } = await userOf(phone);
  const others = await userOf(other);
  const second = await Phone.register({ user_id });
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
  const guest = await Phone.register({ user_id: copyUser });

  const { status, body } = await phone.call("DELETE /v1/account");
  expect(status).toBe(200);
  expect(body).toEqual({ records_deleted: true, backups_deleted: true, backups_delete_at: null });

  for (const store_id of [phone.store_id, restored, copy]) {
    expect(await isEmpty(store_id)).toBe(true);
  }
  expect(await backupsOf(user_id)).toBe(0);
  for (const id of [user_id, copyUser]) expect(await rowsAbout(id)).toEqual([]);
  for (const { token } of [phone, second, guest]) {
    expect((await call("GET /v1/export", { token })).status).toBe(401);
  }
  const late = { client_id: newClientId(), name: "Phone", user_id };
  expect((await asOperator("POST /v1/ops/devices", late)).status).toBe(404);

  expect(await other.export()).toBe(exportFile);
  expect(await backupsOf(others.user_id)).toBe(1);
});

it("leaves nothing behind when a sync or a backup is under way", async () => {
  const phone = await Phone.register();
  await phone.fill();
  const { user_id } = await userOf(phone);
  // R2 is slow, so the backup would land after the delete if that didn't wait for it.
  const slow = await hold(`put ${user_id}`);
  const backingUp = operate("POST /v1/ops/backups");
  await slow.reached();
  const wiping = await hold(`store ${phone.store_id}`);
  const deleting = phone.call("DELETE /v1/account");
  await wiping.reached();
  await wiping.release();
  await setTimeout(200);
  expect(await isEmpty(phone.store_id)).toBe(false);
  await slow.release();
  const deleted = await deleting;
  await backingUp;
  expect(deleted.body.backups_deleted).toBe(true);
  expect(await backupsOf(user_id)).toBe(0);

  // A sync and a backup whose device or turn was still good when it was checked, but that reach the
  // store after the delete.
  const late = await Phone.register();
  await late.fill();
  const { user_id: lateUser } = await userOf(late);
  const atTheStore = await hold(`store ${late.store_id}`);
  const syncing = late.sync();
  await atTheStore.reached();
  const alsoAtTheStore = await hold(`store ${late.store_id}`);
  const saving = operate("POST /v1/ops/backups");
  await alsoAtTheStore.reached();
  expect((await late.call("DELETE /v1/account")).body.records_deleted).toBe(true);
  await atTheStore.release();
  await alsoAtTheStore.release();
  expect((await syncing).status).toBe(401);
  expect((await saving).backups.map((b: Loose) => b.user_id)).not.toContain(lateUser);
  expect(await backupsOf(lateUser)).toBe(0);
  for (const { store_id } of [phone, late]) expect(await isEmpty(store_id)).toBe(true);
});

it("tries again every hour if something could not be deleted", async () => {
  const phone = await Phone.register();
  await phone.fill();
  const { user_id } = await userOf(phone);
  await operate("POST /v1/ops/backups");
  await fail("delete");
  const { body } = await phone.call("DELETE /v1/account");
  expect(body).toMatchObject({ records_deleted: true, backups_deleted: false });
  expect(await backupsOf(user_id)).toBe(1);
  expect((await phone.sync()).status).toBe(401);

  expect(await runAlarm()).toBe(true);
  expect(await backupsOf(user_id)).toBe(0);
  expect(await rowsAbout(user_id)).toEqual([]);
});

it("can keep the backups for some days, to undo a delete", async () => {
  await setVars({ BACKUP_DAYS_AFTER_DELETE: 7 });
  const [undone, gone] = [await Phone.register(), await Phone.register()];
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
  expect(await (await Phone.register({ user_id })).export()).toBe(exportFile);

  // The operator restored the other one's data too, but only to look. It goes with the backups.
  const goneBackup = backups.find((b: Loose) => b.user_id === goneUser).backup;
  const [spare, copy] = [crypto.randomUUID(), crypto.randomUUID()];
  await operate("POST /v1/ops/restores", { backup: goneBackup, store_id: spare });
  const body = { backup: goneBackup, store_id: copy, as_copy: true };
  const { user_id: copyUser } = await operate("POST /v1/ops/restores", body);
  const guest = await Phone.register({ user_id: copyUser });
  expect(await guest.export()).toBe(exportFile);

  const start = Date.now();
  await setClock(start + 6 * DAY);
  await runAlarm();
  expect(await backupsOf(goneUser)).toBe(1);
  await setClock(start + 8 * DAY);
  await runAlarm();
  expect(await backupsOf(goneUser)).toBe(0);
  for (const store_id of [spare, copy]) expect(await isEmpty(store_id)).toBe(true);
  expect(await rowsAbout(goneUser)).toEqual([]);
  expect((await guest.sync()).status).toBe(401);
  expect(await backupsOf(user_id)).toBeGreaterThan(0);
});

it("deletes the copies of a user whose last day ends while the hourly job runs", async () => {
  await setVars({ BACKUP_DAYS_AFTER_DELETE: 7 });
  const [phone, other] = [await Phone.register(), await Phone.register()];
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
  const guest = await Phone.register({ user_id: copyUser });

  // Someone else's old store is due just before, and takes a while.
  const end = Date.parse(backups_delete_at);
  const due = new Date(end - 1000).toISOString();
  await rows("directory", "UPDATE store SET delete_at = ? WHERE id = ?", due, slow);
  const wiping = await hold(`store ${slow}`);
  await setClock(end - 500);
  const hourly = runAlarm();
  await wiping.reached();
  await setClock(end + 500);
  await wiping.release();
  await hourly;
  await setClock(end + 60 * 60_000);
  await runAlarm();
  expect(await backupsOf(user_id)).toBe(0);
  expect((await guest.sync()).status).toBe(401);
  expect(await isEmpty(copy)).toBe(true);
  expect(await rowsAbout(user_id)).toEqual([]);
});

it("never says that backups of a copy stay, also if two phones delete it at once", async () => {
  await setVars({ BACKUP_DAYS_AFTER_DELETE: 7 });
  const phone = await Phone.register();
  await phone.fill();
  const { backups } = await operate("POST /v1/ops/backups");
  const { backup } = backups.find((b: Loose) => b.store_id === phone.store_id);
  const store_id = crypto.randomUUID();
  const body = { backup, store_id, as_copy: true };
  const { user_id } = await operate("POST /v1/ops/restores", body);
  const gone = { records_deleted: true, backups_deleted: true, backups_delete_at: null };
  // Three that are still registered when that is checked. The third comes in after the delete.
  const guests = [];
  for (let i = 0; i < 3; i++) guests.push(await Phone.register({ user_id }));
  const asked = [];
  for (const guest of guests) {
    const checked = await hold("directory", { skip: 1 });
    asked.push({ checked, answer: guest.call("DELETE /v1/account") });
    await checked.reached();
  }
  const [first, second, third] = asked as Loose[];
  const wipes = [await hold(`store ${store_id}`), await hold(`store ${store_id}`)];
  await first.checked.release();
  await second.checked.release();
  for (const wipe of wipes) await wipe.reached();
  for (const wipe of wipes) await wipe.release();
  for (const { answer } of [first, second]) expect((await answer).body).toEqual(gone);
  await third.checked.release();
  expect((await third.answer).body).toEqual(gone);
  expect(await rowsAbout(user_id)).toEqual([]);
  expect(await phone.export()).toBe(exportFile);
});

it("leaves nothing of a restore that starts while the account is deleted", async () => {
  const phone = await Phone.register();
  await phone.fill();
  const { backups } = await operate("POST /v1/ops/backups");
  const { backup, user_id } = backups.find((b: Loose) => b.store_id === phone.store_id);
  const wiping = await hold(`store ${phone.store_id}`);
  const deleting = phone.call("DELETE /v1/account");
  await wiping.reached();
  for (const as_copy of [false, true]) {
    const store_id = crypto.randomUUID();
    const body = { backup, store_id, as_copy };
    const { status } = await asOperator("POST /v1/ops/restores", body);
    expect(status).toBe(404);
    expect(await isEmpty(store_id)).toBe(true);
  }
  await wiping.release();
  expect((await deleting).body.records_deleted).toBe(true);
  expect(JSON.stringify((await operate("GET /v1/ops/status")).users)).not.toContain(user_id);
});

it("never deletes a store that was put back in use a moment ago", async () => {
  const phone = await Phone.register();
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
  const later = Date.now() + 31 * DAY;
  await setClock(later);
  const due = "SELECT id FROM store WHERE delete_at <= ?";
  const [first, second] = (await rows("directory", due, new Date(later).toISOString())).map(
    ({ id }) => id,
  );
  const wiping = await hold(`store ${first}`);
  const hourly = runAlarm();
  await wiping.reached();
  await switchTo(second as string, stores[2] as string);
  await wiping.release();
  await hourly;
  expect(await isEmpty(first as string)).toBe(true);
  expect(await phone.export()).toBe(exportFile);
});
