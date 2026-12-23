import { expect, it } from "vitest";
import { MAX_SYNC_BYTES } from "../src/http";
import { kinds, MAX_RECORD_BYTES } from "../src/records";
import {
  exportFile,
  type Item,
  invented,
  inventedOne,
  type Loose,
  newChanges,
  Phone,
} from "./support";

const change = (record: unknown, base_version = 0) => ({ base_version, record });
const later = (record: Item, seconds = 1): string =>
  new Date(Date.parse(record.edited_at) + seconds * 1000).toISOString();

it("has every schema in schemas/kinds", () => {
  const files = Object.keys(import.meta.glob("../../schemas/kinds/*.json"));
  const here = Object.entries(kinds).flatMap(([kind, { schemas }]) =>
    Object.keys(schemas).map((number) => `../../schemas/kinds/${kind}.${number}.json`),
  );
  expect(here.sort()).toEqual(files.sort());
});

it("gives back the same file that the app wrote, and the same records to a second phone", async () => {
  const phone = await Phone.pair();
  await phone.fill();
  expect(await phone.export()).toBe(exportFile);

  const { headers } = await phone.call("GET /v1/export");
  expect(headers.get("cache-control")).toBe("no-store");

  phone.cursor = 0;
  const { body } = await phone.sync();
  expect(body.more).toBe(false);
  expect(body.changes.map((c: Loose) => c.record)).toEqual(invented());
});

it("counts the same change once, also when the answer to it was lost", async () => {
  const phone = await Phone.pair();
  const changes = newChanges(invented());
  const first = await phone.sync(changes);
  phone.cursor = 0;
  const again = await phone.sync(changes);
  expect(again.body.results).toEqual(first.body.results);
  expect(again.body.cursor).toBe(first.body.cursor);
  expect(await phone.export()).toBe(exportFile);

  // Twice in one request.
  const twice = await phone.sync([...changes, ...changes]);
  expect(twice.body.cursor).toBe(first.body.cursor);
});

it("returns its copy of a stale change, and applies nothing", async () => {
  const phone = await Phone.pair();
  const old = inventedOne("pain_check");
  const saved = (await phone.sync([change(old)])).body.results[0];
  const newer = { ...old, edited_at: later(old), body: { ...old.body, signs: {} } };
  const { version } = (await phone.sync([change(newer, saved.version)])).body.results[0];
  expect(version).toBeGreaterThan(saved.version);

  // Another phone that saw only the first version, and one that never saw any.
  const theirs = { ...newer, edited_at: later(old, 60), body: { ...old.body, moment: "morning" } };
  for (const base of [saved.version, 0]) {
    const { body } = await phone.sync([change(theirs, base)]);
    expect(body.results).toEqual([{ status: "stale", version, record: newer }]);
  }
  expect(JSON.parse(await phone.export()).records).toEqual([newer]);
});

it("never puts an older edit in the place of a newer one", async () => {
  const phone = await Phone.pair();
  const record = inventedOne("day_feel");
  const { version } = (await phone.sync([change(record)])).body.results[0];
  const older = {
    ...record,
    edited_at: later(record, -1),
    body: { ...record.body, emergency: {} },
  };
  const { body } = await phone.sync([change(older, version)]);
  expect(body.results).toEqual([{ status: "stale", version, record }]);
});

it("keeps the first of a kind that is only added, like the app does", async () => {
  const phone = await Phone.pair();
  const visit = inventedOne("visit");
  const { version } = (await phone.sync([change(visit)])).body.results[0];
  const edited = { ...visit, edited_at: later(visit), body: { ...visit.body, result: "ok" } };
  const { body } = await phone.sync([change(edited, version)]);
  expect(body.results).toEqual([{ status: "stale", version, record: visit }]);

  // The other device made it first. Refusing that would leave the phone and the server apart.
  const first = { ...visit, edited_at: later(visit, -1) };
  expect((await phone.sync([change(first, version)])).body.results[0].status).toBe("saved");
});

it("deletes only what the app can delete, and an old copy doesn't bring it back", async () => {
  const phone = await Phone.pair();
  const record = inventedOne("availability");
  const { version } = (await phone.sync([change(record)])).body.results[0];
  const { body: _, ...meta } = record;
  const gone = { ...meta, edited_at: later(record), deleted: true };
  const deleted = (await phone.sync([change(gone, version)])).body.results[0];
  expect(deleted.status).toBe("saved");
  expect((await phone.sync([change(record)])).body.results[0]).toEqual({
    status: "stale",
    version: deleted.version,
    record: gone,
  });

  for (const kind of ["pain_check", "pain_issue", "day_feel", "visit", "pick"]) {
    const { body: _, ...meta } = inventedOne(kind);
    const { results } = (await phone.sync([change({ ...meta, deleted: true })])).body;
    expect(results, kind).toEqual([{ status: "refused", reason: "invalid", at: "#/deleted" }]);
  }
});

