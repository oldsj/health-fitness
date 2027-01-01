//! The list of what may be seen of each record. **What isn't here is closed,** and so is a new kind, field or word.
//! Closed fields are named too, so that a test can tell "closed" from "nobody has looked at it yet".
//!
//! Never open: anything typed, IDs, names of devices and apps, clock times, and the app's own sentences. An ID and
//! a time can be there to put records together (`Key`, `Moment`), and a typed name to find an exercise (`Typed`).
use crate::open::{
    Group::{PainAndIllness, SleepAndHeart},
    Named,
    Open::{self, *},
};

/// What a day can be for.
pub(crate) const KINDS_OF_DAY: &[&str] = &[
    "run_easy",
    "run_quality",
    "run_long",
    "race",
    "ride",
    "lift",
    "walk",
    "rest",
];
const KIND: Open = Word(KINDS_OF_DAY);

const AREA: Open = Word(&[
    "foot",
    "back_of_heel",
    "ankle",
    "shin",
    "calf",
    "knee",
    "front_of_thigh",
    "back_of_thigh",
    "hip",
    "groin",
    "buttock",
    "lower_back",
    "upper_back",
    "shoulder",
    "elbow",
    "wrist",
]);
const SIDE: Open = Word(&["left", "right", "both"]);
const PAIN_STATE: Open = Word(&["stop", "worse", "managed", "watch", "resolved"]);

const MUSCLES: Open = List(&Word(&[
    "quads",
    "hamstrings",
    "glutes",
    "calves",
    "chest",
    "shoulders",
    "triceps",
    "back",
    "biceps",
    "core",
]));

/// A choice in Swift that holds nothing more.
const EMPTY: Open = Fields(&[]);

/// By kind of record.
pub(crate) const LISTED: Named = &[
    ("answer", ANSWER),
    ("availability", Never),
    ("config", Never),
    ("daily_metric", With(SleepAndHeart, &NIGHT)),
    ("day_feel", FEEL),
    ("exercise", EXERCISE),
    // The week is read back from the picks. Nothing writes these three yet.
    ("first_plan", Never),
    ("plan_week", Never),
    ("planned_session", Never),
    ("goal", GOAL),
    ("gym", Never),
    ("hand_move", HAND_MOVE),
    ("health_day", Never),
    ("issued_plan", Never),
    ("lift_event", LIFT_EVENT),
    ("notice", Never),
    ("pain_check", With(PainAndIllness, &PAIN_CHECK)),
    ("pain_issue", With(PainAndIllness, &PAIN_ISSUE)),
    ("pick", PICK),
    ("pick_start", PICK_START),
    ("profile", PROFILE),
    // Claude's own. `propose.rs` reads them by itself, and says only what our own code has words for.
    ("proposal", Never),
    ("proposal_answer", Never),
    ("result", Never),
    ("routine_version", ROUTINE),
    ("run_effort", Never),
    ("run_session", RUN_SESSION),
    ("track_event", Never),
    ("user_override", Never),
    ("visit", With(PainAndIllness, &VISIT)),
    ("workout", WORKOUT),
];

macro_rules! about_lifts {
    ($value:expr) => {
        Fields(&[
            ("question", Never),
            ("day", Never),
            ("value", $value),
            ("workout_uuid", Never),
        ])
    };
}

/// A question that isn't here is closed with its answer.
const ANSWER: Open = Tagged(
    "question",
    &[
        ("left_out", ABOUT_A_WORKOUT),
        ("was_race", ABOUT_A_WORKOUT),
        ("wrong_distance", ABOUT_A_WORKOUT),
        ("new_sore_spot", With(PainAndIllness, &ABOUT_A_DAY)),
        // Which starts are one lift, and which logs are one set.
        ("same_lift", about_lifts!(List(&Key))),
        (
            "same_set",
            about_lifts!(Fields(&[
                ("lift", Key),
                ("logs", List(&Key)),
                ("is_one", Flag),
                ("by_clock", Flag),
            ])),
        ),
        ("doctor_allows_easy", Never),
        ("longest_run_km", Never),
        ("trained_legs", Never),
        ("keep_rest", Never),
        ("not_a_record", Never),
        ("run_place", Never),
    ],
);
const ABOUT_A_WORKOUT: Open = Fields(&[
    ("question", Never),
    ("day", Never),
    ("value", Flag),
    ("workout_uuid", Key),
]);
const ABOUT_A_DAY: Open = Fields(&[
    ("question", Never),
    ("day", Day),
    ("value", Flag),
    ("workout_uuid", Never),
]);

