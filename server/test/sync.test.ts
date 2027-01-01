import { randomUUID } from "node:crypto";
import { globSync, readFileSync } from "node:fs";
import { basename } from "node:path";
import { expect, it } from "vitest";
import {
  exportFile,
  type Item,
  invented,
  inventedOne,
  type Loose,
  newChanges,
  Phone,
  root,
  rows,
  shared,
  userOf,
} from "./support";

const MAX_SYNC_BYTES = 4 * 1024 * 1024;
const MAX_RECORD_BYTES = 1024 * 1024;

const change = (record: unknown, base_version = 0) => ({ base_version, record });
const later = (record: Item, seconds = 1): string =>
  new Date(Date.parse(record.edited_at) + seconds * 1000).toISOString();

it("has every schema in schemas/kinds", async () => {
  const phone = await Phone.register();
  const files = globSync(`${root}../schemas/kinds/*.json`).map((path) => basename(path, ".json"));
  expect(files.length).toBeGreaterThan(20);
  const newest: Record<string, number> = {};
  const answers = async (all: [string, number][]) => {
    const body = { not_in_any_schema: 1 };
    const record = { ...inventedOne("answer"), body };
    const changes = all.map(([kind, schema]) => change({ ...record, kind, schema }));
    return (await phone.sync(changes)).body.results;
  };
  const all = files.map((file): [string, number] => {
    const [kind = "", number] = file.split(".");
    newest[kind] = Math.max(newest[kind] ?? 0, Number(number));
    return [kind, Number(number)];
  });
  const known = { status: "refused", reason: "invalid", at: "#/body/not_in_any_schema" };
  expect(await answers(all)).toEqual(all.map(() => known));
  const next = Object.entries(newest).map(([kind, number]): [string, number] => [kind, number + 1]);
  const unknown = { status: "refused", reason: "newer_app", at: "#/schema" };
  expect(await answers(next)).toEqual(next.map(() => unknown));
});

// With a different rule here, the phone and the server would send a record back and forth forever.
it("has the same merge rule for each kind as the app", async () => {
  const files = globSync(`${root}../packages/Store/Sources/Store/*.swift`);
  const swift = files.map((path) => readFileSync(path, "utf8")).join("\n");
  const snake = (name = "") => name.replace(/[A-Z]/g, (letter) => `_${letter.toLowerCase()}`);
  const found = swift.matchAll(/let kind = Kind\.(\w+)\s+.*let rule = MergeRule\.(\w+)/g);
  const app = Object.fromEntries([...found].map(([, kind, rule]) => [snake(kind), snake(rule)]));
  expect(Object.keys(app).length).toBeGreaterThan(20);

  // What the server does with a later edit, an earlier one and a delete says which rule it has:
  // - `latest`: the later edit replaces the earlier. Only these can be deleted.
  // - `add_only`: never changed. If two devices can make it, the first one stays.
  // - `by_field`: the phone merges them. Here, a later edit with the same parts is the merged one.
  const phone = await Phone.register();
  const kept = Object.keys(app).map((kind) => ({ record: inventedOne(kind), version: 0 }));
  const send = async (seconds: number, more: object = {}): Promise<string[]> => {
    const changes = kept.map(({ record, version }) =>
      change({ ...record, edited_at: later(record, seconds), ...more }, version),
    );
    const { results } = (await phone.sync(changes)).body;
    return kept.map((item, i) => {
      if (results[i].status === "saved") item.version = results[i].version;
      return results[i].status;
    });
  };
  expect(new Set(await send(0))).toEqual(new Set(["saved"]));
  const [after, before] = [await send(2), await send(-2)];
  const deleted = await send(4, { deleted: true, body: undefined });
  const rules: Record<string, string> = {
    "saved, stale, saved": "latest",
    "stale, refused, refused": "add_only",
    "stale, saved, refused": "add_only",
    "saved, stale, refused": "by_field",
  };
  const here = Object.fromEntries(
    kept.map(({ record: { kind } }, i) => {
      const seen = `${after[i]}, ${before[i]}, ${deleted[i]}`;
      return [kind, rules[seen] ?? seen];
    }),
  );
  expect(here).toEqual(app);
});

it("gives back the same file that the app wrote, and the same records to a second phone", async () => {
  const phone = await Phone.register();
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
  const phone = await Phone.register();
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
  const phone = await Phone.register();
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
  const phone = await Phone.register();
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
  const phone = await Phone.register();
  const record = inventedOne("day_feel");
  const { version } = (await phone.sync([change(record)])).body.results[0];
  const older = { ...record, edited_at: later(record, -1) };
  const { body } = await phone.sync([change(older, version)]);
  expect(body.results).toEqual([{ status: "stale", version, record }]);
});

it("keeps the first of a kind that is only added, like the app does", async () => {
  const phone = await Phone.register();
  // Two devices make the same record for one pick.
  const start = inventedOne("pick_start");
  const { version } = (await phone.sync([change(start)])).body.results[0];
  const edited = { ...start, edited_at: later(start) };
  const { body } = await phone.sync([change(edited, version)]);
  expect(body.results).toEqual([{ status: "stale", version, record: start }]);

  // The other device made it first. Refusing that would leave the phone and the server apart.
  const first = { ...start, edited_at: later(start, -1) };
  expect((await phone.sync([change(first, version)])).body.results[0].status).toBe("saved");
});

