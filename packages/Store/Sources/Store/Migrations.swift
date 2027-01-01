import GRDB

/// The database's versions, oldest first. Never edit one that has shipped: add a new one, a new
/// `vectors/store/` pair and, if a record's format changed, a new schema file.
enum Migrations {
    static var all: DatabaseMigrator {
        var migrator = DatabaseMigrator()
        migrator.registerMigration("1") { db in try db.execute(sql: version1) }
        migrator.registerMigration("2") { db in
            try db.execute(sql: "ALTER TABLE daily_metric ADD COLUMN nap_min REAL")
        }
        migrator.registerMigration("3") { db in try db.execute(sql: LiftTables.sql) }
        migrator.registerMigration("4") { db in try db.execute(sql: RunSession.table) }
        migrator.registerMigration("5") { db in try db.execute(sql: Goal.table) }
        migrator.registerMigration("6") { db in try db.execute(sql: HealthDay.firstTable) }
        migrator.registerMigration("7") { db in try db.execute(sql: ServerLink.tables) }
        migrator.registerMigration("8") { db in
            try db.execute(sql: SavedRunEffort.table)
            try db.execute(sql: SavedResult.table)
        }
        migrator.registerMigration("9") { db in
            try HealthDay.makeRecords(db)
            try db.execute(sql: ServerLink.columnsForReadings)
            // A database from before this version has none, and counts as old.
            try db.execute(sql: "ALTER TABLE device ADD COLUMN created_at TEXT")
        }
        migrator.registerMigration("10") { db in try db.execute(sql: Proposal.tables) }
        return migrator
    }