const NIGHT: Open = Fields(&[
    ("day", Day),
    ("tz", Never),
    ("missing", Never),
    ("method_version", Never),
    ("hrv_rmssd", Number),
    ("hrv_sdnn", Number),
    ("sleeping_hr", Number),
    ("asleep_min", Number),
    ("nap_min", Number),
    // The app doesn't fill these in. The score of a day is in its pick.
    ("score", Never),
    ("score_parts", Never),
]);

const FEEL: Open = Fields(&[
    ("day", Day),
    ("emergency", Never),
    (
        "feel",
        Fields(&[
            // All of it under one switch: a day that says "fine" or "tired" here would also say who isn't ill.
            (
                "value",
                With(PainAndIllness, &Word(&["fine", "tired", "ill"])),
            ),
            ("at", Never),
            ("device_id", Never),
        ]),
    ),
    ("ill", Never),
]);

const EXERCISE: Open = Fields(&[
    ("name", Typed),
    ("rules", EXERCISE_RULES),
    ("track_scope", Never),
    ("archived", Flag),
    ("note", Never),
]);
const EXERCISE_RULES: Open = Fields(&[
    (
        "equipment",
        Word(&["barbell", "dumbbells", "machine", "added"]),
    ),
    ("main_muscles", MUSCLES),
    ("helper_muscles", Never),
    ("areas", Never),
    ("swaps", Never),
    ("one_sided", Flag),
    ("warms_up", Never),
    ("step", Never),
    ("successes_per_step", Never),
    ("rest_s", Never),
    ("rest_miss_s", Never),
]);

/// What is in each of the person's lift workouts. They typed its name, so an answer counts them instead.
const ROUTINE: Open = Fields(&[
    ("number", Key),
    (
        "workouts",
        List(&Fields(&[
            ("id", Key),
            ("name", Typed),
            ("slots", List(&SLOT)),
            ("minutes", Never),
        ])),
    ),
]);
const SLOT: Open = Fields(&[
    ("id", Never),
    ("exercise_id", Key),
    ("track_id", Never),
    (
        "target",
        Fields(&[("low", Number), ("seconds", Flag), ("high", Number)]),
    ),
    (
        "scheme",
        Tagged(
            "style",
            &[
                ("straight", Fields(&[("style", Never), ("sets", Number)])),
                (
                    "top_backoff",
                    Fields(&[("style", Never), ("sets", Number), ("target", Never)]),
                ),
                (
                    "ramp",
                    Fields(&[("style", Never), ("percents", List(&Number))]),
                ),
            ],
        ),
    ),
    ("optional", Never),
    ("size", Never),
    ("backoff_drop", Never),
]);

const GOAL: Open = Fields(&[
    ("set_on", Day),
    ("race_day", Day),
    ("km", Number),
    ("target_seconds", Number),
    ("mix", Never),
    ("risk", Never),
    ("state", Word(&["active", "ended"])),
]);

const HAND_MOVE: Open = Fields(&[
    ("planned_session_id", Never),
    ("week_start", Day),
    ("kind", KIND),
    ("from_date", Day),
    ("to_date", Day),
]);

/// What is around the payload of a lift event is the same for all of them.
macro_rules! event {
    ($payload:expr) => {
        Fields(&[
            ("session_id", Key),
            ("counter", Key),
            ("kind", Never),
            ("payload", $payload),
        ])
    };
}

