/**
 * Seals and opens a backup without the Worker, from what docs/architecture.md says about it. So this
 * also shows that the owner's copy of the key is enough to read one.
 */
import { createCipheriv, createDecipheriv, createHash, hkdfSync, randomBytes } from "node:crypto";

/** Invented keys, as the secret `DATA_KEYS` has them. */
const invented = (text: string) => createHash("sha256").update(text).digest("hex");
export const DATA_KEY = invented("an invented key");
export const NEW_DATA_KEY = invented("the invented key after that");

const PART = 256 * 1024;
export const SEALED_PART = PART + 32;
/** How big the file in a backup of this size is. */
export const sizeInside = (sealed: number) => sealed - 32 * Math.ceil(sealed / SEALED_PART);

const keyFor = (key: string, purpose: string) =>
  Buffer.from(hkdfSync("sha256", Buffer.from(key, "hex"), "", purpose, 32));
const nameOf = (key: string) => keyFor(key, "name").subarray(0, 4);

const split = (bytes: Buffer, size: number) =>
  Array.from({ length: Math.ceil(bytes.length / size) }, (_, i) =>
    bytes.subarray(i * size, (i + 1) * size),
  );
const place = (part: number, parts: number) => Buffer.from(`part ${part + 1} of ${parts}`);

export function sealBackup(name: string, text: string, key = DATA_KEY): Buffer {
  const parts = split(Buffer.from(text), PART);
  const sealed = parts.map((part, i) => {
    const nonce = randomBytes(12);
    const cipher = createCipheriv("aes-256-gcm", keyFor(key, `backup ${name}`), nonce);
    cipher.setAAD(place(i, parts.length));
    const hidden = Buffer.concat([cipher.update(part), cipher.final()]);
    return Buffer.concat([nameOf(key), nonce, hidden, cipher.getAuthTag()]);
  });
  return Buffer.concat(sealed);
}

export function openBackup(name: string, bytes: Buffer, key = DATA_KEY): string {
  const parts = split(bytes, SEALED_PART);
  const opened = parts.map((part, i) => {
    if (!part.subarray(0, 4).equals(nameOf(key))) throw new Error("another key");
    const nonce = part.subarray(4, 16);
    const cipher = createDecipheriv("aes-256-gcm", keyFor(key, `backup ${name}`), nonce);
    cipher.setAAD(place(i, parts.length));
    cipher.setAuthTag(part.subarray(-16));
    return Buffer.concat([cipher.update(part.subarray(16, -16)), cipher.final()]);
  });
  return Buffer.concat(opened).toString();
}
