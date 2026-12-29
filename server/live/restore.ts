// Brings the server back to one of its backups. The restore test in lab uses this too, so what it proves
// is what the command does.
//
// Nothing here needs a phone, or the store that is in use now. So it works when the phone is lost, and
// when the store is broken or empty. It never sees a record: only times, counts and sizes.
import { randomUUID } from "node:crypto";
import { sizeInside } from "../test/sealed.ts";
import type { Cloudflare } from "./cloudflare.ts";
import { done, type Operator } from "./server.ts";
import { type Loose, parse, Stop, stop } from "./world.ts";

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
  /** When the backups go of somebody who deleted everything. */
  delete_at?: string | null;
  devices: { name: string }[];
  /** The newest first. */
  backups: Backup[];
};

/** Everybody the server knows, and whoever it has forgotten and still has backups of. */
export async function everybody(
  operator: Operator,
  cloud: Cloudflare,
  bucket: string,
): Promise<Person[]> {
  const { users } = await done(operator("GET", "status"), "say who is there");
  const known: Person[] = users
    .filter((user: Loose) => !user.copy_of)
    .map((user: Loose) => ({ ...user, backups: sorted(user.backups) }));
  const forgotten = (await inStorage(cloud, bucket)).filter(
    (one) => !known.some(({ user_id }) => user_id === one.user_id),
  );
  return [...known, ...forgotten];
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

const inWords = (time: Date) =>
  time.toLocaleString("en-US", { dateStyle: "full", timeStyle: "short" });

/** When it was made, which is in its name, and how much it holds. */
export function describeBackup({ backup, records }: Backup): string {
  const parts = /\/(\d{4})(\d\d)(\d\d)T(\d\d)(\d\d)(\d\d)/.exec(backup)?.slice(1).map(Number);
  if (!parts) stop("a backup has a name that this script doesn't know.");
  const [year = 0, month = 0, ...rest] = parts;
  const time = inWords(new Date(Date.UTC(year, month - 1, ...rest)));
  return `${time}, with ${records ?? "an unknown number of"} records`;
}

/** The server knows nobody's name, so this has what the owner can tell people apart by. */
export function describePerson({ store_id, delete_at, devices, backups }: Person): string {
  const phones = devices.map(({ name }) => name).join(", ");
  const who = store_id
    ? `the person with ${phones || "no phone"}`
    : delete_at
      ? `somebody who deleted everything. Their backups are deleted on ${inWords(new Date(delete_at))}, and going back cancels that`
      : "somebody whom the server doesn't know any more";
  return `${who}. Newest backup: ${backups[0] ? describeBackup(backups[0]) : "none"}`;
}

const WHY: Record<string, string> = {
  bad_backup: "this backup is damaged. Nothing was changed. Run it again, and take another one.",
  unknown_key: "the server doesn't have the key of this backup. Nothing was changed.",
};

/** The server allows an hour for it. */
const MINUTES = 15;

/**
 * Fills a new store from a backup, and compares it. Then it backs up what is in use, so that this can be
 * gone back to as well. It switches only after `sure`, which hears whether that backup worked, if there
 * was anything to back up. The store in use before stays as it is.
 */
export async function restore(
  operator: Operator,
  { user_id, store_id: replaces }: Person,
  { backup, records, bytes }: Backup,
  sure: (store_id: string, isBackedUp: boolean | undefined) => Promise<void>,
): Promise<string> {
  const store_id = randomUUID();
  const made = await operator("POST", "restores", { backup, store_id }, MINUTES);
  const known = Object.keys(WHY).find((one) => made.status === 422 && made.text.includes(one));
  if (known) stop(WHY[known] as string);
  const answer = Promise.resolve(made);
  const facts = await done(answer, "restore this backup, so nothing was changed");
  try {
    if ((records ?? facts.records) !== facts.records || sizeInside(bytes) !== facts.bytes)
      stop("the restored copy isn't as big as the backup. Nothing was changed.");
    // Not any earlier: it also deletes backups of more than 30 days, and this could be one.
    await sure(store_id, replaces ? await isBackedUp(operator, user_id) : undefined);
  } catch (error) {
    // Nobody uses it, so it goes. If that fails, the server deletes it after 30 days.
    await operator("DELETE", `stores/${store_id}`).catch(() => {});
    throw error;
  }
  await switchTo(operator, user_id, { store_id, replaces });
  return store_id;
}

/** Backs up what is in use now. It may be the broken part, so a failure stops nothing. */
async function isBackedUp(operator: Operator, user_id: string): Promise<boolean> {
  const { status, text } = await orNothing(operator("POST", "backups", undefined, MINUTES));
  if (status !== 200) return false;
  const { backups } = parse(text, "the server's answer");
  return backups.some((one: Loose) => one.user_id === user_id);
}

/** If the switch fails, or nobody knows whether it did, the server says what it uses now. */
async function switchTo(
  operator: Operator,
  user_id: string,
  to: { store_id: string; replaces: string | null },
): Promise<void> {
  const { status } = await orNothing(operator("PUT", `users/${user_id}/store`, to));
  if (status === 200) return;
  const why = `the switch ${status ? `was refused: ${status}` : "got no answer"}`;
  const now = await orNothing(operator("GET", "status"));
  if (now.status !== 200)
    stop(
      `${why}, and the server doesn't say what it uses now. Run it again: both are still there.`,
    );
  const { users } = parse(now.text, "the server's answer");
  const used = users.find((user: Loose) => user.user_id === user_id)?.store_id ?? null;
  if (used === to.store_id) return; // only the answer was lost
  const what =
    used === to.replaces ? "what it used before" : "something else, which came meanwhile";
  stop(`${why}. The server uses ${used ? what : "nothing for this person"} now. Run it again.`);
}

/** The answer, or one with the status 0 if there was none. */
const orNothing = (answer: ReturnType<Operator>) =>
  answer.catch((error) => {
    if (!(error instanceof Stop)) throw error;
    return { status: 0, text: "", to: "" };
  });
