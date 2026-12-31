// Stands in for Cloudflare Access, for tests and scripts: its public keys at an address on this
// machine, and the tokens it adds for whoever signed in, a person or a phone. The key is made up at each start. A Worker
// trusts it only if its settings name this address, and no Worker on Cloudflare can reach it.
import { generateKeyPairSync, type KeyObject, randomBytes, sign } from "node:crypto";
import { createServer, type ServerResponse } from "node:http";
import type { AddressInfo } from "node:net";

const part = (value: unknown) => Buffer.from(JSON.stringify(value)).toString("base64url");
const newKey = () => generateKeyPairSync("rsa", { modulusLength: 2048 });

/** The Client ID of a new service token. */
export const newClientId = (): string => `${randomBytes(16).toString("hex")}.access`;

export class Access {
  readonly aud = "invented-application";
  /** The application for phones. */
  readonly phoneAud = "invented-application-for-phones";
  /** The application for Claude. */
  readonly claudeAud = "invented-application-for-claude";
  /** Who signs in, and must be in no log. */
  readonly email = "operator@example.com";
  /** How often someone asked for the keys. */
  asked = 0;
  /** Answers instead of the keys, if a test wants that. */
  answer: ((response: ServerResponse) => void) | null = null;
  #id = 0;
  #keys = newKey();
  #server = createServer((request, response) => {
    this.asked += 1;
    if (request.url !== "/cdn-cgi/access/certs") response.writeHead(404).end();
    else if (this.answer) this.answer(response);
    else response.end(this.certs());
  });

  static async start(): Promise<Access> {
    const access = new Access();
    await new Promise<void>((ready) => access.#server.listen(0, "127.0.0.1", ready));
    return access;
  }

  /** Its address, which every token names. */
  get team(): string {
    return `http://127.0.0.1:${(this.#server.address() as AddressInfo).port}`;
  }

  get publicKey(): KeyObject {
    return this.#keys.publicKey;
  }

  /** What the real one answers when someone asks for its keys. */
  certs(): string {
    const key = { ...this.publicKey.export({ format: "jwk" }), alg: "RS256", use: "sig" };
    return JSON.stringify({ keys: [{ ...key, kid: `${this.#id}` }] });
  }

  /** From now on it signs with another key. The old one is gone. */
  changeKey(): void {
    this.#id += 1;
    this.#keys = newKey();
  }

  /** The token of a person, unless `claims` or `head` say something else. */
  token(claims = {}, head = {}, key = this.#keys.privateKey, digest = "sha256"): string {
    const iat = Math.floor(Date.now() / 1000) - 5;
    const body = {
      ...{ type: "app", iss: this.team, aud: [this.aud], email: this.email, sub: "invented" },
      ...{ iat, nbf: iat, exp: iat + 100 * 365 * 86_400 },
      ...claims,
    };
    const signed = `${part({ alg: "RS256", kid: `${this.#id}`, typ: "JWT", ...head })}.${part(body)}`;
    return `${signed}.${sign(digest, Buffer.from(signed), key).toString("base64url")}`;
  }

  /** The token of a phone, which has a service token. As Access makes them: no address, and no `nbf`. */
  phoneToken(client_id: string, claims = {}, head = {}, key = this.#keys.privateKey): string {
    const phone = { aud: [this.phoneAud], common_name: client_id, sub: "" };
    return this.token({ ...phone, email: undefined, nbf: undefined, ...claims }, head, key);
  }

  /** The token that comes with Claude's requests, after this person signed in for it. */
  claudeToken(sub = "invented", claims = {}): string {
    return this.token({ aud: [this.claudeAud], sub, ...claims });
  }

  close(): void {
    this.#server.close();
    this.#server.closeAllConnections();
  }
}
