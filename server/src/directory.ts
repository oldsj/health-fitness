import { DurableObject } from "cloudflare:workers";
import { createHash, randomBytes } from "node:crypto";
import { log, logError, quiet } from "./log";
import type { FileFacts, UserStore } from "./store";

const MINUTE = 60_000;
const HOUR = 60 * MINUTE;
const DAY = 24 * HOUR;

const CODE_LIFETIME = 10 * MINUTE;
/** 32 characters that are hard to mix up, so 10 of them hold 50 random bits. */
const CODE_LETTERS = "23456789ABCDEFGHJKLMNPQRSTUVWXYZ";
const CODE_LENGTH = 10;

/** Wrong codes and operator keys from one place, before the answer becomes "slow down". */
const MAX_WRONG_GUESSES = 10;
const WRONG_GUESS_WINDOW = 10 * MINUTE;

/** 3 or 4 AM in New York. */
const BACKUP_HOUR_UTC = 8;
const BACKUP_DAYS = 30;
/** How long a store stays that isn't in use, and a copy that was made to look at. */
const SPARE_DAYS = 30;
/** A restore that takes longer was cut off. */
const RESTORE_LIMIT = HOUR;
const NOTICE_DAYS = 30;

/** Who a token belongs to, and where their records are. */
export type Caller = {
  user_id: string;
  device_id: string;
  store_id: string;
  last_backup_at: string | null;
  notices: Notice[];
};
/** Something the app shows once. The ID lets it remember that it did. */
export type Notice = { id: string; at: string } & NoticeContent;
type NoticeContent =
  | { kind: "device_paired"; device_id: string }
  | { kind: "records_dropped"; from: number; to: number };
export type WrongGuess = { error: "wrong_guess" | "slow_down" };
type Refusal<Code extends string> = { error: Code };
type SavedBackup = FileFacts & { user_id: string; store_id: string; backup: string };

const TABLES = `
  -- store_id: the store in use. copy_of: whose data this is a copy of, made to look at a backup.
  CREATE TABLE IF NOT EXISTS user (
    id TEXT PRIMARY KEY, store_id TEXT NOT NULL, copy_of TEXT, backup_at TEXT,
    backup_records INTEGER);
  -- ready: 0 while a restore fills it, and from the moment it is to be deleted.
  -- delete_at: always set, unless the store is in use.
  -- fill_until: set while a restore may still write to it. Until then the row stays, even if the
  -- store was deleted, so that what comes late is deleted too.
  CREATE TABLE IF NOT EXISTS store (
    id TEXT PRIMARY KEY, user_id TEXT NOT NULL, made_at TEXT NOT NULL, ready INTEGER NOT NULL,
    delete_at TEXT, fill_until TEXT);
  CREATE TABLE IF NOT EXISTS device (
    id TEXT PRIMARY KEY, user_id TEXT NOT NULL, token_hash TEXT NOT NULL UNIQUE,
    name TEXT NOT NULL, paired_at TEXT NOT NULL, used_at TEXT NOT NULL);
  -- user_id: NULL makes a new user.
  CREATE TABLE IF NOT EXISTS pairing_code (
    hash TEXT PRIMARY KEY, user_id TEXT, expires_at TEXT NOT NULL);
  CREATE TABLE IF NOT EXISTS wrong_guess (
    source TEXT PRIMARY KEY, since TEXT NOT NULL, guesses INTEGER NOT NULL);
  CREATE TABLE IF NOT EXISTS notice (
    id TEXT PRIMARY KEY, user_id TEXT NOT NULL, at TEXT NOT NULL, content_json TEXT NOT NULL);
  -- When everything goes that is left of a user: the backups of one who deleted the account, or a
  -- whole copy.
  CREATE TABLE IF NOT EXISTS user_deletion (user_id TEXT PRIMARY KEY, delete_at TEXT NOT NULL);
  CREATE TABLE IF NOT EXISTS operator_action (
    at TEXT NOT NULL, action TEXT NOT NULL, ids_json TEXT NOT NULL);`;

/**
 * One object for the whole server: users, their stores, tokens and codes, and what is due. It holds
 * no health data. Its alarm runs every hour, so whatever failed is tried again.
 */
export class Directory extends DurableObject<Env> {
  static {
    quiet(Directory);
  }

  readonly #sql = this.ctx.storage.sql;

  constructor(ctx: DurableObjectState, env: Env) {
    super(ctx, env);
    this.#sql.exec(TABLES);
    ctx.blockConcurrencyWhile(async () => {
      if ((await ctx.storage.getAlarm()) === null) await ctx.storage.setAlarm(Date.now() + HOUR);
    });
  }

