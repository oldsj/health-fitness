// What counts as private. Nothing here prints, and a finding never holds the text it matched.

const FIXTURES = "vectors/";

/**
 * One entry per line. `#` starts a comment, at the start of a line or after a space.
 * A space in an entry also matches a line break, `-` or `_`, so a place name is found
 * in a wrapped paragraph and in a file name.
 */
export function parseWords(text) {
  const entries = decode(Buffer.from(text))
    .split(/\r?\n/)
    .map((line) =>
      line
        .replace(/(^|\s)#.*$/, "")
        .trim()
        .normalize("NFC"),
    )
    .filter(Boolean);
  return [...new Set(entries)].map((entry) => {
    const body = entry
      .split(/\s+/)
      .map((part) => part.replace(/[\\^$.*+?()[\]{}|/]/g, "\\$&"))
      .join("[\\s_-]+");
    const before = /^[\p{L}\p{N}]/u.test(entry) ? "(?<![\\p{L}\\p{N}])" : "";
    const after = /[\p{L}\p{N}]$/u.test(entry) ? "(?![\\p{L}\\p{N}])" : "";
    return new RegExp(before + body + after, "giu");
  });
}

/** Lines that hold a listed word, counted from 1. */
export function wordLines(text, words) {
  const clean = text.normalize("NFC");
  const lines = new Set();
  for (const word of words) {
    for (const match of clean.matchAll(word)) lines.add(lineAt(clean, match.index));
  }
  return [...lines].sort((a, b) => a - b);
}

/** Hides listed words, and control characters that could rewrite a log. */
export function redact(text, words) {
  const clean = text.normalize("NFC");
  const hidden = new Array(clean.length).fill(false);
  for (const word of words) {
    for (const match of clean.matchAll(word)) {
      hidden.fill(true, match.index, match.index + match[0].length);
    }
  }
  let out = "";
  for (let i = 0; i < clean.length; i++) {
    if (!hidden[i]) out += clean[i];
    else if (!hidden[i - 1]) out += "***";
  }
  return out.replace(/\p{Cc}/gu, "?");
}

export function isBinary(bytes) {
  return !hasUtf16Mark(bytes) && bytes.subarray(0, 8000).includes(0);
}

/** Text of a file. For a binary file, only its readable runs, so short words don't match noise. */
export function decode(bytes) {
  if (hasUtf16Mark(bytes)) {
    return new TextDecoder(bytes[0] === 0xff ? "utf-16le" : "utf-16be").decode(bytes);
  }
  if (isBinary(bytes)) {
    const runs = (b) => b.toString("utf8").match(/[^\p{Cc}\uFFFD]{6,}/gu) ?? [];
    return [...runs(bytes), ...runs(bytes.filter((byte) => byte !== 0))].join("\n");
  }
  try {
    return new TextDecoder("utf-8", { fatal: true }).decode(bytes);
  } catch {
    return new TextDecoder("windows-1252").decode(bytes);
  }
}

const ID = "[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}";
const MOMENT = String.raw`\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d\.\d{3}Z`;
/** What can stand between two values in the output of `sqlite3`, in any of its usual modes. */
const GAP = String.raw`[\s"'|,│]{1,40}`;
/**
 * A row with an ID and then a time, as in any table of records, or an ID, a day and a pain state, or
 * an ID, a place and another ID, as in the sets of a lift.
 */
const DATABASE_ROW = new RegExp(
  `${ID}${GAP}(${MOMENT}|${String.raw`\d{4}-\d\d-\d\d`}${GAP}(stop|worse|managed|watch|resolved)\\b|(\\d{1,3}${GAP}){1,2}${ID})`,
  "i",
);
/** The same rows with one value per line, as `.mode line` writes them. */
const DATABASE_LINES = new RegExp(
  String.raw`^\s*\w*id ?[=:] ${ID}\s+((edited_at|saved_at|from_day|started_at|at) ?[=:] \d{4}-\d\d-\d\d|\w*position ?[=:] \d)`,
  "im",
);

/** For each kind of record, fields that together only its body has. The first holds a date. */
const BODIES = [
  ["date", "two_sessions_ok"],
  ["week_start", "phase"],
  ["week_start", "day_order"],
  ["week_start", "sessions"],
  ["from_date", "planned_session_id"],
  ["scheduled_for", "spec_hash"],
  ["day", "method_version"],
  ["started_at", "source_bundle"],
  ["started_at", "ended_as"],
  ["day", "emergency"],
  ["opened_on", "area"],
  ["day", "issue_id"],
  ["date", "seen_by"],
  ["day", "question"],
  ["day", "kind", "from"],
  ["day", "inputs_hash"],
  ["day", "pick_id"],
  ["saved_at", "pick_id"],
  ["from_day", "issue_id"],
  ["day", "workout_name"],
  ["logged_at", "reps"],
  ["at", "track_id"],
  ["done_at", "set_id"],
  ["ended_at", "session_id"],
  ["started_at", "session_id"],
  ["day", "session_id"],
].map(([date, ...others]) => [
  new RegExp(String.raw`\\*"${date}\\*"\s*:\s*\\*"\d{4}-\d\d-\d\d`),
  ...others.map((name) => new RegExp(String.raw`\\*"${name}\\*"\s*:`)),
]);

/**
 * The app's own export (see schemas/README.md), or part of one: its first line, a record, the body
 * of one, or a row of the database. The backslashes find it inside another JSON string, such as a
 * log line. Encoded text, such as Base64, isn't found.
 */
function isAppExport(name, bytes) {
  if (/^training-app-export.*\.json$/.test(name)) return true;
  const text = decode(bytes);
  return (
    /\\*"format\\*"\s*:\s*\\*"training-app-export/.test(text) ||
    (/\\*"edited_at\\*"\s*:\s*\\*"\d{4}-/.test(text) &&
      /\\*"device_id\\*"\s*:\s*\\*"[0-9a-f]{8}-/.test(text)) ||
    DATABASE_ROW.test(text) ||
    DATABASE_LINES.test(text) ||
    BODIES.some((fields) => fields.every((field) => field.test(text)))
  );
}

/** Files that must not be in the repo at all. Returns reasons. */
export function fileProblems(path, bytes) {
  const name = path.split("/").at(-1).toLowerCase();
  const problems = [];
  if (
    /^(local\.(xcconfig|mk)|\.dev\.vars(\..+)?|\.env(\..+)?)$/.test(name) &&
    !name.endsWith(".example")
  ) {
    problems.push("a local settings file, which holds real IDs or secrets");
  }
  if (/\.(p8|p12|pem|key|cer|mobileprovision|provisionprofile|ipa|xcarchive)$/.test(name)) {
    problems.push("a signing file or signed build");
  }
  if (!path.startsWith(FIXTURES)) {
    const head = decode(bytes.subarray(0, 4096));
    if (
      /\.(csv|tsv|xlsx?|numbers|gpx|tcx|fit|kml|kmz|zip|gz|tgz|7z|tar)$/.test(name) ||
      /\.(sqlite3?|db)(-wal|-shm|-journal|\.part)?$/.test(name) ||
      /^export(_cda)?\.xml$/.test(name) ||
      /^(SQLite format 3\0|PK\x03\x04|\x1f\x8b)/.test(bytes.toString("latin1", 0, 16)) ||
      /<!DOCTYPE\s+HealthData|<(HealthData|ClinicalDocument|gpx|TrainingCenterDatabase)[\s>]/.test(
        head,
      ) ||
      /^\uFEFF?"?Date \(yyyy\/mm\/dd\)/.test(head) ||
      isAppExport(name, bytes)
    ) {
      problems.push(`a data export, route, database or archive outside ${FIXTURES}`);
    }
  }
  const image = imageProblem(name, bytes);
  if (image) problems.push(image);
  return problems;
}

const textRules = [
  {
    what: "a team ID other than TEAMID",
    pattern: /\bDEVELOPMENT_TEAM(?:\[[^\]\n]*\])?"?[ \t]*[:=][ \t]*"?([\w$({.-]+)/g,
    allowed: /^(TEAMID$|\$)/,
  },
  {
    what: "a bundle ID or app group other than com.example",
    pattern:
      /\b(?:PRODUCT_BUNDLE_IDENTIFIER|BUNDLE_ID_PREFIX|bundleIdPrefix|APP_BUNDLE_ID|APP_GROUP)(?:\[[^\]\n]*\])?"?[ \t]*[:=][ \t]*"?([\w$({-]+\.[\w$(){}.-]+)/g,
    allowed: /^(group\.|iCloud\.)?(com\.example(\.|$)|\$)/,
  },
  { what: "an app ID that starts with a team ID", pattern: /\b[A-Z0-9]{10}\.[a-z]{2,}\.[a-z]/g },
  { what: "a device ID", pattern: /\b[0-9A-F]{8}-[0-9A-F]{16}\b/gi },
  {
    what: "a path with a user name",
    pattern: /[/-]Users[/-](?!(?:you|example|runner|Shared)\b)\w/g,
  },
];

/** Settings and IDs that give the owner away. Returns `{ line, what }`. */
export function textProblems(text) {
  const problems = [];
  for (const { what, pattern, allowed } of textRules) {
    for (const match of text.matchAll(pattern)) {
      if (!allowed?.test(match[1])) problems.push({ line: lineAt(text, match.index), what });
    }
  }
  return problems;
}

function lineAt(text, index) {
  return text.slice(0, index).split("\n").length;
}

function hasUtf16Mark(bytes) {
  return (bytes[0] === 0xff && bytes[1] === 0xfe) || (bytes[0] === 0xfe && bytes[1] === 0xff);
}

const pngParts = new Set(
  "IHDR PLTE IDAT IEND tRNS gAMA cHRM sRGB iCCP pHYs sBIT bKGD hIST acTL fcTL fdAT cICP mDCV cLLI".split(
    " ",
  ),
);
const webpParts = new Set(["VP8 ", "VP8L", "VP8X", "ALPH", "ANIM", "ANMF", "ICCP"]);

/** Allows only the parts of an image that draw it, so any other part counts as metadata. */
function imageProblem(name, bytes) {
  const start = bytes.toString("latin1", 0, 12);
  let clean;
  if (start.startsWith("\x89PNG\r\n\x1a\n")) clean = isCleanPng(bytes);
  else if (start.startsWith("\xff\xd8")) clean = isCleanJpeg(bytes);
  else if (start.startsWith("RIFF") && start.endsWith("WEBP")) clean = isCleanWebp(bytes);
  else if (
    /\.(png|jpe?g|webp|heic|heif|avif|tiff?|gif|bmp|psd|pdf|mov|mp4|m4v|dng)$/.test(name) ||
    /^(GIF8|%PDF|II\*\0|MM\0\*|.{4}ftyp)/s.test(start)
  ) {
    return "an image, video or PDF this check can't read. Use PNG, JPEG or WebP";
  }
  return clean === false
    ? "an image with metadata, such as a place, time or author. Save it without metadata"
    : undefined;
}

function isCleanPng(bytes) {
  let at = 8;
  while (at + 12 <= bytes.length) {
    const part = bytes.toString("latin1", at + 4, at + 8);
    if (!pngParts.has(part)) return false;
    at += 12 + bytes.readUInt32BE(at);
    if (part === "IEND") return at === bytes.length;
  }
  return false;
}

function isCleanWebp(bytes) {
  let at = 12;
  while (at + 8 <= bytes.length) {
    if (!webpParts.has(bytes.toString("latin1", at, at + 4))) return false;
    const size = bytes.readUInt32LE(at + 4);
    at += 8 + size + (size % 2);
  }
  return at === bytes.length;
}

function isCleanJpeg(bytes) {
  let at = 2;
  while (at + 2 <= bytes.length) {
    if (bytes[at] !== 0xff) return false;
    const marker = bytes[at + 1];
    if (marker === 0xff) {
      at += 1;
      continue;
    }
    if (marker === 0xd9) return at + 2 === bytes.length;
    if (at + 4 > bytes.length) return false;
    const label = bytes.toString("latin1", at + 4, at + 16);
    const isApp = marker >= 0xe0 && marker <= 0xef;
    const allowed =
      (marker === 0xe0 && label.startsWith("JFIF")) ||
      (marker === 0xe2 && label.startsWith("ICC_PROFILE")) ||
      (marker === 0xee && label.startsWith("Adobe"));
    if (marker === 0xfe || (isApp && !allowed)) return false;
    at += 2 + bytes.readUInt16BE(at + 2);
    if (marker === 0xda) {
      // Picture data runs until a marker that is not an escaped 0xff or a restart.
      while (
        at + 1 < bytes.length &&
        (bytes[at] !== 0xff ||
          bytes[at + 1] === 0 ||
          (bytes[at + 1] >= 0xd0 && bytes[at + 1] <= 0xd7))
      ) {
        at += 1;
      }
    }
  }
  return false;
}
