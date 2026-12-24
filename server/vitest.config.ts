import { defineConfig } from "vitest/config";

// The tests run in Node, and send requests to the built Worker (see test/support.ts).
// The first request of a file can take seconds when the machine is busy.
export default defineConfig({
  test: { testTimeout: 60_000, hookTimeout: 60_000, include: ["test/*.test.ts"] },
});