  // MARK: Devices

  /** Trades a code for a token. A right code works, however many wrong ones came before it. */
  async pair(code: string, name: string, source: string) {
    const hash = sha256(code);
    const found = this.#findCode(hash);
    if (!found) return this.wrongGuess(source);
    const newStore = found.user_id === null ? crypto.randomUUID() : null;
    if (newStore) await this.#store(newStore).open();

    return this.ctx.storage.transactionSync(() => {
      // Another request may have used the code while the store was made.
      if (!this.#findCode(hash)) return this.wrongGuess(source);
      this.#sql.exec("DELETE FROM pairing_code WHERE hash = ?", hash);
      const now = time();
      const user = found.user_id ?? crypto.randomUUID();
      if (newStore) {
        this.#sql.exec("INSERT INTO user (id, store_id) VALUES (?, ?)", user, newStore);
        this.#addStore(newStore, user, null);
      }
      const token = randomBytes(32).toString("base64url");
      const device_id = crypto.randomUUID();
      this.#sql.exec(
        `INSERT INTO device (id, user_id, token_hash, name, paired_at, used_at)
         VALUES (?, ?, ?, ?, ?, ?)`,
        device_id,
        user,
        sha256(token),
        name,
        now,
        now,
      );
      this.#addNotice(user, { kind: "device_paired", device_id });
      return { token, device_id, store_id: newStore ?? this.#user(user)?.store_id ?? null };
    });
  }

  /** Counts a wrong code or operator key. Right ones never get here, so they are never refused. */
  wrongGuess(source: string): WrongGuess {
    const now = Date.now();
    const { guesses } = this.#sql
      .exec<{ guesses: number }>(
        `INSERT INTO wrong_guess (source, since, guesses) VALUES (?1, ?2, 1)
         ON CONFLICT (source) DO UPDATE SET
           guesses = iif(since <= ?3, 1, guesses + 1), since = iif(since <= ?3, ?2, since)
         RETURNING guesses`,
        source,
        time(now),
        time(now - WRONG_GUESS_WINDOW),
      )
      .one();
    return { error: guesses > MAX_WRONG_GUESSES ? "slow_down" : "wrong_guess" };
  }

  /** Whose token this is. `null` if it is wrong or revoked. */
  who(token: string): Caller | null {
    const [device] = this.#sql.exec<Omit<Caller, "notices"> & { used_at: string }>(
      `SELECT device.id AS device_id, user.id AS user_id, store_id, used_at,
              backup_at AS last_backup_at
       FROM device JOIN user ON user.id = user_id WHERE token_hash = ?`,
      sha256(token),
    );
    if (!device) return null;
    const { used_at, ...caller } = device;
    if (used_at < time(Date.now() - HOUR)) {
      this.#sql.exec("UPDATE device SET used_at = ? WHERE id = ?", time(), caller.device_id);
    }
    const notices = this.#sql
      .exec<{ id: string; at: string; content_json: string }>(
        "SELECT id, at, content_json FROM notice WHERE user_id = ? ORDER BY at",
        caller.user_id,
      )
      .toArray()
      .map(({ content_json, ...notice }) => ({ ...notice, ...JSON.parse(content_json) }));
    return { ...caller, notices };
  }

  devices(user: string) {
    return this.#sql
      .exec<{ id: string; name: string; paired_at: string; used_at: string }>(
        "SELECT id, name, paired_at, used_at FROM device WHERE user_id = ? ORDER BY paired_at",
        user,
      )
      .toArray();
  }

  /** Revokes one of the user's devices. `false` if they have no such device. */
  revoke(device: string, user: string): boolean {
    return this.#some("DELETE FROM device WHERE id = ? AND user_id = ? RETURNING id", device, user);
  }

