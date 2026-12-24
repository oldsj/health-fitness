// Runs the real pre-push hook in a throwaway repo that pushes to a bare one beside it.
// Everything here is invented, and fake secrets are put together at run time so that no
// scanner trips on this file.

import assert from "node:assert/strict";
import { spawnSync } from "node:child_process";
import {
  chmodSync,
  cpSync,
  mkdirSync,
  mkdtempSync,
  readFileSync,
  rmSync,
  symlinkSync,
  writeFileSync,
} from "node:fs";
import { tmpdir } from "node:os";
import { dirname, join } from "node:path";
import { after, beforeEach, test } from "node:test";
import { fileURLToPath } from "node:url";

const here = dirname(fileURLToPath(import.meta.url));
const root = mkdtempSync(join(tmpdir(), "privacy-test-"));
after(() => rmSync(root, { recursive: true, force: true }));

const words = join(root, "words.txt");
writeFileSync(
  words,
  "# invented\n\nZorblatt\nQuillon Harbor  # a place\nzed.example.net\nJosé Vantrue\n",
);
const secretWords = /zorblatt|quillon|zed\.example|vantrue/i;

let repo;
let env;
let count = 0;

function run(command, args, options = {}) {
  const result = spawnSync(command, args, { cwd: repo, env, encoding: "utf8", ...options });
  return { status: result.status, output: result.stdout + result.stderr };
}

function git(...args) {
  const result = run("git", args);
  assert.equal(result.status, 0, result.output);
  return result.output.trim();
}

function write(path, content) {
  mkdirSync(dirname(join(repo, path)), { recursive: true });
  writeFileSync(join(repo, path), content);
}

function commit(message = "Add a file") {
  git("add", "--all", "--force");
  git("commit", "--quiet", "--allow-empty", "--message", message);
}

function push(refspec = "HEAD:refs/heads/topic") {
  return run("git", ["push", "origin", refspec]);
}

function onRemote(ref = "refs/heads/topic") {
  return run("git", ["ls-remote", "origin", ref]).output !== "";
}

/** The push fails for the given reason, sends nothing, and doesn't repeat the private text. */
function assertRefused(result, reason, ref) {
  assert.notEqual(result.status, 0, "the push went through");
  assert.match(result.output, reason);
  assert.doesNotMatch(result.output, secretWords);
  assert.equal(onRemote(ref), false);
}

function png(...parts) {
  const all = [["IHDR", Buffer.alloc(13)], ...parts, ["IDAT", Buffer.alloc(4)], ["IEND", ""]];
  const chunks = all.map(([name, data]) => {
    const body = Buffer.from(data);
    const size = Buffer.alloc(4);
    size.writeUInt32BE(body.length);
    return Buffer.concat([size, Buffer.from(name), body, Buffer.alloc(4)]);
  });
  return Buffer.concat([Buffer.from("\x89PNG\r\n\x1a\n", "latin1"), ...chunks]);
}

beforeEach(() => {
  const folder = join(root, String(count++));
  repo = join(folder, "repo");
  mkdirSync(repo, { recursive: true });
  // A hook that runs this test passes its own GIT_ variables, which must not leak in here.
  env = Object.fromEntries(Object.entries(process.env).filter(([key]) => !key.startsWith("GIT_")));
  Object.assign(env, {
    HOME: folder,
    GIT_CONFIG_GLOBAL: "/dev/null",
    GIT_CONFIG_NOSYSTEM: "1",
    PRIVATE_WORDS_FILE: words,
  });
  git("init", "--quiet", "--initial-branch=main");
  git("init", "--quiet", "--bare", "../remote.git");
  git("remote", "add", "origin", "../remote.git");
  git("config", "user.name", "Test");
  git("config", "user.email", "test@users.noreply.github.com");
  for (const file of ["check.mjs", "rules.mjs", "install-hook.sh"]) {
    mkdirSync(join(repo, "tools/privacy"), { recursive: true });
    cpSync(join(here, file), join(repo, "tools/privacy", file));
  }
  git("add", "--all");
  git("commit", "--quiet", "--message", "Start");
  git("push", "--quiet", "origin", "main");
  const installed = run("sh", ["tools/privacy/install-hook.sh"]);
  assert.equal(installed.status, 0, installed.output);
});

