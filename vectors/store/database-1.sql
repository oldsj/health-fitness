PRAGMA foreign_keys=OFF;
BEGIN TRANSACTION;
CREATE TABLE grdb_migrations (identifier TEXT NOT NULL PRIMARY KEY);
INSERT INTO grdb_migrations VALUES('1');
CREATE TABLE profile (
    id TEXT PRIMARY KEY, edited_at TEXT NOT NULL, device_id TEXT NOT NULL,
    distance_unit TEXT NOT NULL, weight_unit TEXT NOT NULL, hr_ceiling INTEGER,
    lifts_train_legs INTEGER, week_pattern_json TEXT NOT NULL
) STRICT;
INSERT INTO profile VALUES('7bc05b46-afb6-8e73-a9db-454b1292a0fe','2026-03-31T12:00:00.000Z','0c0c0c0c-0000-4000-8000-000000000001','mi','lb',152,0,'[{"minutes":50,"two_sessions_ok":true,"weekday":2}]');
CREATE TABLE config (
    id TEXT PRIMARY KEY, edited_at TEXT NOT NULL, device_id TEXT NOT NULL,
    version INTEGER NOT NULL, values_json TEXT NOT NULL
) STRICT;
INSERT INTO config VALUES('6eda1595-cf34-493e-adcc-17cfd4377b95','2026-03-31T12:00:00.000Z','0c0c0c0c-0000-4000-8000-000000000001',2,'{"long_run_days":[6,7],"run_step":0.1}');
CREATE TABLE availability (
    id TEXT PRIMARY KEY, edited_at TEXT NOT NULL, device_id TEXT NOT NULL,
    date TEXT NOT NULL, minutes INTEGER NOT NULL, two_sessions_ok INTEGER NOT NULL
) STRICT;
INSERT INTO availability VALUES('abe28a2d-ddb1-856a-8b4c-cd340dfab3fa','2026-03-31T12:00:00.000Z','0c0c0c0c-0000-4000-8000-000000000001','2026-03-04',0,0);
CREATE TABLE plan_week (
    id TEXT PRIMARY KEY, edited_at TEXT NOT NULL, device_id TEXT NOT NULL,
    goal_id TEXT, week_start TEXT NOT NULL, revision INTEGER NOT NULL, phase TEXT NOT NULL,
    target_km REAL, long_km REAL, quality_count INTEGER, lift_min INTEGER
) STRICT;
INSERT INTO plan_week VALUES('019a1f36-6c75-8561-8c30-3963d9514145','2026-03-31T12:00:00.000Z','0c0c0c0c-0000-4000-8000-000000000001','0c0c0c0c-0000-4000-8000-000000000002','2026-03-02',2,'build',30.5,11.0,1,2);
INSERT INTO plan_week VALUES('fb81cd77-8a8b-8371-b27d-bc4c61016556','2026-03-31T12:00:00.000Z','0c0c0c0c-0000-4000-8000-000000000001',NULL,'2026-03-09',0,'steady',NULL,NULL,NULL,NULL);
CREATE TABLE planned_session (
    id TEXT PRIMARY KEY, edited_at TEXT NOT NULL, device_id TEXT NOT NULL,
    week_start TEXT NOT NULL, date TEXT NOT NULL, day_order INTEGER NOT NULL,
    kind TEXT NOT NULL, light INTEGER NOT NULL, minutes INTEGER, spec_json TEXT,
    state TEXT NOT NULL, reason TEXT, moved_from TEXT, revision INTEGER NOT NULL
) STRICT;
INSERT INTO planned_session VALUES('a7154a4b-907a-4a54-9b3d-9f5f98570401','2026-03-31T12:00:00.000Z','0c0c0c0c-0000-4000-8000-000000000001','2026-03-02','2026-03-05',1,'run_quality',1,48,'{"hr_max":150,"steps":[{"km":1.5,"repeat":4}]}','dropped','Your knee needs a quiet day','2026-03-04',3);
INSERT INTO planned_session VALUES('b2013702-839c-4ad1-9ff7-95d5083e3fcf','2026-03-31T12:00:00.000Z','0c0c0c0c-0000-4000-8000-000000000001','2026-03-02','2026-03-03',0,'rest',0,NULL,NULL,'planned',NULL,NULL,0);
CREATE TABLE first_plan (
    id TEXT PRIMARY KEY, edited_at TEXT NOT NULL, device_id TEXT NOT NULL,
    week_start TEXT NOT NULL, sessions_json TEXT NOT NULL
) STRICT;
INSERT INTO first_plan VALUES('0bd5d778-8ebb-80a1-a52f-d15688b98895','2026-03-31T12:00:00.000Z','0c0c0c0c-0000-4000-8000-000000000001','2026-03-02','[{"date":"2026-03-05","day_order":1,"id":"0c0c0c0c-0000-4000-8000-000000000002","kind":"run_quality","minutes":48}]');
CREATE TABLE hand_move (
    id TEXT PRIMARY KEY, edited_at TEXT NOT NULL, device_id TEXT NOT NULL,
    planned_session_id TEXT NOT NULL, week_start TEXT NOT NULL, kind TEXT NOT NULL,
    from_date TEXT NOT NULL, to_date TEXT NOT NULL
) STRICT;
INSERT INTO hand_move VALUES('f9d328fb-a75e-81ff-846b-feff49887cbf','2026-03-31T12:00:00.000Z','0c0c0c0c-0000-4000-8000-000000000001','0c0c0c0c-0000-4000-8000-000000000002','2026-03-02','run_quality','2026-03-04','2026-03-05');
CREATE TABLE issued_plan (
    id TEXT PRIMARY KEY, edited_at TEXT NOT NULL, device_id TEXT NOT NULL,
    planned_session_id TEXT NOT NULL, spec_hash TEXT NOT NULL, scheduled_for TEXT,
    state TEXT NOT NULL
) STRICT;
INSERT INTO issued_plan VALUES('8b2ed342-dc0b-449d-8e79-452bd7ac8b45','2026-03-31T12:00:00.000Z','0c0c0c0c-0000-4000-8000-000000000001','0c0c0c0c-0000-4000-8000-000000000002','9f2c','2026-03-05','removed');
INSERT INTO issued_plan VALUES('34a6fa51-5d58-402a-b53b-e0e138abc439','2026-03-31T12:00:00.000Z','0c0c0c0c-0000-4000-8000-000000000001','0c0c0c0c-0000-4000-8000-000000000002','9f2d',NULL,'issued');
CREATE TABLE notice (
    id TEXT PRIMARY KEY, edited_at TEXT NOT NULL, device_id TEXT NOT NULL,
    key TEXT NOT NULL, subject_id TEXT, day TEXT NOT NULL
) STRICT;
INSERT INTO notice VALUES('5480c227-0af5-878a-8ec0-e70001210482','2026-03-31T12:00:00.000Z','0c0c0c0c-0000-4000-8000-000000000001','still_there_6w','0c0c0c0c-0000-4000-8000-000000000003','2026-03-02');
INSERT INTO notice VALUES('b760c358-8b4c-894d-83da-509b6b2fc7b7','2026-03-31T12:00:00.000Z','0c0c0c0c-0000-4000-8000-000000000001','welcome',NULL,'2026-03-01');
CREATE TABLE daily_metric (
    id TEXT PRIMARY KEY, edited_at TEXT NOT NULL, device_id TEXT NOT NULL,
    day TEXT NOT NULL, tz TEXT NOT NULL, hrv_rmssd REAL, hrv_sdnn REAL, sleeping_hr REAL,
    asleep_min REAL, score INTEGER, score_parts_json TEXT, missing_json TEXT NOT NULL,
    method_version INTEGER NOT NULL
) STRICT;
INSERT INTO daily_metric VALUES('47780b4e-dc95-8b42-9ac9-5e0dd858d72c','2026-03-31T12:00:00.000Z','0c0c0c0c-0000-4000-8000-000000000001','2026-03-02','Europe/Lisbon',41.37,55.125,51.2,431.5,71,'{"z_hr":-0.31}','["sleep_stages"]',1);
INSERT INTO daily_metric VALUES('2dcd1c41-8b55-8173-86f2-1b45eaaa5dbe','2026-03-31T12:00:00.000Z','0c0c0c0c-0000-4000-8000-000000000001','2026-03-03','UTC',NULL,NULL,NULL,NULL,NULL,NULL,'["hrv","sleeping_hr"]',1);
CREATE TABLE workout (
    id TEXT PRIMARY KEY, edited_at TEXT NOT NULL, device_id TEXT NOT NULL,
    type TEXT NOT NULL, started_at TEXT NOT NULL, ended_at TEXT NOT NULL, day TEXT NOT NULL,
    tz TEXT NOT NULL, source_bundle TEXT NOT NULL, group_id TEXT, counts INTEGER NOT NULL,
    km REAL, avg_hr REAL, effort REAL, effort_source TEXT, session_load REAL, run_class TEXT,
    hard_run INTEGER, heavy_legs INTEGER, planned_session_id TEXT, lift_session_id TEXT
) STRICT;
INSERT INTO workout VALUES('8f45f619-f2aa-447e-a805-85fe08aeb27b','2026-03-31T12:00:00.000Z','0c0c0c0c-0000-4000-8000-000000000001','run','2026-03-02T06:00:00.000Z','2026-03-02T06:47:00.000Z','2026-03-02','Europe/Lisbon','com.example.runs','0c0c0c0c-0000-4000-8000-000000000001',1,8.043,144.6,4.0,'default',188.0,'easy',0,0,'0c0c0c0c-0000-4000-8000-000000000002','0c0c0c0c-0000-4000-8000-000000000001');
INSERT INTO workout VALUES('d33b0070-aec2-436a-8388-1222ae567f89','2026-03-31T12:00:00.000Z','0c0c0c0c-0000-4000-8000-000000000001','lift','2026-03-03T06:00:00.000Z','2026-03-03T06:30:00.000Z','2026-03-03','UTC','com.example.lifts',NULL,1,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL);
CREATE TABLE day_feel (
    id TEXT PRIMARY KEY, edited_at TEXT NOT NULL, device_id TEXT NOT NULL,
    day TEXT NOT NULL, feel_json TEXT, ill_json TEXT, emergency_json TEXT NOT NULL
) STRICT;
INSERT INTO day_feel VALUES('316813b6-4181-8493-9d58-5d4dd8a0ca00','2026-03-31T12:00:00.000Z','0c0c0c0c-0000-4000-8000-000000000001','2026-03-02','{"at":"2026-03-02T07:00:00.000Z","device_id":"0c0c0c0c-0000-4000-8000-000000000001","value":"ill"}','{"reported_at":"2026-03-02T07:00:00.000Z"}','{"chest_pain":{"cleared":{"at":"2026-03-02T08:00:00.000Z","on":"2026-03-02","reason":"mistake","through":"2026-03-02T07:00:00.000Z"},"reported_at":"2026-03-02T07:00:00.000Z"}}');
INSERT INTO day_feel VALUES('31eafe0f-0131-8b20-9db9-daf1dadaab46','2026-03-31T12:00:00.000Z','0c0c0c0c-0000-4000-8000-000000000001','2026-03-03',NULL,NULL,'{}');
CREATE TABLE pain_issue (
    id TEXT PRIMARY KEY, edited_at TEXT NOT NULL, device_id TEXT NOT NULL,
    area TEXT NOT NULL, side TEXT, tissue TEXT NOT NULL, opened_on TEXT NOT NULL,
    opened_as TEXT NOT NULL, had_since TEXT, trend TEXT, usual_during INTEGER,
    usual_morning INTEGER, opening_json TEXT, signs_json TEXT NOT NULL, hold_week_km REAL,
    hold_longest_km REAL, closed_on TEXT, closed_as TEXT, note TEXT
) STRICT;
INSERT INTO pain_issue VALUES('d933e892-8921-449d-a894-b6c0c4655eda','2026-03-31T12:00:00.000Z','0c0c0c0c-0000-4000-8000-000000000001','knee','left','tendon','2026-03-01','already_had','2026-01-15','steady',3,0,'{"below_kneecap":true,"one_spot":false}','{"swelling_little":{"cleared":{"at":"2026-03-02T08:00:00.000Z","on":"2026-03-02","reason":"mistake","through":"2026-03-02T07:00:00.000Z"},"reported_at":"2026-03-02T07:00:00.000Z"}}',21.4,9.0,'2026-03-30','resolved',unistr('Só depois de correr 🏃 "stairs"\u000aand hills'));
INSERT INTO pain_issue VALUES('899b1b01-c828-4dbb-b4ac-e74370215dfb','2026-03-31T12:00:00.000Z','0c0c0c0c-0000-4000-8000-000000000001','shin',NULL,'joint','2026-03-03','new',NULL,NULL,NULL,NULL,NULL,'{}',NULL,NULL,NULL,NULL,NULL);
CREATE TABLE pain_check (
    id TEXT PRIMARY KEY, edited_at TEXT NOT NULL, device_id TEXT NOT NULL,
    issue_id TEXT NOT NULL, day TEXT NOT NULL, moment TEXT NOT NULL, workout_uuid TEXT,
    during_json TEXT, this_morning_json TEXT, signs_json TEXT NOT NULL
) STRICT;
INSERT INTO pain_check VALUES('7f2f4567-7ab8-8fdf-8830-fe9b24a752c9','2026-03-31T12:00:00.000Z','0c0c0c0c-0000-4000-8000-000000000001','0c0c0c0c-0000-4000-8000-000000000003','2026-03-02','after_session','0c0c0c0c-0000-4000-8000-000000000002','{"at":"2026-03-02T07:00:00.000Z","device_id":"0c0c0c0c-0000-4000-8000-000000000001","value":4}','{"at":"2026-03-02T07:01:00.000Z","device_id":"0c0c0c0c-0000-4000-8000-000000000002","value":0}','{"limp_running":{"reported_at":"2026-03-02T07:00:00.000Z"},"pop":{"cleared":{"at":"2026-03-02T08:00:00.000Z","on":"2026-03-02","reason":"mistake","through":"2026-03-02T07:00:00.000Z"},"reported_at":"2026-03-02T07:00:00.000Z"}}');
INSERT INTO pain_check VALUES('95bc80a8-6960-8780-b9a2-62ee2ce70bf0','2026-03-31T12:00:00.000Z','0c0c0c0c-0000-4000-8000-000000000001','0c0c0c0c-0000-4000-8000-000000000003','2026-03-03','morning',NULL,NULL,NULL,'{}');
CREATE TABLE visit (
    id TEXT PRIMARY KEY, edited_at TEXT NOT NULL, device_id TEXT NOT NULL,
    issue_id TEXT NOT NULL, date TEXT NOT NULL, seen_by TEXT NOT NULL, result TEXT NOT NULL,
    no_run_until TEXT, tissue TEXT, limits_json TEXT, limits_until TEXT,
    signs_json TEXT NOT NULL, pain_at_visit INTEGER, replaces_id TEXT
) STRICT;
INSERT INTO visit VALUES('d2d544e0-cd9b-40c3-98d6-080673698836','2026-03-31T12:00:00.000Z','0c0c0c0c-0000-4000-8000-000000000001','0c0c0c0c-0000-4000-8000-000000000003','2026-03-04','physio','ok_with_limits','2026-03-06','joint','{"avoid":["Jumps"],"longest_km":5.5,"no_hills":false,"no_speed":true,"pain_max":2,"runs_per_week":3}','2026-04-01','["swelling_little"]',2,'0c0c0c0c-0000-4000-8000-000000000002');
INSERT INTO visit VALUES('476e47ed-3506-4c2a-92dc-f58812b2b959','2026-03-31T12:00:00.000Z','0c0c0c0c-0000-4000-8000-000000000001','0c0c0c0c-0000-4000-8000-000000000003','2026-03-04','doctor','ok',NULL,NULL,'{}',NULL,'[]',NULL,NULL);
CREATE TABLE answer (
    id TEXT PRIMARY KEY, edited_at TEXT NOT NULL, device_id TEXT NOT NULL,
    day TEXT NOT NULL, question TEXT NOT NULL, workout_uuid TEXT, value_json TEXT NOT NULL
) STRICT;
INSERT INTO answer VALUES('b9b0f917-b971-4fe9-b430-a383989d24bd','2026-03-31T12:00:00.000Z','0c0c0c0c-0000-4000-8000-000000000001','2026-03-03','trained_legs','0c0c0c0c-0000-4000-8000-000000000002','true');
INSERT INTO answer VALUES('fbe8791b-78c4-4cd8-8e95-ed3b927103b9','2026-03-31T12:00:00.000Z','0c0c0c0c-0000-4000-8000-000000000001','2026-03-03','longest_run_km',NULL,'12.5');
CREATE TABLE user_override (
    id TEXT PRIMARY KEY, edited_at TEXT NOT NULL, device_id TEXT NOT NULL,
    day TEXT NOT NULL, pick_id TEXT, kind TEXT NOT NULL, from_json TEXT NOT NULL, to_json TEXT,
    reason TEXT
) STRICT;
INSERT INTO user_override VALUES('f43cd7fb-6581-487a-98ba-0fa342432a14','2026-03-31T12:00:00.000Z','0c0c0c0c-0000-4000-8000-000000000001','2026-03-03','0c0c0c0c-0000-4000-8000-000000000002','easier','{"km":8}','{"km":5}','tired');
INSERT INTO user_override VALUES('49a80de4-bc1e-4db1-b0c9-edbd1d74cb0c','2026-03-31T12:00:00.000Z','0c0c0c0c-0000-4000-8000-000000000001','2026-03-04',NULL,'not_today','null',NULL,NULL);
CREATE TABLE pick (
    id TEXT PRIMARY KEY, edited_at TEXT NOT NULL, device_id TEXT NOT NULL,
    day TEXT NOT NULL, kind TEXT NOT NULL, planned_session_id TEXT, output_json TEXT NOT NULL,
    inputs_json TEXT NOT NULL, inputs_hash TEXT NOT NULL, engine_version TEXT NOT NULL,
    config_version INTEGER NOT NULL, made_on TEXT NOT NULL, has_last_night INTEGER NOT NULL,
    last_input_at TEXT
) STRICT;
INSERT INTO pick VALUES('05784230-fb9f-4ac6-ba68-cb486d8fe848','2026-03-31T12:00:00.000Z','0c0c0c0c-0000-4000-8000-000000000001','2026-03-02','run_easy','0c0c0c0c-0000-4000-8000-000000000002','{"km":8,"list":[null,true,""],"reason":"Easy day.","tiny":1e-7}','{}','ab12','1',2,'watch',1,'2026-03-02T07:00:00.000Z');
INSERT INTO pick VALUES('54940def-31cf-4855-ad48-e1cb2402c20b','2026-03-31T12:00:00.000Z','0c0c0c0c-0000-4000-8000-000000000001','2026-03-03','rest',NULL,'{}','{}','','1',1,'phone',0,NULL);
CREATE TABLE pick_start (
    id TEXT PRIMARY KEY, edited_at TEXT NOT NULL, device_id TEXT NOT NULL,
    pick_id TEXT NOT NULL, day TEXT NOT NULL
) STRICT;
INSERT INTO pick_start VALUES('fbe46dd4-8d38-8430-9158-aa64511af6c5','2026-03-31T12:00:00.000Z','0c0c0c0c-0000-4000-8000-000000000001','0c0c0c0c-0000-4000-8000-000000000002','2026-03-02');
CREATE TABLE deleted_record (
    kind TEXT NOT NULL, id TEXT NOT NULL, edited_at TEXT NOT NULL, device_id TEXT NOT NULL,
    PRIMARY KEY (kind, id)
) STRICT;
INSERT INTO deleted_record VALUES('availability','646649b0-a73f-8802-ac07-e424301c2668','2026-03-31T13:00:00.001Z','32347329-ed7c-41f4-987b-8d9540bd3ae6');
CREATE TABLE device (id TEXT PRIMARY KEY) STRICT;
INSERT INTO device VALUES('32347329-ed7c-41f4-987b-8d9540bd3ae6');
CREATE TABLE pain_state (
    issue_id TEXT NOT NULL, from_day TEXT NOT NULL, state TEXT NOT NULL, rule TEXT NOT NULL,
    engine_version TEXT NOT NULL,
    PRIMARY KEY (issue_id, from_day)
) STRICT;
INSERT INTO pain_state VALUES('0c0c0c0c-0000-4000-8000-000000000003','2026-03-01','managed','known','1');
CREATE TABLE pain_state_due (issue_id TEXT PRIMARY KEY) STRICT;
INSERT INTO pain_state_due VALUES('d933e892-8921-449d-a894-b6c0c4655eda');
INSERT INTO pain_state_due VALUES('899b1b01-c828-4dbb-b4ac-e74370215dfb');
CREATE INDEX planned_session_week ON planned_session (week_start);
CREATE INDEX planned_session_date ON planned_session (date);
CREATE INDEX daily_metric_day ON daily_metric (day);
CREATE INDEX workout_day ON workout (day);
CREATE INDEX day_feel_day ON day_feel (day);
CREATE INDEX pain_check_issue ON pain_check (issue_id, day);
CREATE INDEX visit_issue ON visit (issue_id, date);
CREATE INDEX answer_question ON answer (question, day);
CREATE INDEX user_override_day ON user_override (day);
CREATE INDEX pick_day ON pick (day);
CREATE INDEX pick_start_day ON pick_start (day);
COMMIT;
