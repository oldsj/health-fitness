import { createHash } from "node:crypto";
import { readFileSync } from "node:fs";
import { fileURLToPath } from "node:url";
import { afterAll, expect, vi } from "vitest";
import { createTestHarness, experimental_readRawConfig } from "wrangler";
import { Access, newClientId } from "./access";
import { DATA_KEY, openBackup } from "./sealed";

/** An operator key for tests. The real ones are only in the owner's password manager. */
export const OPERATOR_KEY = "invented".repeat(5);

export const root = fileURLToPath(new URL("..", import.meta.url));
const read = (path: string) => readFileSync(new URL(path, import.meta.url), "utf8");

/** An invented export that the phone app wrote, with every kind of record. */
export const exportFile = read("../../vectors/store/export-10.json");

/** Cases that the app's tests read too, see vectors/README.md. */
export const shared = (name: "refused" | "merged"): Loose[] =>
  JSON.parse(read("../../vectors/records.json"))[name];

/** Parsed JSON. The tests check its content, so its type would only repeat them. */
// biome-ignore lint/suspicious/noExplicitAny: see above
export type Loose = any;

export type Item = {
  kind: string;
  id: string;
  schema: number;
  edited_at: string;
  device_id: string;
  deleted?: true;
  body?: Record<string, unknown>;
};
type Change = { base_version: number; record: Item };
type Answer = { status: number; headers: Headers; text: string; body: Loose };

// MARK: The Worker

/** The settings that ship, with invented keys, and without the build that already ran. */
export function shipped(): Loose {
  const { rawConfig } = experimental_readRawConfig({ config: `${root}wrangler.jsonc` });
  const { env: _, build: __, secrets: ___, ...config } = rawConfig as Loose;
  const OPERATOR_KEY_HASH = createHash("sha256").update(OPERATOR_KEY).digest("hex");
  return { ...config, vars: { ...config.vars, OPERATOR_KEY_HASH, DATA_KEYS: DATA_KEY } };
}

/** Signs the operator and the phones in. */
export const access = await Access.start();

// Each file of tests has a Worker of its own: the built one, with test/world.js around it.
const { main, ...settings } = shipped();
const config = {
  ...settings,
  vars: {
    ...settings.vars,
    ...{ ACCESS_TEAM: access.team, ACCESS_AUD: access.aud, ACCESS_PHONE_AUD: access.phoneAud },
    ACCESS_CLAUDE_AUD: access.claudeAud,
  },
  main: "test/world.js",
  alias: { "built-worker": `./${main}` },
};
export const server = createTestHarness({ root, workers: [{ config }] });
await server.listen();
afterAll(async () => {
  access.close();
  await server.close();
});
const worker = server.getWorker();
const { BACKUPS } = await worker.getEnv();

/** The backups themselves, past anything the tests put in the way of the Worker. */
export const backups = {
  read: async (key: string): Promise<Buffer> =>
    Buffer.from((await (await BACKUPS.get(key))?.arrayBuffer()) ?? []),
  /** The file inside. */
  text: async (key: string): Promise<string> => openBackup(key, await backups.read(key)),
  facts: async (key: string): Promise<Record<string, string> | undefined> =>
    (await BACKUPS.head(key))?.customMetadata,
  put: (key: string, bytes: Buffer, customMetadata: Record<string, string>) =>
    BACKUPS.put(key, new Uint8Array(bytes).buffer, { customMetadata }),
  list: async (prefix: string): Promise<string[]> =>
    (await BACKUPS.list({ prefix })).objects.map(({ key }: { key: string }) => key),
};

/** Forgets everything the objects hold in memory. */
export async function restartObjects(store_id: string): Promise<void> {
  await worker.evictDurableObject("STORES", { name: store_id });
  await worker.evictDurableObject("DIRECTORY", { name: "directory" });
}

// MARK: The world around it

