PRAGMA foreign_keys=OFF;
BEGIN TRANSACTION;
CREATE TABLE grdb_migrations (identifier TEXT NOT NULL PRIMARY KEY);
INSERT INTO grdb_migrations VALUES('1');
INSERT INTO grdb_migrations VALUES('2');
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
INSERT INTO config VALUES('90a0861c-97f6-448c-894b-2aa260244153','2026-03-31T12:00:00.000Z','0c0c0c0c-0000-4000-8000-000000000001',2,'{"long_run_days":[6,7],"run_step":0.1}');
CREATE TABLE availability (
    id TEXT PRIMARY KEY, edited_at TEXT NOT NULL, device_id TEXT NOT NULL,
    date TEXT NOT NULL, minutes INTEGER NOT NULL, two_sessions_ok INTEGER NOT NULL
) STRICT;
INSERT INTO availability VALUES('abe28a2d-ddb1-856a-8b4c-cd340dfab3fa','2026-03-31T12:00:00.000Z','0c0c0c0c-0000-4000-8000-000000000001','2026-03-04',0,0);
CREATE TABLE plan_week (
    id TEXT PRIMARY KEY, edited_at TEXT NOT NULL, device_id TEXT NOT NULL,
    goal_id TEXT, week_start TEXT NOT NULL, revision INTEGER NOT NULL, phase TEXT NOT NULL,
    target_km REAL, long_km REAL, quality_count INTEGER, lift_min INTEGER,
    session_ids_json TEXT NOT NULL
) STRICT;
INSERT INTO plan_week VALUES('019a1f36-6c75-8561-8c30-3963d9514145','2026-03-31T12:00:00.000Z','0c0c0c0c-0000-4000-8000-000000000001','0c0c0c0c-0000-4000-8000-000000000002','2026-03-02',2,'build',30.5,11.0,1,2,'["0c0c0c0c-0000-4000-8000-000000000001","0c0c0c0c-0000-4000-8000-000000000002"]');
INSERT INTO plan_week VALUES('fb81cd77-8a8b-8371-b27d-bc4c61016556','2026-03-31T12:00:00.000Z','0c0c0c0c-0000-4000-8000-000000000001',NULL,'2026-03-09',0,'steady',NULL,NULL,NULL,NULL,'[]');
CREATE TABLE planned_session (
    id TEXT PRIMARY KEY, edited_at TEXT NOT NULL, device_id TEXT NOT NULL,
    week_start TEXT NOT NULL, date TEXT NOT NULL, day_order INTEGER NOT NULL,
    kind TEXT NOT NULL, light INTEGER NOT NULL, minutes INTEGER, spec_json TEXT,
    state TEXT NOT NULL, reason TEXT, moved_from TEXT, revision INTEGER NOT NULL
) STRICT;
INSERT INTO planned_session VALUES('6bbfb2f0-1c26-4110-bb87-63b5a02957c0','2026-03-31T12:00:00.000Z','0c0c0c0c-0000-4000-8000-000000000001','2026-03-02','2026-03-05',1,'run_quality',1,48,'{"hr_max":150,"steps":[{"km":1.5,"repeat":4}]}','dropped','Your knee needs a quiet day','2026-03-04',3);
INSERT INTO planned_session VALUES('ba2716eb-4afc-4fb8-a502-e6e885f158fe','2026-03-31T12:00:00.000Z','0c0c0c0c-0000-4000-8000-000000000001','2026-03-02','2026-03-03',0,'rest',0,NULL,NULL,'planned',NULL,NULL,0);
INSERT INTO planned_session VALUES('e72229d9-c43a-48ab-8333-1050cdb5ec13','2026-03-31T12:00:00.000Z','0c0c0c0c-0000-4000-8000-000000000001','2026-03-02','2026-03-04',0,'ride',0,40,NULL,'planned',NULL,NULL,0);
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
INSERT INTO issued_plan VALUES('17537e86-ef25-401e-a198-060010baf3db','2026-03-31T12:00:00.000Z','0c0c0c0c-0000-4000-8000-000000000001','0c0c0c0c-0000-4000-8000-000000000002','9f2c','2026-03-05','removed');
INSERT INTO issued_plan VALUES('e135ca0c-025f-4b6a-bf19-0687493fa9e7','2026-03-31T12:00:00.000Z','0c0c0c0c-0000-4000-8000-000000000001','0c0c0c0c-0000-4000-8000-000000000002','9f2d',NULL,'issued');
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
, nap_min REAL) STRICT;
INSERT INTO daily_metric VALUES('47780b4e-dc95-8b42-9ac9-5e0dd858d72c','2026-03-31T12:00:00.000Z','0c0c0c0c-0000-4000-8000-000000000001','2026-03-02','Europe/Lisbon',41.37,55.125,51.2,431.5,71,'{"z_hr":-0.31}','["sleep_stages"]',1,25.0);
INSERT INTO daily_metric VALUES('2dcd1c41-8b55-8173-86f2-1b45eaaa5dbe','2026-03-31T12:00:00.000Z','0c0c0c0c-0000-4000-8000-000000000001','2026-03-03','UTC',NULL,NULL,NULL,NULL,NULL,NULL,'["hrv","sleeping_hr"]',1,NULL);
CREATE TABLE workout (
    id TEXT PRIMARY KEY, edited_at TEXT NOT NULL, device_id TEXT NOT NULL,
    type TEXT NOT NULL, started_at TEXT NOT NULL, ended_at TEXT NOT NULL, day TEXT NOT NULL,
    tz TEXT NOT NULL, source_bundle TEXT NOT NULL, group_id TEXT, counts INTEGER NOT NULL,
    indoor INTEGER, km REAL, active_min REAL, avg_hr REAL, effort REAL, effort_source TEXT, session_load REAL, run_class TEXT,
    hard_run INTEGER, heavy_legs INTEGER, planned_session_id TEXT, lift_session_id TEXT
) STRICT;
INSERT INTO workout VALUES('4f5235be-342b-4513-baf2-cdf8891f68df','2026-03-31T12:00:00.000Z','0c0c0c0c-0000-4000-8000-000000000001','run','2026-03-02T06:00:00.000Z','2026-03-02T06:47:00.000Z','2026-03-02','Europe/Lisbon','com.example.runs','0c0c0c0c-0000-4000-8000-000000000001',1,0,8.043,45.5,144.6,4.0,'default',188.0,'easy',0,0,'0c0c0c0c-0000-4000-8000-000000000002','0c0c0c0c-0000-4000-8000-000000000001');
INSERT INTO workout VALUES('38da3fe8-c6fb-44db-88d5-7987f69e764a','2026-03-31T12:00:00.000Z','0c0c0c0c-0000-4000-8000-000000000001','lift','2026-03-03T06:00:00.000Z','2026-03-03T06:30:00.000Z','2026-03-03','UTC','com.example.lifts',NULL,1,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL);
CREATE TABLE day_feel (
    id TEXT PRIMARY KEY, edited_at TEXT NOT NULL, device_id TEXT NOT NULL,
    day TEXT NOT NULL, feel_json TEXT, ill_json TEXT, emergency_json TEXT NOT NULL
) STRICT;
INSERT INTO day_feel VALUES('316813b6-4181-8493-9d58-5d4dd8a0ca00','2026-03-31T12:00:00.000Z','0c0c0c0c-0000-4000-8000-000000000001','2026-03-02','{"at":"2026-03-02T07:00:00.000Z","device_id":"0c0c0c0c-0000-4000-8000-000000000001","value":"ill"}','[{"at":"2026-03-02T06:00:00.000Z","cleared":{"at":"2026-03-02T08:00:00.000Z","on":"2026-03-02","reason":"passed"},"device_id":"0c0c0c0c-0000-4000-8000-000000000001"},{"at":"2026-03-02T07:00:00.000Z","device_id":"0c0c0c0c-0000-4000-8000-000000000002"}]','{"chest_pain":[{"at":"2026-03-02T06:00:00.000Z","cleared":{"at":"2026-03-02T08:00:00.000Z","on":"2026-03-02","reason":"doctor"},"device_id":"0c0c0c0c-0000-4000-8000-000000000001"},{"at":"2026-03-02T07:00:00.000Z","device_id":"0c0c0c0c-0000-4000-8000-000000000002"}]}');
INSERT INTO day_feel VALUES('31eafe0f-0131-8b20-9db9-daf1dadaab46','2026-03-31T12:00:00.000Z','0c0c0c0c-0000-4000-8000-000000000001','2026-03-03',NULL,NULL,'{}');
CREATE TABLE pain_issue (
    id TEXT PRIMARY KEY, edited_at TEXT NOT NULL, device_id TEXT NOT NULL,
    area TEXT NOT NULL, side TEXT, tissue TEXT NOT NULL, opened_on TEXT NOT NULL,
    opened_as TEXT NOT NULL, had_since TEXT, trend TEXT, usual_during INTEGER,
    usual_morning INTEGER, opening_json TEXT, signs_json TEXT NOT NULL, hold_week_km REAL,
    hold_longest_km REAL, closing_json TEXT, note TEXT
) STRICT;
INSERT INTO pain_issue VALUES('fafcb70a-4576-45ca-b2f8-651da070e7dd','2026-03-31T12:00:00.000Z','0c0c0c0c-0000-4000-8000-000000000001','knee','left','tendon','2026-03-01','already_had','2026-01-15','steady',3,0,'{"below_kneecap":true,"one_spot":false}','{"swelling_little":[{"at":"2026-03-02T06:00:00.000Z","cleared":{"at":"2026-03-02T08:00:00.000Z","on":"2026-03-02","reason":"issue_closed"},"device_id":"0c0c0c0c-0000-4000-8000-000000000001"},{"at":"2026-03-02T07:00:00.000Z","device_id":"0c0c0c0c-0000-4000-8000-000000000002"}]}',21.4,9.0,'{"at":"2026-03-02T08:00:00.000Z","device_id":"0c0c0c0c-0000-4000-8000-000000000001","on":"2026-03-30","seen_pain":[{"at":"2026-03-02T07:00:00.000Z","device_id":"0c0c0c0c-0000-4000-8000-000000000001"}]}',unistr('Só depois de correr 🏃 "stairs"\u000aand hills'));
INSERT INTO pain_issue VALUES('899bb083-10cb-4790-86ba-7c2feab7b9c1','2026-03-31T12:00:00.000Z','0c0c0c0c-0000-4000-8000-000000000001','shin',NULL,'joint','2026-03-03','new',NULL,NULL,NULL,NULL,NULL,'{}',NULL,NULL,NULL,NULL);
CREATE TABLE pain_check (
    id TEXT PRIMARY KEY, edited_at TEXT NOT NULL, device_id TEXT NOT NULL,
    issue_id TEXT NOT NULL, day TEXT NOT NULL, moment TEXT NOT NULL, workout_uuid TEXT,
    during_json TEXT, this_morning_json TEXT, signs_json TEXT
) STRICT;
INSERT INTO pain_check VALUES('ce64f5bb-c7a6-4852-b49a-bd5cd7cb5f7c','2026-03-31T12:00:00.000Z','0c0c0c0c-0000-4000-8000-000000000001','0c0c0c0c-0000-4000-8000-000000000003','2026-03-02','after_session','0c0c0c0c-0000-4000-8000-000000000002','{"at":"2026-03-02T07:00:00.000Z","device_id":"0c0c0c0c-0000-4000-8000-000000000001","value":4}','{"at":"2026-03-02T07:01:00.000Z","device_id":"0c0c0c0c-0000-4000-8000-000000000002","value":0}','{"limp_running":[{"at":"2026-03-02T07:00:00.000Z","device_id":"0c0c0c0c-0000-4000-8000-000000000001"}],"pop":[{"at":"2026-03-02T06:00:00.000Z","cleared":{"at":"2026-03-02T08:00:00.000Z","on":"2026-03-02","reason":"mistake"},"device_id":"0c0c0c0c-0000-4000-8000-000000000001"},{"at":"2026-03-02T07:00:00.000Z","device_id":"0c0c0c0c-0000-4000-8000-000000000002"}]}');
INSERT INTO pain_check VALUES('95bc80a8-6960-8780-b9a2-62ee2ce70bf0','2026-03-31T12:00:00.000Z','0c0c0c0c-0000-4000-8000-000000000001','0c0c0c0c-0000-4000-8000-000000000003','2026-03-03','morning',NULL,NULL,NULL,NULL);
INSERT INTO pain_check VALUES('03545e79-4d1f-81f8-a81a-91b90adc0058','2026-03-31T12:00:00.000Z','0c0c0c0c-0000-4000-8000-000000000001','0c0c0c0c-0000-4000-8000-000000000003','2026-03-04','morning',NULL,NULL,NULL,'{}');
CREATE TABLE visit (
    id TEXT PRIMARY KEY, edited_at TEXT NOT NULL, device_id TEXT NOT NULL,
    issue_id TEXT NOT NULL, date TEXT NOT NULL, seen_by TEXT NOT NULL, result TEXT NOT NULL,
    no_run_until TEXT, riding_ok INTEGER, tissue TEXT, limits_json TEXT, limits_until TEXT,
    signs_json TEXT NOT NULL, pain_at_visit INTEGER, replaces_id TEXT
) STRICT;
INSERT INTO visit VALUES('4ec91026-4cfd-4f53-8965-f0184af416b0','2026-03-31T12:00:00.000Z','0c0c0c0c-0000-4000-8000-000000000001','0c0c0c0c-0000-4000-8000-000000000003','2026-03-04','physio','ok_with_limits','2026-03-06',1,'joint','{"avoid":["Jumps"],"longest_km":5.5,"no_hills":false,"no_speed":true,"pain_max":2,"runs_per_week":3}','2026-04-01','["swelling_little"]',2,'0c0c0c0c-0000-4000-8000-000000000002');
INSERT INTO visit VALUES('bf832df6-d329-460f-ad54-4bec60a074d7','2026-03-31T12:00:00.000Z','0c0c0c0c-0000-4000-8000-000000000001','0c0c0c0c-0000-4000-8000-000000000003','2026-03-04','doctor','ok',NULL,NULL,NULL,'{}',NULL,'[]',NULL,NULL);
INSERT INTO visit VALUES('6809120d-f64a-4428-b55c-bd21b5b58d03','2026-03-31T12:00:00.000Z','0c0c0c0c-0000-4000-8000-000000000001','0c0c0c0c-0000-4000-8000-000000000003','2026-03-04','other','withdrawn',NULL,NULL,NULL,NULL,NULL,'[]',NULL,'0c0c0c0c-0000-4000-8000-000000000002');
CREATE TABLE answer (
    id TEXT PRIMARY KEY, edited_at TEXT NOT NULL, device_id TEXT NOT NULL,
    day TEXT NOT NULL, question TEXT NOT NULL, workout_uuid TEXT, value_json TEXT NOT NULL
) STRICT;
INSERT INTO answer VALUES('c8c1d17a-2aed-4b1d-9d0f-32f9926f065d','2026-03-31T12:00:00.000Z','0c0c0c0c-0000-4000-8000-000000000001','2026-03-03','trained_legs','0c0c0c0c-0000-4000-8000-000000000002','true');
INSERT INTO answer VALUES('76c251fd-3e5c-473d-ba74-c89a7dbca4ac','2026-03-31T12:00:00.000Z','0c0c0c0c-0000-4000-8000-000000000001','2026-03-03','longest_run_km',NULL,'12.5');
CREATE TABLE user_override (
    id TEXT PRIMARY KEY, edited_at TEXT NOT NULL, device_id TEXT NOT NULL,
    day TEXT NOT NULL, pick_id TEXT, kind TEXT NOT NULL, from_json TEXT NOT NULL, to_json TEXT,
    reason TEXT
) STRICT;
INSERT INTO user_override VALUES('2bf993ff-1a7f-497f-9a7c-afbffa32b63a','2026-03-31T12:00:00.000Z','0c0c0c0c-0000-4000-8000-000000000001','2026-03-03','0c0c0c0c-0000-4000-8000-000000000002','easier','{"km":8}','{"km":5}','tired');
INSERT INTO user_override VALUES('441f5153-7bd0-4454-be95-ceb2c8c7ba68','2026-03-31T12:00:00.000Z','0c0c0c0c-0000-4000-8000-000000000001','2026-03-04',NULL,'not_today','null',NULL,NULL);
CREATE TABLE pick (
    id TEXT PRIMARY KEY, edited_at TEXT NOT NULL, device_id TEXT NOT NULL,
    day TEXT NOT NULL, kind TEXT NOT NULL, planned_session_id TEXT, output_json TEXT NOT NULL,
    inputs_hash TEXT NOT NULL, engine_version TEXT NOT NULL, config_version INTEGER NOT NULL,
    made_on TEXT NOT NULL, has_last_night INTEGER NOT NULL, input_counter INTEGER NOT NULL
) STRICT;
INSERT INTO pick VALUES('b6608bbe-c530-4e28-b426-4535c3ca80d5','2026-03-31T12:00:00.000Z','0c0c0c0c-0000-4000-8000-000000000001','2026-03-02','run_easy','0c0c0c0c-0000-4000-8000-000000000002','{"km":8,"list":[null,true,""],"reason":"Easy day.","tiny":1e-7}','9f9f9f9f9f9f9f9f9f9f9f9f9f9f9f9f9f9f9f9f9f9f9f9f9f9f9f9f9f9f9f9f','1',2,'watch',1,1772434800000);
INSERT INTO pick VALUES('3d0e417e-97df-40bd-bf2e-548802d35781','2026-03-31T12:00:00.000Z','0c0c0c0c-0000-4000-8000-000000000001','2026-03-03','rest',NULL,'{}','9f9f9f9f9f9f9f9f9f9f9f9f9f9f9f9f9f9f9f9f9f9f9f9f9f9f9f9f9f9f9f9f','1',1,'phone',0,1);
CREATE TABLE pick_start (
    id TEXT PRIMARY KEY, edited_at TEXT NOT NULL, device_id TEXT NOT NULL,
    pick_id TEXT NOT NULL, day TEXT NOT NULL
) STRICT;
INSERT INTO pick_start VALUES('fbe46dd4-8d38-8430-9158-aa64511af6c5','2026-03-31T12:00:00.000Z','0c0c0c0c-0000-4000-8000-000000000001','0c0c0c0c-0000-4000-8000-000000000002','2026-03-02');
CREATE TABLE deleted_record (
    kind TEXT NOT NULL, id TEXT NOT NULL, edited_at TEXT NOT NULL, device_id TEXT NOT NULL,
    PRIMARY KEY (kind, id)
) STRICT;
INSERT INTO deleted_record VALUES('availability','646649b0-a73f-8802-ac07-e424301c2668','2026-03-31T13:00:00.001Z','fd3700d2-b837-42e1-8e85-67a0fa097146');
CREATE TABLE device (id TEXT PRIMARY KEY, input_counter INTEGER NOT NULL) STRICT;
INSERT INTO device VALUES('fd3700d2-b837-42e1-8e85-67a0fa097146',1798079130269);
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
INSERT INTO pain_state VALUES('fafcb70a-4576-45ca-b2f8-651da070e7dd','2026-03-01','managed','known','1');
CREATE TABLE pain_state_due (issue_id TEXT PRIMARY KEY, mark TEXT NOT NULL) STRICT;
INSERT INTO pain_state_due VALUES('899bb083-10cb-4790-86ba-7c2feab7b9c1','4d907ab4-e128-41e0-8581-3d05d1ac7e2d');
INSERT INTO pain_state_due VALUES('0c0c0c0c-0000-4000-8000-000000000003','cba5d232-bf23-47bb-a576-8beb4c742258');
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
CREATE INDEX pick_input_counter ON pick (input_counter);
CREATE INDEX pick_start_day ON pick_start (day);
COMMIT;
