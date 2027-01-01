// The account at Cloudflare: what is live there, against what this repo says, and Cloudflare Access.
import type { Settings } from "./release.ts";
import { type Loose, parse, stop, type World } from "./world.ts";

const API = "https://api.cloudflare.com/client/v4";

/** Errors whose own text doesn't tell the owner what to do. */
const HINTS: Record<number, string> = {
  10000: "The token doesn't work for this. README.md, step 4, has its permissions.",
  10042: "Storage (R2) isn't on yet. README.md, step 3.",
};

export class Cloudflare {
  readonly account: string;
  readonly token: string;
  readonly #world: World;

  constructor(world: World, account: string, token: string) {
    this.#world = world;
    this.account = account;
    this.token = token;
  }

  async #send(method: string, path: string, body?: unknown): Promise<Response> {
    return this.#world.fetch(`${API}/accounts/${this.account}${path}`, {
      method,
      headers: {
        authorization: `Bearer ${this.token}`,
        ...(body !== undefined && { "content-type": "application/json" }),
      },
      ...(body !== undefined && { body: JSON.stringify(body) }),
    });
  }

  /** What Cloudflare answers. `undefined` only if it says that there is no such thing. */
  async find(path: string): Promise<Loose | undefined> {
    const response = await this.#send("GET", path);
    return response.status === 404 ? undefined : this.#read(response, `GET ${path}`);
  }

  async ask(method: string, path: string, body?: unknown): Promise<Loose> {
    return this.#read(await this.#send(method, path, body), `${method} ${path}`);
  }

  async #read(response: Response, what: string): Promise<Loose> {
    const answer = parse(await response.text(), `Cloudflare's answer to ${what}`);
    if (response.ok && answer.success) return answer.result;
    const errors: { code: number; message: string }[] = answer.errors ?? [];
    const said = errors.map(({ code, message }) => HINTS[code] ?? `${message} (${code})`);
    return stop(`Cloudflare refused ${what}: ${said.join(" ") || response.status}`);
  }

  /** All pages of a list. */
  async list(path: string): Promise<Loose[]> {
    const all: Loose[] = [];
    for (let page = 1; page <= 20; page++) {
      const some = await this.ask("GET", `${path}?per_page=50&page=${page}`);
      all.push(...some);
      if (some.length < 50) return all;
    }
    return stop(`${path} has no end.`);
  }

  /** A file in a bucket, as it lies there. */
  async file(bucket: string, name: string): Promise<Buffer> {
    const response = await this.#send("GET", `/r2/buckets/${bucket}/objects/${name}`);
    if (!response.ok) stop(`Cloudflare didn't give the backup: ${response.status}`);
    return Buffer.from(await response.arrayBuffer());
  }

  /** The first 1000 files, which is all of them for as long as few people use this. */
  async files(bucket: string, prefix = ""): Promise<Loose[]> {
    const query = new URLSearchParams({ per_page: "1000", ...(prefix && { prefix }) });
    return this.ask("GET", `/r2/buckets/${bucket}/objects?${query}`);
  }
}

// MARK: What is live

export type Seen = {
  host: string;
  /** `empty` is an app without a secret, storage or a setting of ours, which only holds the name. */
  worker: "none" | "empty" | "ours";
  /** What Cloudflare calls it, whatever its name is. */
  id?: string;
  /** The commit it was built from, and a checksum of its files. A change by hand leaves both out. */
  commit?: string | undefined;
  built?: string | undefined;
  /** The last commit that was put there, if somebody changed it by hand since. */
  before?: string | undefined;
  /** The names of its secrets. Nobody can read what is in them. */
  secrets: string[];
  bucket: "none" | "empty" | "used";
  /** Where the live settings aren't the repo's. The settings of Access are left out here. */
  different: string[];
  /** The settings of Access that it has. */
  vars: Record<string, unknown>;
};

const isSecret = (binding: Loose) => binding.type === "secret_text";

const commitIn = (version: Loose): string | undefined =>
  /^[0-9a-f]{40}$/.exec(version.annotations?.["workers/tag"] ?? "")?.[0];

/** What `ship` in cloud.ts writes beside a version, with a checksum of what lab proved. */
export const messageFor = (built: string) => `Files ${built}`;