/// Only what says which sets were done, and when the lift was over. What was left out for pain, changed or
/// noted down is closed.
const LIFT_EVENT: Open = Tagged(
    "kind",
    &[
        ("started", event!(LIFT_START)),
        ("set_logged", event!(SET_DONE)),
        ("set_edited", event!(SET_DONE)),
        (
            "set_reopened",
            event!(Fields(&[("set_id", Never), ("undoes", List(&Key))])),
        ),
        (
            "set_added",
            event!(Fields(&[
                ("exercise_id", Key),
                ("set", SET_PLAN),
                ("instead_of", Never)
            ])),
        ),
        ("sets_dropped", Never),
        ("weight_changed", Never),
        ("exercise_skipped", Never),
        ("exercise_resumed", Never),
        ("note_changed", Never),
        ("finished", event!(Fields(&[("ended_at", Moment)]))),
        ("resumed", event!(EMPTY)),
        (
            "details_changed",
            event!(Fields(&[
                ("started_at", Moment),
                ("ended_at", Moment),
                ("day", Day),
                ("effort", Never),
                ("health_id", Never)
            ])),
        ),
        ("discarded", event!(Fields(&[("seen", List(&Key))]))),
        ("kept", event!(EMPTY)),
    ],
);
const LIFT_START: Open = Fields(&[
    ("day", Day),
    ("tz", Never),
    ("workout_id", Key),
    ("workout_name", Never),
    ("gym", Never),
    ("mode", Never),
    (
        "exercises",
        List(&Fields(&[
            ("id", Key),
            ("name", Never),
            ("exercise_id", Key),
            ("track_id", Never),
            ("rules", EXERCISE_RULES),
            (
                "slot",
                Fields(&[
                    ("id", Key),
                    ("exercise_id", Never),
                    ("track_id", Never),
                    (
                        "target",
                        Fields(&[("low", Never), ("seconds", Flag), ("high", Never)]),
                    ),
                    ("scheme", Never),
                    ("optional", Never),
                    ("size", Never),
                    ("backoff_drop", Never),
                ]),
            ),
            ("held", Never),
            ("light", Flag),
            ("sets", List(&SET_PLAN)),
            ("core", Never),
        ])),
    ),
    // Which pick it was started from.
    ("planned_session_id", Key),
    ("gym_id", Never),
    ("departure", Never),
    ("minutes", Never),
    ("cuts", Never),
    ("skipped", Never),
    ("settings", Never),
]);
const SET_PLAN: Open = Fields(&[
    ("id", Key),
    ("role", Word(&["warmup", "work", "top", "backoff", "ramp"])),
    ("reps", Never),
    ("aim", Never),
    ("rest_s", Never),
    ("weight", WEIGHT),
]);
const SET_DONE: Open = Fields(&[
    ("set_id", Key),
    ("reps", Number),
    ("other_side_reps", Number),
    ("weight", WEIGHT),
    ("effort", Never),
    ("rest_s", Never),
    ("backoff_weight", Never),
    ("done_at", Moment),
]);
const WEIGHT: Open = Fields(&[("milli", Number), ("unit", Word(&["kg", "lb"]))]);

const PAIN_CHECK: Open = Fields(&[
    ("issue_id", Key),
    ("day", Day),
    ("moment", Word(&["morning", "after_session"])),
    ("signs", Never),
    ("workout_uuid", Never),
    ("during", ANSWERED_PAIN),
    ("this_morning", ANSWERED_PAIN),
]);
const ANSWERED_PAIN: Open = Fields(&[("value", Number), ("at", Never), ("device_id", Never)]);

/// Without the tissue, which would read like a diagnosis.
const PAIN_ISSUE: Open = Fields(&[
    ("area", AREA),
    ("tissue", Never),
    ("opened_on", Day),
    ("opened_as", Word(&["new", "already_had"])),
    ("signs", Never),
    ("side", SIDE),
    ("had_since", Day),
    ("trend", Never),
    ("usual_during", Never),
    ("usual_morning", Never),
    ("opening", Never),
    ("hold_week_km", Never),
    ("hold_longest_km", Never),
    (
        "closing",
        Fields(&[
            ("at", Never),
            ("device_id", Never),
            ("on", Day),
            ("seen_pain", Never),
        ]),
    ),
    ("note", Never),
]);

