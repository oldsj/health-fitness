/**
 * The only place that logs. Pass route names, store, user and device IDs, counts and timings. Never
 * a body, a record's ID, a code, a token or a sender's address.
 */
export function log(event: string, facts: Record<string, string | number | boolean | null>): void {
  console.log(JSON.stringify({ event, ...facts }));
}

/** Where an error came from, without its message, which can quote what a device sent. */
export function logError(event: string, error: unknown): void {
  const { name, message, stack = "" } = error instanceof Error ? error : new Error();
  const at = stack.replace(message, "").split("\n").slice(1, 6);
  console.error(JSON.stringify({ event, error: name, at: at.map((line) => line.trim()) }));
}

/**
 * The runtime logs the message of any error that leaves a Durable Object. This wraps every method of
 * a class, so that our own line says where it happened and what leaves says nothing.
 */
export function quiet(type: { name: string; prototype: object }): void {
  for (const [name, { value }] of Object.entries(
    Object.getOwnPropertyDescriptors(type.prototype),
  )) {
    if (name === "constructor" || typeof value !== "function") continue;
    const hide = (error: unknown): never => {
      logError(`${type.name}.${name}_failed`, error);
      throw new Error("internal");
    };
    const wrapped = function (this: unknown, ...values: unknown[]) {
      try {
        const result = value.apply(this, values);
        return result instanceof Promise ? result.catch(hide) : result;
      } catch (error) {
        return hide(error);
      }
    };
    Object.defineProperty(type.prototype, name, { value: wrapped });
  }
}
