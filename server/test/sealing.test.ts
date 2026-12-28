import { afterEach, expect, it } from "vitest";
import { newClientId } from "./access";
import { DATA_KEY, NEW_DATA_KEY } from "./sealed";
import {
  askStore,
  asOperator,
  backups,
  everythingIn,
  exportFile,
  invented,
  inventedOne,
  newChanges,
  operate,
  Phone,
  resetWorld,
  rows,
  runAlarm,
  setVars,
  userOf,
} from "./support";

const internal = [500, { error: "internal" }];
const restore = async (backup: string, store_id = crypto.randomUUID()) => {
  const body = { backup, store_id };
  const answer = await asOperator("POST /v1/ops/restores", body);
  return [answer.status, answer.body.error];
};
/** What the phone gets when it asks for its records in both ways. */
const asked = async (phone: Phone) => {
  phone.cursor = 0;
  const answers = [await phone.call("GET /v1/export"), await phone.sync()];
  return answers.map(({ status, body }) => [status, body]);
};
const backUp = async (phone: Phone) => {
  const { backups, failed } = await operate("POST /v1/ops/backups");
  expect(failed).toBe(0);
  return backups.find((b: { store_id: string }) => b.store_id === phone.store_id).backup;
};

afterEach(resetWorld);

it("keeps nothing in the database or in R2 that anyone can read", async () => {
  const phone = await Phone.register();
  const marker = "INVENTED-MARKER";
  const answer = inventedOne("answer");
  const marked = { ...answer, id: crypto.randomUUID(), body: { ...answer.body, value: marker } };
  const records = [...invented(), marked];
  await phone.fill(records);
  const backup = await backUp(phone);

  const texts = records.flatMap(({ kind, id, edited_at, device_id }) => [
    ...[id, id.replaceAll("-", ""), Buffer.from(id.replaceAll("-", ""), "hex").toString("latin1")],
    ...[edited_at, device_id, edited_at.slice(0, 10)],
    // A shorter one could be there by chance.
    ...(kind.length > 5 ? [kind] : []),
  ]);
  const inR2 = (await backups.read(backup)).toString("latin1");
  const beside = JSON.stringify([backup, await backups.facts(backup)]);
  const inStore = await everythingIn(phone.store_id);
  expect(inStore).toContain("ready"); // what a store may say about itself
  expect(inStore.length).toBeGreaterThan(exportFile.length / 2);
  for (const text of [marker, '"body"', "edited_at", ...texts]) {
    for (const place of [inStore, inR2, beside]) expect(place.includes(text), text).toBe(false);
  }
  // It is all there for whoever has the key.
  expect(await backups.text(backup)).toBe(await phone.export());
  expect(Object.keys((await backups.facts(backup)) ?? {}).sort()).toEqual(["records", "store_id"]);
});

it("does nothing without the right key, and says nothing of what it has", async () => {
  const phone = await Phone.register();
  await phone.fill();
  const backup = await backUp(phone);
  const before = await everythingIn(phone.store_id);
  const extra = { ...inventedOne("answer"), id: crypto.randomUUID() };

  for (const keys of [NEW_DATA_KEY, "", " ", DATA_KEY.slice(1), `${DATA_KEY} no-key`]) {
    await setVars({ DATA_KEYS: keys });
    expect(await asked(phone), keys).toEqual([internal, internal]);
    expect((await phone.sync(newChanges([extra]))).status, keys).toBe(500);
    expect((await operate("POST /v1/ops/backups")).failed, keys).toBeGreaterThan(0);
    const restored = keys === NEW_DATA_KEY ? [422, "unknown_key"] : [503, "restore_failed"];
    expect(await restore(backup), keys).toEqual(restored);
  }
  // Nobody can start to use a server without a key.
  const device = { client_id: newClientId(), name: "Phone" };
  expect((await asOperator("POST /v1/ops/devices", device)).status).toBe(500);

  await resetWorld();
  expect(await everythingIn(phone.store_id)).toBe(before);
  expect(await phone.export()).toBe(exportFile);
  // Deleting needs no key.
  await setVars({ DATA_KEYS: "" });
  expect((await phone.call("DELETE /v1/account")).body.records_deleted).toBe(true);
});