    // Records can arrive in any order, such as a check-in before its issue, so one kind doesn't
    // reference another with a foreign key.
    private static let version1 = """
        CREATE TABLE profile (
            id TEXT PRIMARY KEY, edited_at TEXT NOT NULL, device_id TEXT NOT NULL,
            distance_unit TEXT NOT NULL, weight_unit TEXT NOT NULL, hr_ceiling INTEGER,
            lifts_train_legs INTEGER, week_pattern_json TEXT NOT NULL
        ) STRICT;
        CREATE TABLE config (
            id TEXT PRIMARY KEY, edited_at TEXT NOT NULL, device_id TEXT NOT NULL,
            version INTEGER NOT NULL, values_json TEXT NOT NULL
        ) STRICT;
        CREATE TABLE availability (
            id TEXT PRIMARY KEY, edited_at TEXT NOT NULL, device_id TEXT NOT NULL,
            date TEXT NOT NULL, minutes INTEGER NOT NULL, two_sessions_ok INTEGER NOT NULL
        ) STRICT;
        CREATE TABLE plan_week (
            id TEXT PRIMARY KEY, edited_at TEXT NOT NULL, device_id TEXT NOT NULL,
            goal_id TEXT, week_start TEXT NOT NULL, revision INTEGER NOT NULL, phase TEXT NOT NULL,
            target_km REAL, long_km REAL, quality_count INTEGER, lift_min INTEGER,
            session_ids_json TEXT NOT NULL
        ) STRICT;
        CREATE TABLE planned_session (
            id TEXT PRIMARY KEY, edited_at TEXT NOT NULL, device_id TEXT NOT NULL,
            week_start TEXT NOT NULL, date TEXT NOT NULL, day_order INTEGER NOT NULL,
            kind TEXT NOT NULL, light INTEGER NOT NULL, minutes INTEGER, spec_json TEXT,
            state TEXT NOT NULL, reason TEXT, moved_from TEXT, revision INTEGER NOT NULL
        ) STRICT;
        CREATE INDEX planned_session_week ON planned_session (week_start);
        CREATE INDEX planned_session_date ON planned_session (date);
        CREATE TABLE first_plan (
            id TEXT PRIMARY KEY, edited_at TEXT NOT NULL, device_id TEXT NOT NULL,
            week_start TEXT NOT NULL, sessions_json TEXT NOT NULL
        ) STRICT;
        CREATE TABLE hand_move (
            id TEXT PRIMARY KEY, edited_at TEXT NOT NULL, device_id TEXT NOT NULL,
            planned_session_id TEXT NOT NULL, week_start TEXT NOT NULL, kind TEXT NOT NULL,
            from_date TEXT NOT NULL, to_date TEXT NOT NULL
        ) STRICT;
        CREATE TABLE issued_plan (
            id TEXT PRIMARY KEY, edited_at TEXT NOT NULL, device_id TEXT NOT NULL,
            planned_session_id TEXT NOT NULL, spec_hash TEXT NOT NULL, scheduled_for TEXT,
            state TEXT NOT NULL
        ) STRICT;
        CREATE TABLE notice (
            id TEXT PRIMARY KEY, edited_at TEXT NOT NULL, device_id TEXT NOT NULL,
            key TEXT NOT NULL, subject_id TEXT, day TEXT NOT NULL
        ) STRICT;

        CREATE TABLE daily_metric (
            id TEXT PRIMARY KEY, edited_at TEXT NOT NULL, device_id TEXT NOT NULL,
            day TEXT NOT NULL, tz TEXT NOT NULL, hrv_rmssd REAL, hrv_sdnn REAL, sleeping_hr REAL,
            asleep_min REAL, score INTEGER, score_parts_json TEXT, missing_json TEXT NOT NULL,
            method_version INTEGER NOT NULL
        ) STRICT;
        CREATE INDEX daily_metric_day ON daily_metric (day);
        CREATE TABLE workout (
            id TEXT PRIMARY KEY, edited_at TEXT NOT NULL, device_id TEXT NOT NULL,
            type TEXT NOT NULL, started_at TEXT NOT NULL, ended_at TEXT NOT NULL, day TEXT NOT NULL,
            tz TEXT NOT NULL, source_bundle TEXT NOT NULL, group_id TEXT, counts INTEGER NOT NULL,
            indoor INTEGER, km REAL, active_min REAL, avg_hr REAL, effort REAL, effort_source TEXT, session_load REAL, run_class TEXT,
            hard_run INTEGER, heavy_legs INTEGER, planned_session_id TEXT, lift_session_id TEXT
        ) STRICT;
        CREATE INDEX workout_day ON workout (day);

        CREATE TABLE day_feel (
            id TEXT PRIMARY KEY, edited_at TEXT NOT NULL, device_id TEXT NOT NULL,
            day TEXT NOT NULL, feel_json TEXT, ill_json TEXT, emergency_json TEXT NOT NULL
        ) STRICT;
        CREATE INDEX day_feel_day ON day_feel (day);
        CREATE TABLE pain_issue (
            id TEXT PRIMARY KEY, edited_at TEXT NOT NULL, device_id TEXT NOT NULL,
            area TEXT NOT NULL, side TEXT, tissue TEXT NOT NULL, opened_on TEXT NOT NULL,
            opened_as TEXT NOT NULL, had_since TEXT, trend TEXT, usual_during INTEGER,
            usual_morning INTEGER, opening_json TEXT, signs_json TEXT NOT NULL, hold_week_km REAL,
            hold_longest_km REAL, closing_json TEXT, note TEXT
        ) STRICT;
        CREATE TABLE pain_check (
            id TEXT PRIMARY KEY, edited_at TEXT NOT NULL, device_id TEXT NOT NULL,
            issue_id TEXT NOT NULL, day TEXT NOT NULL, moment TEXT NOT NULL, workout_uuid TEXT,
            during_json TEXT, this_morning_json TEXT, signs_json TEXT
        ) STRICT;
        CREATE INDEX pain_check_issue ON pain_check (issue_id, day);
        CREATE TABLE visit (
            id TEXT PRIMARY KEY, edited_at TEXT NOT NULL, device_id TEXT NOT NULL,
            issue_id TEXT NOT NULL, date TEXT NOT NULL, seen_by TEXT NOT NULL, result TEXT NOT NULL,
            no_run_until TEXT, riding_ok INTEGER, tissue TEXT, limits_json TEXT, limits_until TEXT,
            signs_json TEXT NOT NULL, pain_at_visit INTEGER, replaces_id TEXT
        ) STRICT;
        CREATE INDEX visit_issue ON visit (issue_id, date);
        CREATE TABLE answer (
            id TEXT PRIMARY KEY, edited_at TEXT NOT NULL, device_id TEXT NOT NULL,
            day TEXT NOT NULL, question TEXT NOT NULL, workout_uuid TEXT, value_json TEXT NOT NULL
        ) STRICT;
        CREATE INDEX answer_question ON answer (question, day);
        CREATE TABLE user_override (
            id TEXT PRIMARY KEY, edited_at TEXT NOT NULL, device_id TEXT NOT NULL,
            day TEXT NOT NULL, pick_id TEXT, kind TEXT NOT NULL, from_json TEXT NOT NULL, to_json TEXT,
            reason TEXT
        ) STRICT;
        CREATE INDEX user_override_day ON user_override (day);

        CREATE TABLE pick (
            id TEXT PRIMARY KEY, edited_at TEXT NOT NULL, device_id TEXT NOT NULL,
            day TEXT NOT NULL, kind TEXT NOT NULL, planned_session_id TEXT, output_json TEXT NOT NULL,
            inputs_hash TEXT NOT NULL, engine_version TEXT NOT NULL, config_version INTEGER NOT NULL,
            made_on TEXT NOT NULL, has_last_night INTEGER NOT NULL, input_counter INTEGER NOT NULL
        ) STRICT;
        CREATE INDEX pick_day ON pick (day);
        CREATE INDEX pick_input_counter ON pick (input_counter);
        CREATE TABLE pick_start (
            id TEXT PRIMARY KEY, edited_at TEXT NOT NULL, device_id TEXT NOT NULL,
            pick_id TEXT NOT NULL, day TEXT NOT NULL
        ) STRICT;
        CREATE INDEX pick_start_day ON pick_start (day);

        CREATE TABLE deleted_record (
            kind TEXT NOT NULL, id TEXT NOT NULL, edited_at TEXT NOT NULL, device_id TEXT NOT NULL,
            PRIMARY KEY (kind, id)
        ) STRICT;

        -- Below: this device only. Not records, not in the export.
        CREATE TABLE device (id TEXT PRIMARY KEY, input_counter INTEGER NOT NULL) STRICT;
        CREATE TABLE peer (id TEXT PRIMARY KEY, takes TEXT NOT NULL) STRICT;
        CREATE TABLE unsent (
            number INTEGER PRIMARY KEY, kind TEXT NOT NULL, id TEXT NOT NULL,
            peer_id TEXT NOT NULL REFERENCES peer (id) ON DELETE CASCADE,
            UNIQUE (peer_id, kind, id)
        ) STRICT;
        CREATE TABLE pick_inputs (
            pick_id TEXT PRIMARY KEY, saved_at TEXT NOT NULL, inputs_json TEXT NOT NULL
        ) STRICT;
        CREATE TABLE pain_state (
            issue_id TEXT NOT NULL, from_day TEXT NOT NULL, state TEXT NOT NULL, rule TEXT NOT NULL,
            engine_version TEXT NOT NULL,
            PRIMARY KEY (issue_id, from_day)
        ) STRICT;
        CREATE TABLE pain_state_due (issue_id TEXT PRIMARY KEY, mark TEXT NOT NULL) STRICT;
        """
}
