#!/usr/bin/env node
// The personal-data check. See docs/plan.md, "Personal-data check".
//
//   check.mjs pre-push <remote> <url>    git's pre-push hook, refs on stdin
//   check.mjs commits <range...>         every commit in a range
//   check.mjs files                      the working tree
//   check.mjs text [file]                a pull request text or screenshot; stdin without a file
//
// --no-words       skip the word list. For CI, which doesn't have it
// --words-if-any   use the word list if it exists, and say so if it doesn't
//
// Output can end up in a public log, so it names the place and never the text.
// Exits with 1 if something was found and 2 if the check could not run.

import { spawnSync } from "node:child_process";
import {
  lstatSync,
  mkdirSync,
  mkdtempSync,
  readFileSync,
  readlinkSync,
  rmSync,
  writeFileSync,
} from "node:fs";
import { homedir, tmpdir } from "node:os";
import { basename, join } from "node:path";
import {
  decode,
  fileProblems,
  isBinary,
  parseWords,
  redact,
  textProblems,
  wordLines,
} from "./rules.mjs";

class CannotRun extends Error {}

const findings = [];
/** Everything that is also scanned for secrets: `{ where, name, bytes }`. */
const pieces = [];
let words = [];

function main([mode, ...rest]) {
  const flags = rest.filter((arg) => /^--(no-words|words-if-any)$/.test(arg));
  const args = rest.filter((arg) => !flags.includes(arg));
  if (mode === "pre-push" && flags.length) throw new CannotRun("the hook always needs the words");
  words = flags.includes("--no-words") ? [] : loadWords(flags.includes("--words-if-any"));

  if (mode === "pre-push") checkPush(args[0]);
  else if (mode === "commits" && args.length) checkCommits(args);
  else if (mode === "files") checkFiles();
  else if (mode === "text" && args.length <= 1) checkText(args[0]);
  else throw new CannotRun("usage: check.mjs pre-push | commits <range> | files | text [file]");

  findSecrets();
  if (findings.length === 0) return 0;
  console.error("Personal-data check: refused.");
  for (const finding of new Set(findings)) console.error(`  ${finding}`);
  if (mode === "pre-push" || mode === "commits") {
    console.error("A later commit doesn't remove it. Rewrite the commits that hold it.");
  }
  return 1;
}

function loadWords(optional) {
  const custom = process.env.PRIVATE_WORDS_FILE;
  const path = custom || join(homedir(), ".config/health-fitness/private-words.txt");
  const label = custom
    ? "the file in PRIVATE_WORDS_FILE"
    : "~/.config/health-fitness/private-words.txt";
  let text;
  try {
    text = readFileSync(path);
  } catch {
    if (optional) {
      console.error(
        `NOTE: private words NOT checked: can't read ${label}. A push will be refused.`,
      );
      return [];
    }
    throw new CannotRun(`can't read the private word list, ${label}`);
  }
  const list = parseWords(text);
  if (list.length === 0) throw new CannotRun(`the private word list is empty: ${label}`);
  return list;
}

function checkPush(remote) {
  const lines = readFileSync(0, "utf8").split("\n").filter(Boolean);
  for (const line of lines) {
    const [, localId, remoteRef, remoteId] = line.split(" ");
    if (/^0+$/.test(localId)) continue; // Deletes a branch, so nothing is sent.
    if (wordLines(remoteRef, words).length) {
      findings.push(`branch or tag name ${redact(remoteRef, words)}: a listed word`);
    }
    const commit = checkTags(localId);
    const known = ["--not", `--remotes=${remote}`];
    if (!/^0+$/.test(remoteId) && gitWorks(["cat-file", "-e", remoteId])) known.push(remoteId);
    checkCommits([commit, ...known]);
  }
}

/** Checks the messages of annotated tags and returns the commit they lead to. */
function checkTags(id) {
  const type = git(["cat-file", "-t", id]).toString().trim();
  if (type === "commit") return id;
  if (type !== "tag") throw new CannotRun("only branches and tags of commits can be pushed");
  const bytes = git(["cat-file", "tag", id]);
  checkMetadata(bytes, `tag ${id.slice(0, 10)}`);
  return checkTags(/^object (\w+)/.exec(bytes.toString("latin1"))[1]);
}

function checkCommits(range) {
  const ids = git(["rev-list", "--reverse", ...range, "--"])
    .toString()
    .split("\n")
    .filter(Boolean);
  const files = [];
  for (const id of ids) {
    const commit = `commit ${id.slice(0, 10)}`;
    checkMetadata(git(["cat-file", "commit", id]), commit);
    // For a merge, -c lists the files that differ from every parent.
    const diff = git([
      "diff-tree",
      "-r",
      "-c",
      "--root",
      "--no-commit-id",
      "--no-renames",
      "-z",
      id,
    ])
      .toString()
      .split("\0");
    for (let i = 0; i + 1 < diff.length; i += 2) {
      const parents = /^:+/.exec(diff[i])[0].length;
      const fields = diff[i].slice(parents).split(" ");
      const mode = fields[parents];
      const blob = fields[parents * 2 + 1];
      if (/^0+$/.test(blob)) continue; // Deleted.
      files.push({ commit, path: diff[i + 1], blob: mode === "160000" ? undefined : blob });
    }
  }
  const blobs = readBlobs(files.map((file) => file.blob).filter(Boolean));
  const seen = new Set();
  for (const { commit, path, blob } of files) {
    const key = `${blob} ${path}`;
    if (seen.has(key)) continue;
    seen.add(key);
    checkFile(path, blob ? blobs.get(blob) : Buffer.alloc(0), `${commit}, `);
  }
}