async function command(name: string, values: object = {}): Promise<Loose> {
  const body = JSON.stringify({ command: name, ...values });
  const response = await server.fetch("/world", { method: "POST", body });
  expect(response.status).toBe(200);
  return await response.json();
}

/** Stops the Worker's clock at a time, or lets it run again. */
export const setClock = (clock: number | null) => command("set", { clock });
export const setVars = (vars: Record<string, unknown>) => command("set", { vars });
/** Back to normal. Whatever is held goes on. */
export const resetWorld = () => command("reset");

/** How often a rule was met, and the end of it. What it holds goes on. */
const rule = async (values: object) => {
  const rule = await command("rule", values);
  return {
    met: (): Promise<number> => command("met", { rule }),
    release: () => command("release", { rule }),
  };
};

/**
 * Lets calls fail. `on` is the start of their name: `put <key>`, `get`, `head` or `delete` for R2,
 * `store <id>` for a call to a store, or `directory`.
 */
export const fail = (on: string, text = "down", times = 1) => rule({ on, fail: text, times });

/**
 * Holds the next call after `skip` others, until it is released. `answer <path>` holds an answer
 * that has started: the phone has its headers, and nobody has read the rest.
 */
export async function hold(on: string, { skip = 0 } = {}) {
  const held = await rule({ on, skip });
  return {
    ...held,
    reached: () =>
      vi.waitFor(async () => expect(await held.met()).toBe(1), { timeout: 30_000, interval: 10 }),
  };
}

/** The errors that left an object, as the runtime would log them. */
export const errorsThatLeft = (): Promise<string[]> => command("left");

const object = (binding: string, name: string, path: string, more: object = {}) =>
  command("object", { binding, name, path, ...more });

/** The rows of one of the databases. */
export const rows = (
  where: { store: string } | "directory",
  query: string,
  ...values: string[]
): Promise<Loose[]> =>
  where === "directory"
    ? object("DIRECTORY", where, "rows", { query, values })
    : object("STORES", where.store, "rows", { query, values });

/** Asks a store something that no route asks for yet, see `Call` in store.rs. */
export const askStore = (store: string, call: object): Promise<{ status: number; body: Loose }> =>
  command("ask", { store, call });

/** Everything in a store's database, as text. A byte that is no letter stays one character. */
export const everythingIn = (store_id: string): Promise<string> =>
  object("STORES", store_id, "everything");

/**
 * Runs the hourly job now, as the runtime does, or the daily one of a store. `false` if no time was
 * set for it.
 */
export async function runAlarm(store_id?: string): Promise<boolean> {
  const before = await command("alarms");
  const [binding, name] = store_id ? ["STORES", store_id] : ["DIRECTORY", "directory"];
  if (!(await object(binding, name, "alarm"))) return false;
  await vi.waitFor(async () => expect(await command("alarms")).toBeGreaterThan(before), {
    timeout: 30_000,
    interval: 10,
  });
  return true;
}

/** The directory stops in the middle of whatever it does. */
export const crashDirectory = async (): Promise<void> => {
  expect(await object("DIRECTORY", "directory", "restart")).toBe(true);
};

/** A store loses everything it had. */
export const loseStore = (store_id: string): Promise<void> => object("STORES", store_id, "lose");

/** Whether anything at all is left in a store's object. */
export const isEmpty = (store_id: string): Promise<boolean> => object("STORES", store_id, "empty");

// MARK: Requests

/** A copy each time, so a test can change it. */
export const invented = (): Item[] => JSON.parse(exportFile).records;
export const inventedOne = (kind: string): Item => {
  const item = invented().find((record) => record.kind === kind && record.body);
  if (!item) throw new Error(`no ${kind} in the file`);
  return item;
};
export const newChanges = (records: Item[]): Change[] =>
  records.map((record) => ({ base_version: 0, record }));

type Sent = {
  key?: string;
  /** From Access. */
  token?: string;
  body?: unknown;
  from?: string;
  headers?: Record<string, string>;
};