it("never changes a saved visit, set or answer, whatever the time on the other version", async () => {
  const phone = await Phone.register();
  const records = ["answer", "lift_event", "pick", "visit"].map(inventedOne);
  const saved = (await phone.sync(newChanges(records))).body.results;
  const before = await phone.export();
  for (const seconds of [-60, 0, 60]) {
    const others = records.map((record, i) => {
      const other = { ...record, edited_at: later(record, seconds), device_id: randomUUID() };
      return change(other, saved[i].version);
    });
    const { results } = (await phone.sync(others)).body;
    for (const [i, record] of records.entries()) {
      const stale = { status: "stale", version: saved[i].version, record };
      const refused = { status: "refused", reason: "invalid", at: "#/id" };
      expect([stale, refused]).toContainEqual(results[i]);
      if (seconds) expect(results[i].status).toBe(seconds > 0 ? "stale" : "refused");
    }
  }
  expect(await phone.export()).toBe(before);
});

it("never loses a sign, nor that it was taken back, to an edit without it", async () => {
  const kinds = ["day_feel", "pain_check", "pain_issue"];
  const cases = shared("merged").filter(({ a }) => kinds.includes(a.kind));
  expect(cases.length).toBeGreaterThan(5);
  for (const { title, a, b, merged } of cases) {
    const phone = await Phone.register();
    const { version } = (await phone.sync([change(a)])).body.results[0];
    // It has seen the first version, and leaves out what that one says.
    const [answer] = (await phone.sync([change(b, version)])).body.results;
    expect(answer, title).toEqual({ status: "stale", version, record: a });
    // The phone then sends both as one, and that is taken.
    const [done] = (await phone.sync([change(merged, version)])).body.results;
    expect(done.status, title).toBe("saved");
    expect(JSON.parse(await phone.export()).records, title).toEqual([merged]);
  }
});

it("refuses what the app would refuse to read back", async () => {
  const phone = await Phone.register();
  const cases = shared("refused");
  const { results } = (await phone.sync(cases.map(({ record }) => change(record)))).body;
  for (const [i, { title, at }] of cases.entries()) {
    expect(results[i], title).toEqual({ status: "refused", reason: "invalid", at });
  }
});

it("deletes only what the app can delete, and an old copy doesn't bring it back", async () => {
  const phone = await Phone.register();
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
  const phone = await Phone.register();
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
  const phone = await Phone.register();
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

it("takes all of a sync or nothing, if it fails halfway", async () => {
  const phone = await Phone.register();
  await phone.fill();
  const before = await phone.export();
  const changes = newChanges(
    Array.from({ length: 3 }, () => ({ ...inventedOne("pick"), id: randomUUID() })),
  );
  const store = { store: phone.store_id };
  const second = phone.cursor + 2;
  await rows(
    store,
    `CREATE TRIGGER broken BEFORE INSERT ON record WHEN NEW.version = ${second}
     BEGIN SELECT RAISE(ABORT, 'broken'); END`,
  );
  expect((await phone.sync(changes)).status).toBe(500);
  expect(await phone.export()).toBe(before);

  await rows(store, "DROP TRIGGER broken");
  const { body } = await phone.sync(changes);
  expect(body.results.map((r: Loose) => r.status)).toEqual(["saved", "saved", "saved"]);
});

it("sends a long history in pages, also while new records come in", async () => {
  const phone = await Phone.register();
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

// A sore spot must reach a new phone before years of steps do.
it("leaves the readings out for a phone that asks for the rest first", async () => {
  const phone = await Phone.register();
  const spot = inventedOne("pain_issue");
  const reading = inventedOne("health_day");
  await phone.fill([reading, spot]);
  const kinds = async (more?: Loose) => {
    phone.cursor = 0;
    const { body } = await phone.sync([], more);
    expect([body.more, body.cursor]).toEqual([false, 2]);
    return body.changes.map((c: Loose) => c.record.kind);
  };
  expect(await kinds({ skips: ["health_day"] })).toEqual(["pain_issue"]);
  expect(await kinds({ skips: ["a_kind_from_later"] })).toEqual(["health_day", "pain_issue"]);
  expect(await kinds()).toEqual(["health_day", "pain_issue"]);
});

it("never lets one user reach another's records", async () => {
  const [ana, ben] = [await Phone.register(), await Phone.register()];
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
  const { user_id } = await userOf(ben);
  expect([wrongStore.status, wrongStore.body]).toEqual([
    409,
    { error: "store_changed", user_id, store_id: ben.store_id },
  ]);
  expect((await ben.call(`DELETE /v1/devices/${ana.device_id}`)).status).toBe(404);
  expect(await ana.export()).toBe(exportFile);
});

it("starts over with a cursor that this store never gave", async () => {
  const phone = await Phone.register();
  await phone.fill();
  phone.cursor += 1;
  const { status, body } = await phone.sync();
  expect([status, body.error]).toEqual([409, "store_changed"]);
});