const VISIT: Open = Fields(&[
    ("issue_id", Key),
    ("date", Day),
    ("seen_by", Word(&["doctor", "physio", "other"])),
    (
        "result",
        Word(&["ok", "ok_with_limits", "no_running", "withdrawn"]),
    ),
    ("signs", Never),
    ("no_run_until", Day),
    ("riding_ok", Never),
    ("tissue", Never),
    ("limits", Never),
    ("limits_until", Never),
    ("pain_at_visit", Never),
    ("replaces_id", Key),
]);

const PICK_START: Open = Fields(&[("pick_id", Key), ("day", Day)]);

const PROFILE: Open = Fields(&[
    ("distance_unit", Word(&["km", "mi"])),
    ("weight_unit", Never),
    ("week_pattern", Never),
    ("hr_ceiling", Never),
    ("lifts_train_legs", Never),
]);

const RUN_SESSION: Open = Fields(&[
    ("pick_id", Key),
    ("started_at", Moment),
    ("ended_at", Moment),
    ("day", Day),
    ("tz", Never),
    ("indoor", Flag),
    ("active_s", Number),
    ("km", Number),
    ("most_km", Never),
    (
        "ended_as",
        Either(&[
            Word(&["done", "early", "lost"]),
            With(PainAndIllness, &Word(&["felt_wrong"])),
        ]),
    ),
    ("parts", Never),
    ("splits", Never),
]);

const WORKOUT: Open = Fields(&[
    ("type", Word(&["run", "ride", "walk", "lift", "other"])),
    ("started_at", Moment),
    ("ended_at", Moment),
    ("day", Day),
    ("tz", Never),
    ("source_bundle", Never),
    ("counts", Flag),
    ("group_id", Key),
    ("indoor", Flag),
    ("km", Number),
    ("active_min", Number),
    ("avg_hr", With(SleepAndHeart, &Number)),
    ("effort", Number),
    ("effort_source", Word(&["user", "apple", "default"])),
    ("session_load", Never),
    ("run_class", Word(&["easy", "quality", "long", "race"])),
    ("hard_run", Never),
    ("heavy_legs", Never),
    ("planned_session_id", Key),
    ("lift_session_id", Key),
]);

const PICK: Open = Fields(&[
    ("day", Day),
    ("kind", KIND),
    ("output", OUTPUT),
    ("inputs_hash", Never),
    ("engine_version", Never),
    ("config_version", Never),
    ("made_on", Never),
    ("has_last_night", Key),
    ("input_counter", Key),
    ("planned_session_id", Never),
]);