test("a clean push passes", () => {
  write("docs/plan.md", "An invented plan by zorblatts, com.example.app, /Users/you/dev\n");
  write("vectors/lifts.csv", "Date (yyyy/mm/dd),Workout\n2026/01/02,A\n");
  write("pic.png", png(["pHYs", Buffer.alloc(9)]));
  commit();
  const result = push();
  assert.equal(result.status, 0, result.output);
  assert.equal(onRemote(), true);
});

test("refuses a secret, even if a later commit removes it", () => {
  const token = ["ghp", "x7Kq2mPv9RtB4nWz8LcY3hJd6FgS1aQe5UoT"].join("_");
  write("config.txt", `one\ntoken = "${token}"\n`);
  commit();
  write("config.txt", "one\n");
  commit("Clean up");
  const result = push();
  assertRefused(result, /config\.txt:2: looks like a secret/);
  assert.ok(!result.output.includes(token));
});

test("refuses a secret in a commit message", () => {
  commit(`Use ${["ghp", "x7Kq2mPv9RtB4nWz8LcY3hJd6FgS1aQe5UoT"].join("_")}`);
  assertRefused(push(), /message:1: looks like a secret/);
});

test("refuses a listed word in a file, even if a later commit removes it", () => {
  write("notes.md", "one\ntwo\nhello ZORBLATT, hi\n");
  commit();
  rmSync(join(repo, "notes.md"));
  commit("Remove it");
  assertRefused(push(), /commit \w{10}, notes\.md:3: a listed word/);
});

test("finds listed words in other shapes", () => {
  const cases = {
    "wrapped.md": "a run at Quillon\nHarbor",
    "accent.md": "jose\u0301 vantrue",
    "host.md": "https://ZED.example.net/x",
    "snake.md": "my_zorblatt_file",
    "wide.txt": Buffer.from("\ufeffzorblatt", "utf16le"),
    "data.bin": Buffer.concat([Buffer.alloc(9), Buffer.from("by zorblatt"), Buffer.alloc(9)]),
  };
  for (const [name, content] of Object.entries(cases)) write(name, content);
  symlinkSync("../zorblatt/file", join(repo, "link"));
  commit();
  const result = push();
  for (const name of [...Object.keys(cases), "link"]) {
    assertRefused(result, new RegExp(`, ${name}(:\\d+| \\(binary\\)): a listed word`));
  }
});

test("refuses a listed word in a commit message", () => {
  commit("Fix a thing\n\nAs Zorblatt asked");
  assertRefused(push(), /commit \w{10} message:3: a listed word/);
});

test("refuses a listed word in a file name, and hides it", () => {
  write("docs/quillon-harbor-run.md", "a run\n");
  commit();
  assertRefused(push(), /docs\/\*\*\*-run\.md: a listed word in the file name/);
});

test("refuses a listed word in a branch, tag or tag message", () => {
  commit();
  // Git itself repeats the branch name after a refusal, so only the reason is checked here.
  for (const kind of ["heads", "tags"]) {
    const result = push(`HEAD:refs/${kind}/zorblatt-1`);
    assert.notEqual(result.status, 0);
    assert.match(result.output, /branch or tag name refs\/\w+\/\*\*\*-1: a listed word/);
    assert.equal(onRemote(`refs/${kind}/zorblatt-1`), false);
  }
  git("tag", "--annotate", "v1", "--message", "For Zorblatt");
  assertRefused(push("v1"), /tag \w{10} message:1: a listed word/, "refs/tags/v1");
});

test("refuses text that only a merge commit adds", () => {
  git("checkout", "--quiet", "-b", "side");
  write("side.md", "side\n");
  commit();
  git("checkout", "--quiet", "main");
  write("main.md", "main\n");
  commit();
  git("merge", "--quiet", "--no-commit", "side");
  write("merged.md", "zorblatt\n");
  commit("Merge");
  assertRefused(push(), /merged\.md:1: a listed word/);
});

