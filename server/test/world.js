// The world around the built Worker, for tests only: its clock, and storage that fails or takes long.
//
// `built-worker` is the server exactly as it is built (see support.ts). It doesn't know about any of
// this. The tests steer it with requests to /world.
import * as server from "built-worker";

const RealDate = Date;
const world = { clock: null, vars: {}, rules: [], alarms: 0, left: [] };

globalThis.Date = class extends RealDate {
  constructor(...values) {
    super(...(values.length ? values : [Date.now()]));
  }
  static now() {
    return world.clock ?? RealDate.now();
  }
};

/**
 * Fails or holds a call, if a test asked for it. The names are `put <key>` and so on for R2,
 * `store <id>`, `directory`, and `answer <path>` for reading an answer. Without a rule it returns
 * nothing, so what is synchronous stays so.
 */
function gate(name) {
  const rule = world.rules.find((r) => r.times > 0 && name.startsWith(r.on));
  if (!rule) return;
  if (rule.skip > 0) {
    rule.skip -= 1;
    return;
  }
  rule.times -= 1;
  rule.met += 1;
  if (rule.fail) return Promise.reject(new SyntaxError(rule.fail));
  return (async () => {
    while (!rule.released) await scheduler.wait(5);
  })();
}

/** Calls `method`, after what the gate says. */
const through = (name, method) => {
  const held = gate(name);
  return held ? held.then(method) : method();
};

/** The runtime writes an error that leaves an object to the log, so this keeps what it would say. */
const watched = (method) => {
  const keep = (error) => {
    world.left.push(`${error} ${error.stack}`);
    throw error;
  };
  try {
    const result = method();
    return result instanceof Promise ? result.catch(keep) : result;
  } catch (error) {
    return keep(error);
  }
};

function bucket(real) {
  return new Proxy(real, {
    get(_, name) {
      const value = Reflect.get(real, name);
      if (typeof value !== "function" || name === "constructor") return value;
      return (key, ...more) => through(`${name} ${key}`, () => value.call(real, key, ...more));
    },
  });
}

const around = (env) =>
  new Proxy(env, {
    get: (_, name) =>
      name === "BACKUPS" ? bucket(env.BACKUPS) : (world.vars[name] ?? Reflect.get(env, name)),
  });

/** The class of an object, with a gate before each of its calls. */
function inWorld(Built, nameOf) {
  class Object_ extends Built {
    #ctx;
    constructor(ctx, env) {
      super(ctx, around(env));
      this.#ctx = ctx;
    }

    async fetch(request) {
      const { origin, pathname } = new URL(request.url);
      if (origin !== "https://world") {
        const held = gate(nameOf(this.#ctx));
        if (!held) return await watched(() => super.fetch(request));
        // It has arrived, so it goes on even if whoever sent it is gone.
        const [body] = await Promise.all([request.arrayBuffer(), held]);
        return await watched(() => super.fetch(new Request(request, { body })));
      }
      const { storage } = this.#ctx;
      if (pathname === "/restart") this.#ctx.abort("restart");
      if (pathname === "/lose") return Response.json((await storage.deleteAll()) ?? null);
      if (pathname === "/alarm") {
        const isSet = (await storage.getAlarm()) !== null;
        if (isSet) await storage.setAlarm(RealDate.now());
        return Response.json(isSet);
      }
      if (pathname === "/rows") {
        const { query, values } = await request.json();
        return Response.json(storage.sql.exec(query, ...values).toArray());
      }
      // The local runtime keeps the object's name in a table of its own.
      const tables = storage.sql
        .exec("SELECT * FROM sqlite_schema WHERE name != '__miniflare_do_name'")
        .toArray();
      const words = await storage.list();
      if (pathname === "/everything") {
        const all = [...words].flat();
        // The runtime's own tables have the words, and SQL can't read them.
        const ours = tables.filter(
          ({ type, name }) => type === "table" && !name.startsWith("_cf_"),
        );
        for (const { name } of ours) all.push(...storage.sql.exec(`SELECT * FROM ${name}`).raw());
        const text = (value) =>
          value instanceof ArrayBuffer ? Buffer.from(value).toString("latin1") : String(value);
        return Response.json(
          [tables.map(({ sql }) => sql), all.flat().map(text)].flat().join("\n"),
        );
      }
      const isSet = (await storage.getAlarm()) !== null;
      return Response.json(tables.length === 0 && words.size === 0 && !isSet);
    }

    async alarm(...values) {
      try {
        await watched(() => super.alarm(...values));
      } finally {
        world.alarms += 1;
      }
    }
  }
  for (const [name, { value }] of Object.entries(
    Object.getOwnPropertyDescriptors(Built.prototype),
  )) {
    if (["constructor", "fetch", "alarm"].includes(name) || typeof value !== "function") continue;
    Object.defineProperty(Object_.prototype, name, {
      value(...values) {
        return through(nameOf(this.ctx), () => watched(() => value.apply(this, values)));
      },
    });
  }
  return Object_;
}

export const Directory = inWorld(server.Directory, () => "directory");
export const UserStore = inWorld(server.UserStore, (ctx) => `store ${ctx.id.name}`);

const commands = {
  set: ({ clock, vars }) => {
    if (clock !== undefined) world.clock = clock;
    if (vars) world.vars = vars;
  },
  rule: (rule) => world.rules.push({ skip: 0, times: 1, met: 0, released: false, ...rule }) - 1,
  met: ({ rule }) => world.rules[rule].met,
  release: ({ rule }) => {
    world.rules[rule].released = true;
    world.rules[rule].times = 0;
  },
  alarms: () => world.alarms,
  left: () => world.left,
  reset: () => {
    for (const rule of world.rules) commands.release({ rule: world.rules.indexOf(rule) });
    Object.assign(world, { clock: null, vars: {} });
  },
  /** Asks a store something that no route asks for yet. */
  ask: async ({ store, call }, env) => {
    const init = { method: "POST", body: `${JSON.stringify(call)}\n` };
    const answer = await env.STORES.getByName(store).fetch("https://object/", init);
    return { status: answer.status, body: await answer.json() };
  },
  object: async ({ binding, name, path, ...values }, env) => {
    const init = { method: "POST", body: JSON.stringify(values) };
    const asked = env[binding].getByName(name).fetch(`https://world/${path}`, init);
    if (path === "restart") return await asked.then(() => false).catch(() => true);
    return await (await asked).json();
  },
};

export default {
  async fetch(request, env, ctx) {
    const { pathname } = new URL(request.url);
    if (pathname === "/world") {
      const { command, ...values } = await request.json();
      return Response.json((await commands[command](values, env)) ?? null);
    }
    const { default: built } = server;
    const seen = around(env);
    const answer =
      typeof built === "function"
        ? await new built(ctx, seen).fetch(request)
        : await built.fetch(request, seen, ctx);
    const held = gate(`answer ${pathname}`);
    if (!held) return answer;
    // The phone has the headers, and nothing has read the rest yet.
    const { readable, writable } = new IdentityTransformStream();
    ctx.waitUntil(held.then(() => answer.body.pipeTo(writable)).catch(() => {}));
    return new Response(readable, answer);
  },
};
