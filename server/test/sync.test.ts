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

// With a different rule here, the phone and the server would send a record back and forth forever.
it("has the same merge rule for each kind as the app", async () => {
  const files = import.meta.glob<string>("../../packages/Store/Sources/Store/*Bodies.swift", {
    query: "?raw",
    import: "default",
  });
  const swift = (await Promise.all(Object.values(files).map((read) => read()))).join("\n");
  const snake = (name = "") => name.replace(/[A-Z]/g, (letter) => `_${letter.toLowerCase()}`);
  const found = swift.matchAll(/let kind = Kind\.(\w+)\s+.*let rule = MergeRule\.(\w+)/g);
  const app = Object.fromEntries([...found].map(([, kind, rule]) => [snake(kind), snake(rule)]));
  expect(app).toEqual(Object.fromEntries(Object.entries(kinds).map(([k, { rule }]) => [k, rule])));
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
  const newer = { ...old, edited_at: later(old) };
  const { version } = (await phone.sync([change(newer, saved.version)])).body.results[0];
  expect(version).toBeGreaterThan(saved.version);

  // Another phone that saw only the first version, and one that never saw any.
  const theirs = { ...old, edited_at: later(old, 60) };
  for (const base of [saved.version, 0]) {
    const { body } = await phone.sync([change(theirs, base)]);
    expect(body.results).toEqual([{ status: "stale", version, record: newer }]);
  }
  expect(JSON.parse(await phone.export()).records).toEqual([newer]);
});

it("answers many stale changes in parts, because one answer can't hold every copy", async () => {
  const phone = await Phone.pair();
  const answer = inventedOne("answer");
  const value = "x".repeat(1_000_000);
  const big = Array.from({ length: 36 }, () => ({
    ...answer,
    id: crypto.randomUUID(),
    body: { ...answer.body, value },
  }));
  for (let i = 0; i < big.length; i += 4) await phone.fill(big.slice(i, i + 4));

  const edits = big.map((record) => ({ ...answer, id: record.id, edited_at: later(record) }));
  for (let left = edits.map((record) => change(record)); left.length; ) {
    const { status, body } = await phone.sync(left);
    expect(status).toBe(200);
    for (const result of body.results) {
      // Without the copy it has no version either: the phone could use it to write over a record
      // that it never saw.
      const { record } = result;
      const withCopy = { status: "stale", version: expect.any(Number), record };
      expect(result).toEqual(record ? withCopy : { status: "stale" });
    }
    const unanswered = left.filter((_, i) => !body.results[i].record);
    expect(unanswered.length).toBeLessThan(left.length);
    left = unanswered;
  }
});

it("never puts an older edit in the place of a newer one", async () => {
  const phone = await Phone.pair();
  const record = inventedOne("day_feel");
  const { version } = (await phone.sync([change(record)])).body.results[0];
  const older = { ...record, edited_at: later(record, -1) };
  const { body } = await phone.sync([change(older, version)]);
  expect(body.results).toEqual([{ status: "stale", version, record }]);
});

it("keeps the first of a kind that is only added, like the app does", async () => {
  const phone = await Phone.pair();
  const pick = inventedOne("pick");
  const { version } = (await phone.sync([change(pick)])).body.results[0];
  const edited = { ...pick, edited_at: later(pick) };
  const { body } = await phone.sync([change(edited, version)]);
  expect(body.results).toEqual([{ status: "stale", version, record: pick }]);

  // The other device made it first. Refusing that would leave the phone and the server apart.
  const first = { ...pick, edited_at: later(pick, -1) };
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
    expect(results, kind).toEqual([{ status: "refused", reason: "invalid", at: "#/kind" }]);
  }
});

it("refuses a record that breaks its schema, and takes the others", async () => {
  const phone = await Phone.pair();
  const nested = (depth: number) => JSON.parse(`${"[".repeat(depth)}null${"]".repeat(depth)}`);
  const answer = inventedOne("answer");
  const good = { ...answer, body: { ...answer.body, value: nested(99) } };
  const other = { ...good, id: crypto.randomUUID() };
  const body = (fields: object) => ({ ...other, body: { ...good.body, ...fields } });
  const bad: [unknown, string, string][] = [
    [null, "invalid", "#"],
    [{ ...other, id: "1" }, "invalid", "#/id"],
    [{ ...other, edited_at: "yesterday" }, "invalid", "#/edited_at"],
    [{ ...other, edited_at: "2026-02-30T00:00:00.000Z" }, "invalid", "#/edited_at"],
    [{ ...other, edited_at: "9999-99-99T99:99:99.999Z" }, "invalid", "#/edited_at"],
    [{ ...other, edited_at: "2026-06-30T23:59:60.000Z" }, "invalid", "#/edited_at"],
    [{ ...other, edited_at: "1969-12-31T23:59:59.999Z" }, "invalid", "#/edited_at"],
    [{ ...other, extra: 1 }, "invalid", "#/extra"],
    [{ ...other, deleted: true }, "invalid", "#/body"],
    [{ ...inventedOne("availability"), deleted: true }, "invalid", "#/body"],
    [body({ day: "March 2" }), "invalid", "#/body/day"],
    [body({ day: "2026-02-29" }), "invalid", "#/body/day"],
    [body({ "Not a name": 1 }), "invalid", "#/body/Not%20a%20name"],
    [{ ...other, schema: 999 }, "newer_app", "#/schema"],
    [{ ...other, kind: "weigh_in" }, "newer_app", "#/kind"],
    [{ ...other, kind: "constructor" }, "newer_app", "#/kind"],
    // The app refuses a whole file over one of these.
    [body({ value: 2 ** 53 }), "invalid", "#/body"],
    [body({ value: "\ud800" }), "invalid", "#/body"],
    [body({ value: { "\u00e9": 1, "e\u0301": 2 } }), "invalid", "#/body"],
    [body({ value: nested(100) }), "invalid", "#/body"],
    [body({ value: "x".repeat(MAX_RECORD_BYTES) }), "too_large", "#/body"],
    // Every kind goes through its own schema, whatever is in it.
    ...invented()
      .filter((record) => record.body)
      .map((record): [unknown, string, string] => [
        { ...record, body: { ...record.body, not_in_any_schema: 1 } },
        "invalid",
        "#/body/not_in_any_schema",
      ]),
  ];
  const { results } = (await phone.sync([...bad.map(([r]) => change(r)), change(good)])).body;
  expect(results.slice(0, -1)).toEqual(
    bad.map(([, reason, at]) => ({ status: "refused", reason, at })),
  );
  expect(results.at(-1).status).toBe("saved");
  expect(JSON.parse(await phone.export()).records).toEqual([good]);

  // Far too deep, even for `JSON.stringify`.
  const { store_id } = phone;
  const deep = "[".repeat(500_000) + "]".repeat(500_000);
  const changes = [change(body({ value: "deep" })), change(good)];
  const request = JSON.stringify({ store_id, cursor: 0, changes }).replace('"deep"', deep);
  const { body: answered } = await phone.call("POST /v1/sync", request);
  expect(answered.results).toEqual([
    { status: "refused", reason: "invalid", at: "#/body" },
    { status: "saved", version: 1 },
  ]);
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
