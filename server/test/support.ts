import { runInDurableObject } from "cloudflare:test";
import { env, exports } from "cloudflare:workers";
import { expect, vi } from "vitest";
import exportFile from "../../vectors/store/export-5.json?raw";
import { UserStore } from "../src/store";
import { OPERATOR_KEY } from "./invented";

/** An invented export that the phone app wrote, with every kind of record. */
export { exportFile };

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

/** A copy each time, so a test can change it. */
export const invented = (): Item[] => JSON.parse(exportFile).records;
export const inventedOne = (kind: string): Item => {
  const item = invented().find((record) => record.kind === kind && record.body);
  if (!item) throw new Error(`no ${kind} in the file`);
  return item;
};
export const newChanges = (records: Item[]): Change[] =>
  records.map((record) => ({ base_version: 0, record }));

export async function call(
  route: string,
  { key, body, from = "192.0.2.1" }: { key?: string; body?: unknown; from?: string } = {},
): Promise<Answer> {
  const [method = "", path] = route.split(" ");
  const response = await exports.default.fetch(`https://server.example.com${path}`, {
    method,
    headers: { "cf-connecting-ip": from, ...(key && { authorization: `Bearer ${key}` }) },
    ...(body !== undefined && { body: typeof body === "string" ? body : JSON.stringify(body) }),
  });
  const text = await response.text();
  const isJson = response.headers.get("content-type") === "application/json";
  return {
    status: response.status,
    headers: response.headers,
    text,
    body: isJson ? JSON.parse(text) : null,
  };
}

/** An operator's request that has to work. */
export async function operate(route: string, body?: unknown): Promise<Loose> {
  const answer = await call(route, { key: OPERATOR_KEY, body });
  expect(answer.text).toBeTruthy();
  expect(answer.status, answer.text).toBe(200);
  return answer.body;
}

/** The app on one phone: its token, and what it knows about the server. */
export class Phone {
  cursor = 0;
  constructor(
    readonly token: string,
    readonly device_id: string,
    public store_id: string,
  ) {}

  static async pair(target: { user_id?: string } = {}): Promise<Phone> {
    const { code } = await operate("POST /v1/ops/pairing-codes", target);
    const { status, body } = await call("POST /v1/pair", { body: { code, name: "Phone" } });
    expect(status).toBe(200);
    return new Phone(body.token, body.device_id, body.store_id);
  }

  call(route: string, body?: unknown): Promise<Answer> {
    return call(route, { key: this.token, body });
  }

  /** Sends one request, and moves the cursor if it worked. */
  async sync(changes: { base_version: number; record: unknown }[] = []): Promise<Answer> {
    const { store_id, cursor } = this;
    const answer = await this.call("POST /v1/sync", { store_id, cursor, changes });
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

export const directory = () => env.DIRECTORY.getByName("directory");

/** Whether anything at all is left in a store's object. */
export const isEmpty = (store_id: string): Promise<boolean> =>
  runInDurableObject(env.STORES.getByName(store_id), async (_, { storage }) => {
    const tables = storage.sql.exec("SELECT * FROM sqlite_schema").toArray();
    return tables.length === 0 && (await storage.list()).size === 0;
  });

/** Makes wiping one store take a while, so that a test can do something meanwhile. */
export function slowWipe(store_id: string): void {
  const { wipe } = UserStore.prototype;
  vi.spyOn(UserStore.prototype, "wipe").mockImplementation(async function (this: Loose) {
    if (this.ctx.id.equals(env.STORES.idFromName(store_id))) await scheduler.wait(800);
    return wipe.call(this);
  });
}