test("refuses data exports outside vectors, by name or by content", () => {
  write("data/lifts.csv", "a,b\n");
  write("route.txt", `<${"gpx"} version="1.1">`);
  write("store.bin", "SQLite format 3\0");
  commit();
  const result = push();
  for (const name of ["data/lifts\\.csv", "route\\.txt", "store\\.bin"]) {
    assertRefused(result, new RegExp(`${name}: a data export`));
  }
});

test("refuses the app's own export outside vectors, whole or in part", () => {
  // The real format, as the app writes it. If it changes, this test has to follow.
  const fixtures = join(here, "../../vectors/store");
  const text = readFileSync(join(fixtures, "export-4.json"), "utf8");
  const sql = readFileSync(join(fixtures, "database-4.sql"), "utf8");
  const lines = text.split("\n");
  const check = lines.find((line) => line.includes('"kind":"pain_check"'));
  assert.ok(check);

  write("vectors/store/export-4.json", text);
  write("vectors/store/database-4.sql", sql);
  commit();
  assert.equal(push("HEAD:refs/heads/fixtures").status, 0);

  const cases = {
    "backup.json": text,
    "docs/notes.md": `${"A long page.\n".repeat(1000)}${lines[0]}\n`,
    "one-record.txt": check.replace(/,$/, ""),
    "pretty.txt": JSON.stringify(JSON.parse(text), null, 2),
    "sync.txt": JSON.stringify(JSON.parse(text).records.slice(0, 2), null, "\t"),
    "app.log": JSON.stringify({ request: check }),
    "wide.txt": Buffer.from(`\ufeff${text}`, "utf16le"),
    "dump.txt": sql,
    "training-app-export-2026-03-01.json": "{}",
  };
  // The database, printed with the usual output modes.
  const file = join(repo, "../store.sqlite");
  // SQLite before 3.50, as on GitHub's runners, doesn't know unistr().
  const older = sql.replace(/unistr\(('(?:[^']|'')*')\)/g, (_, quoted) =>
    quoted.replace(/\\u([0-9a-f]{4})/g, (_, code) =>
      String.fromCharCode(Number.parseInt(code, 16)),
    ),
  );
  const loaded = run("sqlite3", [file], { input: older });
  assert.equal(loaded.status, 0, loaded.output);
  const inputs = `INSERT INTO pick_inputs SELECT id, edited_at, '{"km":8}' FROM pick`;
  assert.equal(run("sqlite3", [file, inputs]).status, 0);
  const TABLES =
    "pain_check deleted_record pick_inputs pain_state lift_session lift_set track_state";
  for (const mode of "list csv column table box markdown tabs line json insert quote".split(" ")) {
    for (const table of TABLES.split(" ")) {
      const printed = run("sqlite3", [file, "-cmd", `.mode ${mode}`, `SELECT * FROM ${table}`]);
      assert.match(printed.output, /2026-/, mode);
      cases[`${table}-${mode}.txt`] = printed.output;
    }
  }
  // The body of a record without its envelope. A profile or a config has nothing to know it by.
  for (const line of lines.filter((line) => line.includes('"body":'))) {
    const { kind, id, body } = JSON.parse(line.replace(/,$/, ""));
    const hasDate = /"\d{4}-\d\d-\d\d/.test(JSON.stringify(body));
    if (kind !== "notice" && hasDate) cases[`${kind}-${id}.txt`] = `Look: ${JSON.stringify(body)}`;
  }
  assert.ok(Object.keys(cases).length > 50);
  for (const [name, content] of Object.entries(cases)) write(name, content);
  commit();
  const result = push();
  for (const name of Object.keys(cases)) {
    assertRefused(result, new RegExp(`${name}: a data export`));
  }

  git("reset", "--quiet", "--hard", "HEAD~1");
  commit(`Fix the check-in\n\n${check}`);
  assertRefused(push(), /commit \w{10} message: a data export/);

  const pasted = run("node", ["tools/privacy/check.mjs", "text"], { input: `Look:\n${check}\n` });
  assert.equal(pasted.status, 1);
  assert.match(pasted.output, /text: a data export/);
});

