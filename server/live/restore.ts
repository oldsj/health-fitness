// Brings the server back to one of its backups. The restore test in lab uses this too, so what it proves
// is what the command does.
//
// Nothing here needs a phone, or the store that is in use now. So it works when the phone is lost, and
// when the store is broken or empty. It never sees a record: only times, counts and sizes.
import { randomUUID } from "node:crypto";
import { sizeInside } from "../test/sealed.ts";
import type { Cloudflare } from "./cloudflare.ts";
import { done, type Operator } from "./server.ts";
import { type Loose, stop } from "./world.ts";

export type Backup = {
  /** `<user ID>/<time>.sealed` */
  backup: string;
  records?: number | undefined;
  /** As it lies in the storage. */
  bytes: number;
};
export type Person = {
  user_id: string;
  /** The store in use. None for somebody who was deleted or lost. */
  store_id: string | null;
  devices: { name: string }[];
  /** The newest first. */
  backups: Backup[];
};

/** Everybody who has a backup, also whoever the server itself has forgotten. */
export async function peopleWithBackups(
  operator: Operator,
  cloud: Cloudflare,
  bucket: string,
): Promise<Person[]> {
  const { users } = await done(operator("GET", "status"), "say what is there");
  const known: Person[] = users.map((user: Loose) => ({ ...user, backups: sorted(user.backups) }));
  const forgotten = (await inStorage(cloud, bucket)).filter(
    (one) => !known.some(({ user_id }) => user_id === one.user_id),
  );
  return [...known, ...forgotten].filter(({ backups }) => backups.length);
}

/** The backups as Cloudflare lists them, without asking the server. */
export async function inStorage(cloud: Cloudflare, bucket: string): Promise<Person[]> {
  const files = (await cloud.files(bucket)).filter(({ key }) => /^[^/]+\/[^/]+\.sealed$/.test(key));
  return [...new Set(files.map(({ key }) => key.split("/")[0] as string))].map((user_id) => {
    const backups = files
      .filter(({ key }) => key.startsWith(`${user_id}/`))
      .map(({ key, size, custom_metadata }) => {
        const records = Number(custom_metadata?.records ?? Number.NaN);
        return { backup: key, bytes: size, ...(records >= 0 && { records }) };
      });
    return { user_id, store_id: null, devices: [], backups: sorted(backups) };
  });
}

const sorted = (backups: Backup[]) => backups.sort((a, b) => (a.backup < b.backup ? 1 : -1));

/** When it was made, which is in its name. */
export function timeOf({ backup }: Backup): Date {
  const parts = /\/(\d{4})(\d\d)(\d\d)T(\d\d)(\d\d)(\d\d)/.exec(backup)?.slice(1).map(Number);
  if (!parts) stop("a backup has a name that this script doesn't know.");
  const [year = 0, month = 0, ...rest] = parts;
  return new Date(Date.UTC(year, month - 1, ...rest));
}

const WHY: Record<string, string> = {
  bad_backup: "this backup is damaged. Nothing was changed. Run it again, and take another one.",
  unknown_key: "the server doesn't have the key of this backup. Nothing was changed.",
};

/**
 * Fills a new store from a backup, and compares it. Switches to it only after `sure`, which is told its
 * ID. The store in use before stays as it is.
 */
export async function restore(
  operator: Operator,
  { user_id, store_id: replaces }: Person,
  { backup, records, bytes }: Backup,
  sure: (store_id: string) => Promise<void>,
): Promise<string> {
  const store_id = randomUUID();
  const made = operator("POST", "restores", { backup, store_id });
  const { status, text } = await made;
  const why = status === 422 ? Object.keys(WHY).find((one) => text.includes(one)) : undefined;
  if (why) stop(WHY[why] as string);
  const facts = await done(made, "restore this backup. Nothing was changed");
  try {
    if ((records ?? facts.records) !== facts.records || sizeInside(bytes) !== facts.bytes)
      stop("the restored copy isn't as big as the backup. Nothing was changed.");
    await sure(store_id);
  } catch (error) {
    // Nobody uses it, so it goes. If that fails, the server deletes it after 30 days.
    await operator("DELETE", `stores/${store_id}`).catch(() => {});
    throw error;
  }
  await done(operator("PUT", `users/${user_id}/store`, { store_id, replaces }), "switch to it");
  return store_id;
}
