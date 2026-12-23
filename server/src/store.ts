import { DurableObject } from "cloudflare:workers";
import { createHash } from "node:crypto";
import { parseJson } from "./http";
import { quiet } from "./log";
import {
  canonical,
  isSame,
  mayReplace,
  type Refused,
  readRecord,
  recordText,
  type StoredRecord,
} from "./records";

export const MAX_CHANGES = 500;
/**
 * An answer to a sync stops adding new records past this, and also copies for stale changes. The
 * phone asks for the rest. An answer over 32 MiB can't leave the object.
 */
export const PAGE_CHARS = 4 * 1024 * 1024;
const CHUNK_CHARS = 256 * 1024;

const FORMAT = "training-app-export";
const FILE_START = `{"format":"${FORMAT}","version":1,"records":[`;
const FILE_END = "]}";

type Row = StoredRecord & { version: number };
/** What a file holds: how many records, its size, and the SHA-256 of its bytes. */
export type FileFacts = { records: number; bytes: number; sha256: string };
/** What the app is told along with its records. */
export type Extras = { store_id: string; last_backup_at: string | null; notices: unknown[] };
type SyncCounts = { saved: number; stale: number; refused: number; sent: number };
export type SyncResult =
  | { text: string; counts: SyncCounts }
  | { error: "store_changed" }
  | { error: "bad_request"; at: string };

/**
 * Everything about one user. Its name is a random store ID, so that a restore can fill a new one
 * beside it. Tokens and users are in `Directory`, which decides who gets here.
 *
 * An object that was never opened, or was wiped, answers `null` to everything and stays empty. So a
 * request that was under way during a delete can't leave data behind.
 */
export class UserStore extends DurableObject<Env> {
  static {
    quiet(UserStore);
  }

  readonly #sql = this.ctx.storage.sql;
  readonly #backups = new Set<Promise<unknown>>();

