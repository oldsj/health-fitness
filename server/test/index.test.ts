import { exports } from "cloudflare:workers";
import { expect, it } from "vitest";

it("answers the health route and nothing else", async () => {
  const health = await exports.default.fetch("https://example.com/v1/health");
  expect(health.status).toBe(200);
  expect(await health.json()).toEqual({ ok: true });

  for (const path of ["/", "/v1/sync", "/v1/ops/users"]) {
    expect((await exports.default.fetch(`https://example.com${path}`)).status).toBe(404);
  }
});