export async function look(cloud: Cloudflare, settings: Settings): Promise<Seen> {
  const { name } = settings;
  const { subdomain } = (await cloud.find("/workers/subdomain")) ?? {};
  if (!subdomain)
    stop(
      "the account has no address on workers.dev yet. Open Workers & Pages once: README.md, step 3.",
    );
  const host = `${name}.${subdomain}.workers.dev`;

  const bucketName = settings.r2_buckets[0].bucket_name;
  const bucket = await cloud.find(`/r2/buckets/${bucketName}`);
  const seen: Seen = {
    ...{ host, worker: "none", secrets: [], different: [], vars: {} },
    bucket: !bucket ? "none" : (await cloud.files(bucketName)).length ? "used" : "empty",
  };
  const about = await cloud.find(`/workers/workers/${name}`);
  if (!about) return seen;
  seen.id = about.id;
  const script = `/workers/scripts/${name}`;
  const live = (await cloud.ask("GET", `${script}/deployments`)).deployments?.[0]?.versions ?? [];
  if (!live.length) return seen; // it has a name, and never had any code
  if (live.length > 1)
    stop(`two versions of ${name} are live at once. This script never does that.`);
  const version = await cloud.ask("GET", `${script}/versions/${live[0].version_id}`);
  const bindings: Loose[] = version.resources.bindings ?? [];
  const older = async () => {
    const { items = [] } = await cloud.ask("GET", `${script}/versions?deployable=true`);
    const all: Loose[] = [];
    for (const { id } of items.sort((a: Loose, b: Loose) => (b.number ?? 0) - (a.number ?? 0)))
      all.push(await cloud.ask("GET", `${script}/versions/${id}`));
    return all;
  };

  seen.secrets = bindings.filter(isSecret).map((binding) => binding.name);
  const expected = expectedBindings(settings);
  if (bindings.every(({ type, name }) => type === "plain_text" && !(name in expected))) {
    // Only the name is taken, unless an empty app was put in front of the real one.
    for (const old of await older()) {
      if ((old.resources.bindings ?? []).some(isSecret))
        stop(
          `an empty app is live as ${name}, but the real one was there before. Its data may be too.`,
        );
    }
    return { ...seen, worker: "empty" };
  }

  seen.commit = commitIn(version);
  seen.built = /^Files ([0-9a-f]{64})$/.exec(version.annotations?.["workers/message"] ?? "")?.[1];
  // A change in the dashboard or of one secret makes a version of its own.
  if (!seen.commit) seen.before = (await older()).map(commitIn).find((commit) => commit);
  for (const { name, text } of bindings)
    if (name.startsWith("ACCESS_") && text) seen.vars[name] = text;
  seen.different = [
    ...differences(expected, { ...leftOut(settings), ...readable(bindings) }, "binding"),
    ...differences(
      {
        date: settings.compatibility_date,
        flags: settings.compatibility_flags,
      },
      {
        date: version.resources.script_runtime?.compatibility_date,
        flags: version.resources.script_runtime?.compatibility_flags ?? [],
      },
      "compatibility",
    ),
    ...differences(
      {
        subdomain: { enabled: settings.workers_dev, previews_enabled: settings.preview_urls },
        observability: settings.observability,
        logpush: false,
        tail_consumers: [],
        references: { domains: [] },
      },
      { logpush: false, tail_consumers: [], references: { domains: [] }, ...about },
      "setting",
    ),
  ];
  const strange = bindings.filter(({ name }) => !(name in expected));
  seen.different.push(...strange.map(({ name }) => `binding ${name}, which isn't in the repo`));
  return { ...seen, worker: "ours" };
}

function expectedBindings({ durable_objects, r2_buckets, secrets, vars }: Settings): Loose {
  return Object.fromEntries([
    ...durable_objects.bindings.map((it: Loose) => [it.name, `class ${it.class_name}`]),
    ...r2_buckets.map((it: Loose) => [it.binding, `bucket ${it.bucket_name}`]),
    ...secrets.required.map((name: string) => [name, "a secret"]),
    // Access has its own check, against the applications that are there.
    ...Object.entries(vars).map(([name, value]) => [
      name,
      name.startsWith("ACCESS_") ? "of Access" : `${value}`,
    ]),
  ]);
}

/** Cloudflare may not list a setting of Access that is empty. Empty or missing, the Worker lets nobody in. */
const leftOut = ({ vars }: Settings): Loose =>
  Object.fromEntries(
    Object.keys(vars)
      .filter((name) => name.startsWith("ACCESS_"))
      .map((name) => [name, "of Access"]),
  );

const readable = (bindings: Loose[]): Loose =>
  Object.fromEntries(
    bindings.map((it) => [
      it.name,
      {
        durable_object_namespace: `class ${it.class_name}${it.script_name ? ` of ${it.script_name}` : ""}`,
        r2_bucket: `bucket ${it.bucket_name}`,
        secret_text: "a secret",
        plain_text: it.name.startsWith("ACCESS_") ? "of Access" : it.text,
        json: `${it.json}`,
      }[it.type as string] ?? it.type,
    ]),
  );

/** Where `have` isn't what `want` says. What it has beside that is left alone. */
export function differences(want: Loose, have: Loose, where: string): string[] {
  if (want && typeof want === "object" && !Array.isArray(want))
    return Object.keys(want).flatMap((key) =>
      differences(want[key], have?.[key], `${where} ${key}`),
    );
  if (Array.isArray(want) && Array.isArray(have) && want.length === have.length)
    return want.flatMap((one, at) => differences(one, have[at], where));
  return want === have ? [] : [where];
}