it("refuses a value that was changed, or that belongs somewhere else", async () => {
  const [phone, other] = [await Phone.register(), await Phone.register()];
  await phone.fill();
  await other.fill();
  const store = { store: phone.store_id };
  const { user_id } = await userOf(phone);
  const [theirs] = await rows(
    { store: other.store_id },
    "SELECT hex(sealed) AS sealed, hex(name) AS name FROM record WHERE version = 1",
  );
  const last = "substr(sealed, 1, length(sealed) - 1)";
  const damage: [string, string, ...string[]][] = [
    ["cut off", `UPDATE record SET sealed = ${last} WHERE version = 1`],
    [
      "one byte",
      `UPDATE record SET sealed = CAST(${last} || iif(substr(sealed, -1) = x'00', x'01', x'00')
       AS BLOB) WHERE version = 1`,
    ],
    ["empty", "UPDATE record SET sealed = x'' WHERE version = 1"],
    [
      "swapped",
      `UPDATE record SET sealed = (SELECT sealed FROM kept_aside WHERE version = 3 - record.version)
       WHERE version < 3`,
    ],
    ["another version", "UPDATE record SET version = 1000 WHERE version = 1"],
    ["another name", "UPDATE record SET name = randomblob(16) WHERE version = 1"],
    ["another user's", "UPDATE record SET sealed = unhex(?) WHERE version = 1", theirs.sealed],
    [
      "another user's row",
      "UPDATE record SET sealed = unhex(?), name = unhex(?) WHERE version = 1",
      theirs.sealed,
      theirs.name,
    ],
  ];
  await rows(store, "CREATE TABLE kept_aside AS SELECT * FROM record");
  for (const [what, query, ...values] of damage) {
    await rows(store, query, ...values);
    expect(await asked(phone), what).toEqual([internal, internal]);
    const { backups: saved } = await operate("POST /v1/ops/backups");
    expect(
      saved.map((b: { user_id: string }) => b.user_id),
      what,
    ).not.toContain(user_id);
    await rows(store, "DELETE FROM record");
    await rows(store, "INSERT INTO record SELECT * FROM kept_aside");
  }
  expect(await phone.export()).toBe(exportFile);
});

it("replaces a key step by step, and loses nothing on the way", async () => {
  const phone = await Phone.register();
  await phone.fill();
  const backup = await backUp(phone);

  // The new key comes first, and the old one stays beside it. Until something is written, the store
  // doesn't need the new one: not after reading, and not after a sync that failed.
  await setVars({ DATA_KEYS: `${NEW_DATA_KEY} ${DATA_KEY}` });
  expect(await phone.export()).toBe(exportFile);
  const store = { store: phone.store_id };
  await rows(
    store,
    "CREATE TRIGGER broken BEFORE INSERT ON record BEGIN SELECT RAISE(ABORT, 'broken'); END",
  );
  const extra = { ...inventedOne("answer"), id: crypto.randomUUID() };
  expect((await phone.sync(newChanges([extra]))).status).toBe(500);
  await rows(store, "DROP TRIGGER broken");
  await setVars({ DATA_KEYS: DATA_KEY });
  expect(await phone.export()).toBe(exportFile);
  await setVars({ DATA_KEYS: `${NEW_DATA_KEY} ${DATA_KEY}` });
  const day = inventedOne("availability");
  const edited = { ...day, edited_at: "2026-04-01T00:00:00.000Z" };
  phone.cursor = 0;
  const { changes } = (await phone.sync()).body;
  const seen = changes.find((c: { record: { id: string } }) => c.record.id === day.id);
  const change = { base_version: seen.version, record: edited };
  expect((await phone.sync([change])).body.results[0].status).toBe("saved");
  const history = { changed: { since: Date.now() - 60_000, below: null } };
  const { body: changed } = await askStore(phone.store_id, history);
  expect(changed.changes.find((c: { id: string }) => c.id === day.id).before).toBe(null);
  const after = await phone.export();
  expect(JSON.parse(after).records).toHaveLength(invented().length);

  // Now it needs both, until the store has gone through all of it.
  for (const keys of [DATA_KEY, NEW_DATA_KEY]) {
    await setVars({ DATA_KEYS: keys });
    expect(await asked(phone)).toEqual([internal, internal]);
  }
  await setVars({ DATA_KEYS: `${NEW_DATA_KEY} ${DATA_KEY}` });
  for (let runs = 0; runs < 2; runs++) expect(await runAlarm(phone.store_id)).toBe(true);
  await setVars({ DATA_KEYS: NEW_DATA_KEY });
  expect(await phone.export()).toBe(after);
  expect(await askStore(phone.store_id, history)).toEqual({ status: 200, body: changed });

  // A backup keeps the key that it was made with.
  expect(await restore(backup)).toEqual([422, "unknown_key"]);
  await setVars({ DATA_KEYS: `${NEW_DATA_KEY} ${DATA_KEY}` });
  expect(await restore(backup)).toEqual([200, undefined]);
});