/** Checks the message and people of a raw commit or tag. */
function checkMetadata(bytes, where) {
  const text = decode(bytes);
  const split = text.indexOf("\n\n");
  const headers = split < 0 ? text : text.slice(0, split);
  const message = split < 0 ? "" : text.slice(split + 2);
  for (const [, role, email] of headers.matchAll(/^(author|committer|tagger) .*<([^>]*)>/gm)) {
    if (!/@users\.noreply\.github\.com$|^noreply@github\.com$/i.test(email)) {
      findings.push(`${where}: the ${role}'s email is not a GitHub no-reply address`);
    }
  }
  checkMessage(Buffer.from(message), `${where} message`);
  // A merged signed tag brings its own message along as a header.
  const tag = /^mergetag [\s\S]*/m.exec(headers);
  if (tag) checkMessage(Buffer.from(tag[0]), `${where} merged tag`);
}

function checkFiles() {
  const root = git(["rev-parse", "--show-toplevel"]).toString().trimEnd();
  const paths = git(["-C", root, "ls-files", "-z", "--cached", "--others", "--exclude-standard"]);
  for (const path of new Set(paths.toString().split("\0").filter(Boolean))) {
    const full = join(root, path);
    const stat = lstatSync(full, { throwIfNoEntry: false });
    if (!stat || stat.isDirectory()) continue;
    const bytes = stat.isSymbolicLink() ? Buffer.from(readlinkSync(full)) : readFileSync(full);
    checkFile(path, bytes, "");
  }
}

function checkText(path) {
  if (path && path !== "-") return checkFile(basename(path), readFileSync(path), "");
  const bytes = readFileSync(0);
  checkMessage(bytes, "text");
}

/** Checks text that isn't a file. */
function checkMessage(bytes, where) {
  for (const what of fileProblems("text.txt", bytes)) findings.push(`${where}: ${what}`);
  checkBytes(bytes, "text.txt", where);
}

function checkFile(path, bytes, prefix) {
  const where = prefix + redact(path, words);
  if (wordLines(path, words).length) findings.push(`${where}: a listed word in the file name`);
  for (const what of fileProblems(path, bytes)) findings.push(`${where}: ${what}`);
  checkBytes(bytes, basename(path), where);
}

function checkBytes(bytes, name, where) {
  const text = decode(bytes);
  const at = (line) => (isBinary(bytes) ? `${where} (binary)` : `${where}:${line}`);
  for (const line of wordLines(text, words)) findings.push(`${at(line)}: a listed word`);
  for (const { line, what } of textProblems(text)) findings.push(`${at(line)}: ${what}`);
  pieces.push({ where, name, bytes });
}

/** Writes every piece to a private temp folder and runs gitleaks on it with its own rules. */
function findSecrets() {
  if (pieces.length === 0) return;
  const folder = mkdtempSync(join(tmpdir(), "privacy-"));
  try {
    const input = join(folder, "in");
    for (const [i, { name, bytes }] of pieces.entries()) {
      mkdirSync(join(input, String(i)), { recursive: true });
      writeFileSync(join(input, String(i), name), bytes);
    }
    const report = join(folder, "report.json");
    const env = { ...process.env };
    for (const key of Object.keys(env)) if (key.startsWith("GITLEAKS_")) delete env[key];
    const run = spawnSync(
      "gitleaks",
      // biome-ignore format: one option per line reads worse
      ["dir", input, "--redact", "--no-banner", "--ignore-gitleaks-allow", "--exit-code=0",
        "--log-level=error", "--report-format=json", `--report-path=${report}`],
      { cwd: folder, env, stdio: "ignore" },
    );
    if (run.error?.code === "ENOENT") throw new CannotRun("gitleaks is not installed");
    if (run.status !== 0) throw new CannotRun("gitleaks failed");
    for (const { File, StartLine, RuleID } of JSON.parse(readFileSync(report, "utf8"))) {
      const index = /[/\\]in[/\\](\d+)[/\\]/.exec(File)[1];
      findings.push(`${pieces[index].where}:${StartLine}: looks like a secret (${RuleID})`);
    }
  } finally {
    rmSync(folder, { recursive: true, force: true });
  }
}

function readBlobs(ids) {
  const blobs = new Map();
  if (ids.length === 0) return blobs;
  const out = git(["cat-file", "--batch"], [...new Set(ids)].join("\n"));
  for (let at = 0; at < out.length; ) {
    const end = out.indexOf("\n", at);
    const [id, type, size] = out.toString("latin1", at, end).split(" ");
    if (type !== "blob") throw new CannotRun("a pushed file is missing from this clone");
    blobs.set(id, out.subarray(end + 1, end + 1 + Number(size)));
    at = end + 1 + Number(size) + 1;
  }
  return blobs;
}

function runGit(args, input) {
  return spawnSync("git", args, {
    input,
    maxBuffer: 2 ** 31,
    // Replacement refs would show this check something other than what is pushed.
    env: { ...process.env, GIT_NO_REPLACE_OBJECTS: "1" },
  });
}

function gitWorks(args) {
  return runGit(args).status === 0;
}

function git(args, input) {
  const run = runGit(args, input);
  if (run.status !== 0) throw new CannotRun(`git ${args[0]} failed`);
  return run.stdout;
}

try {
  process.exitCode = main(process.argv.slice(2));
} catch (error) {
  // Other errors can carry a path or a piece of a file, so only their kind is shown.
  const reason = error instanceof CannotRun ? error.message : (error.code ?? error.name);
  console.error(`Personal-data check: refused, because it could not run: ${reason}.`);
  process.exitCode = 2;
}
