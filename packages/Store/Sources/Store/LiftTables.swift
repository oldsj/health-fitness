/// The tables of the lift log.
enum LiftTables {
    static let sql = """
        CREATE TABLE gym (
            id TEXT PRIMARY KEY, edited_at TEXT NOT NULL, device_id TEXT NOT NULL,
            name TEXT NOT NULL, gear_json TEXT NOT NULL
        ) STRICT;
        CREATE TABLE exercise (
            id TEXT PRIMARY KEY, edited_at TEXT NOT NULL, device_id TEXT NOT NULL,
            name TEXT NOT NULL, rules_json TEXT NOT NULL, track_scope TEXT NOT NULL, note TEXT,
            archived INTEGER NOT NULL
        ) STRICT;
        CREATE TABLE routine_version (
            id TEXT PRIMARY KEY, edited_at TEXT NOT NULL, device_id TEXT NOT NULL,
            number INTEGER NOT NULL, workouts_json TEXT NOT NULL
        ) STRICT;
        CREATE TABLE track_event (
            id TEXT PRIMARY KEY, edited_at TEXT NOT NULL, device_id TEXT NOT NULL,
            track_id TEXT NOT NULL, kind TEXT NOT NULL, weight_json TEXT, from_track_id TEXT
        ) STRICT;
        CREATE TABLE lift_event (
            id TEXT PRIMARY KEY, edited_at TEXT NOT NULL, device_id TEXT NOT NULL,
            session_id TEXT NOT NULL, counter INTEGER NOT NULL, kind TEXT NOT NULL,
            payload_json TEXT NOT NULL
        ) STRICT;
        CREATE INDEX lift_event_session ON lift_event (session_id);

        -- Below: worked out from the events above. Not records, not in the export.
        CREATE TABLE lift_session (
            id TEXT PRIMARY KEY, started_at TEXT NOT NULL, ended_at TEXT, day TEXT NOT NULL,
            device_id TEXT NOT NULL, state TEXT NOT NULL, asks_about_discard INTEGER NOT NULL,
            planned_session_id TEXT, workout_id TEXT NOT NULL, workout_name TEXT NOT NULL,
            gym_id TEXT, mode TEXT NOT NULL, departure_json TEXT, planned_sets INTEGER NOT NULL,
            done_sets INTEGER NOT NULL, logged_sets INTEGER NOT NULL
        ) STRICT;
        CREATE INDEX lift_session_started_at ON lift_session (started_at, id);
        CREATE TABLE session_exercise (
            session_id TEXT NOT NULL, position INTEGER NOT NULL, id TEXT NOT NULL,
            exercise_id TEXT NOT NULL, track_id TEXT NOT NULL, state TEXT NOT NULL, reason TEXT,
            is_seconds INTEGER NOT NULL, is_light INTEGER NOT NULL,
            PRIMARY KEY (session_id, position)
        ) STRICT;
        CREATE INDEX session_exercise_exercise ON session_exercise (exercise_id);
        CREATE INDEX session_exercise_track ON session_exercise (track_id);
        CREATE TABLE lift_set (
            session_id TEXT NOT NULL, exercise_position INTEGER NOT NULL, position INTEGER NOT NULL,
            id TEXT NOT NULL, role TEXT NOT NULL, state TEXT NOT NULL, reason TEXT,
            planned_milli INTEGER, planned_unit TEXT, milli INTEGER, unit TEXT, reps INTEGER,
            other_side_reps INTEGER, effort REAL, logged_at TEXT,
            PRIMARY KEY (session_id, exercise_position, position)
        ) STRICT;
        CREATE TABLE track_state (
            track_id TEXT NOT NULL, at TEXT NOT NULL, source_id TEXT NOT NULL,
            position INTEGER NOT NULL, state_json TEXT NOT NULL, outcome TEXT, suggestions_json TEXT,
            PRIMARY KEY (track_id, at, source_id, position)
        ) STRICT;
        CREATE INDEX track_state_source ON track_state (source_id);
        """
}