  constructor(ctx: DurableObjectState, env: Env) {
    super(ctx, env);
    if (this.#state) this.#createTables();
  }

  /** Makes an empty store. */
  open(): void {
    if (this.#state) return;
    this.#createTables();
    this.#state = "ready";
  }

  /** Takes in what the device changed, and returns what is newer than its cursor. */
  sync(body: string, extras: Extras): SyncResult | null {
    if (this.#state !== "ready") return null;
    const request = readSync(body);
    if ("error" in request) return request;
    const before = this.#lastVersion;
    // A cursor from another store means nothing here, and neither does one this store never gave.
    if (request.store_id !== extras.store_id || request.cursor > before) {
      return { error: "store_changed" };
    }

    const counts = { saved: 0, stale: 0, refused: 0, sent: 0 };
    const copies = { chars: 0 };
    const results = this.ctx.storage.transactionSync(() =>
      request.changes.map((change) => this.#apply(change, counts, copies)),
    );

    const newer: string[] = [];
    let cursor = request.cursor;
    let size = 0;
    let more = false;
    for (const row of this.#sql.exec<Row>(
      "SELECT * FROM record WHERE version > ? AND version <= ? ORDER BY version",
      request.cursor,
      before,
    )) {
      if (newer.length === MAX_CHANGES || size > PAGE_CHARS) {
        more = true;
        break;
      }
      const text = `{"version":${row.version},"record":${recordText(row)}}`;
      newer.push(text);
      size += text.length;
      cursor = row.version;
    }
    counts.sent = newer.length;
    const text = `${JSON.stringify({
      ...extras,
      cursor: more ? cursor : this.#lastVersion,
      more,
    }).slice(0, -1)},"results":[${results.join()}],"changes":[${newer.join()}]}`;
    return { text, counts };
  }

  /** The export file. */
  export(): Response | null {
    if (this.#state !== "ready") return null;
    const facts = this.#facts();
    const { readable, writable } = new FixedLengthStream(facts.bytes);
    // Fails if the device stops reading, which is nothing to act on.
    this.ctx.waitUntil(this.#write(writable, facts).catch(() => {}));
    return new Response(readable, { headers: { "content-type": "application/json" } });
  }

  /** Writes the export file to a new object in R2. Never replaces one. */
  async backUp(key: string, storeId: string): Promise<FileFacts | null> {
    if (this.#state !== "ready") return null;
    const backup = this.#save(key, storeId);
    this.#backups.add(backup);
    try {
      return await backup;
    } finally {
      this.#backups.delete(backup);
    }
  }

  /** Fills this store from a backup, and checks that it gives the same file again. */
  async fill(key: string): Promise<FileFacts | { error: "store_not_empty" | "bad_backup" }> {
    if (this.#state) return { error: "store_not_empty" };
    this.#createTables();
    this.#state = "filling";
    const backup = await this.env.BACKUPS.get(key);
    if (!backup) return { error: "bad_backup" };
    let version = 0;
    let place: "start" | "records" | "end" = "start";
    for await (const line of lines(backup.body)) {
      if (place === "start" && line === FILE_START) place = "records";
      else if (place === "records" && line === FILE_END) place = "end";
      else if (place === "records") {
        // Its schemas were checked when it came in. The checksum below covers the rest, and an old
        // backup must stay readable if a schema gets stricter.
        const record = parseJson(line.replace(/,$/, "")) as StoredRecord | undefined;
        if (!record?.kind) return { error: "bad_backup" };
        version += 1;
        const body = "body" in record ? canonical(record.body) : null;
        this.#put({ ...record, body }, version);
      } else return { error: "bad_backup" };
    }
    const facts = this.#facts();
    const { records, sha256 } = backup.customMetadata ?? {};
    if (place !== "end" || facts.sha256 !== sha256 || String(facts.records) !== records) {
      return { error: "bad_backup" };
    }
    this.#state = "ready";
    return facts;
  }

  /** Removes everything. A backup under way finishes first, so that it can be deleted after this. */
  async wipe(): Promise<void> {
    while (this.#backups.size) await Promise.allSettled(this.#backups);
    await this.ctx.storage.deleteAll();
  }

  get #state(): "ready" | "filling" | undefined {
    return this.ctx.storage.kv.get("state");
  }

  set #state(state: "ready" | "filling") {
    this.ctx.storage.kv.put("state", state);
  }

  #createTables(): void {
    // `version` counts up over the whole store. It is the cursor too: each change gets the next one.
    this.#sql.exec(`
      CREATE TABLE IF NOT EXISTS record (
        kind TEXT NOT NULL, id TEXT NOT NULL, version INTEGER NOT NULL UNIQUE,
        schema INTEGER NOT NULL, edited_at TEXT NOT NULL, device_id TEXT NOT NULL, body TEXT,
        PRIMARY KEY (kind, id))`);
  }

  get #lastVersion(): number {
    return this.#sql.exec<{ v: number }>("SELECT coalesce(max(version), 0) AS v FROM record").one()
      .v;
  }

  #apply({ base_version, record }: Change, counts: SyncCounts, copies: { chars: number }): string {
    const next = readRecord(record);
    if ("reason" in next) {
      counts.refused += 1;
      return JSON.stringify({ status: "refused", ...next } satisfies { status: string } & Refused);
    }
    const [old] = this.#sql.exec<Row>(
      "SELECT * FROM record WHERE kind = ? AND id = ?",
      next.kind,
      next.id,
    );
    if (old && !isSame(old, next) && (old.version !== base_version || !mayReplace(next, old))) {
      counts.stale += 1;
      // No version either. With it the phone could write over a record that it never saw.
      if (copies.chars > PAGE_CHARS) return `{"status":"stale"}`;
      const copy = recordText(old);
      copies.chars += copy.length;
      return `{"status":"stale","version":${old.version},"record":${copy}}`;
    }
    counts.saved += 1;
    if (old && isSame(old, next)) return `{"status":"saved","version":${old.version}}`;
    const version = this.#lastVersion + 1;
    this.#put(next, version);
    return `{"status":"saved","version":${version}}`;
  }

  #put(record: StoredRecord, version: number): void {
    this.#sql.exec(
      `INSERT OR REPLACE INTO record (kind, id, version, schema, edited_at, device_id, body)
       VALUES (?, ?, ?, ?, ?, ?, ?)`,
      record.kind,
      record.id,
      version,
      record.schema,
      record.edited_at,
      record.device_id,
      record.body,
    );
  }

  /** The export file in parts. See schemas/README.md. */
  *#file(): Generator<{ bytes: Uint8Array; records: number }> {
    const encoder = new TextEncoder();
    let text = FILE_START;
    let between = "\n";
    let last = { kind: "", id: "" };
    for (let done = false; !done; ) {
      done = true;
      let records = 0;
      for (const row of this.#sql.exec<Row>(
        "SELECT * FROM record WHERE (kind, id) > (?, ?) ORDER BY kind, id",
        last.kind,
        last.id,
      )) {
        text += between + recordText(row);
        between = ",\n";
        records += 1;
        last = row;
        if (text.length > CHUNK_CHARS) {
          done = false;
          break;
        }
      }
      if (done) text += `\n${FILE_END}\n`;
      yield { bytes: encoder.encode(text), records };
      text = "";
    }
  }

  /** Reads the whole file at once, with no other request in between. */
  #facts(): FileFacts {
    const hash = createHash("sha256");
    const facts = { records: 0, bytes: 0 };
    for (const part of this.#file()) {
      hash.update(part.bytes);
      facts.bytes += part.bytes.length;
      facts.records += part.records;
    }
    return { ...facts, sha256: hash.digest("hex") };
  }

  /**
   * Sends the file, which may be too big to hold in memory. A sync can come in between two parts, so
   * the last part only goes out if the whole is still what `facts` says. The reader then never gets
   * a complete file that mixes two moments. Whatever goes wrong, the stream is closed, because the
   * reader would wait for the rest forever, and `wipe` waits for a backup.
   */
  async #write(writable: WritableStream<Uint8Array>, facts: FileFacts): Promise<void> {
    const writer = writable.getWriter();
    writer.closed.catch(() => {});
    const hash = createHash("sha256");
    let held: Uint8Array = new Uint8Array();
    try {
      for (const { bytes } of this.#file()) {
        await writer.write(held);
        hash.update(bytes);
        held = bytes;
      }
      if (hash.digest("hex") !== facts.sha256) throw new Error("records changed meanwhile");
      await writer.write(held);
      await writer.close();
    } catch (error) {
      await writer.abort(error).catch(() => {});
      throw error;
    }
  }

  async #save(key: string, storeId: string): Promise<FileFacts> {
    const facts = this.#facts();
    const { readable, writable } = new FixedLengthStream(facts.bytes);
    const writing = this.#write(writable, facts);
    writing.catch(() => {});
    // R2 compares the checksum too, and keeps nothing if it is wrong.
    const saved = await this.env.BACKUPS.put(key, readable, {
      onlyIf: { etagDoesNotMatch: "*" },
      sha256: facts.sha256,
      httpMetadata: { contentType: "application/json" },
      customMetadata: { store_id: storeId, records: String(facts.records), sha256: facts.sha256 },
    });
    if (!saved) throw new Error("a backup with this name exists");
    await writing;
    return facts;
  }
}

type Change = { base_version: number; record: unknown };
type SyncRequest = { store_id: string; cursor: number; changes: Change[] };

function readSync(body: string): SyncRequest | { error: "bad_request"; at: string } {
  const isCount = (value: unknown) => Number.isSafeInteger(value) && (value as number) >= 0;
  const bad = (at: string) => ({ error: "bad_request", at }) as const;
  const request = parseJson(body) as Partial<SyncRequest> | null | undefined;
  if (!request) return bad("#");
  const { store_id, cursor, changes } = request;
  if (typeof store_id !== "string") return bad("#/store_id");
  if (cursor === undefined || !isCount(cursor)) return bad("#/cursor");
  if (!Array.isArray(changes) || changes.length > MAX_CHANGES) return bad("#/changes");
  const wrong = changes.findIndex((change) => !isCount(change?.base_version));
  return wrong < 0 ? { store_id, cursor, changes } : bad(`#/changes/${wrong}/base_version`);
}

async function* lines(stream: ReadableStream<Uint8Array>): AsyncGenerator<string> {
  let rest = "";
  for await (const text of stream.pipeThrough(new TextDecoderStream())) {
    rest += text;
    if (!text.includes("\n")) continue;
    const parts = rest.split("\n");
    rest = parts.pop() ?? "";
    yield* parts;
  }
  if (rest) yield rest;
}
