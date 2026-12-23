/** The most bytes one sync can send. */
export const MAX_SYNC_BYTES = 4 * 1024 * 1024;

/** Every answer. `no-store`, because almost all of them are about one user. */
export function json(body: unknown, status = 200): Response {
  return textAnswer(JSON.stringify(body), status);
}

export function textAnswer(text: string, status = 200): Response {
  return new Response(text, { status, headers: { "content-type": "application/json" } });
}

/** Ends the request with an error that the device or script can act on. */
export class Problem extends Error {
  constructor(
    readonly status: number,
    readonly code: string,
    readonly more: Record<string, unknown> = {},
  ) {
    super(code);
  }
}

/** `undefined` if it isn't JSON. The built-in error quotes the text, so it must not reach a log. */
export function parseJson(text: string): unknown {
  try {
    return JSON.parse(text);
  } catch {
    return undefined;
  }
}

/** Reads a body, and stops as soon as it is too big, whatever its header says. */
export async function readText(request: Request, maxBytes: number): Promise<string> {
  const tooLarge = new Problem(413, "too_large", { max_bytes: maxBytes });
  if (Number(request.headers.get("content-length")) > maxBytes) throw tooLarge;
  const decoder = new TextDecoder("utf-8", { fatal: true, ignoreBOM: true });
  let bytes = 0;
  let text = "";
  try {
    for await (const chunk of request.body ?? []) {
      bytes += chunk.length;
      if (bytes > maxBytes) throw tooLarge;
      text += decoder.decode(chunk, { stream: true });
    }
    return text + decoder.decode();
  } catch (error) {
    throw error instanceof Problem ? error : new Problem(400, "bad_request");
  }
}

/** Reads a small JSON object. Refuses other fields, because a misspelled one would do the wrong thing. */
export async function readObject<Field extends string>(
  request: Request,
  ...fields: Field[]
): Promise<Partial<Record<Field, unknown>>> {
  const value = parseJson((await readText(request, 4096)) || "{}");
  if (typeof value !== "object" || value === null || Array.isArray(value)) {
    throw new Problem(400, "bad_request");
  }
  const other = Object.keys(value).find((name) => !(fields as string[]).includes(name));
  if (other !== undefined) throw new Problem(400, "bad_request", { at: `#/${other}` });
  return value as Partial<Record<Field, unknown>>;
}

const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/;

export function isId(value: unknown): value is string {
  return typeof value === "string" && UUID.test(value);
}

/** The ID in a field, or a refusal that names the field. */
export function needId(value: unknown, field: string): string {
  if (!isId(value)) throw new Problem(400, "bad_request", { at: `#/${field}` });
  return value;
}
