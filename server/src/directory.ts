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

/** Wrong codes and operator keys within 10 minutes, before the answer becomes "slow down". */
const WRONG_GUESSES = { window: 10 * MINUTE, perSource: 10, total: 1000 };

/** 3 or 4 AM in New York. */
const BACKUP_HOUR_UTC = 8;
const BACKUP_DAYS = 30;
const OLD_STORE_DAYS = 30;
const NOTICE_DAYS = 30;

/** Who a token belongs to, and where their records are. */
export type Caller = {
  user_id: string;
  device_id: string;
  store_id: string;
  /** Paired with one restored store, to look at it. It has no say over the user's account. */
  is_guest: boolean;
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
  -- store_id: the current store. NULL after a restore for someone who had deleted everything.
  CREATE TABLE IF NOT EXISTS user (
    id TEXT PRIMARY KEY, store_id TEXT, backup_at TEXT, backup_records INTEGER);
  -- ready: 0 while a restore fills it, and from the moment it is to be deleted.
  CREATE TABLE IF NOT EXISTS store (
    id TEXT PRIMARY KEY, user_id TEXT NOT NULL, made_at TEXT NOT NULL, ready INTEGER NOT NULL,
    delete_at TEXT);
  -- store_id: only for a device that was paired with one restored store.
  CREATE TABLE IF NOT EXISTS device (
    id TEXT PRIMARY KEY, user_id TEXT NOT NULL, store_id TEXT, token_hash TEXT NOT NULL UNIQUE,
    name TEXT NOT NULL, paired_at TEXT NOT NULL, used_at TEXT NOT NULL);
  -- user_id: NULL makes a new user.
  CREATE TABLE IF NOT EXISTS pairing_code (
    hash TEXT PRIMARY KEY, user_id TEXT, store_id TEXT, expires_at TEXT NOT NULL);
  CREATE TABLE IF NOT EXISTS wrong_guess (at TEXT NOT NULL, source TEXT NOT NULL);
  CREATE TABLE IF NOT EXISTS notice (
    id TEXT PRIMARY KEY, user_id TEXT NOT NULL, at TEXT NOT NULL, content_json TEXT NOT NULL);
  -- Users who deleted everything and whose backups are still there.
  CREATE TABLE IF NOT EXISTS backup_deletion (user_id TEXT PRIMARY KEY, delete_at TEXT NOT NULL);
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
        this.#addStore(newStore, user, { ready: true });
      }
      const token = randomBytes(32).toString("base64url");
      const device_id = crypto.randomUUID();
      this.#sql.exec(
        `INSERT INTO device (id, user_id, store_id, token_hash, name, paired_at, used_at)
         VALUES (?, ?, ?, ?, ?, ?, ?)`,
        device_id,
        user,
        found.store_id,
        sha256(token),
        name,
        now,
        now,
      );
      this.#addNotice(user, { kind: "device_paired", device_id });
      const store_id = found.store_id ?? this.#user(user)?.store_id ?? null;
      return { token, device_id, store_id };
    });
  }

  /** Counts a wrong code or operator key. Right ones never get here, so they are never refused. */
  wrongGuess(source: string): WrongGuess {
    const now = Date.now();
    this.#sql.exec("DELETE FROM wrong_guess WHERE at <= ?", time(now - WRONG_GUESSES.window));
    const { total, mine } = this.#sql
      .exec<{ total: number; mine: number }>(
        "SELECT count(*) AS total, coalesce(sum(source = ?), 0) AS mine FROM wrong_guess",
        source,
      )
      .one();
    if (mine >= WRONG_GUESSES.perSource || total >= WRONG_GUESSES.total) {
      return { error: "slow_down" };
    }
    this.#sql.exec("INSERT INTO wrong_guess (at, source) VALUES (?, ?)", time(now), source);
    return { error: "wrong_guess" };
  }

  /** Whose token this is. `null` if it is wrong or revoked, or its store is gone. */
  who(token: string): Caller | null {
    const [device] = this.#sql.exec<{
      device_id: string;
      user_id: string;
      only_store: string | null;
      store_id: string;
      used_at: string;
      last_backup_at: string | null;
    }>(
      `SELECT device.id AS device_id, device.user_id, device.store_id AS only_store,
              store.id AS store_id, used_at, backup_at AS last_backup_at
       FROM device JOIN user ON user.id = device.user_id
       JOIN store ON store.id = coalesce(device.store_id, user.store_id) AND store.ready
       WHERE token_hash = ?`,
      sha256(token),
    );
    if (!device) return null;
    const { only_store, used_at, ...caller } = device;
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
    return { ...caller, is_guest: only_store !== null, notices };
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
  async deleteAccount(user: string) {
    const now = Date.now();
    this.ctx.storage.transactionSync(() => {
      this.#forget(user);
      this.#sql.exec(
        "INSERT OR REPLACE INTO backup_deletion (user_id, delete_at) VALUES (?, ?)",
        user,
        time(now + this.env.BACKUP_DAYS_AFTER_DELETE * DAY),
      );
    });
    await this.#deleteWhatIsDue();
    const [backups] = this.#sql.exec<{ delete_at: string }>(
      "SELECT delete_at FROM backup_deletion WHERE user_id = ?",
      user,
    );
    return {
      records_deleted: !this.#some("SELECT id FROM store WHERE user_id = ?", user),
      backups_deleted: !backups,
      backups_delete_at: backups?.delete_at ?? null,
    };
  }

  // MARK: Operator
  // None of these return a record. Each is written down before it starts.

  /** A code for a new user, an existing one, or a device that sees only one restored store. */
  makeCode(target: { user_id?: string; store_id?: string }) {
    this.#trace("make_code", target);
    let { user_id = null, store_id = null }: { user_id?: string | null; store_id?: string | null } =
      target;
    if (store_id) {
      const store = this.#findStore(store_id);
      if (!store?.ready || (user_id && user_id !== store.user_id)) return refuse("no_such_store");
      user_id = store.user_id;
    }
    if (user_id) {
      const user = this.#user(user_id);
      if (!user) return refuse("no_such_user");
      if (user.store_id === store_id) store_id = null;
      else if (!store_id && !user.store_id) return refuse("no_current_store");
    }
    const code = Array.from(randomBytes(CODE_LENGTH), (byte) => CODE_LETTERS[byte % 32]).join("");
    const expires_at = time(Date.now() + CODE_LIFETIME);
    this.#sql.exec(
      "INSERT INTO pairing_code (hash, user_id, store_id, expires_at) VALUES (?, ?, ?, ?)",
      sha256(code),
      user_id,
      store_id,
      expires_at,
    );
    return { code, expires_at, user_id, store_id };
  }

  /** Backs up every user's current store now. */
  async backUpNow() {
    this.#trace("back_up", {});
    return await this.#backUp(this.#usersWithStore());
  }

  /** Fills a new store from a backup. The user's current store isn't touched. */
  async restore(backup: string, store_id: string) {
    this.#trace("restore", { backup, store_id });
    if (this.#findStore(store_id)) return refuse("store_not_empty");
    const user_id = backup.slice(0, backup.indexOf("/"));
    if (!(await this.env.BACKUPS.head(backup))) return refuse("no_such_backup");
    this.#sql.exec("INSERT OR IGNORE INTO user (id) VALUES (?)", user_id);
    this.#addStore(store_id, user_id, { ready: false });

    const result = await this.#store(store_id)
      .fill(backup)
      .catch((error) => {
        logError("restore_failed", error);
        return refuse("bad_backup");
      });
    if ("error" in result) {
      // Someone else's data may be in there, so only forget this store. Its own is wiped.
      if (result.error === "store_not_empty") {
        this.#sql.exec("DELETE FROM store WHERE id = ?", store_id);
      } else {
        this.#markForDeletion(store_id, Date.now());
        await this.#deleteWhatIsDue();
      }
      return result;
    }
    const isThere = this.#some(
      "UPDATE store SET ready = 1 WHERE id = ? AND delete_at IS NULL RETURNING id",
      store_id,
    );
    return isThere ? { user_id, store_id, ...result } : refuse("no_such_user");
  }

  /** Makes a restored store the current one. The old one is kept for 30 days. */
  switchStore(user_id: string, store_id: string, replaces: string | null) {
    this.#trace("switch_store", { user_id, store_id, replaces });
    const user = this.#user(user_id);
    if (!user) return refuse("no_such_user");
    const store = this.#findStore(store_id);
    if (!store?.ready || store.user_id !== user_id) return refuse("no_such_store");
    if (user.store_id !== replaces || store_id === replaces) {
      return { ...refuse("not_the_current_store"), store_id: user.store_id };
    }
    return this.ctx.storage.transactionSync(() => {
      this.#sql.exec("UPDATE user SET store_id = ? WHERE id = ?", store_id, user_id);
      this.#sql.exec("UPDATE store SET delete_at = NULL WHERE id = ?", store_id);
      // Someone who had deleted everything is back, so their backups stay.
      this.#sql.exec("DELETE FROM backup_deletion WHERE user_id = ?", user_id);
      const delete_at = time(Date.now() + OLD_STORE_DAYS * DAY);
      if (replaces) {
        this.#sql.exec("UPDATE store SET delete_at = ? WHERE id = ?", delete_at, replaces);
      }
      return { user_id, store_id, old_store_delete_at: replaces && delete_at };
    });
  }

  async deleteStore(store_id: string) {
    this.#trace("delete_store", { store_id });
    const store = this.#findStore(store_id);
    if (!store) return refuse("no_such_store");
    if (this.#user(store.user_id)?.store_id === store_id) return refuse("is_the_current_store");
    this.#markForDeletion(store_id, Date.now());
    await this.#deleteWhatIsDue();
    return { deleted: !this.#findStore(store_id) };
  }

  revokeAny(device_id: string) {
    this.#trace("revoke_device", { device_id });
    return this.#some("DELETE FROM device WHERE id = ? RETURNING id", device_id)
      ? { revoked: true }
      : refuse("no_such_device");
  }

  /** The IDs and dates an operator needs for the other commands, and what was done lately. */
  async status() {
    this.#trace("status", {});
    const rows = (query: string, ...values: string[]) => this.#sql.exec(query, ...values).toArray();
    const users = this.#sql.exec<User>("SELECT * FROM user ORDER BY id").toArray();
    return {
      users: await Promise.all(
        users.map(async ({ id, store_id }) => ({
          user_id: id,
          store_id,
          stores: rows("SELECT id, made_at, ready, delete_at FROM store WHERE user_id = ?", id),
          devices: rows(
            "SELECT id, name, store_id, paired_at, used_at FROM device WHERE user_id = ?",
            id,
          ),
          backups: (await this.#backupsOf(id)).map(({ key, size, customMetadata }) => ({
            backup: key,
            store_id: customMetadata?.store_id,
            records: Number(customMetadata?.records),
            bytes: size,
          })),
        })),
      ),
      backups_to_delete: rows("SELECT user_id, delete_at FROM backup_deletion"),
      wrong_guesses: rows("SELECT at FROM wrong_guess").length,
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
      this.#sql.exec("DELETE FROM wrong_guess WHERE at <= ?", old(WRONG_GUESSES.window));
      this.#sql.exec("DELETE FROM notice WHERE at <= ?", old(NOTICE_DAYS * DAY));
      await this.#deleteWhatIsDue();
      const due = time(lastBackupHour(Date.now()));
      const users = this.#usersWithStore().filter(({ backup_at }) => (backup_at ?? "") < due);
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
        if (!store_id) continue;
        const backup = `${user_id}/${stamp(started)}.json`;
        const facts = await this.#store(store_id).backUp(backup, store_id);
        // Deleted or switched while it ran. `UserStore.wipe` made sure it leaves nothing behind.
        if (!facts || !this.#noteBackup(user_id, store_id, facts.records)) continue;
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

  /** `false` if this is no longer the user's current store. */
  #noteBackup(user_id: string, store_id: string, records: number): boolean {
    const user = this.#user(user_id);
    if (user?.store_id !== store_id) return false;
    // Deleted records count too, so the number only drops if some were lost or an older copy is in
    // use.
    if (user.backup_records !== null && records < user.backup_records) {
      this.#addNotice(user_id, { kind: "records_dropped", from: user.backup_records, to: records });
    }
    this.#sql.exec(
      "UPDATE user SET backup_at = ?, backup_records = ? WHERE id = ?",
      time(),
      records,
      user_id,
    );
    return true;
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
    // An operator may have restored a copy since the user deleted everything. It goes too.
    const deleted = this.#sql.exec<{ user_id: string }>(
      "SELECT user_id FROM backup_deletion WHERE delete_at <= ?",
      time(),
    );
    for (const { user_id } of deleted.toArray()) this.#forget(user_id);

    const stores = this.#sql.exec<{ id: string }>(
      "SELECT id FROM store WHERE delete_at <= ?",
      time(),
    );
    for (const { id: store_id } of stores.toArray()) {
      this.#markForDeletion(store_id, Date.now());
      await attempt("store_deleted", { store_id }, async () => {
        await this.#store(store_id).wipe();
        this.#sql.exec("DELETE FROM store WHERE id = ?", store_id);
      });
    }
    // Only once the user's stores are gone, because one of them could still be writing a backup.
    const users = this.#sql.exec<{ user_id: string }>(
      `SELECT user_id FROM backup_deletion WHERE delete_at <= ?1
       AND user_id NOT IN (SELECT user_id FROM store WHERE delete_at <= ?1)`,
      time(),
    );
    for (const { user_id } of users.toArray()) {
      await attempt("backups_deleted", { user_id }, async () => {
        const keys = (await this.#backupsOf(user_id)).map(({ key }) => key);
        for (let i = 0; i < keys.length; i += 1000) {
          await this.env.BACKUPS.delete(keys.slice(i, i + 1000));
        }
        this.#sql.exec("DELETE FROM backup_deletion WHERE user_id = ?", user_id);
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

  #usersWithStore(): User[] {
    return this.#sql.exec<User>("SELECT * FROM user WHERE store_id IS NOT NULL").toArray();
  }

  #findStore(id: string) {
    return this.#sql
      .exec<{ user_id: string; ready: number }>("SELECT user_id, ready FROM store WHERE id = ?", id)
      .toArray()[0];
  }

  #findCode(hash: string) {
    return this.#sql
      .exec<{ user_id: string | null; store_id: string | null }>(
        "SELECT user_id, store_id FROM pairing_code WHERE hash = ? AND expires_at > ?",
        hash,
        time(),
      )
      .toArray()[0];
  }

  #addStore(id: string, user_id: string, { ready }: { ready: boolean }): void {
    this.#sql.exec(
      "INSERT INTO store (id, user_id, made_at, ready) VALUES (?, ?, ?, ?)",
      id,
      user_id,
      time(),
      ready ? 1 : 0,
    );
  }

  /** From here on nobody can reach any store of this user. */
  #forget(user_id: string): void {
    this.ctx.storage.transactionSync(() => {
      for (const table of ["device", "pairing_code", "notice"]) {
        this.#sql.exec(`DELETE FROM ${table} WHERE user_id = ?`, user_id);
      }
      this.#sql.exec("DELETE FROM user WHERE id = ?", user_id);
      this.#sql.exec(
        "UPDATE store SET ready = 0, delete_at = ? WHERE user_id = ?",
        time(),
        user_id,
      );
    });
  }

  /** From here on nobody can reach the store. */
  #markForDeletion(id: string, at: number): void {
    this.ctx.storage.transactionSync(() => {
      this.#sql.exec("UPDATE store SET ready = 0, delete_at = ? WHERE id = ?", time(at), id);
      this.#sql.exec("DELETE FROM device WHERE store_id = ?", id);
      this.#sql.exec("DELETE FROM pairing_code WHERE store_id = ?", id);
    });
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

  #trace(action: string, ids: Record<string, string | null | undefined>): void {
    this.#sql.exec(
      "INSERT INTO operator_action (at, action, ids_json) VALUES (?, ?, ?)",
      time(),
      action,
      JSON.stringify(ids),
    );
    log("operator", { action, ...(ids as Record<string, string | null>) });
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
  store_id: string | null;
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