it("refuses a record that breaks its schema, and takes the others", async () => {
  const phone = await Phone.pair();
  const good = inventedOne("answer");
  const check = inventedOne("pain_check");
  const body = (fields: object) => ({ ...check, body: { ...check.body, ...fields } });
  const answer = (value: unknown) => ({ ...good, body: { ...good.body, value } });
  const bad: [unknown, string, string][] = [
    [null, "invalid", "#"],
    [{ ...check, id: "1" }, "invalid", "#/id"],
    [{ ...check, edited_at: "yesterday" }, "invalid", "#/edited_at"],
    [{ ...check, extra: 1 }, "invalid", "#/extra"],
    [{ ...check, deleted: true }, "invalid", "#"],
    [body({ day: "March 2" }), "invalid", "#/body/day"],
    [body({ during: 4 }), "invalid", "#/body/during"],
    [body({ signs: { "Not a name": {} } }), "invalid", "#/body/signs/Not%20a%20name"],
    [body({ weight_kg: 1 }), "invalid", "#/body/weight_kg"],
    [{ ...check, schema: 2 }, "newer_app", "#/schema"],
    [{ ...check, kind: "weigh_in" }, "newer_app", "#/kind"],
    [{ ...check, kind: "constructor" }, "newer_app", "#/kind"],
    // The app refuses a whole file over one of these.
    [answer(2 ** 53), "invalid", "#/body"],
    [answer("\ud800"), "invalid", "#/body"],
    [answer("x".repeat(MAX_RECORD_BYTES)), "too_large", "#/body"],
  ];
  const { results } = (await phone.sync([...bad.map(([r]) => change(r)), change(good)])).body;
  expect(results.slice(0, -1)).toEqual(
    bad.map(([, reason, at]) => ({ status: "refused", reason, at })),
  );
  expect(results.at(-1).status).toBe("saved");
  expect(JSON.parse(await phone.export()).records).toEqual([good]);
});

it("refuses a request that is too big or not a sync, and changes nothing", async () => {
  const phone = await Phone.pair();
  const { store_id } = phone;
  const send = async (body: unknown) => {
    const answer = await phone.call("POST /v1/sync", body);
    return [answer.status, answer.body.at ?? answer.body.error];
  };
  const one = change(inventedOne("answer"));
  expect(await send(" ".repeat(MAX_SYNC_BYTES + 1))).toEqual([413, "too_large"]);
  expect(await send({ store_id, cursor: 0, changes: Array(501).fill(one) })).toEqual([
    400,
    "#/changes",
  ]);
  expect(await send("{")).toEqual([400, "#"]);
  expect(await send({ store_id, cursor: -1, changes: [one] })).toEqual([400, "#/cursor"]);
  expect(await send({ store_id, cursor: 0, changes: [one, {}] })).toEqual([
    400,
    "#/changes/1/base_version",
  ]);
  expect((await phone.sync()).body.changes).toEqual([]);
});

it("sends a long history in pages, also while new records come in", async () => {
  const phone = await Phone.pair();
  const record = inventedOne("answer");
  const many = Array.from({ length: 1100 }, () => ({ ...record, id: crypto.randomUUID() }));
  for (let i = 0; i < many.length; i += 400) await phone.fill(many.slice(i, i + 400));

  phone.cursor = 0;
  const seen = new Set<string>();
  const pages = [];
  for (let more = true; more; ) {
    const extra = { ...record, id: crypto.randomUUID() };
    if (pages.length === 1) many.push(extra);
    const { body } = await phone.sync(pages.length === 1 ? newChanges([extra]) : []);
    for (const { record } of body.changes) seen.add(record.id);
    pages.push(body.changes.length);
    more = body.more;
  }
  expect(pages).toEqual([500, 500, 101]);
  expect(seen.size).toBe(many.length);
});

it("never lets one user reach another's records", async () => {
  const [ana, ben] = [await Phone.pair(), await Phone.pair()];
  expect(ana.store_id).not.toBe(ben.store_id);
  await ana.fill();

  expect((await ben.sync()).body.changes).toEqual([]);
  expect(JSON.parse(await ben.export()).records).toEqual([]);
  expect((await ben.call("GET /v1/devices")).body.devices).toHaveLength(1);

  // Ben names Ana's store, and then her device.
  const wrongStore = await ben.call("POST /v1/sync", {
    store_id: ana.store_id,
    cursor: 0,
    changes: [change(inventedOne("answer"))],
  });
  expect([wrongStore.status, wrongStore.body]).toEqual([
    409,
    { error: "store_changed", store_id: ben.store_id },
  ]);
  expect((await ben.call(`DELETE /v1/devices/${ana.device_id}`)).status).toBe(404);
  expect(await ana.export()).toBe(exportFile);
});

it("starts over with a cursor that this store never gave", async () => {
  const phone = await Phone.pair();
  await phone.fill();
  phone.cursor += 1;
  const { status, body } = await phone.sync();
  expect([status, body.error]).toEqual([409, "store_changed"]);
});
