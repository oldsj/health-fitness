import { evictAllDurableObjects, runDurableObjectAlarm, runInDurableObject } from "cloudflare:test";
import { env } from "cloudflare:workers";
import { afterEach, expect, it, vi } from "vitest";
import { OPERATOR_KEY } from "./invented";
import {
  call,
  directory,
  exportFile,
  invented,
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
const restore = (backup: string, store_id: string) =>
  call("POST /v1/ops/restores", { key: OPERATOR_KEY, body: { backup, store_id } });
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
    await runInDurableObject(env.STORES.getByName(store_id), async (_, state) => {
      expect([...(await state.storage.list())], what).toEqual([]);
      expect(state.storage.sql.exec("SELECT * FROM sqlite_schema").toArray(), what).toEqual([]);
    });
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

it("lets a phone look at a restored store, and do nothing to the account", async () => {
  const phone = await Phone.pair();
  await phone.fill();
  const { backup, user_id } = await backUp(phone);
  const store_id = crypto.randomUUID();
  await restore(backup, store_id);

  const guest = await Phone.pair({ store_id });
  expect(guest.store_id).toBe(store_id);
  expect(await guest.export()).toBe(exportFile);
  for (const route of [
    "GET /v1/devices",
    `DELETE /v1/devices/${phone.device_id}`,
    "DELETE /v1/account",
  ]) {
    expect((await guest.call(route)).status, route).toBe(403);
  }
  await operate(`DELETE /v1/ops/stores/${store_id}`);
  expect((await guest.sync()).status).toBe(401);
  expect(await phone.export()).toBe(exportFile);
  expect((await userOf(phone)).user_id).toBe(user_id);
});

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