  /**
   * Deletes everything of one user. Their tokens stop working at once. What can't be deleted now is
   * tried again every hour.
   */
  async deleteAccount(user_id: string) {
    const user = this.#user(user_id);
    // Without one, another of their devices was faster, and the date is set.
    if (user) {
      const days = user.copy_of ? 0 : this.env.BACKUP_DAYS_AFTER_DELETE; // A copy has no backups.
      this.ctx.storage.transactionSync(() => {
        this.#forget(user_id);
        this.#deleteUserAt(user_id, Date.now() + days * DAY);
      });
    }
    await this.#deleteWhatIsDue();
    const [backups] = this.#sql.exec<{ delete_at: string }>(
      "SELECT delete_at FROM user_deletion WHERE user_id = ?",
      user_id,
    );
    return {
      records_deleted: !this.#some("SELECT id FROM store WHERE user_id = ?", user_id),
      backups_deleted: !backups,
      backups_delete_at: backups?.delete_at ?? null,
    };
  }

  // MARK: Operator
  // None of these return a record. Each is written down before it starts.

  /** A code for an existing user, or a new one. */
  makeCode(user_id: string | null) {
    this.#trace("make_code", { user_id });
    if (user_id && !this.#user(user_id)) return refuse("no_such_user");
    const code = Array.from(randomBytes(CODE_LENGTH), (byte) => CODE_LETTERS[byte % 32]).join("");
    const expires_at = time(Date.now() + CODE_LIFETIME);
    this.#sql.exec(
      "INSERT INTO pairing_code (hash, user_id, expires_at) VALUES (?, ?, ?)",
      sha256(code),
      user_id,
      expires_at,
    );
    return { code, expires_at, user_id };
  }

  /** Backs up every user's current store now. */
  async backUpNow() {
    this.#trace("back_up", {});
    return await this.#backUp(this.#usersToBackUp());
  }

  /**
   * Fills a new store from a backup. The store in use isn't touched. The new one waits for
   * `switchStore`. Or as a copy, it gets a user of its own, to pair a phone with and look at it.
   * Nothing leads from a copy to the real user, and it goes when they delete their account.
   */
  async restore(backup: string, store_id: string, as_copy: boolean) {
    this.#trace("restore", { backup, store_id, as_copy });
    const user_id = backup.slice(0, backup.indexOf("/"));
    const isThere = await this.env.BACKUPS.head(backup);
    // From here until the store is noted, no other request comes in between.
    if (!isThere || this.#isBeingDeleted(user_id)) return refuse("no_such_backup");
    if (this.#findStore(store_id)) return refuse("store_not_empty");
    this.#addStore(store_id, user_id, Date.now() + RESTORE_LIMIT);

    const result = await this.#store(store_id)
      .fill(backup)
      .catch((error) => {
        logError("restore_failed", error);
        return refuse("restore_failed");
      });
    if ("error" in result && result.error === "store_not_empty") {
      // This store has data that we didn't put there, so only forget it.
      this.#sql.exec("DELETE FROM store WHERE id = ?", store_id);
      return result;
    }
    // Nothing writes to it any more. After more than an hour its row is gone, and comes back here to
    // be deleted with what was written since.
    const now = Date.now();
    const { delete_at } = this.#sql
      .exec<{ delete_at: string }>(
        `INSERT INTO store (id, user_id, made_at, ready, delete_at) VALUES (?1, ?2, ?3, 0, ?3)
         ON CONFLICT (id) DO UPDATE SET fill_until = NULL RETURNING delete_at`,
        store_id,
        user_id,
        time(now),
      )
      .one();
    if ("error" in result || delete_at <= time(now)) {
      await this.#dropStore(store_id);
      return "error" in result ? result : refuse("no_such_store");
    }
    return this.ctx.storage.transactionSync(() => {
      const spareUntil = now + SPARE_DAYS * DAY;
      this.#sql.exec(
        "UPDATE store SET ready = 1, delete_at = ? WHERE id = ?",
        time(spareUntil),
        store_id,
      );
      if (!as_copy) return { user_id, store_id, ...result };

      const copy = crypto.randomUUID();
      this.#sql.exec("UPDATE store SET user_id = ?, delete_at = NULL WHERE id = ?", copy, store_id);
      this.#sql.exec(
        "INSERT INTO user (id, store_id, copy_of) VALUES (?, ?, ?)",
        copy,
        store_id,
        user_id,
      );
      this.#deleteUserAt(copy, spareUntil);
      return { user_id: copy, store_id, ...result };
    });
  }

  /** Puts a restored store in use. The old one is kept for 30 days. */
  switchStore(user_id: string, store_id: string, replaces: string | null) {
    this.#trace("switch_store", { user_id, store_id, replaces });
    const store = this.#findStore(store_id);
    if (!store?.ready || store.user_id !== user_id) return refuse("no_such_store");
    // Nobody who deleted everything has a store in use.
    const current = this.#user(user_id)?.store_id ?? null;
    if (current !== replaces || store_id === replaces) {
      return { ...refuse("not_the_current_store"), store_id: current };
    }
    return this.ctx.storage.transactionSync(() => {
      this.#sql.exec(
        `INSERT INTO user (id, store_id) VALUES (?, ?)
         ON CONFLICT (id) DO UPDATE SET store_id = excluded.store_id`,
        user_id,
        store_id,
      );
      this.#sql.exec("UPDATE store SET delete_at = NULL WHERE id = ?", store_id);
      // Someone who had deleted everything is back, so their backups stay.
      this.#sql.exec("DELETE FROM user_deletion WHERE user_id = ?", user_id);
      const delete_at = time(Date.now() + SPARE_DAYS * DAY);
      if (replaces) {
        this.#sql.exec("UPDATE store SET delete_at = ? WHERE id = ?", delete_at, replaces);
      }
      return { user_id, store_id, old_store_delete_at: replaces && delete_at };
    });
  }

  /** Deletes a store that isn't in use, or a copy with everything around it. */
  async deleteStore(store_id: string) {
    this.#trace("delete_store", { store_id });
    const store = this.#findStore(store_id);
    if (!store) return refuse("no_such_store");
    const user = this.#user(store.user_id);
    if (user?.store_id !== store_id) await this.#dropStore(store_id);
    else if (user.copy_of) await this.deleteAccount(user.id);
    else return refuse("is_the_current_store");
    return { deleted: !this.#findStore(store_id) };
  }

  revokeAny(device_id: string) {
    this.#trace("revoke_device", { device_id });
    return this.#some("DELETE FROM device WHERE id = ? RETURNING id", device_id)
      ? { revoked: true }
      : refuse("no_such_device");
  }

  /**
   * The IDs and dates an operator needs for the other commands, and what was done lately. It has
   * everyone with something left, so also someone whose delete can still be undone: with no store in
   * use, the date when the rest goes, and the backups to restore from.
   */
  async status() {
    this.#trace("status", {});
    const rows = (query: string, ...values: string[]) => this.#sql.exec(query, ...values).toArray();
    const users = this.#sql.exec<Pick<User, "id"> & Record<string, string | null>>(
      `SELECT everyone.id, store_id, copy_of, delete_at
       FROM (SELECT id FROM user UNION SELECT user_id FROM user_deletion
             UNION SELECT user_id FROM store) AS everyone
       LEFT JOIN user ON user.id = everyone.id
       LEFT JOIN user_deletion ON user_id = everyone.id ORDER BY everyone.id`,
    );
    return {
      users: await Promise.all(
        users.toArray().map(async ({ id, ...user }) => ({
          user_id: id,
          ...user,
          stores: rows("SELECT id, made_at, ready, delete_at FROM store WHERE user_id = ?", id),
          devices: rows("SELECT id, name, paired_at, used_at FROM device WHERE user_id = ?", id),
          backups: (await this.#backupsOf(id)).map(({ key, size, customMetadata }) => ({
            backup: key,
            store_id: customMetadata?.store_id,
            records: Number(customMetadata?.records),
            bytes: size,
          })),
        })),
      ),
      actions: rows("SELECT at, action, ids_json FROM operator_action ORDER BY at DESC LIMIT 50"),
    };
  }

  // MARK: Every hour

  /** When every store was last backed up. */
  health(): { last_backup_at: string | null } {
    return { last_backup_at: this.#allBackedUpAt };
  }

  override async alarm(): Promise<void> {
    const old = (ms: number) => time(Date.now() - ms);
    try {
      this.#sql.exec("DELETE FROM pairing_code WHERE expires_at <= ?", time());
      this.#sql.exec("DELETE FROM wrong_guess WHERE since <= ?", old(WRONG_GUESS_WINDOW));
      this.#sql.exec("DELETE FROM notice WHERE at <= ?", old(NOTICE_DAYS * DAY));
      await this.#deleteWhatIsDue();
      const due = time(lastBackupHour(Date.now()));
      const users = this.#usersToBackUp().filter(({ backup_at }) => (backup_at ?? "") < due);
      if (users.length || (this.#allBackedUpAt ?? "") < due) await this.#backUp(users);
    } catch (error) {
      logError("alarm_failed", error);
    }
    await this.ctx.storage.setAlarm(Date.now() + HOUR);
  }

  get #allBackedUpAt(): string | null {
    return this.ctx.storage.kv.get<string>("all_backed_up_at") ?? null;
  }

  async #backUp(users: User[]): Promise<{ backups: SavedBackup[]; failed: number }> {
    const backups: SavedBackup[] = [];
    let failed = 0;
    for (const { id: user_id, store_id } of users) {
      const started = Date.now();
      const ids = { user_id, store_id };
      try {
        const backup = `${user_id}/${stamp(started)}.json`;
        const facts = await this.#store(store_id).backUp(backup, store_id);
        // Deleted or switched while it ran. `UserStore.wipe` made sure it leaves nothing behind.
        const user = this.#user(user_id);
        if (user?.store_id !== store_id) continue;
        if (!facts) throw new Error("the store in use has lost its data");
        this.#noteBackup(user, facts.records);
        log("backup", { ...ids, ...facts, ms: Date.now() - started });
        backups.push({ user_id, store_id, backup, ...facts });
        await this.#deleteOldBackups(user_id).catch((error) =>
          logError("old_backups_failed", error),
        );
      } catch (error) {
        failed += 1;
        logError("backup_failed", error);
      }
    }
    if (!failed) this.ctx.storage.kv.put("all_backed_up_at", time());
    return { backups, failed };
  }

  #noteBackup({ id, backup_records }: User, records: number): void {
    // Deleted records count too, so the number only drops if some were lost or an older copy is in
    // use.
    if (backup_records !== null && records < backup_records) {
      this.#addNotice(id, { kind: "records_dropped", from: backup_records, to: records });
    }
    this.#sql.exec(
      "UPDATE user SET backup_at = ?, backup_records = ? WHERE id = ?",
      time(),
      records,
      id,
    );
  }

  /** Runs only after a new backup was saved, so if backups stop, the last ones stay. */
  async #deleteOldBackups(user_id: string): Promise<void> {
    const oldest = `${user_id}/${stamp(Date.now() - BACKUP_DAYS * DAY)}`;
    const keys = (await this.#backupsOf(user_id)).map(({ key }) => key).filter((k) => k < oldest);
    if (keys.length) await this.env.BACKUPS.delete(keys);
  }

  /** Deletes the stores and backups whose time has come. Safe to run twice or to stop halfway. */
  async #deleteWhatIsDue(): Promise<void> {
    const attempt = async (
      event: string,
      ids: Record<string, string>,
      job: () => Promise<void>,
    ) => {
      try {
        await job();
        log(event, ids);
      } catch (error) {
        logError(`${event}_failed`, error);
      }
    };
    // Read once. Who is due only a moment later waits for the next run, because the stores go first.
    const users = this.#sql
      .exec<{ id: string }>("SELECT user_id AS id FROM user_deletion WHERE delete_at <= ?", time())
      .toArray();
    // An operator may have restored something since the user deleted everything. It goes too.
    for (const { id } of users) this.#forget(id);

    const stores = this.#sql.exec<{ id: string }>(
      "SELECT id FROM store WHERE delete_at <= ?",
      time(),
    );
    for (const { id: store_id } of stores.toArray()) {
      // Asks again, because the operator can put it back in use while another one is deleted.
      const isDue = this.#some(
        "UPDATE store SET ready = 0 WHERE id = ? AND delete_at <= ? RETURNING id",
        store_id,
        time(),
      );
      if (!isDue) continue;
      await attempt("store_deleted", { store_id }, async () => {
        await this.#store(store_id).wipe();
        this.#sql.exec(
          "DELETE FROM store WHERE id = ? AND coalesce(fill_until, '') <= ?",
          store_id,
          time(),
        );
      });
    }
    for (const { id: user_id } of users) {
      // One of their stores could still be writing a backup, or a restore be filling it.
      if (this.#some("SELECT id FROM store WHERE user_id = ?", user_id)) continue;
      await attempt("user_deleted", { user_id }, async () => {
        const keys = (await this.#backupsOf(user_id)).map(({ key }) => key);
        for (let i = 0; i < keys.length; i += 1000) {
          await this.env.BACKUPS.delete(keys.slice(i, i + 1000));
        }
        this.#sql.exec("DELETE FROM user_deletion WHERE user_id = ?", user_id);
      });
    }
  }

  // MARK: Rows

  #store(id: string): DurableObjectStub<UserStore> {
    return this.env.STORES.getByName(id);
  }

  #user(id: string): User | undefined {
    return this.#sql.exec<User>("SELECT * FROM user WHERE id = ?", id).toArray()[0];
  }

  #usersToBackUp(): User[] {
    return this.#sql.exec<User>("SELECT * FROM user WHERE copy_of IS NULL").toArray();
  }

  #findStore(id: string) {
    return this.#sql
      .exec<{ user_id: string; ready: number }>("SELECT user_id, ready FROM store WHERE id = ?", id)
      .toArray()[0];
  }

  #findCode(hash: string) {
    return this.#sql
      .exec<{ user_id: string | null }>(
        "SELECT user_id FROM pairing_code WHERE hash = ? AND expires_at > ?",
        hash,
        time(),
      )
      .toArray()[0];
  }

  /** With a date it is still to be filled, and goes then if that doesn't work out. */
  #addStore(id: string, user_id: string, fill_until: number | null): void {
    this.#sql.exec(
      `INSERT INTO store (id, user_id, made_at, ready, delete_at, fill_until)
       VALUES (?1, ?2, ?3, ?4, ?5, ?5)`,
      id,
      user_id,
      time(),
      fill_until ? 0 : 1,
      fill_until && time(fill_until),
    );
  }

  async #dropStore(id: string): Promise<void> {
    this.#sql.exec("UPDATE store SET ready = 0, delete_at = ? WHERE id = ?", time(), id);
    await this.#deleteWhatIsDue();
  }

  /** From here on nobody can reach any store of this user, or a copy of one. */
  #forget(user_id: string): void {
    const copies = "SELECT id FROM user WHERE copy_of = ?1";
    const all = `user_id IN (SELECT ?1 UNION ${copies})`;
    this.ctx.storage.transactionSync(() => {
      for (const table of ["device", "pairing_code", "notice"]) {
        this.#sql.exec(`DELETE FROM ${table} WHERE ${all}`, user_id);
      }
      this.#sql.exec(`DELETE FROM user_deletion WHERE user_id IN (${copies})`, user_id);
      // Under the user's own ID, so the delete isn't done before the copies are gone too.
      this.#sql.exec(
        `UPDATE store SET user_id = ?1, ready = 0, delete_at = ?2 WHERE ${all}`,
        user_id,
        time(),
      );
      this.#sql.exec("DELETE FROM user WHERE id = ?1 OR copy_of = ?1", user_id);
    });
  }

  #deleteUserAt(user_id: string, at: number): void {
    this.#sql.exec(
      "INSERT OR REPLACE INTO user_deletion (user_id, delete_at) VALUES (?, ?)",
      user_id,
      time(at),
    );
  }

  /** Whether everything of this user goes now, backups included. */
  #isBeingDeleted(user_id: string): boolean {
    const query = "SELECT user_id FROM user_deletion WHERE user_id = ? AND delete_at <= ?";
    return this.#some(query, user_id, time());
  }

  #addNotice(user_id: string, content: NoticeContent): void {
    this.#sql.exec(
      "INSERT INTO notice (id, user_id, at, content_json) VALUES (?, ?, ?, ?)",
      crypto.randomUUID(),
      user_id,
      time(),
      JSON.stringify(content),
    );
  }

  #trace(action: string, ids: Record<string, string | boolean | null>): void {
    this.#sql.exec(
      "INSERT INTO operator_action (at, action, ids_json) VALUES (?, ?, ?)",
      time(),
      action,
      JSON.stringify(ids),
    );
    log("operator", { action, ...ids });
  }

  async #backupsOf(user_id: string): Promise<R2Object[]> {
    const objects: R2Object[] = [];
    let cursor: string | undefined;
    do {
      const page = await this.env.BACKUPS.list({
        prefix: `${user_id}/`,
        include: ["customMetadata"],
        ...(cursor && { cursor }),
      });
      objects.push(...page.objects);
      cursor = page.truncated ? page.cursor : undefined;
    } while (cursor);
    return objects;
  }

  #some(query: string, ...values: string[]): boolean {
    return this.#sql.exec(query, ...values).toArray().length > 0;
  }
}

type User = {
  id: string;
  store_id: string;
  copy_of: string | null;
  backup_at: string | null;
  backup_records: number | null;
};

function refuse<Code extends string>(error: Code): Refusal<Code> {
  return { error };
}

/** The last time it was 08:00 UTC. */
function lastBackupHour(now: number): number {
  return Math.floor((now - BACKUP_HOUR_UTC * HOUR) / DAY) * DAY + BACKUP_HOUR_UTC * HOUR;
}

function time(ms = Date.now()): string {
  return new Date(ms).toISOString();
}

/** A time for a file name. Sorts by age. */
function stamp(ms: number): string {
  return time(ms).replace(/[-:.]/g, "");
}

function sha256(text: string): string {
  return createHash("sha256").update(text).digest("hex");
}
