// Fill, back up, lose something, restore, compare: on the real server in lab, with invented records.
//
// Nothing here takes the name of a server from outside, so it can't be pointed at the live one.
import { randomUUID } from "node:crypto";
import { readFileSync } from "node:fs";
import { join } from "node:path";
import { openBackup } from "../test/sealed.ts";
import { type Cloudflare, look, tagOf } from "./cloudflare.ts";
import { type Release, settingsOf } from "./release.ts";
import { everybody, inStorage, restore } from "./restore.ts";
import { checkPhone, done, type Phone, phone, signIn } from "./server.ts";
import { agree, type Loose, parse, stop, type World } from "./world.ts";

/** What the invented phone is called, so that a later run finds what an earlier one left. */
const NAME = "Invented phone of the restore test";
const TOKENS = "/access/service_tokens";

/** `keysOfLab` reads the owner's saved copy of lab's keys. */
export async function restoreTest(
  world: World,
  cloud: Cloudflare,
  release: Release,
  keysOfLab: () => Promise<{ operator: string; data: string }>,
): Promise<void> {
  const lab = await settingsOf(world, release.commit, "lab");
  const { host, commit, built, vars } = await look(cloud, lab);
  const isThis = commit === release.commit && built === release.built;
  if (!isThis || !vars.ACCESS_AUD || !vars.ACCESS_PHONE_AUD)
    stop("lab doesn't have these files, or nobody can sign in there yet. Run: deploy lab");
  await agree(world, [
    `In lab only, at https://${host}: makes an invented phone with invented records`,
    "Backs them up, deletes one, restores the backup, and compares every byte",
    "Opens the backup on this Mac too, with the key as 1Password has it",
    "Removes the invented phone, its records, its backups and its key",
  ]);
  const step = (what: string) => world.say(`  ok  ${what}`);
  const same = (one: unknown, other: unknown, what: string) => {
    if (one !== other) stop(`${what}. Nothing goes live with this.`);
  };

  const keys = await keysOfLab();
  const operator = await signIn(world, host, keys.operator);
  const name = `${lab.name} restore test`;
  for (const old of await cloud.list(TOKENS))
    if (old.name === name) await cloud.ask("DELETE", `${TOKENS}/${old.id}`);
  const token = await cloud.ask("POST", TOKENS, { name, duration: "24h", tags: tagOf(lab.name) });
  world.hide(token.client_secret);
  const as = phone(world, host, token);
  const { client_id } = token;

  /** Removes the invented phones, with everything that they brought. Nobody else's. */
  const clean = async () => {
    const { users } = await done(operator("GET", "status"), "say what is there");
    for (const { user_id, devices } of users) {
      const invented = devices.filter((device: Loose) => device.name === NAME);
      if (!invented.length) continue;
      if (!invented.some((device: Loose) => device.client_id === client_id)) {
        // An earlier run was stopped. Only a phone can delete everything, so this one joins it.
        await done(operator("POST", "devices", { client_id, name: NAME, user_id }), "clean up");
        await checkPhone(world, host, token, keys.operator);
      }
      const { records_deleted } = await done(as("DELETE", "account"), "delete invented records");
      same(records_deleted, true, "the invented records aren't all deleted");
    }
  };

  try {
    await clean();

    // Fill
    const { user_id, store_id } = await done(
      operator("POST", "devices", { client_id, name: NAME }),
      "register a phone",
    );
    await checkPhone(world, host, token, keys.operator);
    step("an invented phone gets in, and not into the operator's part");
    const file = readFileSync(join(release.server, "../vectors/store/export-10.json"), "utf8");
    const { records } = parse(file, "the file with invented records");
    const changes = records.map((record: Loose) => ({ base_version: 0, record }));
    const { cursor, results } = await sync(as, { store_id, cursor: 0, changes });
    const before = await exported(as);
    same(parse(before, "the export").records.length, records.length, "the server lost a record");
    step(`${records.length} invented records are in`);

    // Back up
    const { backups, failed } = await done(operator("POST", "backups"), "back up");
    const saved = backups.find((one: Loose) => one.user_id === user_id);
    same(failed, 0, "a backup failed");
    same(saved?.records, records.length, "the backup has another number of records");
    const bucket = lab.r2_buckets[0].bucket_name;
    const sealed = await cloud.file(bucket, saved.backup);
    if (sealed.includes(records[0].id)) stop("the backup isn't encrypted. Nothing goes live.");
    same(open(saved.backup, sealed, keys.data), before, "the opened backup differs");
    step("the key in 1Password opens the backup on this Mac, without the server");

    // Lose something
    const at = records.findIndex((record: Loose) => record.kind === "workout");
    const { body: _, ...rest } = records[at];
    const gone = { ...rest, edited_at: new Date().toISOString(), deleted: true };
    const { version: base_version } = results[at];
    await sync(as, { store_id, cursor, changes: [{ base_version, record: gone }] });
    if ((await exported(as)) === before) stop("a record that was deleted is still there.");

    // Restore, as the command does it
    const isOurs = (one: Loose) => one.user_id === user_id;
    const person = (await everybody(operator, cloud, bucket)).find(isOurs);
    const backup = person?.backups.find((one) => one.backup === saved.backup);
    if (!person || !backup) return stop("the new backup isn't in the list.");
    const stored = (await inStorage(cloud, bucket)).find(isOurs)?.backups;
    same(stored?.[0]?.backup, backup.backup, "Cloudflare's own list doesn't have the new backup");
    const copy = await restore(operator, person, backup, async (store_id, isBackedUp) => {
      same(isBackedUp, true, "it didn't back up what was in use");
      const twice = await operator("POST", "restores", { backup: backup.backup, store_id });
      same(twice.status, 409, "it restored over what was there");
      const wrong = { store_id, replaces: randomUUID() };
      const swapped = await operator("PUT", `users/${user_id}/store`, wrong);
      same(swapped.status, 409, "it switched away from the wrong store");
    });
    same(await exported(as), before, "the restored copy differs");
    step("restored into a new store. What was deleted is back, and every byte is the same");

    // The phone goes on
    const late = await as("POST", "sync", { store_id, cursor, changes: [] });
    same(late.status, 409, "the phone wasn't told about the restored copy");
    const again = await sync(as, { store_id: copy, cursor: 0, changes: [] });
    same(again.changes.length, records.length, "the phone gets another number of records");
    const { version } = again.changes.find((one: Loose) => one.record.id === gone.id);
    const change = { base_version: version, record: gone };
    await sync(as, { store_id: copy, cursor: again.cursor, changes: [change] });
    step("the phone syncs again, with the restored copy");

    await clean();
    const left = (await cloud.files(bucket, `${user_id}/`)).length;
    same(left > 0 && lab.vars.BACKUP_DAYS_AFTER_DELETE === 0, false, "a deleted backup is there");
    step("the invented phone, its records and its backups are gone");
  } finally {
    await cloud.ask("DELETE", `${TOKENS}/${token.id}`);
  }
}

function open(name: string, sealed: Buffer, key: string): string {
  try {
    return openBackup(name, sealed, key);
  } catch {
    return stop("the key in 1Password doesn't open the backup. Nothing goes live with this.");
  }
}

async function sync(as: Phone, body: Loose): Promise<Loose> {
  const answer = await done(as("POST", "sync", body), "sync");
  if (answer.results.some((one: Loose) => one.status !== "saved")) stop("it refused a record.");
  return answer;
}

async function exported(as: Phone): Promise<string> {
  const { status, text } = await as("GET", "export");
  if (status !== 200) stop(`the server refused to export: ${status}.`);
  return text;
}
