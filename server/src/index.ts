import { createHash } from "node:crypto";
import type { Caller, Directory } from "./directory";
import {
  isId,
  json,
  MAX_SYNC_BYTES,
  needId,
  Problem,
  readObject,
  readText,
  textAnswer,
} from "./http";
import { log, logError } from "./log";

export { Directory } from "./directory";
export { UserStore } from "./store";

/** Facts for this request's log line: IDs, counts and sizes only. */
type Facts = Record<string, string | number | boolean | null>;
type Context = {
  request: Request;
  env: Env;
  directory: DurableObjectStub<Directory>;
  facts: Facts;
};

export default {
  async fetch(request, env): Promise<Response> {
    const started = Date.now();
    const facts: Facts = { route: "none" };
    const directory = env.DIRECTORY.getByName("directory");
    let answer: Response;
    try {
      answer = await route({ request, env, directory, facts });
    } catch (error) {
      if (error instanceof Problem) {
        answer = json({ error: error.code, ...error.more }, error.status);
      } else {
        logError("request_failed", error);
        answer = json({ error: "internal" }, 500);
      }
    }
    log("request", { ...facts, status: answer.status, ms: Date.now() - started });
    const headers = new Headers(answer.headers);
    headers.set("cache-control", "no-store");
    if (answer.status === 429) headers.set("retry-after", "600");
    return new Response(answer.body, { status: answer.status, headers });
  },
} satisfies ExportedHandler<Env>;

async function route(context: Context): Promise<Response> {
  const { request, directory, facts } = context;
  // The last part of a path can be an ID, so the log gets the route's name and not the path.
  const { pathname } = new URL(request.url);
  const [, id = ""] =
    /^\/v1\/(?:ops\/)?(?:devices|stores|users)\/([^/]+)(?:\/store)?$/.exec(pathname) ?? [];
  const name = `${request.method} ${id ? pathname.replace(id, "{id}") : pathname}`;
  const known = <Handler>(routes: Record<string, Handler>): Handler | undefined => {
    if (!Object.hasOwn(routes, name)) return undefined;
    facts.route = name;
    return routes[name];
  };

  const open = known(openRoutes);
  if (open) return await open(context);

  const forDevice = known(deviceRoutes);
  if (forDevice) {
    const token = /^Bearer ([\w-]{43})$/.exec(request.headers.get("authorization") ?? "")?.[1];
    const caller = token ? await directory.who(token) : null;
    if (!caller) throw new Problem(401, "unauthorized");
    facts.device_id = caller.device_id;
    facts.store_id = caller.store_id;
    if (caller.is_guest && !guestRoutes.has(name)) throw new Problem(403, "restored_store_only");
    return await forDevice(context, caller, id);
  }

  const forOperator = known(operatorRoutes);
  if (forOperator) {
    await needOperator(context);
    const result = await forOperator(context, id);
    if ("error" in result) {
      const { error, ...more } = result;
      throw new Problem(refusals[error] ?? 409, error, more);
    }
    return json(result);
  }

  throw new Problem(404, "not_found");
}

const openRoutes: Record<string, (context: Context) => Promise<Response>> = {
  "GET /v1/health": async ({ directory }) => json({ ok: true, ...(await directory.health()) }),

  "POST /v1/pair": async ({ request, directory, facts }) => {
    const { code, name } = await readObject(request);
    if (typeof name !== "string" || !/^[^\p{C}]{1,40}$/u.test(name)) {
      throw new Problem(400, "bad_request", { at: "#/name" });
    }
    const typed = typeof code === "string" ? code.toUpperCase().replace(/[\s-]/g, "") : "";
    const result = await directory.pair(typed, name, source(request));
    if ("error" in result) throw wrongGuess(result.error, "wrong_code");
    facts.device_id = result.device_id;
    facts.store_id = result.store_id;
    return json(result);
  },
};

