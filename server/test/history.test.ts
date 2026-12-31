import { afterEach, expect, it } from "vitest";
import {
  askStore,
  everythingIn,
  type Item,
  inventedOne,
  isEmpty,
  Phone,
  resetWorld,
  rows,
  runAlarm,
  setClock,
  userOf,
} from "./support";

const DAY = 24 * 60 * 60_000;
const change = (record: unknown, base_version = 0) => ({ base_version, record });
const save = async (phone: Phone, record: unknown, base_version = 0): Promise<number> => {
  const [result] = (await phone.sync([change(record, base_version)])).body.results;
  expect(result.status).toBe("saved");
  return result.version;
};
const changed = async (phone: Phone, since: number, below: number | null = null) =>
  (await askStore(phone.store_id, { changed: { since, below } })).body;
const putBack = (phone: Phone, version: number, instead_of: number) =>
  askStore(phone.store_id, { putBack: { version, instead_of } });
const deleted = ({ body: _, ...record }: Item, edited_at: string) => ({
  ...record,
  edited_at,
  deleted: true,
});

afterEach(resetWorld);

it("keeps what was replaced or deleted for 90 days, and shows it to nobody", async () => {
  const phone = await Phone.register();
  const start = Date.parse("2026-05-01T18:00:00.000Z");
  await setClock(start);
  const marker = "INVENTED-MARKER";
  const gym = inventedOne("gym");
  const marked = { ...gym, body: { ...gym.body, name: marker } };
  const first = await save(phone, marked);
  const gone = deleted(marked, "2026-05-01T17:00:00.000Z");
  const second = await save(phone, gone, first);

  const kept = () => rows({ store: phone.store_id }, "SELECT version FROM kept");
  expect(await kept()).toEqual([{ version: first }]);
  expect(await phone.export()).not.toContain(marker);
  phone.cursor = 0;
  expect((await phone.sync()).body.changes).toEqual([{ version: second, record: gone }]);
  const inStore = await everythingIn(phone.store_id);
  for (const text of [marker, gym.id, "gym"]) expect(inStore.includes(text), text).toBe(false);

  await setClock(start + 89 * DAY);
  expect(await runAlarm(phone.store_id)).toBe(true);
  expect(await kept()).toHaveLength(1);
  // It can still come back.
  const back = await putBack(phone, first, second);
  expect(back).toEqual({ status: 200, body: { version: second + 1, changed: true } });
  expect(await phone.export()).toContain(marker);

  // Out of reach on the day itself, and gone after the daily job.
  await setClock(start + 91 * DAY);
  expect((await putBack(phone, first, second + 1)).status).toBe(404);
  expect(await runAlarm(phone.store_id)).toBe(true);
  expect(await kept()).toEqual([{ version: second }]);

  expect((await phone.call("DELETE /v1/account")).body.records_deleted).toBe(true);
  expect(await isEmpty(phone.store_id)).toBe(true);
});

it("keeps no older version of a reading from Apple Health", async () => {
  const phone = await Phone.register();
  const reading = inventedOne("health_day");
  const since = Date.now() - 1000;
  const first = await save(phone, reading);
  const later = (day: number) => `2026-05-0${day}T00:00:00.000Z`;
  const changedOne = { ...reading, edited_at: later(1), body: { ...reading.body, value: 98.5 } };
  const second = await save(phone, changedOne, first);
  const gone = deleted(reading, later(2));
  const third = await save(phone, gone, second);

  expect(await rows({ store: phone.store_id }, "SELECT version FROM kept")).toEqual([]);
  expect((await putBack(phone, second, third)).status).toBe(404);
  expect((await changed(phone, since)).changes).toEqual([]);
  // What says that it was deleted stays, so an older copy can't bring it back.
  const { results } = (await phone.sync([change(changedOne)])).body;
  expect(results).toEqual([{ status: "stale", version: third, record: gone }]);
  expect(JSON.parse(await phone.export()).records).toEqual([gone]);
});

