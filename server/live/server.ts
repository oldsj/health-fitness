// Talks to a server that is live: as nobody, as the operator, and as a phone.
import { rmSync } from "node:fs";
import { type Loose, need, parse, Stop, stop, type World } from "./world.ts";

type Request = {
  method?: string;
  body?: unknown;
  headers?: Record<string, string>;
  /** How long the answer may take. */
  minutes?: number;
};
type Answer = { status: number; text: string; to: string };

export async function send(
  world: World,
  host: string,
  path: string,
  { method = "GET", body, headers = {}, minutes }: Request = {},
): Promise<Answer> {
  const init = {
    method,
    // Cloudflare turns some programs away on workers.dev if they don't say who they are.
    headers: { "user-agent": "app-server-release/1.0", ...headers },
    ...(body !== undefined && { body: JSON.stringify(body) }),
  };
  const response = await world.fetch(`https://${host}${path}`, init, minutes);
  const to = response.headers.get("location") ?? "";
  return { status: response.status, text: await response.text(), to };
}

/** The refusal of the Worker itself. Access never answers this. */
const isOurNo = ({ status, text }: Answer) =>
  status === 401 && text.replace(/\s/g, "") === '{"error":"unauthorized"}';

const FOR_PHONES = [
  "POST /v1/sync",
  "GET /v1/export",
  "GET /v1/devices",
  "DELETE /v1/devices/none",
  "GET /v1/claude",
  "PUT /v1/claude",
  "DELETE /v1/claude",
  // Claude's own address. It has no application yet, so it is shut like the phones' part, which it lies in.
  "POST /v1/mcp",
];
const FOR_THE_OPERATOR = ["GET /v1/ops/status", "POST /v1/ops/devices", "POST /v1/ops/backups"];

/**
 * What somebody gets who isn't signed in, where that isn't right. Without a `team` the Worker itself has
 * to refuse, because Access isn't there yet.
 */
export async function signedOut(world: World, host: string, team?: string): Promise<string[]> {
  const wrong: string[] = [];
  const see = async (route: string, right: (answer: Answer) => boolean, headers = {}) => {
    const [method = "", path = ""] = route.split(" ");
    const answer = await send(world, host, path, { method, headers });
    if (!right(answer)) wrong.push(`${route} answered ${answer.status}`);
  };
  await see("GET /", ({ status }) => status === 404);
  await see("GET /v1/health", ({ status, text }) => status === 200 && text.startsWith("{"));
  for (const route of FOR_PHONES) {
    await see(route, (answer) =>
      team ? answer.status === 401 && !isOurNo(answer) : isOurNo(answer),
    );
  }
  for (const route of FOR_THE_OPERATOR) {
    await see(route, (answer) => (team ? answer.to.startsWith(`${team}/`) : isOurNo(answer)));
  }
  if (team) {
    const headers = {
      "cf-access-client-id": `${"0".repeat(32)}.access`,
      "cf-access-client-secret": "0".repeat(64),
    };
    const isNo = (answer: Answer) => [401, 403].includes(answer.status) && !isOurNo(answer);
    await see("GET /v1/devices", isNo, headers);
  }
  return wrong;
}

/** Tries for some minutes, because a new address or a change takes a while to be everywhere. */
export async function eventually(world: World, look: () => Promise<string[]>): Promise<string[]> {
  for (let tries = 1; ; tries++) {
    const wrong = await look().catch((error) => {
      if (error instanceof Stop) return [error.message]; // no answer at all, so far
      throw error;
    });
    if (!wrong.length || tries === 60) return wrong;
    if (tries === 2) world.say("  Not yet. This can take a few minutes.");
    await world.wait(5000);
  }
}

export type Operator = (
  method: string,
  path: string,
  body?: unknown,
  minutes?: number,
) => Promise<Answer>;

/**
 * Signs the owner in through their browser, as Cloudflare's own program does it. That program writes the
 * sign-in to its home folder, so it gets one of its own, which is deleted right after it.
 */
export async function signIn(world: World, host: string, key: string): Promise<Operator> {
  world.say("\nYour browser opens now. Sign in to Cloudflare there, and come back here.");
  const url = `https://${host}/v1/ops/status`;
  const why = "you weren't signed in. README.md, the table at the end.";
  const args = ["access", "login", "--no-verbose", "--auto-close", url];
  const HOME = world.folder();
  const said = await need(world, why, "cloudflared", args, { env: { HOME }, aloud: true }).finally(
    () => rmSync(HOME, { recursive: true, force: true }),
  );
  const token = said.trim();
  if (!/^[\w-]+\.[\w-]+\.[\w-]+$/.test(token)) stop(why);
  world.hide(token);
  const headers = { "cf-access-token": token, authorization: `Bearer ${key}` };
  return async (method, path, body, minutes = 2) => {
    const ask = () => send(world, host, `/v1/ops/${path}`, { method, body, headers, minutes });
    const answer = await ask();
    // The first request makes the Worker fetch the team's keys, which can take it a moment.
    if (answer.status !== 401) return answer;
    await world.wait(1000);
    return ask();
  };
}

/** The answer to something that has to work. */
export async function done(answer: Promise<Answer>, what: string): Promise<Loose> {
  const { status, text } = await answer;
  if (status !== 200)
    stop(`the server refused to ${what}: ${status}. README.md, the table at the end.`);
  return parse(text, "the server's answer");
}

export type Key = { client_id: string; client_secret: string };
export type Phone = (method: string, path: string, body?: unknown) => Promise<Answer>;

const signedBy = (key: Key) => ({
  "cf-access-client-id": key.client_id,
  "cf-access-client-secret": key.client_secret,
});

export function phone(world: World, host: string, key: Key): Phone {
  return async (method, path, body) => {
    for (let tries = 1; ; tries++) {
      const answer = await send(world, host, `/v1/${path}`, {
        method,
        body,
        headers: signedBy(key),
      });
      if (answer.status !== 503 || tries === 5) return answer;
      await world.wait(1000);
    }
  };
}

/** A phone's key opens the phone's routes, and none of the operator's, even with the operator's key. */
export async function checkPhone(
  world: World,
  host: string,
  key: Key,
  operatorKey: string,
): Promise<void> {
  const [wrong] = await eventually(world, async () => {
    const { status } = await phone(world, host, key)("GET", "devices");
    return status === 200 ? [] : [`the phone's key got ${status}`];
  });
  if (wrong) stop(`${wrong}. README.md, the table at the end.`);
  const authorization = `Bearer ${operatorKey}`;
  for (const headers of [{ authorization }, { ...signedBy(key), authorization }]) {
    const { status, text } = await send(world, host, "/v1/ops/status", { headers });
    if (status === 200 || text.includes("users"))
      stop("the operator's part opens without your sign-in. Don't go on.");
  }
}
