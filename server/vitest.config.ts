import { createHash } from "node:crypto";
import { cloudflareTest } from "@cloudflare/vitest-plugin";
import { defineConfig } from "vitest/config";
import { OPERATOR_KEY } from "./test/invented.ts";

const OPERATOR_KEY_HASH = createHash("sha256").update(OPERATOR_KEY).digest("hex");
// The binding below is what counts, also when there is a `.dev.vars`. This stops a warning.
process.env.OPERATOR_KEY_HASH = OPERATOR_KEY_HASH;

export default defineConfig({
  plugins: [
    cloudflareTest({
      wrangler: { configPath: "./wrangler.jsonc" },
      miniflare: { bindings: { OPERATOR_KEY_HASH } },
    }),
  ],
  // The Mac is shared, and the first request of a file can take seconds when it is busy.
  test: { testTimeout: 60_000 },
});