it("lists what changed, and puts a version back as an edit that every phone takes", async () => {
  const phone = await Phone.register();
  const other = await Phone.register({ user_id: (await userOf(phone)).user_id });
  const day = inventedOne("availability");
  const feel = { ...inventedOne("day_feel"), edited_at: "2026-04-01T00:00:00.000Z" };
  const pick = inventedOne("pick_start");
  await setClock(Date.parse("2026-05-01T18:00:00.000Z"));
  const versions = [await save(phone, day), await save(phone, feel), await save(phone, pick)];
  const [dayBefore = 0, feelBefore = 0, pickBefore = 0] = versions;

  // Another device changes all three. Its clock is far ahead.
  const since = Date.parse("2026-05-02T00:00:00.000Z");
  await setClock(since + 1000);
  const ahead = "2027-01-01T00:00:00.000Z";
  const device_id = crypto.randomUUID();
  const sign = { at: "2026-05-02T00:00:00.000Z", device_id };
  const wrong = [
    deleted({ ...day, device_id }, ahead),
    {
      ...feel,
      edited_at: ahead,
      device_id,
      body: {
        ...feel.body,
        feel: { value: "fine", at: ahead, device_id },
        emergency: { ...(feel.body?.emergency as object), fainted: [sign] },
      },
    },
    { ...pick, edited_at: "2026-01-01T00:00:00.000Z", device_id },
  ];
  const { results } = (await other.sync(wrong.map((r, i) => change(r, versions[i])))).body;
  const [dayNow, feelNow, pickNow] = results.map((r: { version: number }) => r.version);
  expect([dayNow, feelNow, pickNow]).toEqual([4, 5, 6]);
  await phone.sync();

  const at = new Date(since + 1000).toISOString();
  const { changes, more } = await changed(phone, since);
  expect(more).toBe(false);
  expect(changes).toEqual([
    { version: pickNow, kind: pick.kind, id: pick.id, at, deleted: false, before: pickBefore },
    { version: feelNow, kind: feel.kind, id: feel.id, at, deleted: false, before: feelBefore },
    { version: dayNow, kind: day.kind, id: day.id, at, deleted: true, before: dayBefore },
  ]);
  expect((await changed(phone, since, feelNow)).changes).toHaveLength(1);
  const early = { changed: { since: since - 91 * DAY, below: null } };
  expect((await askStore(phone.store_id, early)).status).toBe(422);

  expect((await putBack(phone, dayBefore, dayBefore)).status).toBe(409);
  expect((await putBack(phone, dayBefore, dayNow)).body).toEqual({ version: 7, changed: true });
  expect((await putBack(phone, feelBefore, feelNow)).body).toEqual({ version: 8, changed: true });
  // The deletion that this replaced can't come back: that could take a limit away.
  const refused = { status: 422, body: { error: "fewer_limits" } };
  expect(await putBack(phone, dayNow, 7)).toEqual(refused);
  // This says the same as before, so there is nothing to put back.
  expect((await putBack(phone, pickBefore, pickNow)).body).toEqual({
    version: pickNow,
    changed: false,
  });

  // Later than the edit it replaces, also when that one came from a clock that is ahead.
  const edited_at = "2027-01-01T00:00:00.001Z";
  const { body } = await phone.sync();
  expect(body.changes.map((c: { version: number }) => c.version)).toEqual([7, 8]);
  const [dayBack, feelBack] = body.changes.map((c: { record: Item }) => c.record);
  expect(dayBack).toEqual({ ...day, edited_at });
  const was = feel.body?.feel as object;
  expect(feelBack.body.feel).toEqual({ ...was, at: edited_at, device_id: feel.device_id });
  // No edit takes a sign away, and this one doesn't either.
  expect(feelBack.body.emergency.fainted).toEqual([sign]);
});
