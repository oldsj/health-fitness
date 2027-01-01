PRAGMA foreign_keys=OFF;
BEGIN TRANSACTION;
CREATE TABLE grdb_migrations (identifier TEXT NOT NULL PRIMARY KEY);
INSERT INTO grdb_migrations VALUES('1');
INSERT INTO grdb_migrations VALUES('2');
INSERT INTO grdb_migrations VALUES('3');
INSERT INTO grdb_migrations VALUES('4');
INSERT INTO grdb_migrations VALUES('5');
INSERT INTO grdb_migrations VALUES('6');
INSERT INTO grdb_migrations VALUES('7');
INSERT INTO grdb_migrations VALUES('8');
INSERT INTO grdb_migrations VALUES('9');
INSERT INTO grdb_migrations VALUES('10');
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
INSERT INTO config VALUES('b223e10f-b53b-4f5a-8547-c75f95e88762','2026-03-31T12:00:00.000Z','0c0c0c0c-0000-4000-8000-000000000001',2,'{"long_run_days":[6,7],"run_step":0.1}');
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
INSERT INTO planned_session VALUES('d6dc1b56-44ad-43c6-82a8-89ad940f3b71','2026-03-31T12:00:00.000Z','0c0c0c0c-0000-4000-8000-000000000001','2026-03-02','2026-03-05',1,'run_quality',1,48,'{"hr_max":150,"steps":[{"km":1.5,"repeat":4}]}','dropped','Your knee needs a quiet day','2026-03-04',3);
INSERT INTO planned_session VALUES('9e1418bf-98f0-4387-a297-a2d5b4b2b5f1','2026-03-31T12:00:00.000Z','0c0c0c0c-0000-4000-8000-000000000001','2026-03-02','2026-03-03',0,'rest',0,NULL,NULL,'planned',NULL,NULL,0);
INSERT INTO planned_session VALUES('f7853a08-dc2e-4e50-bca4-8fe66ef1af8c','2026-03-31T12:00:00.000Z','0c0c0c0c-0000-4000-8000-000000000001','2026-03-02','2026-03-04',0,'ride',0,40,NULL,'planned',NULL,NULL,0);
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
INSERT INTO issued_plan VALUES('2d3b471e-8e58-4714-813e-81f0cfc02f90','2026-03-31T12:00:00.000Z','0c0c0c0c-0000-4000-8000-000000000001','0c0c0c0c-0000-4000-8000-000000000002','9f2c','2026-03-05','removed');
INSERT INTO issued_plan VALUES('d0c7ad17-49b9-45e0-bdc9-f5dc75663676','2026-03-31T12:00:00.000Z','0c0c0c0c-0000-4000-8000-000000000001','0c0c0c0c-0000-4000-8000-000000000002','9f2d',NULL,'issued');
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
INSERT INTO workout VALUES('af2c64ce-d40e-4479-9bac-552309c6f402','2026-03-31T12:00:00.000Z','0c0c0c0c-0000-4000-8000-000000000001','run','2026-03-02T06:00:00.000Z','2026-03-02T06:47:00.000Z','2026-03-02','Europe/Lisbon','com.example.runs','0c0c0c0c-0000-4000-8000-000000000001',1,0,8.043,45.5,144.6,4.0,'default',188.0,'easy',0,0,'0c0c0c0c-0000-4000-8000-000000000002','0c0c0c0c-0000-4000-8000-000000000001');
INSERT INTO workout VALUES('aa363165-c874-413b-8216-582a07520a72','2026-03-31T12:00:00.000Z','0c0c0c0c-0000-4000-8000-000000000001','lift','2026-03-03T06:00:00.000Z','2026-03-03T06:30:00.000Z','2026-03-03','UTC','com.example.lifts',NULL,1,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL);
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
INSERT INTO pain_issue VALUES('0f40a1ea-0275-4ee5-9f2a-aade37c84fa0','2026-03-31T12:00:00.000Z','0c0c0c0c-0000-4000-8000-000000000001','knee','left','tendon','2026-03-01','already_had','2026-01-15','steady',3,0,'{"below_kneecap":true,"one_spot":false}','{"swelling_little":[{"at":"2026-03-02T06:00:00.000Z","cleared":{"at":"2026-03-02T08:00:00.000Z","on":"2026-03-02","reason":"issue_closed"},"device_id":"0c0c0c0c-0000-4000-8000-000000000001"},{"at":"2026-03-02T07:00:00.000Z","device_id":"0c0c0c0c-0000-4000-8000-000000000002"}]}',21.4,9.0,'{"at":"2026-03-02T08:00:00.000Z","device_id":"0c0c0c0c-0000-4000-8000-000000000001","on":"2026-03-30","seen_pain":[{"at":"2026-03-02T07:00:00.000Z","device_id":"0c0c0c0c-0000-4000-8000-000000000001"}]}',unistr('Só depois de correr 🏃 "stairs"\u000aand hills'));
INSERT INTO pain_issue VALUES('120c3a71-1206-474b-b1b4-4e01008b0725','2026-03-31T12:00:00.000Z','0c0c0c0c-0000-4000-8000-000000000001','shin',NULL,'joint','2026-03-03','new',NULL,NULL,NULL,NULL,NULL,'{}',NULL,NULL,NULL,NULL);
CREATE TABLE pain_check (
    id TEXT PRIMARY KEY, edited_at TEXT NOT NULL, device_id TEXT NOT NULL,
    issue_id TEXT NOT NULL, day TEXT NOT NULL, moment TEXT NOT NULL, workout_uuid TEXT,
    during_json TEXT, this_morning_json TEXT, signs_json TEXT
) STRICT;
INSERT INTO pain_check VALUES('9205c509-0aa0-43f3-a98e-2b37efac2618','2026-03-31T12:00:00.000Z','0c0c0c0c-0000-4000-8000-000000000001','0c0c0c0c-0000-4000-8000-000000000003','2026-03-02','after_session','0c0c0c0c-0000-4000-8000-000000000002','{"at":"2026-03-02T07:00:00.000Z","device_id":"0c0c0c0c-0000-4000-8000-000000000001","value":4}','{"at":"2026-03-02T07:01:00.000Z","device_id":"0c0c0c0c-0000-4000-8000-000000000002","value":0}','{"limp_running":[{"at":"2026-03-02T07:00:00.000Z","device_id":"0c0c0c0c-0000-4000-8000-000000000001"}],"pop":[{"at":"2026-03-02T06:00:00.000Z","cleared":{"at":"2026-03-02T08:00:00.000Z","on":"2026-03-02","reason":"mistake"},"device_id":"0c0c0c0c-0000-4000-8000-000000000001"},{"at":"2026-03-02T07:00:00.000Z","device_id":"0c0c0c0c-0000-4000-8000-000000000002"}]}');
INSERT INTO pain_check VALUES('95bc80a8-6960-8780-b9a2-62ee2ce70bf0','2026-03-31T12:00:00.000Z','0c0c0c0c-0000-4000-8000-000000000001','0c0c0c0c-0000-4000-8000-000000000003','2026-03-03','morning',NULL,NULL,NULL,NULL);
INSERT INTO pain_check VALUES('03545e79-4d1f-81f8-a81a-91b90adc0058','2026-03-31T12:00:00.000Z','0c0c0c0c-0000-4000-8000-000000000001','0c0c0c0c-0000-4000-8000-000000000003','2026-03-04','morning',NULL,NULL,NULL,'{}');
CREATE TABLE visit (
    id TEXT PRIMARY KEY, edited_at TEXT NOT NULL, device_id TEXT NOT NULL,
    issue_id TEXT NOT NULL, date TEXT NOT NULL, seen_by TEXT NOT NULL, result TEXT NOT NULL,
    no_run_until TEXT, riding_ok INTEGER, tissue TEXT, limits_json TEXT, limits_until TEXT,
    signs_json TEXT NOT NULL, pain_at_visit INTEGER, replaces_id TEXT
) STRICT;
INSERT INTO visit VALUES('516610e7-81da-4949-8427-7796da22051f','2026-03-31T12:00:00.000Z','0c0c0c0c-0000-4000-8000-000000000001','0c0c0c0c-0000-4000-8000-000000000003','2026-03-04','physio','ok_with_limits','2026-03-06',1,'joint','{"avoid":["Jumps"],"longest_km":5.5,"no_hills":false,"no_speed":true,"pain_max":2,"runs_per_week":3}','2026-04-01','["swelling_little"]',2,'0c0c0c0c-0000-4000-8000-000000000002');
INSERT INTO visit VALUES('fa602aa1-8a47-43bd-aa8b-79bebf56fa5f','2026-03-31T12:00:00.000Z','0c0c0c0c-0000-4000-8000-000000000001','0c0c0c0c-0000-4000-8000-000000000003','2026-03-04','doctor','ok',NULL,NULL,NULL,'{}',NULL,'[]',NULL,NULL);
INSERT INTO visit VALUES('49568778-d521-4482-9777-c2e96a502543','2026-03-31T12:00:00.000Z','0c0c0c0c-0000-4000-8000-000000000001','0c0c0c0c-0000-4000-8000-000000000003','2026-03-04','other','withdrawn',NULL,NULL,NULL,NULL,NULL,'[]',NULL,'0c0c0c0c-0000-4000-8000-000000000002');
CREATE TABLE answer (
    id TEXT PRIMARY KEY, edited_at TEXT NOT NULL, device_id TEXT NOT NULL,
    day TEXT NOT NULL, question TEXT NOT NULL, workout_uuid TEXT, value_json TEXT NOT NULL
) STRICT;
INSERT INTO answer VALUES('56edfd5b-2165-443c-9157-d9cc6045ce97','2026-03-31T12:00:00.000Z','0c0c0c0c-0000-4000-8000-000000000001','2026-03-03','trained_legs','0c0c0c0c-0000-4000-8000-000000000002','true');
INSERT INTO answer VALUES('b3a08927-1d83-40d8-ac62-01817e8e0249','2026-03-31T12:00:00.000Z','0c0c0c0c-0000-4000-8000-000000000001','2026-03-03','longest_run_km',NULL,'12.5');
CREATE TABLE user_override (
    id TEXT PRIMARY KEY, edited_at TEXT NOT NULL, device_id TEXT NOT NULL,
    day TEXT NOT NULL, pick_id TEXT, kind TEXT NOT NULL, from_json TEXT NOT NULL, to_json TEXT,
    reason TEXT
) STRICT;
INSERT INTO user_override VALUES('5173de86-f7b8-433e-bdb9-c70f1d71c3c0','2026-03-31T12:00:00.000Z','0c0c0c0c-0000-4000-8000-000000000001','2026-03-03','0c0c0c0c-0000-4000-8000-000000000002','easier','{"km":8}','{"km":5}','tired');
INSERT INTO user_override VALUES('d5f746a6-d7e0-47b1-a945-98fccbc83ee3','2026-03-31T12:00:00.000Z','0c0c0c0c-0000-4000-8000-000000000001','2026-03-04',NULL,'not_today','null',NULL,NULL);
CREATE TABLE pick (
    id TEXT PRIMARY KEY, edited_at TEXT NOT NULL, device_id TEXT NOT NULL,
    day TEXT NOT NULL, kind TEXT NOT NULL, planned_session_id TEXT, output_json TEXT NOT NULL,
    inputs_hash TEXT NOT NULL, engine_version TEXT NOT NULL, config_version INTEGER NOT NULL,
    made_on TEXT NOT NULL, has_last_night INTEGER NOT NULL, input_counter INTEGER NOT NULL
) STRICT;
INSERT INTO pick VALUES('fd7bae03-a095-41bd-8768-df8ff35a8f54','2026-03-31T12:00:00.000Z','0c0c0c0c-0000-4000-8000-000000000001','2026-03-02','run_easy','0c0c0c0c-0000-4000-8000-000000000002','{"km":8,"list":[null,true,""],"reason":"Easy day.","tiny":1e-7}','9f9f9f9f9f9f9f9f9f9f9f9f9f9f9f9f9f9f9f9f9f9f9f9f9f9f9f9f9f9f9f9f','1',2,'watch',1,1772434800000);
INSERT INTO pick VALUES('d152bfce-cc54-4319-8e62-175987a8013b','2026-03-31T12:00:00.000Z','0c0c0c0c-0000-4000-8000-000000000001','2026-03-03','rest',NULL,'{}','9f9f9f9f9f9f9f9f9f9f9f9f9f9f9f9f9f9f9f9f9f9f9f9f9f9f9f9f9f9f9f9f','1',1,'phone',0,1);
CREATE TABLE pick_start (
    id TEXT PRIMARY KEY, edited_at TEXT NOT NULL, device_id TEXT NOT NULL,
    pick_id TEXT NOT NULL, day TEXT NOT NULL
) STRICT;
INSERT INTO pick_start VALUES('fbe46dd4-8d38-8430-9158-aa64511af6c5','2026-03-31T12:00:00.000Z','0c0c0c0c-0000-4000-8000-000000000001','0c0c0c0c-0000-4000-8000-000000000002','2026-03-02');
CREATE TABLE deleted_record (
    kind TEXT NOT NULL, id TEXT NOT NULL, edited_at TEXT NOT NULL, device_id TEXT NOT NULL,
    PRIMARY KEY (kind, id)
) STRICT;
INSERT INTO deleted_record VALUES('availability','646649b0-a73f-8802-ac07-e424301c2668','2026-03-31T13:00:00.001Z','d78fb848-7472-479f-a339-0e97279c920d');
INSERT INTO deleted_record VALUES('health_day','4ace846d-7146-807b-8c35-94c98ea64043','2026-03-31T13:00:00.001Z','d78fb848-7472-479f-a339-0e97279c920d');
CREATE TABLE device (id TEXT PRIMARY KEY, input_counter INTEGER NOT NULL, created_at TEXT) STRICT;
INSERT INTO device VALUES('d78fb848-7472-479f-a339-0e97279c920d',1798769112569,'2027-01-01T02:05:12.521Z');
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
INSERT INTO pain_state VALUES('0f40a1ea-0275-4ee5-9f2a-aade37c84fa0','2026-03-01','managed','known','1');
CREATE TABLE pain_state_due (issue_id TEXT PRIMARY KEY, mark TEXT NOT NULL) STRICT;
INSERT INTO pain_state_due VALUES('120c3a71-1206-474b-b1b4-4e01008b0725','f8607749-38ae-40eb-ac23-409a81a1539d');
INSERT INTO pain_state_due VALUES('0c0c0c0c-0000-4000-8000-000000000003','ea519c21-5175-40cf-80d9-64c57552eccb');
CREATE TABLE gym (
    id TEXT PRIMARY KEY, edited_at TEXT NOT NULL, device_id TEXT NOT NULL,
    name TEXT NOT NULL, gear_json TEXT NOT NULL
) STRICT;
INSERT INTO gym VALUES('0c0c0c0c-0000-4000-8001-000000000031','2026-03-02T06:00:00.000Z','0c0c0c0c-0000-4000-8000-000000000001','Garage','{"assistance":{"0c0c0c0c-0000-4000-8001-000000000001":[12000]},"bar":20000,"dumbbells":[8000],"other_bars":{"0c0c0c0c-0000-4000-8001-000000000003":10000},"pins":{"0c0c0c0c-0000-4000-8001-000000000002":[5000,10000]},"plates":[{"pairs":4,"weight":20000},{"pairs":1,"weight":10000}],"unit":"kg"}');
CREATE TABLE exercise (
    id TEXT PRIMARY KEY, edited_at TEXT NOT NULL, device_id TEXT NOT NULL,
    name TEXT NOT NULL, rules_json TEXT NOT NULL, track_scope TEXT NOT NULL, note TEXT,
    archived INTEGER NOT NULL
) STRICT;
INSERT INTO exercise VALUES('0c0c0c0c-0000-4000-8001-000000000001','2026-03-02T06:00:00.000Z','0c0c0c0c-0000-4000-8000-000000000001','Squat','{"areas":{"knee":"high","lower_back":"low"},"equipment":"barbell","helper_muscles":["core"],"main_muscles":["glutes","quads"],"one_sided":false,"rest_miss_s":240,"rest_s":150,"step":{"milli":5000,"unit":"kg"},"successes_per_step":2,"swaps":[{"exercise_id":"0c0c0c0c-0000-4000-8001-000000000003","track_id":"0c0c0c0c-0000-4000-8001-000000000013"}],"warms_up":true}','per_workout','Knees out',0);
INSERT INTO exercise VALUES('0c0c0c0c-0000-4000-8001-000000000002','2026-03-02T06:00:00.000Z','0c0c0c0c-0000-4000-8000-000000000001','Row','{"areas":{},"equipment":"machine","helper_muscles":[],"main_muscles":["back"],"one_sided":true,"swaps":[],"warms_up":true}','auto',NULL,1);
INSERT INTO exercise VALUES('0c0c0c0c-0000-4000-8001-000000000003','2026-03-02T06:00:00.000Z','0c0c0c0c-0000-4000-8000-000000000001','Split squat','{"areas":{},"equipment":"added","helper_muscles":[],"main_muscles":[],"one_sided":false,"swaps":[],"warms_up":true}','auto',NULL,0);
CREATE TABLE routine_version (
    id TEXT PRIMARY KEY, edited_at TEXT NOT NULL, device_id TEXT NOT NULL,
    number INTEGER NOT NULL, workouts_json TEXT NOT NULL
) STRICT;
INSERT INTO routine_version VALUES('0c0c0c0c-0000-4000-8001-000000000081','2026-03-02T06:00:00.000Z','0c0c0c0c-0000-4000-8000-000000000001',1,'[{"id":"0c0c0c0c-0000-4000-8001-000000000021","minutes":45,"name":"A","slots":[{"backoff_drop":12,"exercise_id":"0c0c0c0c-0000-4000-8001-000000000001","id":"0c0c0c0c-0000-4000-8001-000000000051","optional":false,"scheme":{"sets":2,"style":"top_backoff","target":{"high":12,"low":8,"seconds":false}},"size":"main","target":{"low":5,"seconds":false},"track_id":"0c0c0c0c-0000-4000-8001-000000000011"},{"exercise_id":"0c0c0c0c-0000-4000-8001-000000000002","id":"0c0c0c0c-0000-4000-8001-000000000052","optional":true,"scheme":{"sets":3,"style":"straight"},"target":{"low":30,"seconds":true},"track_id":"0c0c0c0c-0000-4000-8001-000000000012"},{"exercise_id":"0c0c0c0c-0000-4000-8001-000000000003","id":"0c0c0c0c-0000-4000-8001-000000000053","optional":false,"scheme":{"percents":[60,80],"style":"ramp"},"target":{"low":8,"seconds":false},"track_id":"0c0c0c0c-0000-4000-8001-000000000013"}]},{"id":"0c0c0c0c-0000-4000-8001-000000000022","name":"B","slots":[]}]');
CREATE TABLE track_event (
    id TEXT PRIMARY KEY, edited_at TEXT NOT NULL, device_id TEXT NOT NULL,
    track_id TEXT NOT NULL, kind TEXT NOT NULL, weight_json TEXT, from_track_id TEXT
) STRICT;
INSERT INTO track_event VALUES('0c0c0c0c-0000-4000-8001-000000000091','2026-03-02T06:00:00.000Z','0c0c0c0c-0000-4000-8000-000000000001','0c0c0c0c-0000-4000-8001-000000000011','weight_set','{"milli":80000,"unit":"kg"}',NULL);
INSERT INTO track_event VALUES('0c0c0c0c-0000-4000-8001-000000000092','2026-03-02T06:00:00.000Z','0c0c0c0c-0000-4000-8000-000000000001','0c0c0c0c-0000-4000-8001-000000000011','usual_backoff_drop',NULL,NULL);
INSERT INTO track_event VALUES('0c0c0c0c-0000-4000-8001-000000000093','2026-03-02T06:00:00.000Z','0c0c0c0c-0000-4000-8000-000000000001','0c0c0c0c-0000-4000-8001-000000000014','copied',NULL,'0c0c0c0c-0000-4000-8001-000000000011');
CREATE TABLE lift_event (
    id TEXT PRIMARY KEY, edited_at TEXT NOT NULL, device_id TEXT NOT NULL,
    session_id TEXT NOT NULL, counter INTEGER NOT NULL, kind TEXT NOT NULL,
    payload_json TEXT NOT NULL
) STRICT;
INSERT INTO lift_event VALUES('0c0c0c0c-0000-4000-8001-000000000200','2026-03-02T06:00:00.000Z','0c0c0c0c-0000-4000-8000-000000000001','0c0c0c0c-0000-4000-8001-000000000042',1,'started','{"day":"2026-03-03","exercises":[{"core":{},"exercise_id":"0c0c0c0c-0000-4000-8001-000000000002","held":true,"id":"0c0c0c0c-0000-4000-8001-000000000062","light":true,"name":"Row","rules":{"areas":{},"equipment":"machine","helper_muscles":[],"main_muscles":["back"],"one_sided":true,"swaps":[],"warms_up":true},"sets":[{"aim":5,"id":"0c0c0c0c-0000-4000-8001-000000000073","reps":5,"rest_s":0,"role":"work"}],"slot":{"exercise_id":"0c0c0c0c-0000-4000-8001-000000000002","id":"0c0c0c0c-0000-4000-8001-000000000052","optional":true,"scheme":{"sets":3,"style":"straight"},"target":{"low":30,"seconds":true},"track_id":"0c0c0c0c-0000-4000-8001-000000000012"},"track_id":"0c0c0c0c-0000-4000-8001-000000000012"}],"gym":{"assistance":{},"bar":45000,"dumbbells":[],"other_bars":{},"pins":{},"plates":[],"unit":"lb"},"mode":"taper","tz":"UTC","workout_id":"0c0c0c0c-0000-4000-8001-000000000021","workout_name":"A"}');
INSERT INTO lift_event VALUES('0c0c0c0c-0000-4000-8001-000000000101','2026-03-02T06:00:00.000Z','0c0c0c0c-0000-4000-8000-000000000001','0c0c0c0c-0000-4000-8001-000000000041',1,'started','{"cuts":[{"shorterRests":{}}],"day":"2026-03-02","departure":{"passed_over":"0c0c0c0c-0000-4000-8001-000000000022","reason":"key_run_tomorrow"},"exercises":[{"core":{},"exercise_id":"0c0c0c0c-0000-4000-8001-000000000001","held":false,"id":"0c0c0c0c-0000-4000-8001-000000000061","light":false,"name":"Agachamento 🏋️","rules":{"areas":{"knee":"high","lower_back":"low"},"equipment":"barbell","helper_muscles":["core"],"main_muscles":["glutes","quads"],"one_sided":false,"rest_miss_s":240,"rest_s":150,"step":{"milli":5000,"unit":"kg"},"successes_per_step":2,"swaps":[{"exercise_id":"0c0c0c0c-0000-4000-8001-000000000003","track_id":"0c0c0c0c-0000-4000-8001-000000000013"}],"warms_up":true},"sets":[{"aim":6,"id":"0c0c0c0c-0000-4000-8001-000000000071","reps":5,"rest_s":0,"role":"top","weight":{"milli":80000,"unit":"kg"}},{"aim":8,"id":"0c0c0c0c-0000-4000-8001-000000000072","reps":8,"rest_s":90,"role":"backoff"}],"slot":{"backoff_drop":12,"exercise_id":"0c0c0c0c-0000-4000-8001-000000000001","id":"0c0c0c0c-0000-4000-8001-000000000051","optional":false,"scheme":{"sets":2,"style":"top_backoff","target":{"high":12,"low":8,"seconds":false}},"size":"main","target":{"low":5,"seconds":false},"track_id":"0c0c0c0c-0000-4000-8001-000000000011"},"track_id":"0c0c0c0c-0000-4000-8001-000000000011"}],"gym":{"assistance":{"0c0c0c0c-0000-4000-8001-000000000001":[12000]},"bar":20000,"dumbbells":[8000],"other_bars":{"0c0c0c0c-0000-4000-8001-000000000003":10000},"pins":{"0c0c0c0c-0000-4000-8001-000000000002":[5000,10000]},"plates":[{"pairs":4,"weight":20000},{"pairs":1,"weight":10000}],"unit":"kg"},"gym_id":"0c0c0c0c-0000-4000-8001-000000000031","minutes":45,"mode":"normal","planned_session_id":"0c0c0c0c-0000-4000-8000-000000000002","settings":{"missLimit":2},"skipped":[],"tz":"Europe/Lisbon","workout_id":"0c0c0c0c-0000-4000-8001-000000000021","workout_name":"A"}');
INSERT INTO lift_event VALUES('0c0c0c0c-0000-4000-8001-000000000102','2026-03-02T06:00:00.000Z','0c0c0c0c-0000-4000-8000-000000000001','0c0c0c0c-0000-4000-8001-000000000041',2,'weight_changed','{"backoff_weight":{"milli":72500,"unit":"kg"},"set_ids":["0c0c0c0c-0000-4000-8001-000000000071"],"weight":{"milli":82500,"unit":"kg"}}');
INSERT INTO lift_event VALUES('0c0c0c0c-0000-4000-8001-000000000103','2026-03-02T06:00:00.000Z','0c0c0c0c-0000-4000-8000-000000000001','0c0c0c0c-0000-4000-8001-000000000041',3,'set_logged','{"backoff_weight":{"milli":72500,"unit":"kg"},"done_at":"2026-03-02T06:10:00.000Z","effort":8.5,"other_side_reps":6,"reps":5,"rest_s":90,"set_id":"0c0c0c0c-0000-4000-8001-000000000071","weight":{"milli":82500,"unit":"kg"}}');
INSERT INTO lift_event VALUES('0c0c0c0c-0000-4000-8001-000000000104','2026-03-02T06:00:00.000Z','0c0c0c0c-0000-4000-8000-000000000001','0c0c0c0c-0000-4000-8001-000000000041',4,'set_logged','{"reps":0,"set_id":"0c0c0c0c-0000-4000-8001-000000000072"}');
INSERT INTO lift_event VALUES('0c0c0c0c-0000-4000-8001-000000000105','2026-03-02T06:00:00.000Z','0c0c0c0c-0000-4000-8000-000000000001','0c0c0c0c-0000-4000-8001-000000000041',5,'set_edited','{"reps":7,"set_id":"0c0c0c0c-0000-4000-8001-000000000072"}');
INSERT INTO lift_event VALUES('0c0c0c0c-0000-4000-8001-000000000106','2026-03-02T06:00:00.000Z','0c0c0c0c-0000-4000-8000-000000000001','0c0c0c0c-0000-4000-8001-000000000041',6,'set_added','{"exercise_id":"0c0c0c0c-0000-4000-8001-000000000061","set":{"aim":8,"id":"0c0c0c0c-0000-4000-8001-000000000074","reps":8,"rest_s":90,"role":"backoff","weight":{"milli":70000,"unit":"kg"}}}');
INSERT INTO lift_event VALUES('0c0c0c0c-0000-4000-8001-000000000107','2026-03-02T06:00:00.000Z','0c0c0c0c-0000-4000-8000-000000000001','0c0c0c0c-0000-4000-8001-000000000041',7,'sets_dropped','{"reason":"tired","set_ids":["0c0c0c0c-0000-4000-8001-000000000074"]}');
INSERT INTO lift_event VALUES('0c0c0c0c-0000-4000-8001-000000000108','2026-03-02T06:00:00.000Z','0c0c0c0c-0000-4000-8000-000000000001','0c0c0c0c-0000-4000-8001-000000000041',8,'set_reopened','{"set_id":"0c0c0c0c-0000-4000-8001-000000000074","undoes":[]}');
INSERT INTO lift_event VALUES('0c0c0c0c-0000-4000-8001-000000000109','2026-03-02T06:00:00.000Z','0c0c0c0c-0000-4000-8000-000000000001','0c0c0c0c-0000-4000-8001-000000000041',9,'set_reopened','{"set_id":"0c0c0c0c-0000-4000-8001-000000000072","undoes":["0c0c0c0c-0000-4000-8001-000000000999"]}');
INSERT INTO lift_event VALUES('0c0c0c0c-0000-4000-8001-000000000110','2026-03-02T06:00:00.000Z','0c0c0c0c-0000-4000-8000-000000000001','0c0c0c0c-0000-4000-8001-000000000041',10,'sets_dropped','{"set_ids":["0c0c0c0c-0000-4000-8001-000000000074"]}');
INSERT INTO lift_event VALUES('0c0c0c0c-0000-4000-8001-000000000111','2026-03-02T06:00:00.000Z','0c0c0c0c-0000-4000-8000-000000000001','0c0c0c0c-0000-4000-8001-000000000041',11,'weight_changed','{"set_ids":["0c0c0c0c-0000-4000-8001-000000000074"],"weight":{"milli":60000,"unit":"kg"}}');
INSERT INTO lift_event VALUES('0c0c0c0c-0000-4000-8001-000000000112','2026-03-02T06:00:00.000Z','0c0c0c0c-0000-4000-8000-000000000001','0c0c0c0c-0000-4000-8001-000000000041',12,'exercise_skipped','{"exercise_id":"0c0c0c0c-0000-4000-8001-000000000061","reason":"pain"}');
INSERT INTO lift_event VALUES('0c0c0c0c-0000-4000-8001-000000000113','2026-03-02T06:00:00.000Z','0c0c0c0c-0000-4000-8000-000000000001','0c0c0c0c-0000-4000-8001-000000000041',13,'exercise_skipped','{"exercise_id":"0c0c0c0c-0000-4000-8001-000000000061"}');
INSERT INTO lift_event VALUES('0c0c0c0c-0000-4000-8001-000000000114','2026-03-02T06:00:00.000Z','0c0c0c0c-0000-4000-8000-000000000001','0c0c0c0c-0000-4000-8001-000000000041',14,'exercise_resumed','{"exercise_id":"0c0c0c0c-0000-4000-8001-000000000061"}');
INSERT INTO lift_event VALUES('0c0c0c0c-0000-4000-8001-000000000115','2026-03-02T06:00:00.000Z','0c0c0c0c-0000-4000-8000-000000000001','0c0c0c0c-0000-4000-8001-000000000041',15,'note_changed','{"exercise_id":"0c0c0c0c-0000-4000-8001-000000000061","note":"Slow \"down\""}');
INSERT INTO lift_event VALUES('0c0c0c0c-0000-4000-8001-000000000116','2026-03-02T06:00:00.000Z','0c0c0c0c-0000-4000-8000-000000000001','0c0c0c0c-0000-4000-8001-000000000041',16,'note_changed','{"note":""}');
INSERT INTO lift_event VALUES('0c0c0c0c-0000-4000-8001-000000000117','2026-03-02T06:00:00.000Z','0c0c0c0c-0000-4000-8000-000000000001','0c0c0c0c-0000-4000-8001-000000000041',17,'finished','{"ended_at":"2026-03-02T06:40:00.000Z"}');
INSERT INTO lift_event VALUES('0c0c0c0c-0000-4000-8001-000000000118','2026-03-02T06:00:00.000Z','0c0c0c0c-0000-4000-8000-000000000001','0c0c0c0c-0000-4000-8001-000000000041',18,'resumed','{}');
INSERT INTO lift_event VALUES('0c0c0c0c-0000-4000-8001-000000000119','2026-03-02T06:00:00.000Z','0c0c0c0c-0000-4000-8000-000000000001','0c0c0c0c-0000-4000-8001-000000000041',19,'discarded','{"seen":["0c0c0c0c-0000-4000-8001-000000000103"]}');
INSERT INTO lift_event VALUES('0c0c0c0c-0000-4000-8001-000000000120','2026-03-02T06:00:00.000Z','0c0c0c0c-0000-4000-8000-000000000001','0c0c0c0c-0000-4000-8001-000000000041',20,'kept','{}');
INSERT INTO lift_event VALUES('0c0c0c0c-0000-4000-8001-000000000121','2026-03-02T06:00:00.000Z','0c0c0c0c-0000-4000-8000-000000000001','0c0c0c0c-0000-4000-8001-000000000041',21,'details_changed','{"day":"2026-03-02","effort":7.5,"ended_at":"2026-03-02T06:41:00.000Z","health_id":"0c0c0c0c-0000-4000-8000-000000000001","started_at":"2026-03-02T06:01:00.000Z"}');
INSERT INTO lift_event VALUES('0c0c0c0c-0000-4000-8001-000000000122','2026-03-02T06:00:00.000Z','0c0c0c0c-0000-4000-8000-000000000001','0c0c0c0c-0000-4000-8001-000000000041',22,'details_changed','{}');
INSERT INTO lift_event VALUES('0c0c0c0c-0000-4000-8001-000000000123','2026-03-02T06:00:00.000Z','0c0c0c0c-0000-4000-8000-000000000001','0c0c0c0c-0000-4000-8001-000000000041',23,'set_added','{"exercise_id":"0c0c0c0c-0000-4000-8001-000000000061","instead_of":"0c0c0c0c-0000-4000-8001-000000000074","set":{"aim":8,"id":"0c0c0c0c-0000-4000-8001-000000000075","reps":8,"rest_s":90,"role":"backoff","weight":{"milli":70000,"unit":"kg"}}}');
INSERT INTO lift_event VALUES('0c0c0c0c-0000-4000-8001-000000000124','2026-03-02T06:00:00.000Z','0c0c0c0c-0000-4000-8000-000000000001','0c0c0c0c-0000-4000-8001-000000000041',24,'set_logged','{"done_at":"2026-03-02T06:20:00.000Z","reps":8,"set_id":"0c0c0c0c-0000-4000-8001-000000000075"}');
INSERT INTO lift_event VALUES('0c0c0c0c-0000-4000-8001-000000000125','2026-03-02T06:00:00.000Z','0c0c0c0c-0000-4000-8000-000000000001','0c0c0c0c-0000-4000-8001-000000000041',25,'finished','{"ended_at":"2026-03-02T06:42:00.000Z"}');
CREATE TABLE lift_session (
    id TEXT PRIMARY KEY, started_at TEXT NOT NULL, ended_at TEXT, day TEXT NOT NULL,
    device_id TEXT NOT NULL, state TEXT NOT NULL, asks_about_discard INTEGER NOT NULL,
    planned_session_id TEXT, workout_id TEXT NOT NULL, workout_name TEXT NOT NULL,
    gym_id TEXT, mode TEXT NOT NULL, departure_json TEXT, planned_sets INTEGER NOT NULL,
    done_sets INTEGER NOT NULL, logged_sets INTEGER NOT NULL
) STRICT;
INSERT INTO lift_session VALUES('0c0c0c0c-0000-4000-8001-000000000042','2026-03-02T06:00:00.000Z',NULL,'2026-03-03','0c0c0c0c-0000-4000-8000-000000000001','live',0,NULL,'0c0c0c0c-0000-4000-8001-000000000021','A',NULL,'taper',NULL,1,0,0);
INSERT INTO lift_session VALUES('0c0c0c0c-0000-4000-8001-000000000041','2026-03-02T06:01:00.000Z','2026-03-02T06:42:00.000Z','2026-03-02','0c0c0c0c-0000-4000-8000-000000000001','finished',0,'0c0c0c0c-0000-4000-8000-000000000002','0c0c0c0c-0000-4000-8001-000000000021','A','0c0c0c0c-0000-4000-8001-000000000031','normal','{"passed_over":"0c0c0c0c-0000-4000-8001-000000000022","reason":"key_run_tomorrow"}',2,2,3);
CREATE TABLE session_exercise (
    session_id TEXT NOT NULL, position INTEGER NOT NULL, id TEXT NOT NULL,
    exercise_id TEXT NOT NULL, track_id TEXT NOT NULL, state TEXT NOT NULL, reason TEXT,
    is_seconds INTEGER NOT NULL, is_light INTEGER NOT NULL,
    PRIMARY KEY (session_id, position)
) STRICT;
INSERT INTO session_exercise VALUES('0c0c0c0c-0000-4000-8001-000000000042',0,'0c0c0c0c-0000-4000-8001-000000000062','0c0c0c0c-0000-4000-8001-000000000002','0c0c0c0c-0000-4000-8001-000000000012','active',NULL,1,1);
INSERT INTO session_exercise VALUES('0c0c0c0c-0000-4000-8001-000000000041',0,'0c0c0c0c-0000-4000-8001-000000000061','0c0c0c0c-0000-4000-8001-000000000001','0c0c0c0c-0000-4000-8001-000000000011','active',NULL,0,0);
CREATE TABLE lift_set (
    session_id TEXT NOT NULL, exercise_position INTEGER NOT NULL, position INTEGER NOT NULL,
    id TEXT NOT NULL, role TEXT NOT NULL, state TEXT NOT NULL, reason TEXT,
    planned_milli INTEGER, planned_unit TEXT, milli INTEGER, unit TEXT, reps INTEGER,
    other_side_reps INTEGER, effort REAL, logged_at TEXT,
    PRIMARY KEY (session_id, exercise_position, position)
) STRICT;
INSERT INTO lift_set VALUES('0c0c0c0c-0000-4000-8001-000000000042',0,0,'0c0c0c0c-0000-4000-8001-000000000073','work','open',NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL);
INSERT INTO lift_set VALUES('0c0c0c0c-0000-4000-8001-000000000041',0,0,'0c0c0c0c-0000-4000-8001-000000000071','top','done',NULL,80000,'kg',82500,'kg',5,6,8.5,'2026-03-02T06:10:00.000Z');
INSERT INTO lift_set VALUES('0c0c0c0c-0000-4000-8001-000000000041',0,1,'0c0c0c0c-0000-4000-8001-000000000072','backoff','done',NULL,NULL,NULL,NULL,NULL,7,NULL,NULL,'2026-03-02T06:00:00.000Z');
INSERT INTO lift_set VALUES('0c0c0c0c-0000-4000-8001-000000000041',0,2,'0c0c0c0c-0000-4000-8001-000000000075','backoff','done',NULL,70000,'kg',NULL,NULL,8,NULL,NULL,'2026-03-02T06:20:00.000Z');
CREATE TABLE track_state (
    track_id TEXT NOT NULL, at TEXT NOT NULL, source_id TEXT NOT NULL,
    position INTEGER NOT NULL, state_json TEXT NOT NULL, outcome TEXT, suggestions_json TEXT,
    PRIMARY KEY (track_id, at, source_id, position)
) STRICT;
INSERT INTO track_state VALUES('0c0c0c0c-0000-4000-8001-000000000011','2026-03-02T06:00:00.000Z','0c0c0c0c-0000-4000-8001-000000000091',0,'{"aims":[],"backoffMissesInARow":0,"cleanBackoffsInARow":0,"doubleNextStep":false,"extraBackoffDrop":0,"fewerInARow":0,"lighterInARow":0,"misses":0,"reason":{"start":{}},"repeatedAfterHardSet":false,"sessions":0,"sessionsWithoutMoreReps":0,"skipsInARow":0,"successes":0,"weight":{"milli":80000,"unit":"kg"}}',NULL,NULL);
INSERT INTO track_state VALUES('0c0c0c0c-0000-4000-8001-000000000011','2026-03-02T06:00:00.000Z','0c0c0c0c-0000-4000-8001-000000000092',0,'{"aims":[],"backoffMissesInARow":0,"cleanBackoffsInARow":0,"doubleNextStep":false,"extraBackoffDrop":0,"fewerInARow":0,"lighterInARow":0,"misses":0,"reason":{"start":{}},"repeatedAfterHardSet":false,"sessions":0,"sessionsWithoutMoreReps":0,"skipsInARow":0,"successes":0,"weight":{"milli":80000,"unit":"kg"}}',NULL,NULL);
INSERT INTO track_state VALUES('0c0c0c0c-0000-4000-8001-000000000014','2026-03-02T06:00:00.000Z','0c0c0c0c-0000-4000-8001-000000000093',0,'{"aims":[],"backoffMissesInARow":0,"cleanBackoffsInARow":0,"doubleNextStep":false,"extraBackoffDrop":0,"fewerInARow":0,"lighterInARow":0,"misses":0,"reason":{"start":{}},"repeatedAfterHardSet":false,"sessions":0,"sessionsWithoutMoreReps":0,"skipsInARow":0,"successes":0,"weight":{"milli":80000,"unit":"kg"}}',NULL,NULL);
INSERT INTO track_state VALUES('0c0c0c0c-0000-4000-8001-000000000011','2026-03-02T06:01:00.000Z','0c0c0c0c-0000-4000-8001-000000000041',0,'{"aims":[5],"backoffMissesInARow":1,"cleanBackoffsInARow":0,"doubleNextStep":false,"extraBackoffDrop":0,"fewerInARow":0,"last":{"date":"2026-03-02","sets":[{"otherSideReps":6,"planned":{"milli":80000,"unit":"kg"},"reps":5,"role":"top","weight":{"milli":82500,"unit":"kg"}},{"reps":7,"role":"backoff"}]},"lastTrained":"2026-03-02","lastWeight":{"milli":82500,"unit":"kg"},"lighterInARow":0,"misses":0,"reason":{"sameUntilMoreSuccesses":{}},"repeatedAfterHardSet":false,"sessions":1,"sessionsWithoutMoreReps":0,"skipsInARow":0,"successes":1,"weight":{"milli":82500,"unit":"kg"}}','success','[]');
CREATE TABLE run_session (
    id TEXT PRIMARY KEY, edited_at TEXT NOT NULL, device_id TEXT NOT NULL,
    pick_id TEXT, started_at TEXT NOT NULL, ended_at TEXT NOT NULL, day TEXT NOT NULL,
    tz TEXT NOT NULL, indoor INTEGER NOT NULL, active_s REAL NOT NULL, km REAL, most_km REAL,
    ended_as TEXT NOT NULL, parts_json TEXT NOT NULL, splits_json TEXT NOT NULL
) STRICT;
INSERT INTO run_session VALUES('3b429be1-cddc-4107-968c-9ffbfe6824ad','2026-03-31T12:00:00.000Z','0c0c0c0c-0000-4000-8000-000000000001','0c0c0c0c-0000-4000-8000-000000000002','2026-03-04T06:00:00.000Z','2026-03-04T06:20:00.000Z','2026-03-04','Europe/Lisbon',0,1090.5,2.75,6.2,'felt_wrong','[{"avg_hr":131.5,"km":1.4,"result":"done","role":"warm_up","seconds":600,"target":{"at_most":150,"by":"heart_rate"}},{"avg_hr":163,"km":0.65,"of":6,"repeat":1,"result":"done","role":"hard","seconds":240,"target":{"by":"pace","fastest":360,"slowest":375}},{"km":0.25,"of":6,"repeat":1,"result":"skipped","role":"recovery","seconds":120,"target":{"by":"feel"}},{"of":6,"repeat":2,"result":"short","role":"hard","seconds":130.5}]','[{"avg_hr":128,"km":1,"seconds":425.5},{"km":0.75,"seconds":240}]');
INSERT INTO run_session VALUES('ba94ef45-6536-42ba-b10d-753f7c17b4dd','2026-03-31T12:00:00.000Z','0c0c0c0c-0000-4000-8000-000000000001',NULL,'2026-03-05T06:00:00.000Z','2026-03-05T06:30:00.000Z','2026-03-05','UTC',1,1800.0,NULL,NULL,'lost','[]','[]');
CREATE TABLE goal (
    id TEXT PRIMARY KEY, edited_at TEXT NOT NULL, device_id TEXT NOT NULL,
    set_on TEXT NOT NULL, race_day TEXT NOT NULL, km REAL NOT NULL, target_seconds INTEGER,
    mix_json TEXT, risk_json TEXT, state TEXT NOT NULL
) STRICT;
INSERT INTO goal VALUES('a4298fd9-d87d-4c71-a3db-71590cbe81e5','2026-03-31T12:00:00.000Z','0c0c0c0c-0000-4000-8000-000000000001','2026-03-02','2026-06-14',21.0975,7200,'{"easy":2,"lift":2,"long":1,"quality":1,"ride":0,"walk":1}','{"at":"2026-03-02T07:00:00.000Z","shown_text":"Your longest run would be about 9 km."}','active');
INSERT INTO goal VALUES('0ae214bc-76f1-4435-9965-cc0bb2ec3b88','2026-03-31T12:00:00.000Z','0c0c0c0c-0000-4000-8000-000000000001','2026-03-01','2026-05-10',5.0,NULL,NULL,NULL,'ended');
CREATE TABLE IF NOT EXISTS "weight_day" (
    kind TEXT NOT NULL, day TEXT NOT NULL, value REAL NOT NULL, min REAL, max REAL, unit TEXT NOT NULL, in_health INTEGER NOT NULL DEFAULT 1,
    PRIMARY KEY (kind, day)
) STRICT, WITHOUT ROWID;
INSERT INTO weight_day VALUES('bodyMass','2026-03-02',70.0,NULL,NULL,'kg',1);
CREATE TABLE server (
    one INTEGER PRIMARY KEY CHECK (one = 1), is_on INTEGER NOT NULL, host TEXT NOT NULL, turn TEXT NOT NULL,
    user_id TEXT, asks_about TEXT, store_id TEXT, cursor INTEGER NOT NULL, has_read_all INTEGER NOT NULL,
    began_at TEXT NOT NULL, sent_all_at TEXT, lifts_sent INTEGER NOT NULL, backup_at TEXT, problem TEXT,
    app_build TEXT NOT NULL, unread_from INTEGER
, list INTEGER NOT NULL DEFAULT 1, others_cursor INTEGER NOT NULL DEFAULT 0, has_read_others INTEGER NOT NULL DEFAULT 0, has_read_readings INTEGER NOT NULL DEFAULT 0, began_on TEXT, waits INTEGER NOT NULL DEFAULT 0, readings_day TEXT, readings_sent INTEGER NOT NULL DEFAULT 0) STRICT;
CREATE TABLE server_version (
    kind TEXT NOT NULL, id TEXT NOT NULL, version INTEGER NOT NULL, came_from_there INTEGER NOT NULL,
    PRIMARY KEY (kind, id)
) STRICT, WITHOUT ROWID;
CREATE TABLE server_refused (
    kind TEXT NOT NULL, id TEXT NOT NULL, hash TEXT NOT NULL, reason TEXT NOT NULL, at TEXT NOT NULL,
    PRIMARY KEY (kind, id)
) STRICT, WITHOUT ROWID;
CREATE TABLE run_effort (
    id TEXT PRIMARY KEY, edited_at TEXT NOT NULL, device_id TEXT NOT NULL,
    workout_uuid TEXT NOT NULL, day TEXT NOT NULL, method_version INTEGER NOT NULL,
    trusted INTEGER NOT NULL, indoor INTEGER, efforts_json TEXT NOT NULL
) STRICT;
INSERT INTO run_effort VALUES('d04261cb-ccf7-8118-8ac2-6640f1db9d0e','2026-03-31T12:00:00.000Z','0c0c0c0c-0000-4000-8000-000000000001','0c0c0c0c-0000-4000-8000-000000000001','2026-03-02',1,1,0,'[{"seconds":541.25,"what":"run_mile"}]');
INSERT INTO run_effort VALUES('719311ec-7f8f-89a9-99c6-c1266ddd2e2f','2026-03-31T12:00:00.000Z','0c0c0c0c-0000-4000-8000-000000000001','0c0c0c0c-0000-4000-8000-000000000002','2026-03-05',1,0,NULL,'[]');
CREATE TABLE result (
    id TEXT PRIMARY KEY, edited_at TEXT NOT NULL, device_id TEXT NOT NULL,
    day TEXT NOT NULL, what TEXT NOT NULL, value_milli INTEGER NOT NULL, unit TEXT NOT NULL,
    reps INTEGER, method TEXT NOT NULL, race INTEGER, workout_uuid TEXT, exercise_id TEXT,
    source TEXT, source_key TEXT, note TEXT
) STRICT;
INSERT INTO result VALUES('7c462974-1e4c-487a-8910-fbdb44dd7ee6','2026-03-31T12:00:00.000Z','0c0c0c0c-0000-4000-8000-000000000001','2026-02-14','run_5k',1623400,'s',NULL,'race_clock',1,'0c0c0c0c-0000-4000-8000-000000000002',NULL,NULL,NULL,'Cold, "flat" and windy');
INSERT INTO result VALUES('3f2ab19b-8c56-4792-8272-5e4bb44e4f47','2026-03-31T12:00:00.000Z','0c0c0c0c-0000-4000-8000-000000000001','2026-02-20','lift_bench_press',-7500,'kg',5,'lifted',NULL,NULL,'0c0c0c0c-0000-4000-8000-000000000002',NULL,NULL,NULL);
INSERT INTO result VALUES('43a8d33e-1641-8b32-a0d0-2ef3df71b885','2026-03-31T12:00:00.000Z','0c0c0c0c-0000-4000-8000-000000000001','2026-02-21','jump_broad',71250,'in',NULL,'tape',NULL,NULL,NULL,'jump_file','2026-02-21 broad 71.25',NULL);
CREATE TABLE health_day (
    id TEXT PRIMARY KEY, edited_at TEXT NOT NULL, device_id TEXT NOT NULL,
    kind TEXT NOT NULL, day TEXT NOT NULL, value REAL NOT NULL, min REAL, max REAL,
    unit TEXT NOT NULL, in_health INTEGER NOT NULL DEFAULT 0
) STRICT, WITHOUT ROWID;
INSERT INTO health_day VALUES('3c44b4c0-56ca-83ad-9ce0-55ea6e6e5451','2026-03-31T12:00:00.000Z','0c0c0c0c-0000-4000-8000-000000000001','StepCount','2026-03-02',6200.0,NULL,NULL,'count',0);
INSERT INTO health_day VALUES('87742660-c959-80c3-b50e-a7bb21452cfc','2026-03-31T13:00:00.000Z','d78fb848-7472-479f-a339-0e97279c920d','OxygenSaturation','2026-03-02',97.5,NULL,NULL,'%',1);
INSERT INTO health_day VALUES('aee4c192-e467-8e1e-8186-0b5823373bc1','2026-03-31T12:00:00.000Z','0c0c0c0c-0000-4000-8000-000000000001','HeartRate','2026-03-02',71.25,48.0,163.0,'count/min',0);
CREATE TABLE health_said (
    id TEXT PRIMARY KEY, kind TEXT, day TEXT, value REAL, min REAL, max REAL, unit TEXT
) STRICT, WITHOUT ROWID;
CREATE TABLE proposal (
    id TEXT PRIMARY KEY, edited_at TEXT NOT NULL, device_id TEXT NOT NULL,
    proposal_id TEXT NOT NULL, made_at TEXT NOT NULL, made_on TEXT NOT NULL, "from" TEXT NOT NULL,
    says TEXT, made_from_json TEXT NOT NULL, weeks_json TEXT NOT NULL
) STRICT;
INSERT INTO proposal VALUES('c1a0de00-0000-4000-8000-000000000001','2026-03-31T12:00:00.000Z','0c0c0c0c-0000-4000-8000-000000000001','0c0c0c0c-0000-4000-8000-00000000000a','2026-03-02T07:00:00.000Z','2026-03-02','claude','Saturday has more time for the lift.','{"days":[{"day":"2026-03-02","workouts":[{"is_done":true,"kind":"run_easy","meters":4000,"seconds":1800}]},{"day":"2026-03-05","workouts":[]},{"day":"2026-03-06","workouts":[{"is_light":true,"kind":"lift","seconds":2700},{"kind":"run_quality","session":"quick"}]}],"version":"1a2b3c4d","week_start":"2026-03-02"}','[{"days":[{"day":"2026-03-05","workouts":[{"kind":"run_quality","session":"threshold","steps":[{"repeats":1,"steps":[{"effort":"warm_up","seconds":600}]},{"repeats":3,"steps":[{"effort":"threshold","meters":1600},{"effort":"easy","thousandths_of_a_mile":250}]}]}]},{"day":"2026-03-06","workouts":[{"kind":"rest"}]},{"day":"2026-03-07","workouts":[{"exercises":[{"exercise_id":"0c0c0c0c-0000-4000-8000-00000000000c","new_exercise_id":"0c0c0c0c-0000-4000-8000-00000000000d","sets":2},{"exercise_id":"0c0c0c0c-0000-4000-8000-00000000000e","is_left_out":true}],"from_day":"2026-03-06","is_light":true,"is_short":true,"kind":"lift","workout_id":"0c0c0c0c-0000-4000-8000-00000000000b"},{"kind":"run_easy","meters":5000,"seconds":2400,"thousandths_of_a_mile":3107}]}],"start":"2026-03-02"}]');
CREATE TABLE proposal_answer (
    id TEXT PRIMARY KEY, edited_at TEXT NOT NULL, device_id TEXT NOT NULL,
    answered_on TEXT NOT NULL, answer TEXT NOT NULL, days_json TEXT
) STRICT;
INSERT INTO proposal_answer VALUES('7c9c5a65-b9a5-4e1d-b8e1-b79cb4625161','2026-03-31T12:00:00.000Z','0c0c0c0c-0000-4000-8000-000000000001','2026-03-03','used','[{"day":"2026-03-05","group":"pain_and_illness","result":"fits_but"},{"day":"2026-03-06","result":"changed_by_hand"}]');
INSERT INTO proposal_answer VALUES('9789c61c-62be-4917-9b4b-607a192a0e69','2026-03-31T12:00:00.000Z','0c0c0c0c-0000-4000-8000-000000000001','2026-03-03','not_now',NULL);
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
CREATE INDEX lift_event_session ON lift_event (session_id);
CREATE INDEX lift_session_started_at ON lift_session (started_at, id);
CREATE INDEX session_exercise_exercise ON session_exercise (exercise_id);
CREATE INDEX session_exercise_track ON session_exercise (track_id);
CREATE INDEX track_state_source ON track_state (source_id);
CREATE INDEX run_session_day ON run_session (day);
CREATE INDEX run_effort_day ON run_effort (day);
CREATE INDEX result_day ON result (day);
CREATE INDEX health_day_kind ON health_day (kind, day);
CREATE INDEX health_day_open ON health_day (in_health) WHERE in_health > 1;
CREATE INDEX weight_day_open ON weight_day (in_health) WHERE in_health > 1;
COMMIT;
