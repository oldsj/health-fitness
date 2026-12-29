// Which commit goes live, its settings, and the files built from it.
import { createHash } from "node:crypto";
import { existsSync, mkdirSync, readdirSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { join } from "node:path";
import { type Loose, need, parse, stop, type World } from "./world.ts";

export type Place = "lab" | "live";

/** The settings of one environment, as `wrangler.jsonc` has them. */
export type Settings = Loose & { name: string };

export type Release = {
  commit: string;
  /** The server's folder in a fresh copy of the commit, with what was built in it. */
  server: string;
  /** Names exactly these files: what lab proved and what goes live have to be the same. */
  built: string;
};

const git = (world: World, why: string, ...args: string[]) =>
  need(world, why, "git", ["-C", world.root, ...args]);

export async function isBefore(world: World, old: string, next: string): Promise<boolean> {
  const args = ["-C", world.root, "merge-base", "--is-ancestor", old, next];
  return (await world.run("git", args)).code === 0;
}

/** The commit in this folder. It has to be on `main`. */
export async function commitHere(world: World): Promise<string> {
  const changes = await git(world, "git doesn't work here.", "status", "--porcelain");
  if (changes.trim()) stop("there are changes in this folder that aren't in a commit.");
  // If GitHub doesn't answer, what this Mac knows of main is enough.
  const env = { GIT_HTTP_LOW_SPEED_LIMIT: "1000", GIT_HTTP_LOW_SPEED_TIME: "20" };
  await world.run("git", ["-C", world.root, "fetch", "--quiet", "origin", "main"], { env });
  const commit = (await git(world, "there is no commit.", "rev-parse", "HEAD")).trim();
  if (!/^[0-9a-f]{40}$/.test(commit)) stop("git didn't name the commit.");
  if (!(await isBefore(world, commit, "origin/main")))
    stop("this folder isn't on main. README.md, step 2.");
  const title = ["log", "-1", "--format=%h, %s (%ad)", "--date=format:%b %e, %H:%M", commit];
  world.say(`Commit:  ${(await git(world, "there is no commit.", ...title)).trim()}`);
  return commit;
}

/** The same, if it also passed every check on GitHub. Only such a commit may go to Cloudflare. */
export async function checkedCommit(world: World): Promise<string> {
  const commit = await commitHere(world);
  const origin = await git(world, "this folder has no origin.", "remote", "get-url", "origin");
  const [, repo] = /github\.com[/:]([\w.-]+\/[\w.-]+?)(?:\.git)?$/.exec(origin.trim()) ?? [];
  // The repo is public, so this needs no sign-in. Whatever isn't a clear yes is a no.
  const url = `https://api.github.com/repos/${repo}/commits/${commit}/check-runs?per_page=100`;
  const answer = await world.fetch(url, { headers: { "user-agent": "app-server-release/1.0" } });
  if (answer.status !== 200)
    stop(`GitHub didn't say whether the checks passed (${answer.status}). Try again in an hour.`);
  const { total_count, check_runs } = parse(await answer.text(), "GitHub's answer");
  const runs: Loose[] = Array.isArray(check_runs) ? check_runs : [];
  const bad = runs.filter(
    ({ status, conclusion, head_sha }) =>
      status !== "completed" || conclusion !== "success" || head_sha !== commit,
  );
  if (bad.length || total_count !== runs.length || !runs.some((run) => run.name === "server"))
    stop(
      `the checks on GitHub haven't all passed for this commit${bad.length ? ` (${bad.map((run) => run.name).join(", ")})` : ""}. README.md, step 2.`,
    );
  return commit;
}

// Whatever else turns up in the settings, this script has to learn first: it could be an address, or
// something to compare with what is live.
const KNOWN =
  `name main compatibility_date compatibility_flags workers_dev preview_urls observability
  exports durable_objects r2_buckets secrets vars`.split(/\s+/);

/** The settings of a commit, for one environment. Without the build, which has run by then. */
export async function settingsOf(world: World, commit: string, place: Place): Promise<Settings> {
  const file = `${commit}:server/wrangler.jsonc`;
  const text = await git(world, "this commit has no settings.", "show", file);
  // Takes out the comments, but nothing inside quotes.
  const plain = text.replace(
    /("(?:\\.|[^"\\])*")|\/\/.*|\/\*[\s\S]*?\*\//g,
    (_, quoted) => quoted ?? "",
  );
  const { $schema, build, env, ...shared } = parse(plain, "wrangler.jsonc");
  const all = [shared, env?.lab, env?.live];
  // One name or one bucket for two of them would mix invented data with real data.
  for (const one of [(it: Loose) => it?.name, (it: Loose) => it?.r2_buckets?.[0]?.bucket_name]) {
    if (new Set(all.map(one)).size !== 3 || !all.every(one))
      stop("lab and live don't each have a name and a bucket of their own in wrangler.jsonc.");
  }
  const settings = { ...shared, ...env[place] };
  const strange = Object.keys(settings).filter((name) => !KNOWN.includes(name));
  if (strange.length) stop(`this script doesn't know the setting ${strange.join(", ")} yet.`);
  if (!settings.name.endsWith(`-${place}`)) stop(`${settings.name} isn't a name for ${place}.`);
  return settings;
}

