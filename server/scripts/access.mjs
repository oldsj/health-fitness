#!/usr/bin/env node
// Stands in for Cloudflare Access until it is stopped, for the verify skill. In the folder it is given
// it writes the settings that make a Worker on this machine trust it, the token of the person who signed
// in, the one that comes with Claude's requests, and the Client IDs and tokens of two phones. A phone keeps its Client ID over a restart.
//
//   node scripts/access.mjs <folder>

import { existsSync, readFileSync, writeFileSync } from "node:fs";
import { join } from "node:path";
import { Access, newClientId } from "../test/access.ts";

const folder = process.argv[2];
if (!folder) throw new Error("Name the folder to write to.");
const access = await Access.start();
writeFileSync(join(folder, "access-token"), access.token());
writeFileSync(join(folder, "claude-token"), access.claudeToken());
for (const phone of ["phone", "copy-phone"]) {
  const file = join(folder, `${phone}-id`);
  if (!existsSync(file)) writeFileSync(file, newClientId());
  writeFileSync(join(folder, `${phone}-token`), access.phoneToken(readFileSync(file, "utf8")));
}
writeFileSync(
  join(folder, "access-vars"),
  `ACCESS_TEAM=${access.team}\nACCESS_AUD=${access.aud}\nACCESS_PHONE_AUD=${access.phoneAud}\n` +
    `ACCESS_CLAUDE_AUD=${access.claudeAud}\n`,
);