/** Sends a request, and leaves reading the answer to the test. */
export function send(route: string, { key, token, body, from = "192.0.2.1", headers }: Sent = {}) {
  const [method = "", path = ""] = route.split(" ");
  return server.fetch(path, {
    method,
    headers: {
      "cf-connecting-ip": from,
      ...(key && { authorization: `Bearer ${key}` }),
      ...(token !== undefined && { "cf-access-jwt-assertion": token }),
      ...headers,
    },
    ...(body !== undefined && { body: typeof body === "string" ? body : JSON.stringify(body) }),
  });
}

export async function call(...request: Parameters<typeof send>): Promise<Answer> {
  const response = await send(...request);
  const text = await response.text();
  const isJson = response.headers.get("content-type") === "application/json";
  return {
    status: response.status,
    headers: response.headers as unknown as Headers,
    text,
    body: isJson ? JSON.parse(text) : null,
  };
}

/** Every route that needs a phone or the operator. Claude's own needs somebody else. */
export const guarded = (id: string = crypto.randomUUID()): string[] => [
  "POST /v1/sync",
  "GET /v1/export",
  "GET /v1/devices",
  `DELETE /v1/devices/${id}`,
  "DELETE /v1/account",
  "GET /v1/claude",
  "PUT /v1/claude",
  "DELETE /v1/claude",
  "GET /v1/ops/status",
  "POST /v1/ops/devices",
  "POST /v1/ops/backups",
  "POST /v1/ops/restores",
  `PUT /v1/ops/users/${id}/store`,
  `PUT /v1/ops/users/${id}/person`,
  `DELETE /v1/ops/users/${id}/person`,
  `DELETE /v1/ops/stores/${id}`,
  `DELETE /v1/ops/devices/${id}`,
];

/** An operator's request: signed in with Access, and with the key. */
export const asOperator = (route: string, body?: unknown): Promise<Answer> =>
  call(route, { key: OPERATOR_KEY, token: access.token(), body });

/** One that has to work. */
export async function operate(route: string, body?: unknown): Promise<Loose> {
  const answer = await asOperator(route, body);
  expect(answer.text).toBeTruthy();
  expect(answer.status, answer.text).toBe(200);
  return answer.body;
}

/** The app on one phone: its service token, and what it knows about the server. */
export class Phone {
  cursor = 0;
  constructor(
    readonly client_id: string,
    readonly device_id: string,
    public store_id: string,
  ) {}

  static async register(target: { user_id?: string } = {}): Promise<Phone> {
    const client_id = newClientId();
    const body = await operate("POST /v1/ops/devices", { client_id, name: "Phone", ...target });
    return new Phone(client_id, body.device_id, body.store_id);
  }

  /** What Access adds to its requests. */
  get token(): string {
    return access.phoneToken(this.client_id);
  }

  call(route: string, body?: unknown): Promise<Answer> {
    return call(route, { token: this.token, body });
  }

  /** Sends one request, and moves the cursor if it worked. */
  async sync(
    changes: { base_version: number; record: unknown }[] = [],
    more: Loose = {},
  ): Promise<Answer> {
    const { store_id, cursor } = this;
    const answer = await this.call("POST /v1/sync", { store_id, cursor, changes, ...more });
    if (answer.status === 200) this.cursor = answer.body.cursor;
    return answer;
  }

  /** Sends the invented records, all at once. */
  async fill(records = invented()): Promise<void> {
    const { body } = await this.sync(newChanges(records));
    expect(body.results.every((r: { status: string }) => r.status === "saved")).toBe(true);
  }

  async export(): Promise<string> {
    const { status, text } = await this.call("GET /v1/export");
    expect(status).toBe(200);
    return text;
  }
}

/** The operator's view of the user that a phone belongs to. */
export async function userOf(phone: Phone): Promise<Loose> {
  const { users } = await operate("GET /v1/ops/status");
  return users.find((u: Loose) => u.devices.some((d: Loose) => d.id === phone.device_id));
}