/** Builds a commit from a fresh copy. The second time it takes what is there, if nothing changed it. */
export async function build(world: World, commit: string): Promise<Release> {
  const folder = join(world.builds, commit);
  const server = join(folder, "source/server");
  const note = join(folder, "built");
  if (existsSync(note)) {
    const built = readFileSync(note, "utf8");
    if (built !== filesOf(server)) stop(`somebody changed the built files. Delete ${folder}`);
    world.say("Built:   already, from a fresh copy");
    return { commit, server, built };
  }

  world.say("Building the server from a fresh copy. The first time takes some minutes.");
  // Only one is kept. They are big, and none has anything that can't be made again.
  if (existsSync(world.builds)) {
    for (const old of readdirSync(world.builds).filter((name) => /^[0-9a-f]{40}$/.test(name)))
      rmSync(join(world.builds, old), { recursive: true });
  }
  mkdirSync(join(folder, "source"), { recursive: true });
  const packed = join(folder, "source.tar");
  await git(world, "it can't copy the commit.", "archive", "--output", packed, commit);
  const source = join(folder, "source");
  await need(world, "it can't unpack the copy.", "tar", ["-xf", packed, "-C", source]);
  // No secret is in here: the build runs before this script has read any.
  const { HOME = "", PATH = "" } = process.env;
  const path = `${HOME}/.cargo/bin:/opt/homebrew/opt/rustup/bin:${PATH}`;
  const steps: [string, string[]][] = [
    ["npm", ["ci", "--ignore-scripts", "--no-audit", "--no-fund"]],
    ["rustup", ["toolchain", "install", "--profile", "minimal"]],
    ["../tools/ci/install-worker-build.sh", []],
    ["npm", ["run", "build"]],
  ];
  for (const [program, args] of steps) {
    world.say(`  ${[program, ...args].join(" ")}`);
    await need(world, "the build failed. Nothing was sent.", program, args, {
      cwd: server,
      env: { PATH: path, RUNNER_TEMP: folder },
    });
  }
  const built = filesOf(server);
  writeFileSync(note, built);
  return { commit, server, built };
}

/** One checksum over everything that is sent. */
function filesOf(server: string): string {
  const folder = join(server, "crates/worker/build");
  const names = readdirSync(folder, { recursive: true, withFileTypes: true })
    .filter((entry) => entry.isFile())
    .map((entry) => join(entry.parentPath, entry.name))
    .sort();
  const all = createHash("sha256");
  for (const name of names) {
    const file = createHash("sha256").update(readFileSync(name)).digest("hex");
    all.update(`${file} ${name.slice(folder.length)}\n`);
  }
  return all.digest("hex");
}