// MARK: Cloudflare Access

/** One of the two applications in front of a server. */
export type Application = {
  setting: "ACCESS_PHONE_AUD" | "ACCESS_AUD";
  what: string;
  /** What this repo says it has to be. */
  want: Loose;
  /** What is there, if it is. */
  id?: string;
  aud?: string;
  different: string[];
};
export type Access = { team: string; applications: Application[]; strange: string[] };

/** Marks a phone's service token as one for this server, so that a token for lab opens nothing in live. */
export const tagOf = (server: string) => ({ server });

export async function lookAtAccess(
  cloud: Cloudflare,
  { name }: Settings,
  { host, id: worker }: Seen,
  email: string,
): Promise<Access> {
  const team = (await cloud.find("/access/organizations"))?.auth_domain;
  if (!/^[a-z0-9-]+\.cloudflareaccess\.com$/.test(team ?? ""))
    stop("the account has no Zero Trust team yet. README.md, step 3.");
  const logins = await cloud.list("/access/identity_providers");
  const login = logins.find((one) => one.type === "cloudflare")?.id;
  if (!login) stop('the team has no login method "Cloudflare". README.md, the table at the end.');

  const wanted: Pick<Application, "setting" | "what" | "want">[] = [
    {
      setting: "ACCESS_PHONE_AUD",
      what: "phones, with a service token each. Health stays open, and says nothing about anybody",
      want: application(`${name} phones`, `${host}/v1`, {
        // Exactly this path, and none below it.
        overrides: [{ path_pattern: "/v1/health", behavior: "public" }],
        policy: {
          decision: "non_identity",
          include: [{ service_token_tag: { key: "server", value: name } }],
        },
        // A phone hears no, instead of getting a login page.
        more: { service_auth_401_redirect: true },
      }),
    },
    {
      setting: "ACCESS_AUD",
      what: "the operator: you alone, signed in to Cloudflare, for 30 minutes each time",
      want: application(`${name} operator`, `${host}/v1/ops`, {
        // A policy can have a longer session of its own.
        policy: { decision: "allow", include: [{ email: { email } }], session_duration: "30m" },
        more: {
          session_duration: "30m",
          allowed_idps: [login],
          auto_redirect_to_identity: true,
          http_only_cookie_attribute: true,
        },
      }),
    },
  ];
  const there = await cloud.list("/access/apps");
  const applications: Application[] = [];
  for (const one of wanted) {
    const { name, policies, ...rest } = one.want;
    const same = there.filter((app) => app.name === name);
    if (same.length > 1) stop(`there are two applications "${name}" in Access.`);
    if (!same[0]) {
      applications.push({ ...one, different: [] });
      continue;
    }
    const app = await cloud.ask("GET", `/access/apps/${same[0].id}`);
    const [{ name: _, precedence: __, ...policy }] = policies;
    // Another public path would be in here, and a longer session in the policy.
    const have = { ...app, destinations: app.destinations?.map(withOverrides) };
    const want = {
      ...rest,
      destinations: rest.destinations.map(withOverrides),
      policies: [policy],
    };
    const different = differences(want, have, name);
    const own = app.policies?.[0]?.session_duration;
    if (!policy.session_duration && own && own !== app.session_duration)
      different.push(`${name} policies session_duration`);
    applications.push({ ...one, id: app.id, aud: app.aud, different });
  }
  // It could win over ours and let anybody through: by address, for this Worker, or for all of them.
  const names = wanted.map((one) => one.want.name);
  const isForUs = (app: Loose) => {
    const text = JSON.stringify(app);
    const isForAll = app.destinations?.some((one: Loose) => one.type === "all_workers");
    const isHere = text.includes(host) || (worker !== undefined && text.includes(worker));
    return isHere || isForAll || /\*[^"/]*\.workers\.dev/.test(text);
  };
  const strange = there
    .filter((app) => !names.includes(app.name) && isForUs(app))
    .map((app) => `another application in Access, "${app.name}"`);
  return { team: `https://${team}`, applications, strange };
}

const withOverrides = (one: Loose) => ({ ...one, overrides: one.overrides ?? [] });

type Rules = { overrides?: Loose[]; policy: Loose; more: Loose };

const application = (name: string, uri: string, { overrides, policy, more }: Rules): Loose => ({
  type: "self_hosted",
  name,
  domain: uri,
  destinations: [{ type: "public", uri, ...(overrides && { overrides }) }],
  app_launcher_visible: false,
  policies: [{ name, precedence: 1, ...policy }],
  ...more,
});

/** The settings of the Worker that go with these applications. Empty ones let nobody in. */
export const varsOf = ({ team, applications }: Access): Record<string, string> => ({
  ACCESS_TEAM: team,
  ...Object.fromEntries(applications.map(({ setting, aud }) => [setting, aud ?? ""])),
});
