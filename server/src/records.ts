import { format, type Schema, Validator } from "@cfworker/json-schema";
import common from "../../schemas/common.json";
import answer1 from "../../schemas/kinds/answer.1.json";
import availability1 from "../../schemas/kinds/availability.1.json";
import config1 from "../../schemas/kinds/config.1.json";
import dailyMetric1 from "../../schemas/kinds/daily_metric.1.json";
import dailyMetric2 from "../../schemas/kinds/daily_metric.2.json";
import dayFeel1 from "../../schemas/kinds/day_feel.1.json";
import exercise1 from "../../schemas/kinds/exercise.1.json";
import firstPlan1 from "../../schemas/kinds/first_plan.1.json";
import goal1 from "../../schemas/kinds/goal.1.json";
import gym1 from "../../schemas/kinds/gym.1.json";
import handMove1 from "../../schemas/kinds/hand_move.1.json";
import issuedPlan1 from "../../schemas/kinds/issued_plan.1.json";
import liftEvent1 from "../../schemas/kinds/lift_event.1.json";
import notice1 from "../../schemas/kinds/notice.1.json";
import painCheck1 from "../../schemas/kinds/pain_check.1.json";
import painIssue1 from "../../schemas/kinds/pain_issue.1.json";
import pick1 from "../../schemas/kinds/pick.1.json";
import pickStart1 from "../../schemas/kinds/pick_start.1.json";
import planWeek1 from "../../schemas/kinds/plan_week.1.json";
import plannedSession1 from "../../schemas/kinds/planned_session.1.json";
import profile1 from "../../schemas/kinds/profile.1.json";
import routineVersion1 from "../../schemas/kinds/routine_version.1.json";
import runSession1 from "../../schemas/kinds/run_session.1.json";
import trackEvent1 from "../../schemas/kinds/track_event.1.json";
import userOverride1 from "../../schemas/kinds/user_override.1.json";
import visit1 from "../../schemas/kinds/visit.1.json";
import workout1 from "../../schemas/kinds/workout.1.json";
import recordSchema from "../../schemas/record.json";

/**
 * How two versions of a record meet, the same as `MergeRule` in packages/Store:
 * - `latest`: the later edit replaces the earlier. Only these can be deleted, see record.json.
 * - `add_only`: never changed. If two devices made it, the first one stays.
 * - `by_field`: the phone merges them. Here, the later edit is the merged one.
 */
type Rule = "latest" | "add_only" | "by_field";

/** Every kind the server takes, with its schemas by number. Old numbers stay. */
export const kinds: Record<string, { rule: Rule; schemas: Record<number, object> }> = {
  answer: { rule: "add_only", schemas: { 1: answer1 } },
  availability: { rule: "latest", schemas: { 1: availability1 } },
  config: { rule: "add_only", schemas: { 1: config1 } },
  daily_metric: { rule: "latest", schemas: { 1: dailyMetric1, 2: dailyMetric2 } },
  day_feel: { rule: "by_field", schemas: { 1: dayFeel1 } },
  exercise: { rule: "latest", schemas: { 1: exercise1 } },
  first_plan: { rule: "add_only", schemas: { 1: firstPlan1 } },
  goal: { rule: "latest", schemas: { 1: goal1 } },
  gym: { rule: "latest", schemas: { 1: gym1 } },
  hand_move: { rule: "latest", schemas: { 1: handMove1 } },
  issued_plan: { rule: "latest", schemas: { 1: issuedPlan1 } },
  lift_event: { rule: "add_only", schemas: { 1: liftEvent1 } },
  notice: { rule: "add_only", schemas: { 1: notice1 } },
  pain_check: { rule: "by_field", schemas: { 1: painCheck1 } },
  pain_issue: { rule: "by_field", schemas: { 1: painIssue1 } },
  pick: { rule: "add_only", schemas: { 1: pick1 } },
  pick_start: { rule: "add_only", schemas: { 1: pickStart1 } },
  plan_week: { rule: "latest", schemas: { 1: planWeek1 } },
  planned_session: { rule: "latest", schemas: { 1: plannedSession1 } },
  profile: { rule: "latest", schemas: { 1: profile1 } },
  routine_version: { rule: "add_only", schemas: { 1: routineVersion1 } },
  run_session: { rule: "latest", schemas: { 1: runSession1 } },
  track_event: { rule: "add_only", schemas: { 1: trackEvent1 } },
  user_override: { rule: "add_only", schemas: { 1: userOverride1 } },
  visit: { rule: "add_only", schemas: { 1: visit1 } },
  workout: { rule: "latest", schemas: { 1: workout1 } },
};

/** The most bytes one record's body can take. */
export const MAX_RECORD_BYTES = 1024 * 1024;