type DeviceRoute = (context: Context, caller: Caller, id: string) => Promise<Response>;
const deviceRoutes: Record<string, DeviceRoute> = {
  "POST /v1/sync": async ({ request, env, facts }, caller) => {
    const { store_id, last_backup_at, notices } = caller;
    const body = await readText(request, MAX_SYNC_BYTES);
    facts.bytes = body.length;
    const store = env.STORES.getByName(store_id);
    const result = await store.sync(body, { store_id, last_backup_at, notices });
    // It was deleted since the token was checked.
    if (!result) throw new Problem(401, "unauthorized");
    if ("error" in result) {
      const { error, ...more } = result;
      if (error === "bad_request") throw new Problem(400, error, more);
      throw new Problem(409, error, { store_id });
    }
    Object.assign(facts, result.counts);
    return textAnswer(result.text);
  },

  "GET /v1/export": async ({ env }, { store_id }) => {
    const file = await env.STORES.getByName(store_id).export();
    if (!file) throw new Problem(401, "unauthorized");
    return file;
  },

  "GET /v1/devices": async ({ directory }, { user_id, device_id }) => {
    const devices = await directory.devices(user_id);
    return json({ devices: devices.map((d) => ({ ...d, this_device: d.id === device_id })) });
  },

  "DELETE /v1/devices/{id}": async ({ directory, facts }, { user_id }, id) => {
    if (!isId(id) || !(await directory.revoke(id, user_id))) {
      throw new Problem(404, "no_such_device");
    }
    facts.revoked_id = id;
    return json({ revoked: true });
  },

  "DELETE /v1/account": async ({ directory }, { user_id }) =>
    json(await directory.deleteAccount(user_id)),
};
/** What a device can do that was paired with one restored store, to compare it. */
const guestRoutes = new Set(["POST /v1/sync", "GET /v1/export"]);

type OperatorRoute = (context: Context, id: string) => Promise<object | { error: string }>;
const operatorRoutes: Record<string, OperatorRoute> = {
  "GET /v1/ops/status": async ({ directory }) => await directory.status(),

  "POST /v1/ops/pairing-codes": async ({ request, directory }) => {
    const { user_id, store_id } = await readObject(request);
    return await directory.makeCode({
      ...(user_id !== undefined && { user_id: needId(user_id, "user_id") }),
      ...(store_id !== undefined && { store_id: needId(store_id, "store_id") }),
    });
  },

  "POST /v1/ops/backups": async ({ directory }) => await directory.backUpNow(),

  "POST /v1/ops/restores": async ({ request, directory }) => {
    const { backup, store_id } = await readObject(request);
    const [user, file, ...rest] = typeof backup === "string" ? backup.split("/") : [];
    if (!isId(user) || !/^\d{8}T\d{9}Z\.json$/.test(file ?? "") || rest.length) {
      throw new Problem(400, "bad_request", { at: "#/backup" });
    }
    return await directory.restore(`${user}/${file}`, needId(store_id, "store_id"));
  },

  "PUT /v1/ops/users/{id}/store": async ({ request, directory }, id) => {
    const { store_id, replaces } = await readObject(request);
    return await directory.switchStore(
      needId(id, "user_id"),
      needId(store_id, "store_id"),
      replaces === null ? null : needId(replaces, "replaces"),
    );
  },

  "DELETE /v1/ops/stores/{id}": async ({ directory }, id) =>
    await directory.deleteStore(needId(id, "store_id")),

  "DELETE /v1/ops/devices/{id}": async ({ directory }, id) =>
    await directory.revokeAny(needId(id, "device_id")),
};
const refusals: Record<string, number> = {
  no_such_user: 404,
  no_such_store: 404,
  no_such_device: 404,
  no_such_backup: 404,
  bad_backup: 422,
};

/** Only a wrong key is counted and limited, so nobody can lock the operator out. */
async function needOperator({ request, env, directory }: Context): Promise<void> {
  const key = request.headers.get("authorization")?.replace(/^Bearer /, "") ?? "";
  const given = createHash("sha256").update(key).digest();
  const wanted = Buffer.from(env.OPERATOR_KEY_HASH ?? "", "hex");
  if (wanted.length === given.length && crypto.subtle.timingSafeEqual(given, wanted)) return;
  const { error } = await directory.wrongGuess(source(request));
  throw wrongGuess(error, "unauthorized");
}

function wrongGuess(error: "wrong_guess" | "slow_down", code: string): Problem {
  return error === "slow_down" ? new Problem(429, error) : new Problem(401, code);
}

/**
 * Where a guess came from. Cloudflare sets this header, and a sender can't change it. For IPv6 it is
 * the /64, because one home or phone has all of the addresses in it.
 */
function source(request: Request): string {
  const address = request.headers.get("cf-connecting-ip") ?? "unknown";
  if (!address.includes(":")) return address;
  const [head = [], tail = []] = address.split("::").map((part) => part.split(":"));
  const zeros = Array(Math.max(0, 8 - head.length - tail.length)).fill("0");
  return [...head, ...zeros, ...tail].slice(0, 4).join(":");
}