test("refuses images with metadata", () => {
  const app1 = [0xff, 0xd8, 0xff, 0xe1, 0, 8, ...Buffer.from("Exif\0\0"), 0xff, 0xd9];
  write("a.png", png(["eXIf", "x"]));
  write("b.png", png(["tEXt", "Author\0x"]));
  write("c.jpg", Buffer.from(app1));
  write("d.heic", "x");
  commit();
  const result = push();
  for (const name of ["a.png", "b.png", "c.jpg", "d.heic"]) {
    assertRefused(result, new RegExp(`${name}: an image`));
  }
});

test("refuses real IDs, local settings and user paths", () => {
  const team = ["AB12", "CD34", "EF"].join("");
  write("a.xcconfig", `DEVELOPMENT_TEAM = ${team}\n`);
  write("b.xcconfig", `BUNDLE_ID_PREFIX = ${["net", "invented"].join(".")}\n`);
  write("c.txt", `${team}.net.invented.app\n`);
  write("d.txt", `${["", "Users", "someone", "dev"].join("/")}\n`);
  write("apple/Config/Local.xcconfig", "\n");
  commit();
  const result = push();
  assertRefused(result, /a\.xcconfig:1: a team ID/);
  assertRefused(result, /b\.xcconfig:1: a bundle ID/);
  assertRefused(result, /c\.txt:1: an app ID/);
  assertRefused(result, /d\.txt:1: a path with a user name/);
  assertRefused(result, /Local\.xcconfig: a local settings file/);
  assert.ok(!result.output.includes(team));
});

test("refuses an email that isn't a no-reply address", () => {
  git("config", "user.email", "someone@example.com");
  commit();
  assertRefused(push(), /the author's email is not a GitHub no-reply address/);
});

test("works the same from a linked worktree", () => {
  git("worktree", "add", "--quiet", "-b", "topic", "../linked");
  repo = join(repo, "../linked");
  write("ok.md", "fine\n");
  commit();
  assert.equal(push().status, 0);
  write("bad.md", "zorblatt\n");
  commit();
  const result = push("HEAD:refs/heads/other");
  assertRefused(result, /bad\.md:1: a listed word/, "refs/heads/other");
});

test("refuses when the word list is missing or empty", () => {
  commit();
  env.PRIVATE_WORDS_FILE = join(root, "none.txt");
  assertRefused(push(), /can't read the private word list/);
  delete env.PRIVATE_WORDS_FILE; // HOME is a temp folder, so the default is missing too.
  assertRefused(push(), /can't read the private word list/);
  env.PRIVATE_WORDS_FILE = join(root, "empty.txt");
  writeFileSync(env.PRIVATE_WORDS_FILE, "# nothing yet\n");
  assertRefused(push(), /the private word list is empty/);
});

test("refuses when gitleaks or the check itself is missing", () => {
  commit();
  const bin = join(root, "bin");
  mkdirSync(bin);
  symlinkSync(process.execPath, join(bin, "node"));
  const path = env.PATH;
  env.PATH = `${bin}:/usr/bin:/bin`;
  assertRefused(push(), /gitleaks is not installed/);
  env.PATH = path;
  rmSync(join(repo, "tools"), { recursive: true });
  assertRefused(push(), /has no tools\/privacy\/check\.mjs/);
});

test("does not replace someone else's hook", () => {
  const hook = join(repo, ".git/hooks/pre-push");
  writeFileSync(hook, "#!/bin/sh\nexit 0\n");
  chmodSync(hook, 0o755);
  assert.equal(run("sh", ["tools/privacy/install-hook.sh"]).status, 1);
});

test("checks pull request text from stdin or a file", () => {
  const check = (args, input) =>
    run("node", ["tools/privacy/check.mjs", "text", ...args], { input });
  assert.equal(check([], "Add the week strip\n").status, 0);

  const bad = check([], "Title\n\nFor Zorblatt\n");
  assert.equal(bad.status, 1);
  assert.match(bad.output, /text:3: a listed word/);
  assert.doesNotMatch(bad.output, secretWords);

  write("shot.png", png(["eXIf", "x"]));
  assert.match(check(["shot.png"]).output, /shot\.png: an image with metadata/);
  env.PRIVATE_WORDS_FILE = join(root, "none.txt");
  assert.equal(check([], "fine").status, 2);
});
