import { evictAllDurableObjects, runDurableObjectAlarm, runInDurableObject } from "cloudflare:test";
import { env } from "cloudflare:workers";
import { afterEach, expect, it, vi } from "vitest";
import { UserStore } from "../src/store";
import { OPERATOR_KEY } from "./invented";
import {
  call,
  directory,
  exportFile,
  invented,
  inventedOne,
  isEmpty,
  type Loose,
  operate,
  Phone,
  userOf,
} from "./support";

const DAY = 24 * 60 * 60_000;
const backUp = async (phone: Phone) => {
  const { backups, failed } = await operate("POST /v1/ops/backups");
  expect(failed).toBe(0);
  return backups.find((b: Loose) => b.store_id === phone.store_id);
};
const restore = (backup: string, store_id: string, as_copy = false) =>
  call("POST /v1/ops/restores", { key: OPERATOR_KEY, body: { backup, store_id, as_copy } });
const isFilled = (store_id: string) =>
  runInDurableObject(env.STORES.getByName(store_id), (_, { storage }) => {
    return storage.kv.get("state") === "ready";
  });
const listed = async (prefix: string) =>
  (await env.BACKUPS.list({ prefix })).objects.map(({ key }) => key);

afterEach(() => {
  vi.useRealTimers();
  vi.restoreAllMocks();
});

it("gives the same file from export, backup and restore", async () => {
  const phone = await Phone.pair();
  await phone.fill();
  const { backup, user_id, records, bytes, sha256 } = await backUp(phone);
  expect(records).toBe(invented().length);
  expect(await (await env.BACKUPS.get(backup))?.text()).toBe(exportFile);

  // The store is lost, with everything in it.
  await runInDurableObject(env.STORES.getByName(phone.store_id), (_, state) =>
    state.storage.deleteAll(),
  );
  expect((await phone.call("GET /v1/export")).status).toBe(401);

  const store_id = crypto.randomUUID();
  const restored = await restore(backup, store_id);
  expect(restored.body).toEqual({ user_id, store_id, records, bytes, sha256 });
  // Nothing changes for the user before the switch.
  expect((await userOf(phone)).store_id).toBe(phone.store_id);
  await operate(`PUT /v1/ops/users/${user_id}/store`, { store_id, replaces: phone.store_id });
  await evictAllDurableObjects();
  expect(await phone.export()).toBe(exportFile);

  // The phone's cursor is from the lost store, so it starts over.
  const { status, body } = await phone.sync();
  expect([status, body]).toEqual([409, { error: "store_changed", store_id }]);
  phone.cursor = 0;
  phone.store_id = store_id;
  expect((await phone.sync()).body.changes).toHaveLength(records);
});

it("refuses to restore into a store that has data", async () => {
  const [phone, other] = [await Phone.pair(), await Phone.pair()];
  await phone.fill();
  await other.fill(invented().slice(0, 3));
  const before = await other.export();
  const { backup } = await backUp(phone);

  // Its own current store, another user's, and one the directory doesn't know but that has data.
  for (const { store_id } of [phone, other]) {
    const { status, body } = await restore(backup, store_id);
    expect([status, body]).toEqual([409, { error: "store_not_empty" }]);
  }
  const lost = env.STORES.getByName(crypto.randomUUID());
  await lost.open();
  expect(await lost.fill(backup)).toEqual({ error: "store_not_empty" });

  expect(await phone.export()).toBe(exportFile);
  expect(await other.export()).toBe(before);

  // Two at once.
  const store_id = crypto.randomUUID();
  const both = await Promise.all([restore(backup, store_id), restore(backup, store_id)]);
  expect(both.map(({ status }) => status).sort()).toEqual([200, 409]);
});

it("tells a restore that failed on the way from a bad backup, and leaves nothing of it", async () => {
  const phone = await Phone.pair();
  await phone.fill();
  const { backup, records } = await backUp(phone);
  const store_id = crypto.randomUUID();
  vi.spyOn(env.BACKUPS, "get").mockRejectedValueOnce(new Error("down"));
  const { status, body } = await restore(backup, store_id);
  expect([status, body]).toEqual([503, { error: "restore_failed" }]);
  expect(await isEmpty(store_id)).toBe(true);
  expect((await restore(backup, store_id)).body.records).toBe(records);
});