/// `Recommendation` in packages/Core, as it is saved.
///
/// The sentences in it (`text`, `title`, `note`, `wouldChange`) are closed, because they can name anything. So are
/// the limits and the choices beside the pick: a limit read without the others could sound like leave to do more.
const OUTPUT: Open = Fields(&[
    ("day", Never),
    ("engineVersion", Never),
    ("configVersion", Never),
    ("pick", PLANNED),
    ("second", SECOND),
    ("isDone", Flag),
    ("isByHand", Flag),
    ("isExtra", Flag),
    ("optional", PLANNED),
    (
        "reason",
        Fields(&[
            ("text", Never),
            (
                "rule",
                Cases(&[
                    ("plan", EMPTY),
                    ("start", EMPTY),
                    // Its number alone can say that something hurts, so it is only there to find the rule below.
                    ("daily", Fields(&[("_0", Key)])),
                ]),
            ),
            ("uses", Never),
        ]),
    ),
    (
        "changes",
        List(&Fields(&[("kind", KIND), ("from", Day), ("to", Day)])),
    ),
    ("missedDay", Never),
    ("wouldChange", Never),
    ("alternatives", Never),
    ("somethingElse", Never),
    ("yourOwn", Never),
    ("leftOut", Never),
    ("safety", Never),
    (
        "facts",
        Fields(&[
            ("recovery", With(SleepAndHeart, &RECOVERY)),
            ("done", Never),
            ("mix", Never),
            (
                "running",
                Fields(&[
                    ("weekKm", Number),
                    ("usualWeekKm", Number),
                    ("longestKm", Number),
                    ("capKm", Never),
                    ("ratio", Never),
                ]),
            ),
        ]),
    ),
    (
        "goal",
        Fields(&[
            ("km", Number),
            ("name", Never),
            ("day", Day),
            (
                "verdict",
                Either(&[
                    Word(&["too_tight", "thin", "on_track"]),
                    // Only a sore spot puts a race on hold.
                    With(PainAndIllness, &Word(&["on_hold"])),
                ]),
            ),
            ("isBestEffort", Flag),
            ("daysLeft", Never),
            (
                "phase",
                Word(&["steady", "build", "cutback", "taper", "race", "recover"]),
            ),
        ]),
    ),
    (
        "rulesFired",
        List(&Fields(&[
            ("rule", Key),
            ("reasons", List(&RULE_REASON)),
            ("limits", Never),
        ])),
    ),
    ("limits", Never),
    ("pain", With(PainAndIllness, &List(&PAIN_STATUS))),
    // It drops for a missing check-in too, and so says that there is a sore spot.
    ("confidence", Never),
    ("missing", List(&MISSING)),
    (
        "week",
        Fields(&[
            ("start", Day),
            (
                "days",
                List(&Fields(&[
                    ("day", Day),
                    ("done", Never),
                    ("main", PLANNED),
                    ("second", SECOND),
                    ("optional", Never),
                ])),
            ),
        ]),
    ),
    ("tomorrow", Never),
]);

const PLANNED: Open = Fields(&[
    ("kind", KIND),
    ("title", Never),
    ("minutes", Number),
    ("isLight", Flag),
    ("maxHeartRate", Never),
    (
        "run",
        Fields(&[
            ("km", Number),
            ("blocks", Never),
            ("effort", Number),
            // Both can come from what a doctor said.
            ("noHills", Never),
            ("mostKm", Never),
            ("isAgainstAdvice", Never),
            (
                "session",
                Word(&[
                    "quick",
                    "steady",
                    "short_repeats",
                    "pyramid",
                    "threshold",
                    "long_repeats",
                    "race_pace",
                ]),
            ),
        ]),
    ),
    // `avoid` and `goEasy` are sore areas.
    ("lift", Never),
    ("own", Fields(&[("km", Number), ("like", Never)])),
]);
const SECOND: Open = Fields(&[("workout", PLANNED), ("hoursAfter", Never)]);

const RECOVERY: Open = Fields(&[
    ("day", Never),
    (
        "status",
        Cases(&[
            (
                "scored",
                Fields(&[(
                    "_0",
                    Fields(&[
                        ("day", Never),
                        ("value", Number),
                        ("band", Word(&["ready", "low", "veryLow"])),
                        ("hrv", Never),
                        ("hrvMeasure", Never),
                        ("heartRate", Never),
                        ("sleep", Never),
                        ("shortNights", Number),
                        ("heartBand", Never),
                        ("isProvisional", Never),
                    ]),
                )]),
            ),
            ("waiting", EMPTY),
            ("calibrating", Never),
            ("noNight", EMPTY),
            ("noReadings", EMPTY),
        ]),
    ),
    ("hoursAsleep", Number),
    ("missedSleep", Never),
    ("trend", Never),
    ("cautions", Never),
]);

const PAIN_STATUS: Open = Fields(&[
    ("issueID", Key),
    ("area", Never),
    ("side", Never),
    ("tissue", Never),
    ("day", Never),
    ("state", PAIN_STATE),
    ("since", Day),
    ("cause", Never),
    ("stopSigns", Never),
    ("maxPain", Never),
    ("needsCheckIn", Flag),
    ("asksForHop", Never),
    ("allowsWeightIncrease", Never),
    ("suggestions", Never),
    ("limits", Never),
    ("laterLimits", Never),
    ("weekCapFrom", Never),
    ("allowsShortRunByHand", Never),
    ("raceLimits", Never),
    ("isToldNoSpeed", Never),
]);

