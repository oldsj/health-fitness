// What the release script reaches outside itself: other programs, the network, the owner's keyboard
// and screen. The tests put stand-ins in its place.
import { spawn } from "node:child_process";
import { mkdtempSync, rmSync } from "node:fs";
import { request } from "node:https";
import { homedir, tmpdir } from "node:os";
import { join } from "node:path";
import { createInterface } from "node:readline/promises";
import { Writable } from "node:stream";
import { fileURLToPath } from "node:url";

/** Why the script stops, in words for the owner. */
export class Stop extends Error {}
export function stop(why: string): never {
  throw new Stop(why);
}

/** Parsed JSON of somebody else. What matters in it is checked where it is used. */
// biome-ignore lint/suspicious/noExplicitAny: see above
export type Loose = any;

export type Run = {
  /** What it reads. Beside `env`, the only way for a secret into another program. */
  input?: string;
  /** On top of the few names that every program gets. */
  env?: Record<string, string>;
  cwd?: string;
  /** Lets it talk to the owner. */
  aloud?: boolean;
};
export type Done = { code: number; out: string; err: string };

export interface World {
  /** The clone that this script runs from. */
  root: string;
  /** A file with what the owner answered once. No secrets. */
  kept: string;
  /** A folder for fresh copies of the repo, and what was built from them. */
  builds: string;
  run(program: string, args: string[], options?: Run): Promise<Done>;
  /** Never follows a redirect. An answer may take 2 minutes, or as many as it is told. */
  fetch(url: string, init?: RequestInit, minutes?: number): Promise<Response>;
  /** `hidden` if it is a secret: nothing shows while it is typed. */
  ask(question: string, hidden?: boolean): Promise<string>;
  say(text: string): void;
  /** From now on this text is never shown, whoever says it. */
  hide(secret: string): void;
  /** A new, empty folder. It is gone when the script ends, however that happens. */
  folder(): string;
  wait(ms: number): Promise<void>;
}

/** Runs a program that has to work. Its output is shown only if it doesn't. */
export async function need(
  world: World,
  why: string,
  program: string,
  args: string[],
  options?: Run,
): Promise<string> {
  const { code, out, err } = await world.run(program, args, options);
  if (code === 0) return out;
  world.say(`${out}\n${err}`.trim().split("\n").slice(-40).join("\n"));
  return stop(why);
}

/** JSON from another program. An error of `JSON.parse` would quote it, and it can hold a secret. */
export function parse(text: string, what: string): Loose {
  try {
    return JSON.parse(text);
  } catch {
    return stop(`${what} isn't what this script expected.`);
  }
}

/** Shows what will happen, and goes on only after the whole word. */
export async function agree(world: World, changes: string[], word = "yes"): Promise<void> {
  world.say(
    `\nWhat happens when you type ${word}:\n${changes.map((it) => `  - ${it}`).join("\n")}`,
  );
  if ((await world.ask(`Go ahead? Type ${word}: `)).trim() !== word) stop("nothing was changed.");
}

// Every program gets these and nothing else, so no key or setting of another job comes along.
const PASSED = "PATH HOME USER LOGNAME SHELL TMPDIR TERM TERM_PROGRAM LANG LC_ALL".split(" ");
// With these, Node itself would send requests elsewhere, trust somebody else, or load more code.
const REFUSED =
  /^(NODE_(OPTIONS|EXTRA_CA_CERTS|TLS_REJECT_UNAUTHORIZED|USE_ENV_PROXY)|SSL_CERT_.*)$/;

/** Node's own `fetch` always gives up after 5 minutes without an answer. This one waits for its signal. */
export const fetchSlowly = (
  url: string,
  { method = "GET", headers, body, signal }: RequestInit,
): Promise<Response> =>
  new Promise((done, fail) => {
    const options = { method, headers: Object.fromEntries(new Headers(headers)) };
    const asked = request(url, { ...options, ...(signal && { signal }) }, (answer) => {
      const parts: Buffer[] = [];
      answer.on("data", (part) => parts.push(part)).on("error", fail);
      answer.on("end", () =>
        done(new Response(Buffer.concat(parts), { status: answer.statusCode ?? 0 })),
      );
    });
    asked.on("error", fail).end(body);
  });

export function realWorld(): World {
  const set = Object.keys(process.env).filter((name) => REFUSED.test(name));
  if (set.length) stop(`${set.join(" and ")} is set in this window. Unset it and try again.`);
  if (!process.stdin.isTTY) stop("this script asks questions, so it needs a Terminal window.");
  const passed = Object.fromEntries(
    PASSED.flatMap((name) => (process.env[name] ? [[name, process.env[name]]] : [])),
  );
  const secrets = new Set<string>();
  const folders: string[] = [];
  process.on("exit", () => {
    for (const folder of folders) rmSync(folder, { recursive: true, force: true });
  });
  for (const signal of ["SIGINT", "SIGTERM", "SIGHUP"]) process.on(signal, () => process.exit(130));
  return {
    root: fileURLToPath(new URL("../..", import.meta.url)),
    kept: join(homedir(), ".config/health-fitness/server-live.json"),
    builds: join(homedir(), "Library/Caches/health-fitness-server"),
    run: (program, args, { input, env, cwd, aloud } = {}) =>
      new Promise((done) => {
        const child = spawn(program, args, {
          ...(cwd && { cwd }),
          env: { ...passed, ...env },
          stdio: ["pipe", "pipe", aloud ? "inherit" : "pipe"],
        });
        const said = { out: "", err: "" };
        child.stdout?.setEncoding("utf8").on("data", (text) => {
          said.out += text;
        });
        child.stderr?.setEncoding("utf8").on("data", (text) => {
          said.err += text;
        });
        child.on("error", () => done({ code: 127, out: "", err: `${program} didn't start.` }));
        child.on("close", (code) => done({ code: code ?? 1, ...said }));
        child.stdin?.on("error", () => {}); // it may not read all of it
        child.stdin?.end(input ?? "");
      }),
    fetch: (url, init, minutes = 2) => {
      const signal = AbortSignal.timeout(minutes * 60_000);
      const answer =
        minutes < 5
          ? fetch(url, { ...init, redirect: "manual", signal })
          : fetchSlowly(url, { ...init, signal });
      return answer.catch(() => stop(`${new URL(url).host} didn't answer.`));
    },
    ask: async (question, hidden) => {
      if (hidden) process.stdout.write(question);
      const nowhere = new Writable({ write: (_text, _encoding, done) => done() });
      const output = hidden ? nowhere : process.stdout;
      const line = createInterface({ input: process.stdin, output, terminal: true });
      const answer = await new Promise<string>((done) => {
        line.once("SIGINT", () => process.exit(130));
        line.once("close", () => done(""));
        line.question(hidden ? "" : question).then(done, () => done(""));
      });
      line.close();
      if (hidden) process.stdout.write("\n");
      return answer;
    },
    say: (text) => {
      let shown = text;
      for (const secret of secrets) shown = shown.replaceAll(secret, "[hidden]");
      console.log(shown);
    },
    hide: (secret) => secrets.add(secret),
    folder: () => {
      const folder = mkdtempSync(join(tmpdir(), "server-live-"));
      folders.push(folder);
      return folder;
    },
    wait: (ms) => new Promise((done) => setTimeout(done, ms)),
  };
}
