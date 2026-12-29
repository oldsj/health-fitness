// Stands in for everything that the release script (live/) reaches: Cloudflare's API, Access in front of
// a server, 1Password, GitHub, wrangler, the owner's browser and the owner. A server that it "deploys" is
// the real built Worker, on this machine. Everything here is invented, and nothing leaves the machine.
import { createHash, randomBytes, randomUUID } from "node:crypto";
import { mkdirSync, mkdtempSync, readFileSync, rmSync, symlinkSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { fileURLToPath } from "node:url";
import { createTestHarness } from "wrangler";
import { type Done, type Loose, type Run, Stop, type World } from "../live/world";
import { Access, newClientId } from "./access";

const server = fileURLToPath(new URL("..", import.meta.url));
export const ACCOUNT = "a".repeat(32);
export const TOKEN = `invented-token-${"t".repeat(30)}`;
export const EMAIL = "owner@example.com";
const TEAM = "invented.cloudflareaccess.com";
const DOMAIN = "invented.workers.dev";
export const COMMIT = "c".repeat(40);
/** Not in the folder's history. */
export const NEWER = "e".repeat(40);

type Version = {
  id: string;
  tag: string;
  message?: string;
  config: Loose;
  secrets: Record<string, string>;
};
type Worker = { versions: Version[]; about: Loose; harness?: ReturnType<typeof createTestHarness> };
type Call = { program: string; args: string[] } & Run;

export class StandIns {
  readonly folder = mkdtempSync(join(tmpdir(), "live-test-"));
  readonly access: Access;
  /** Everything that happened, in order. */
  readonly calls: Call[] = [];
  readonly said: string[] = [];
  readonly hidden: string[] = [];
  /** What changed at Cloudflare, such as `POST /access/apps`. */
  readonly changes: string[] = [];

  // Cloudflare
  readonly workers = new Map<string, Worker>();
  readonly buckets = new Set<string>();
  /** The files of a server that is gone. The storage doesn't go with it. */
  readonly #left = new Map<string, Loose[]>();
  /** The switch to another store gets no answer, whether it was done or not. */
  silent: "done" | "not done" | undefined;
  apps: Loose[] = [];
  serviceTokens: Loose[] = [];
  tokenEnds: string | undefined = new Date(Date.now() + 86_400_000).toISOString();

  // The owner's side
  items: { id: string; title: string; fields: Loose[] }[] = [];
  /** 1Password lists nothing, whatever is in it. */
  listsNothing = false;
  checks: Loose[] = [{ name: "server", status: "completed", conclusion: "success" }];
  /** How many checks GitHub says there are, if that isn't what it lists. */
  allChecks: number | undefined;
  commit = COMMIT;
  /** What the owner answers, by a part of the question. */
  answers: Record<string, string | (() => string)> = {
    vault: "Invented",
    "account's ID": ACCOUNT,
    "Your address": EMAIL,
    "Cloudflare token": TOKEN,
    "A name for this phone": "Invented phone",
    "Type yes": "yes",
  };
  #session = `${randomBytes(9).toString("hex")}.browser.session`;

  private constructor(access: Access) {
    this.access = access;
  }
  static async start(): Promise<StandIns> {
    return new StandIns(await Access.start());
  }
  async close(): Promise<void> {
    this.access.close();
    for (const { harness } of this.workers.values()) await harness?.close();
    rmSync(this.folder, { recursive: true });
  }

  /** What was saved in 1Password. */
  secret(title: string, field: string): string {
    const item = this.items.find((one) => one.title.startsWith(title));
    return item?.fields.find((one) => one.label === field)?.value ?? "";
  }

  world(): World {
    return {
      root: this.folder,
      kept: join(this.folder, "kept.json"),
      builds: join(this.folder, "builds"),
      run: async (program, args, options = {}) => {
        this.calls.push({ program, args, ...options });
        return this.#run(program, args, options);
      },
      fetch: (url, init = {}) => {
        const { host, pathname, search } = new URL(url);
        if (host === "api.github.com") {
          const known = pathname === `/repos/example/app/commits/${this.commit}/check-runs`;
          const check_runs = this.checks.map((run) => ({ head_sha: this.commit, ...run }));
          const total_count = this.allChecks ?? check_runs.length;
          return Promise.resolve(Response.json({ total_count, check_runs: known && check_runs }));
        }
        if (host === "api.cloudflare.com") return this.#api(pathname, search, init);
        if (host.endsWith(DOMAIN)) return this.#visit(host, pathname, init);
        throw new Error(`nobody stands in for ${host}`);
      },
      ask: async (question) => {
        const known = Object.keys(this.answers).find((part) => question.includes(part));
        if (!known) throw new Error(`nobody answers: ${question}`);
        const answer = this.answers[known] as string | (() => string);
        return typeof answer === "string" ? answer : answer();
      },
      say: (text) => this.said.push(text),
      hide: (secret) => this.hidden.push(secret),
      folder: () => mkdtempSync(join(this.folder, "empty-")),
      wait: async () => {},
    };
  }

  // MARK: Programs

  async #run(program: string, args: string[], { input, env }: Run): Promise<Done> {
    const good = (out: unknown = ""): Done => {
      return { code: 0, out: typeof out === "string" ? out : JSON.stringify(out), err: "" };
    };
    const [first = "", second = ""] = args;
    if (program === "op") return good(this.#op(args, input));
    if (program === "cloudflared") {
      writeFileSync(join(env?.HOME as string, "token"), this.#session);
      return good(`${this.#session}\n`);
    }
    if (program === "tar") {
      // The fresh copy: the server as it is here, with the Worker that the tests built.
      const copy = join(args.at(-1) as string, "server");
      mkdirSync(copy);
      for (const name of ["crates", "node_modules"])
        symlinkSync(join(server, name), join(copy, name));
      symlinkSync(join(server, "../vectors"), join(copy, "../vectors"));
      return good();
    }
    if (program === "git") {
      const command = args.slice(2);
      if (command[0] === "remote") return good("https://github.com/example/app.git\n");
      if (command[0] === "merge-base" && command[2] === NEWER) return { ...good(), code: 1 };
      if (command[0] === "rev-parse") return good(`${this.commit}\n`);
      if (command[0] === "show") return good(readFileSync(join(server, "wrangler.jsonc"), "utf8"));
      return good();
    }
    if (program.endsWith("/wrangler")) {
      if (args.includes("--dry-run")) return good();
      const config = JSON.parse(readFileSync(args[args.indexOf("--config") + 1] as string, "utf8"));
      if (first !== "deploy" || env?.CLOUDFLARE_API_TOKEN !== TOKEN) throw new Error("no sign-in");
      const [tag = "", message = ""] = ["--tag", "--message"].map(
        (it) => args[args.indexOf(it) + 1],
      );
      await this.deploy(config, { tag, message }, input ? JSON.parse(input) : {});
      return good();
    }
    if (["npm", "rustup", "/usr/bin/which"].includes(program) || program.endsWith(".sh"))
      return good();
    throw new Error(`nobody stands in for ${program} ${second}`);
  }

  #op(args: string[], input?: string): unknown {
    const command = args.slice(0, 2).join(" ");
    if (command === "account list") return [{ url: "invented.1password.com" }];
    if (command === "vault get") return { id: "vault1", items: this.items.length };
    if (command === "item list")
      return this.items.length && !this.listsNothing
        ? this.items.map(({ id, title }) => ({ id, title }))
        : "";
    if (command === "item create") {
      const item = { id: `item${this.items.length}`, ...JSON.parse(input as string) };
      this.items.push(item);
      return item;
    }
    if (args[0] !== "read") throw new Error(`nobody stands in for op ${command}`);
    const [, , , id, label] = (args.at(-1) as string).split("/");
    const item = this.items.find((one) => one.id === id);
    return item?.fields.find((field) => field.label === label)?.value;
  }

  // MARK: Cloudflare

  async deploy(
    config: Loose,
    note: { tag: string; message: string },
    secrets: Record<string, string>,
  ): Promise<void> {
    const { name, vars, workers_dev, preview_urls, observability } = config;
    this.changes.push(`deploy ${name}`);
    if (!this.buckets.has(config.r2_buckets[0].bucket_name)) throw new Error("no such bucket");
    const worker = this.workers.get(name) ?? { versions: [], about: {} };
    const all = { ...worker.versions[0]?.secrets, ...secrets };
    for (const needed of config.secrets.required) if (!all[needed]) throw new Error("no secret");
    worker.versions.unshift({ id: randomUUID(), ...note, config, secrets: all });
    worker.about = {
      id: `id-of-${name}`,
      subdomain: { enabled: workers_dev, previews_enabled: preview_urls },
      observability: { head_sampling_rate: 1, ...observability },
    };
    // The team's keys are on this machine, and not where the settings say.
    if (vars.ACCESS_TEAM && vars.ACCESS_TEAM !== `https://${TEAM}`) throw new Error("another team");
    const ACCESS_TEAM = vars.ACCESS_TEAM && this.access.team;
    const { secrets: _, ...rest } = config;
    const workers = [{ config: { ...rest, vars: { ...vars, ...all, ACCESS_TEAM } } }];
    const root = server;
    if (worker.harness) await worker.harness.update({ root, workers });
    else worker.harness = createTestHarness({ root, workers });
    await worker.harness.listen();
    this.workers.set(name, worker);
    const bucket = await this.bucket(name);
    for (const { key, bytes, customMetadata } of this.#left.get(name) ?? [])
      await bucket.put(key, bytes, { customMetadata });
    this.#left.delete(name);
  }

  async #env(name: string): Promise<Loose> {
    return this.workers.get(name)?.harness?.getWorker().getEnv();
  }
  async bucket(name: string): Promise<Loose> {
    return (await this.#env(name))?.BACKUPS;
  }
  /** A server is deleted at Cloudflare, with everything but its storage. */
  async loseServer(name: string): Promise<void> {
    const bucket = await this.bucket(name);
    const { objects } = await bucket.list({ include: ["customMetadata"] });
    const files = objects.map(async ({ key, size, customMetadata }: Loose) => {
      return { key, size, customMetadata, bytes: await (await bucket.get(key)).arrayBuffer() };
    });
    this.#left.set(name, await Promise.all(files));
    await this.workers.get(name)?.harness?.close();
    this.workers.delete(name);
  }
  /** A store loses everything, and nobody knows of it. */
  async breakStore(name: string, store_id: string): Promise<void> {
    const { STORES } = await this.#env(name);
    const init = { method: "POST", body: '"wipe"\n' };
    const { status } = await STORES.getByName(store_id).fetch("https://object/", init);
    if (status !== 200) throw new Error(`the store answered ${status}`);
  }

  async #api(pathname: string, search: string, { method = "GET", body, headers }: RequestInit) {
    const answer = (result: unknown) => Response.json({ success: true, errors: [], result });
    const refuse = (status: number, message: string) =>
      Response.json({ success: false, errors: [{ code: 1, message }], result: null }, { status });
    const path = pathname.replace(`/client/v4/accounts/${ACCOUNT}`, "");
    if (new Headers(headers).get("authorization") !== `Bearer ${TOKEN}` || path === pathname)
      return refuse(403, "not allowed");
    if (method !== "GET") this.changes.push(`${method} ${path}`);
    const [, area, kind, name = "", more, id] = path.split("/");
    const sent = body ? JSON.parse(body as string) : undefined;

    if (path === "/tokens/verify") return answer({ status: "active", expires_on: this.tokenEnds });
    if (path === "/workers/subdomain") return answer({ subdomain: DOMAIN.split(".")[0] });
    if (path === "/workers/scripts") return answer([...this.workers.keys()].map((id) => ({ id })));
    if (area === "workers") {
      const worker = this.workers.get(name);
      if (!worker) return refuse(404, "no such Worker");
      if (kind === "workers") return answer({ name, ...worker.about });
      const [live] = worker.versions;
      if (more === "deployments")
        return answer({ deployments: [{ versions: [{ version_id: live?.id, percentage: 100 }] }] });
      // The oldest first, because the docs don't name an order.
      const items = worker.versions.map(({ id }, at) => ({ id, number: 100 - at })).reverse();
      if (!id) return answer({ items });
      return answer(describe(worker.versions.find((version) => version.id === id) as Version));
    }
    if (path === "/r2/buckets") {
      this.buckets.add(sent.name);
      return answer({});
    }
    if (area === "r2") {
      if (!this.buckets.has(name)) return refuse(404, "no such bucket");
      if (!more) return answer({ name });
      const bucket = await this.bucket(name);
      const key = path.split("/objects/")[1];
      if (key) return new Response(await (await bucket.get(key)).arrayBuffer());
      const prefix = new URLSearchParams(search).get("prefix") ?? "";
      const files = await bucket?.list({ prefix, include: ["customMetadata"] });
      return answer(
        (files?.objects ?? this.#left.get(name) ?? []).map(
          ({ key, size, customMetadata }: Loose) => ({
            ...{ key, size, custom_metadata: customMetadata },
          }),
        ),
      );
    }
    if (path === "/access/organizations") return answer({ auth_domain: TEAM });
    if (path === "/access/identity_providers")
      return answer([{ id: "login1", type: "cloudflare" }]);
    if (area === "access" && kind === "apps") {
      if (method === "POST") {
        this.apps.push({ ...sent, id: randomUUID(), aud: randomBytes(32).toString("hex") });
        return answer(this.apps.at(-1));
      }
      const app = this.apps.find((one) => one.id === name);
      if (method === "PUT") Object.assign(app, sent);
      return answer(app ?? this.apps);
    }
    if (area === "access" && kind === "service_tokens") {
      if (method === "DELETE")
        this.serviceTokens = this.serviceTokens.filter((one) => one.id !== name);
      if (method !== "POST") return answer(this.serviceTokens);
      const secret = { client_id: newClientId(), client_secret: randomBytes(32).toString("hex") };
      this.serviceTokens.push({ ...sent, id: randomUUID(), ...secret });
      return answer(this.serviceTokens.at(-1));
    }
    return refuse(400, `nobody stands in for ${method} ${path}`);
  }

  // MARK: Access, in front of a server

  /** What the docs say that Access does. The real one has to show it in lab. */
  async #visit(host: string, path: string, { method = "GET", body, headers }: RequestInit) {
    const worker = this.workers.get(host.split(".")[0] as string);
    if (!worker?.harness) return new Response("nothing here", { status: 404 });
    if (method === "PUT" && this.silent === "not done") throw new Stop("no answer");
    const sent = new Headers(headers);
    const pass = async (token?: string) => {
      const through = Object.fromEntries(
        [...sent].filter(([name]) => !name.startsWith("cf-access")),
      );
      const { fetch } = worker.harness as Loose;
      return (await fetch(path, {
        method,
        ...(body && { body }),
        headers: { ...through, ...(token && { "cf-access-jwt-assertion": token }) },
      })) as Response;
    };
    const app = this.apps
      .filter(({ domain }) => `${host}${path}/`.startsWith(`${domain}/`))
      .sort((a, b) => b.domain.length - a.domain.length)[0];
    if (!app) return pass();
    const [{ overrides = [] }] = app.destinations;
    if (overrides.some((it: Loose) => it.path_pattern === path && it.behavior === "public"))
      return pass();
    const [{ decision, include }] = app.policies;
    if (decision === "allow" && sent.get("cf-access-token") === this.#session) {
      const token = this.access.token({ aud: [app.aud], email: include[0].email.email });
      const answer = await pass(token);
      if (method === "PUT" && this.silent) throw new Stop("no answer");
      return answer;
    }
    const id = sent.get("cf-access-client-id");
    const key = this.serviceTokens.find((one) => one.client_id === id);
    if (decision === "non_identity" && key?.client_secret === sent.get("cf-access-client-secret")) {
      const { key: name, value } = include[0].service_token_tag;
      if (key && key.tags[name] === value)
        return pass(this.access.phoneToken(id as string, { aud: [app.aud] }));
    }
    if (id) return new Response("Forbidden", { status: 403 });
    if (app.service_auth_401_redirect) return new Response("Unauthorized", { status: 401 });
    const location = `https://${TEAM}/cdn-cgi/access/login/${host}`;
    return new Response("", { status: 302, headers: { location } });
  }
}

/** A version, as Cloudflare's API describes it. */
function describe({ id, tag, message, config, secrets }: Version): Loose {
  const { compatibility_date, compatibility_flags, durable_objects, r2_buckets, vars } = config;
  const bindings = [
    ...(durable_objects?.bindings ?? []).map((it: Loose) => ({
      ...{ type: "durable_object_namespace", name: it.name, class_name: it.class_name },
    })),
    ...(r2_buckets ?? []).map((it: Loose) => ({
      ...{ type: "r2_bucket", name: it.binding, bucket_name: it.bucket_name },
    })),
    ...Object.entries(vars).map(([name, value]) =>
      typeof value === "string"
        ? { type: "plain_text", name, text: value }
        : { type: "json", name, json: value },
    ),
    ...Object.keys(secrets).map((name) => ({ type: "secret_text", name })),
  ];
  const script_runtime = { compatibility_date, compatibility_flags };
  const annotations = { ...(tag && { "workers/tag": tag, "workers/message": message }) };
  return { id, annotations, resources: { bindings, script_runtime } };
}

export const sha256 = (text: string): string => createHash("sha256").update(text).digest("hex");
