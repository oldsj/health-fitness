// What the owner has: their answers, which are asked for once and kept on this Mac, and their secrets,
// which are only ever in 1Password and in memory.
import { mkdirSync, readFileSync, renameSync, writeFileSync } from "node:fs";
import { dirname } from "node:path";
import { need, parse, stop, type World } from "./world.ts";

/** Nothing here is a secret, and nothing here belongs in the repo. */
export type Facts = {
  /** The ID of the account at Cloudflare. */
  account?: string;
  /** The address the owner signs in to Cloudflare with. */
  email?: string;
  /** The ID of the vault in 1Password, and of the 1Password account if there are more. */
  vault?: string;
  onePassword?: string;
  /** What passed the restore test in lab, last. */
  proved?: { commit: string; built: string };
};

export function facts(world: World): Facts {
  let text = "{}";
  try {
    text = readFileSync(world.kept, "utf8");
  } catch {
    // Nothing was kept yet.
  }
  return parse(text, world.kept);
}

export function keep(world: World, more: Facts): void {
  const text = JSON.stringify({ ...facts(world), ...more }, null, 2);
  mkdirSync(dirname(world.kept), { recursive: true });
  writeFileSync(`${world.kept}.new`, `${text}\n`, { mode: 0o600 });
  renameSync(`${world.kept}.new`, world.kept);
}

/** Asks until the answer has the right form. */
export async function askFor(
  world: World,
  question: string,
  form: RegExp,
  hidden = false,
): Promise<string> {
  for (let tries = 0; tries < 3; tries++) {
    const answer = (await world.ask(`${question}: `, hidden)).trim();
    if (form.test(answer)) return answer;
    world.say("That isn't what it looks like. Once more.");
  }
  return stop("it can't go on without that.");
}

/** The owner's 1Password. Secrets go in through a pipe, never as an argument, which others can see. */
export class Safe {
  readonly #world: World;
  readonly #vault: string;
  readonly #which: string[];

  private constructor(world: World, vault: string, which: string[]) {
    this.#world = world;
    this.#vault = vault;
    this.#which = which;
  }

  static async open(world: World): Promise<Safe> {
    let { vault, onePassword } = facts(world);
    const op = async (why: string, ...args: string[]) =>
      parse(await need(world, why, "op", [...args, "--format", "json"]), "1Password's answer");
    if (!vault || onePassword === undefined) {
      const closed = "1Password didn't answer. README.md, step 1.";
      const accounts = await op(closed, "account", "list");
      onePassword = "";
      if (accounts.length > 1) {
        world.say(accounts.map((one: { url: string }) => `  ${one.url}`).join("\n"));
        onePassword = await askFor(world, "Which of these 1Password accounts", /^[\w.-]+$/);
      }
      const name = await askFor(world, "The 1Password vault for this app's keys", /^\S.*$/);
      const which = onePassword ? ["--account", onePassword] : [];
      vault = (await op(`there is no vault ${name}.`, "vault", "get", name, ...which)).id as string;
      keep(world, { vault, onePassword });
    }
    return new Safe(world, vault, onePassword ? ["--account", onePassword] : []);
  }

  async #op(why: string, args: string[], input?: string): Promise<string> {
    return need(this.#world, why, "op", [...args, ...this.#which], input ? { input } : {});
  }

  /** The titles of what is there, with the ID of each. If 1Password doesn't answer, the script stops. */
  async list(): Promise<{ id: string; title: string }[]> {
    const closed = "1Password didn't answer.";
    const args = ["item", "list", "--vault", this.#vault, "--format", "json"];
    const said = (await this.#op(closed, args)).trim();
    const items = said ? parse(said, "1Password's list") : null;
    if (Array.isArray(items)) return items;
    // It can say nothing about an empty vault. If that were a mistake, the script would make second
    // keys, so 1Password has to say it in another way too.
    const about = ["vault", "get", this.#vault, "--format", "json"];
    const { items: count } = parse(await this.#op(closed, about), "1Password's answer");
    if (items === null && count === 0) return [];
    return stop(
      "1Password doesn't say clearly what is in the vault. If it is empty, put any note in it. Then run this again.",
    );
  }

  /** The item with this title, if there is one. */
  async find(title: string): Promise<string | undefined> {
    const found = (await this.list()).filter((item) => item.title === title);
    if (found.length > 1)
      stop(`"${title}" is in 1Password twice. README.md, the table at the end.`);
    return found[0]?.id;
  }

  async read(id: string, field: string): Promise<string> {
    const args = ["read", "--no-newline", `op://${this.#vault}/${id}/${field}`];
    const secret = (await this.#op(`1Password didn't give "${field}".`, args)).trim();
    if (!secret) stop(`"${field}" is empty in 1Password.`);
    this.#world.hide(secret);
    return secret;
  }

  /** Makes a new item and reads it back, so what is used from here on is what was saved. */
  async save(title: string, note: string, secrets: Record<string, string>): Promise<string> {
    if (await this.find(title)) stop(`"${title}" is already in 1Password.`);
    for (const secret of Object.values(secrets)) this.#world.hide(secret);
    const notes = { id: "notesPlain", type: "STRING", purpose: "NOTES", label: "notesPlain" };
    const fields = Object.entries(secrets).map(([label, value]) => {
      return { id: label, type: "CONCEALED", label, value };
    });
    const item = { title, category: "SECURE_NOTE", fields: [{ ...notes, value: note }, ...fields] };
    const args = ["item", "create", "--vault", this.#vault, "--format", "json", "-"];
    await this.#op("1Password didn't save it. Nothing was used.", args, JSON.stringify(item));
    const id = (await this.find(title)) ?? stop(`"${title}" isn't in 1Password. Nothing was used.`);
    for (const [field, secret] of Object.entries(secrets)) {
      if ((await this.read(id, field)) !== secret) stop(`1Password has another "${field}".`);
    }
    return id;
  }
}