/** A record as it is kept. `body` is its JSON text, or `null` if it was deleted. */
export type StoredRecord = {
  kind: string;
  id: string;
  schema: number;
  edited_at: string;
  device_id: string;
  body: string | null;
};

/** Why a record wasn't taken. `at` says where, for the device that sent it. Never log it. */
export type Refused = { reason: "invalid" | "newer_app" | "too_large"; at: string };

// As strict as `Day` and `Moment` in packages/Store, because the app refuses a whole file over one
// date it can't read. The validator's own check allows leap seconds and any year.
const exists = (moment: string): boolean =>
  !Number.isNaN(Date.parse(moment)) && new Date(moment).toISOString() === moment;
format.date = (text: string) => text >= "0001" && exists(`${text}T00:00:00.000Z`);
format["date-time"] = (text: string) => text >= "1970" && exists(text);

const record = validator(recordSchema);
const bodies = Object.fromEntries(
  Object.entries(kinds).map(([kind, { schemas }]) => [
    kind,
    Object.fromEntries(
      Object.entries(schemas).map(([number, schema]) => [number, validator(schema)]),
    ),
  ]),
);

/** Reads a record from a device, and refuses one that the app could not read back. */
export function readRecord(value: unknown): StoredRecord | Refused {
  const problem = check(record, value);
  if (problem) return problem;
  const { kind, id, schema, edited_at, device_id, body } = value as Omit<StoredRecord, "body"> & {
    body?: unknown;
  };
  if (!Object.hasOwn(bodies, kind)) return { reason: "newer_app", at: "#/kind" };
  const known = bodies[kind]?.[schema];
  if (!known) return { reason: "newer_app", at: "#/schema" };
  const meta = { kind, id, schema, edited_at, device_id };
  if (body === undefined) return { ...meta, body: null };
  // First, because it limits the depth, and a schema for any JSON goes as deep as the body does.
  const text = canonical(body);
  if (text === null) return { reason: "invalid", at: "#/body" };
  if (Buffer.byteLength(text) > MAX_RECORD_BYTES) return { reason: "too_large", at: "#/body" };
  const wrong = check(known, body);
  if (wrong) return { ...wrong, at: wrong.at.replace("#", "#/body") };
  return { ...meta, body: text };
}

/** Whether the phone's merge rule could have put `next` in the place of `old`. */
export function mayReplace(next: StoredRecord, old: StoredRecord): boolean {
  return kinds[next.kind]?.rule === "add_only"
    ? next.edited_at <= old.edited_at
    : next.edited_at >= old.edited_at;
}

export function isSame(a: StoredRecord, b: StoredRecord): boolean {
  return recordText(a) === recordText(b);
}

/** A record's line in the export file, and its text in a sync. See schemas/README.md. */
export function recordText({ kind, id, schema, edited_at, device_id, body }: StoredRecord): string {
  const content = body === null ? `"deleted":true` : `"body":${body}`;
  return `{${content},"device_id":"${device_id}","edited_at":"${edited_at}","id":"${id}","kind":"${kind}","schema":${schema}}`;
}

/**
 * JSON text with sorted keys, the same as `JSON.text` in packages/Store (RFC 8785). `null` if it
 * holds something the app refuses to read, because one such record would spoil a whole export.
 */
export function canonical(value: unknown): string | null {
  try {
    return write(value, 0);
  } catch (error) {
    if (error instanceof Unreadable) return null;
    throw error;
  }
}

class Unreadable extends Error {}

function write(value: unknown, depth: number): string {
  if (depth > 100) throw new Unreadable();
  if (typeof value === "string" && !value.isWellFormed()) throw new Unreadable();
  if (typeof value === "number") {
    if (!Number.isFinite(value)) throw new Unreadable();
    if (Number.isInteger(value) && !Number.isSafeInteger(value)) throw new Unreadable();
  }
  if (value === null || typeof value !== "object") return JSON.stringify(value);
  if (Array.isArray(value)) return `[${value.map((item) => write(item, depth + 1)).join()}]`;
  const fields = Object.entries(value).sort(([a], [b]) => (a < b ? -1 : 1));
  // Swift takes two spellings of one letter as the same key.
  if (new Set(fields.map(([key]) => key.normalize())).size < fields.length) throw new Unreadable();
  return `{${fields.map(([key, item]) => `${write(key, depth)}:${write(item, depth + 1)}`).join()}}`;
}

function validator(schema: object): Validator {
  const result = new Validator(schema as Schema, "2020-12");
  result.addSchema(common as Schema);
  return result;
}

function check(schema: Validator, value: unknown): Refused | null {
  const { valid, errors } = schema.validate(value);
  return valid ? null : { reason: "invalid", at: errors.at(-1)?.instanceLocation ?? "#" };
}