it("cleans up a restore that was cut off halfway", async () => {
  const phone = await Phone.pair();
  await phone.fill();
  const { backup } = await backUp(phone);
  // The directory restarts, so nobody is left to finish it.
  const get = env.BACKUPS.get.bind(env.BACKUPS) as (key: string) => Promise<Loose>;
  vi.spyOn(env.BACKUPS, "get").mockImplementationOnce((async (key: string) => {
    await scheduler.wait(800);
    return await get(key);
  }) as Loose);
  const cutOff = crypto.randomUUID();
  const failed = restore(backup, cutOff);
  await scheduler.wait(300);
  await runInDurableObject(directory(), (_, state) => state.abort("restart")).catch(() => {});
  expect((await failed).status).toBe(500);
  await vi.waitFor(async () => expect(await isFilled(cutOff)).toBe(true), { timeout: 30_000 });
  vi.useFakeTimers({ toFake: ["Date"], now: Date.now() + 61 * 60_000 });
  await runDurableObjectAlarm(directory());
  expect(await isEmpty(cutOff)).toBe(true);
  expect((await userOf(phone)).stores.map((s: Loose) => s.id)).not.toContain(cutOff);
});

it("leaves nothing of a restore whose store is deleted before its records arrive", async () => {
  const { fill } = UserStore.prototype;
  for (const how of ["account", "copy", "store", "restart"]) {
    const phone = await Phone.pair();
    await phone.fill();
    const { backup } = await backUp(phone);
    vi.spyOn(UserStore.prototype, "fill").mockImplementationOnce(async function (this: Loose, key) {
      await scheduler.wait(800);
      return fill.call(this, key);
    });
    const store_id = crypto.randomUUID();
    const restoring = restore(backup, store_id, how === "copy");
    await scheduler.wait(300);
    if (how === "store") await operate(`DELETE /v1/ops/stores/${store_id}`);
    else await phone.call("DELETE /v1/account");
    if (how === "restart") {
      // Nobody waits for the records any more, but they still arrive.
      await runInDurableObject(directory(), (_, state) => state.abort("restart")).catch(() => {});
      expect((await restoring).status).toBe(500);
      await vi.waitFor(async () => expect(await isFilled(store_id)).toBe(true), 30_000);
      vi.useFakeTimers({ toFake: ["Date"], now: Date.now() + 61 * 60_000 });
      await runDurableObjectAlarm(directory());
    } else {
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
  const phone = await Phone.pair();
  await phone.fill();
  const { backup } = await backUp(phone);
  const { fill } = UserStore.prototype;
  vi.spyOn(UserStore.prototype, "fill").mockImplementationOnce(async function (this: Loose, key) {
    await scheduler.wait(800);
    return fill.call(this, key);
  });
  const store_id = crypto.randomUUID();
  const restoring = restore(backup, store_id);
  await scheduler.wait(300);
  vi.useFakeTimers({ toFake: ["Date"], now: Date.now() + 61 * 60_000 });
  await runDurableObjectAlarm(directory());
  expect((await restoring).status).toBe(404);
  expect(await isEmpty(store_id)).toBe(true);
  expect((await userOf(phone)).stores).toHaveLength(1);
});

it("refuses a damaged backup, and leaves nothing of it", async () => {
  const phone = await Phone.pair();
  await phone.fill();
  const { backup, user_id } = await backUp(phone);
  const facts = (await env.BACKUPS.head(backup))?.customMetadata ?? {};
  const damaged = {
    "a changed number": exportFile.replace('"value":12.5', '"value":13.5'),
    "a record less": exportFile.replace(/\n.*,\n/, "\n"),
    "cut off": exportFile.slice(0, 5000),
    "not an export": "{}",
  };
  for (const [what, text] of Object.entries(damaged)) {
    expect(text, what).not.toBe(exportFile);
    const key = `${user_id}/20260101T000000000Z.json`;
    await env.BACKUPS.put(key, text, { customMetadata: facts });
    const store_id = crypto.randomUUID();
    const { status, body } = await restore(key, store_id);
    expect([status, body], what).toEqual([422, { error: "bad_backup" }]);
    expect(await isEmpty(store_id), what).toBe(true);
  }
  expect((await userOf(phone)).stores).toHaveLength(1);
  const missing = await restore(`${user_id}/20260102T000000000Z.json`, crypto.randomUUID());
  expect(missing.status).toBe(404);
});

it("switches only from the store that the operator named, and can switch back", async () => {
  const [phone, other] = [await Phone.pair(), await Phone.pair()];
  await phone.fill();
  const { backup, user_id } = await backUp(phone);
  const store_id = crypto.randomUUID();
  await restore(backup, store_id);
  const put = (body: object) =>
    call(`PUT /v1/ops/users/${user_id}/store`, { key: OPERATOR_KEY, body });

  const wrong = await put({ store_id, replaces: other.store_id });
  expect([wrong.status, wrong.body]).toEqual([
    409,
    { error: "not_the_current_store", store_id: phone.store_id },
  ]);
  expect((await put({ store_id: other.store_id, replaces: phone.store_id })).status).toBe(404);
  expect((await put({ store_id, replaces: phone.store_id })).status).toBe(200);

  const drop = (id: string) => call(`DELETE /v1/ops/stores/${id}`, { key: OPERATOR_KEY });
  expect((await drop(store_id)).body).toEqual({ error: "is_the_current_store" });
  expect((await put({ store_id: phone.store_id, replaces: store_id })).status).toBe(200);
  expect(await phone.export()).toBe(exportFile);
  expect((await drop(store_id)).body).toEqual({ deleted: true });
  expect((await userOf(phone)).stores).toMatchObject([{ id: phone.store_id, delete_at: null }]);
  // The backups are the user's and not the store's.
  expect(await listed(user_id)).toEqual([backup]);
});

it("lets a phone look at a copy, from where nothing leads to the real user", async () => {
  const phone = await Phone.pair();
  await phone.fill();
  const { backup, user_id } = await backUp(phone);
  const copyOf = async () => {
    const store_id = crypto.randomUUID();
    const { body } = await restore(backup, store_id, true);
    expect(body.user_id).not.toBe(user_id);
    const guest = await Phone.pair({ user_id: body.user_id });
    return { store_id, user_id: body.user_id, guest };
  };
  // A misspelled field must not turn it into a restore for the real user.
  const body = { backup, store_id: crypto.randomUUID(), as_a_copy: true };
  const misspelled = await call("POST /v1/ops/restores", { key: OPERATOR_KEY, body });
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
    const answer = await call(`PUT /v1/ops/users/${user}/store`, { key: OPERATOR_KEY, body });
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
  vi.useFakeTimers({ toFake: ["Date"], now: Date.now() + 31 * DAY });
  await runDurableObjectAlarm(directory());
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
  const phone = await Phone.pair();
  await phone.fill();
  await backUp(phone);
  const { last_backup_at } = (await call("GET /v1/health")).body;
  await runInDurableObject(env.STORES.getByName(phone.store_id), (_, { storage }) =>
    storage.deleteAll(),
  );
  vi.useFakeTimers({ toFake: ["Date"], now: Date.now() + 2 * DAY });
  await runDurableObjectAlarm(directory());
  vi.setSystemTime(Date.now() + 1000);
  expect((await operate("POST /v1/ops/backups")).failed).toBe(1);
  expect((await call("GET /v1/health")).body.last_backup_at).toBe(last_backup_at);
  await phone.call("DELETE /v1/account");
});

it("ends a backup or a download that can't go on, so nothing waits for it", async () => {
  const phone = await Phone.pair();
  const answer = inventedOne("answer");
  const body = { ...answer.body, value: "x".repeat(200_000) };
  await phone.fill(
    Array.from({ length: 15 }, () => ({ ...answer, id: crypto.randomUUID(), body })),
  );
  const { user_id } = await userOf(phone);
  const store = env.STORES.getByName(phone.store_id);
  await runInDurableObject(store, async (instance, { storage }) => {
    const download = instance.export();
    const saving = instance.backUp(`${user_id}/20260101T000000000Z.json`, phone.store_id);
    // Stands for any error while the records are read.
    storage.sql.exec("ALTER TABLE record RENAME TO broken");
    await expect(saving).rejects.toThrow();
    await expect(download?.text()).rejects.toThrow();
    storage.sql.exec("ALTER TABLE broken RENAME TO record");
  });
  expect((await phone.call("DELETE /v1/account")).body.records_deleted).toBe(true);
}, 20_000);

it("backs up each night by itself, and removes copies after 30 days", async () => {
  const phone = await Phone.pair();
  await phone.fill();
  const { backup, user_id } = await backUp(phone);
  const files = async () => (await listed(user_id)).length;
  // 1 PM UTC, so the next backup hour is 19 hours away.
  const start = Math.floor(Date.now() / DAY) * DAY + DAY + 13 * 60 * 60_000;
  vi.useFakeTimers({ toFake: ["Date"], now: start });
  const alarm = () => runDurableObjectAlarm(directory());

  expect(await alarm()).toBe(true);
  expect(await files()).toBe(2);
  expect(await alarm()).toBe(true);
  expect(await files()).toBe(2);
  vi.setSystemTime(start + DAY);
  await alarm();
  expect(await files()).toBe(3);
  const last = (await call("GET /v1/health")).body.last_backup_at;
  expect(Date.parse(last)).toBe(start + DAY);
  expect((await phone.sync()).body.last_backup_at).toBe(last);

  // R2 is down for a month. The old copies stay until there is a new one.
  const down = vi.spyOn(env.BACKUPS, "put").mockRejectedValue(new Error("down"));
  vi.setSystemTime(start + 40 * DAY);
  await alarm();
  expect(down).toHaveBeenCalled();
  expect(await files()).toBe(3);
  down.mockRestore();
  await alarm();
  expect(await listed(user_id)).not.toContain(backup);
  expect(await files()).toBe(1);
});

it("says when a backup has fewer records than the one before", async () => {
  const phone = await Phone.pair();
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
  const phone = await Phone.pair();
  await phone.fill();
  const { backup, user_id } = await backUp(phone);
  const store = env.STORES.getByName(phone.store_id);
  await runInDurableObject(store, async (instance) => {
    await expect(instance.backUp(backup, phone.store_id)).rejects.toThrow();
  });
  expect(await (await env.BACKUPS.get(backup))?.text()).toBe(exportFile);

  // Enough records for several parts, and one that changes before the last part is read.
  const [answer] = invented();
  const big = (n: number) => ({
    ...answer,
    id: `00000000-0000-4000-8000-${String(n).padStart(12, "0")}`,
    body: { ...answer?.body, value: "x".repeat(200_000) },
  });
  await phone.sync(Array.from({ length: 12 }, (_, n) => ({ base_version: 0, record: big(n) })));
  const key = `${user_id}/20260101T000000000Z.json`;
  await runInDurableObject(store, async (instance) => {
    const saving = instance.backUp(key, phone.store_id);
    const failed = expect(saving).rejects.toThrow();
    const changes = [{ base_version: 0, record: { ...big(999), body: answer?.body } }];
    const { store_id } = phone;
    const extras = { store_id, last_backup_at: null, notices: [] };
    instance.sync(JSON.stringify({ store_id, cursor: 0, changes }), extras);
    await failed;
  });
  expect(await env.BACKUPS.head(key)).toBeNull();

  // The same for a download, which has no R2 to check it. Here the size stays the same. An answer is
  // only added, so it takes an earlier one to replace it.
  await runInDurableObject(store, async (instance, { storage }) => {
    const download = instance.export();
    const { store_id } = phone;
    const last = { ...big(11), edited_at: "2020-01-01T00:00:00.000Z" };
    const record = { ...last, body: { ...last.body, value: "y".repeat(200_000) } };
    const { version } = storage.sql
      .exec<{ version: number }>("SELECT version FROM record WHERE id = ?", record.id)
      .one();
    const body = JSON.stringify({
      store_id,
      cursor: 0,
      changes: [{ base_version: version, record }],
    });
    const extras = { store_id, last_backup_at: null, notices: [] };
    expect(instance.sync(body, extras)).toMatchObject({ counts: { saved: 1 } });
    await expect(download?.text()).rejects.toThrow();
  });
});
