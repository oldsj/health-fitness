import { fileURLToPath } from "node:url";
import { expect, it } from "vitest";
import { experimental_readRawConfig } from "wrangler";

const config = fileURLToPath(new URL("../wrangler.jsonc", import.meta.url));
const { env, ...first } = experimental_readRawConfig({ config }).rawConfig;

// A release goes wherever these settings say. So whatever isn't named here must not be in them: another
// app's bucket, a class of another Worker, a route, or a real address.
it.each([
  ["local", first, "app-server", false],
  ["lab", env?.lab, "app-server-lab", true],
  ["live", env?.live, "app-server-live", true],
])(
  "binds %s only to its own storage, with no address but its own",
  (place, settings, name, isOut) => {
    // What holds for every environment, and says nothing about storage or addresses.
    const {
      $schema,
      main,
      build,
      compatibility_date,
      compatibility_flags,
      observability,
      ...rest
    } = settings as Record<string, unknown>;
    const { exports, ...own } = rest;
    if (place === "local") {
      const kept = { type: "durable-object", storage: "sqlite" };
      expect(exports).toEqual({ Directory: kept, UserStore: kept });
    }
    expect(own).toEqual({
      name,
      workers_dev: isOut,
      preview_urls: false,
      durable_objects: {
        bindings: [
          { name: "DIRECTORY", class_name: "Directory" },
          { name: "STORES", class_name: "UserStore" },
        ],
      },
      r2_buckets: [{ binding: "BACKUPS", bucket_name: `app-server-${place}` }],
      secrets: { required: ["OPERATOR_KEY_HASH", "DATA_KEYS"] },
      vars: {
        BACKUP_DAYS_AFTER_DELETE: expect.any(Number),
        ...{ ACCESS_TEAM: "", ACCESS_AUD: "", ACCESS_PHONE_AUD: "", ACCESS_CLAUDE_AUD: "" },
      },
    });
  },
);

it("has no other environment", () => {
  expect(Object.keys(env ?? {})).toEqual(["lab", "live"]);
});