/// `RuleReason`. The numbers of a limit are closed here too.
const RULE_REASON: Open = Cases(&[
    ("emergency", With(PainAndIllness, &EMPTY)),
    ("ill", With(PainAndIllness, &EMPTY)),
    ("easyDayAfterIll", With(PainAndIllness, &EMPTY)),
    ("easyDayAfterEmergency", With(PainAndIllness, &EMPTY)),
    ("easyOnly", With(PainAndIllness, &EMPTY)),
    (
        "soreSpot",
        With(
            PainAndIllness,
            &Fields(&[
                ("issueID", Never),
                ("area", AREA),
                ("state", PAIN_STATE),
                ("cause", Never),
            ]),
        ),
    ),
    ("soreSpotNotDescribed", With(PainAndIllness, &EMPTY)),
    (
        "noCheckIn",
        With(PainAndIllness, &Fields(&[("issueID", Never)])),
    ),
    ("doneForToday", EMPTY),
    (
        "afterRace",
        Fields(&[(
            "_0",
            Fields(&[("daysSince", Number), ("km", Never), ("isRest", Never)]),
        )]),
    ),
    ("daysInRow", Fields(&[("_0", Number)])),
    (
        "caution",
        Fields(&[
            // All signs together, also the closed ones.
            ("points", Never),
            ("_1", List(&CAUTION_SIGN)),
        ]),
    ),
    (
        "recoveryForLevel",
        With(
            SleepAndHeart,
            &Fields(&[
                ("_0", Word(&["recoveryLow", "recoveryVeryLow"])),
                // A setting, which the page doesn't name.
                ("_1", Never),
            ]),
        ),
    ),
    // No full score, and nobody said that they feel fine. So it needs both.
    (
        "nothingSaysFine",
        With(SleepAndHeart, &With(PainAndIllness, &EMPTY)),
    ),
    ("hardRunYesterday", EMPTY),
    ("heavyLegsYesterday", EMPTY),
    ("yesterdayUnknown", EMPTY),
    ("runCap", Fields(&[("km", Never), ("longestKm", Number)])),
    (
        "backFromBreak",
        Fields(&[(
            "_0",
            Fields(&[
                ("daysOff", Number),
                ("isRunWalk", Never),
                ("maxWeekKm", Never),
            ]),
        )]),
    ),
    ("runWalkStart", Fields(&[("week", Number)])),
    ("longestRunNotSaid", EMPTY),
    ("raceSoon", Fields(&[("days", Number)])),
    // When somebody is free isn't on the page.
    ("shortOfTime", Never),
    ("oldData", Fields(&[("days", Number)])),
]);

const CAUTION_SIGN: Open = Cases(&[
    (
        "recovery",
        With(
            SleepAndHeart,
            &Fields(&[(
                "_0",
                Word(&[
                    "recoveryLow",
                    "recoveryVeryLow",
                    "veryLowTwoMornings",
                    "sleptShort",
                    "hrvTrendLow",
                ]),
            )]),
        ),
    ),
    ("tired", With(PainAndIllness, &EMPTY)),
    ("highRatio", Fields(&[("_0", Never)])),
    ("soreSpot", With(PainAndIllness, &EMPTY)),
]);

const MISSING: Open = Cases(&[
    ("recoveryScore", With(SleepAndHeart, &EMPTY)),
    ("hoursAsleep", With(SleepAndHeart, &EMPTY)),
    // Without it, a day that is open here but has no answer to see would say "ill".
    ("feel", With(PainAndIllness, &EMPTY)),
    (
        "painCheckIn",
        With(PainAndIllness, &Fields(&[("issueID", Never)])),
    ),
    ("training", EMPTY),
    ("longestRun", EMPTY),
]);
