# Schemas

JSON Schemas (2020-12) for the records that the apps and the server exchange. What each kind means and how two versions merge is in [architecture.md](../docs/architecture.md#data-model).

| File | Describes |
|---|---|
| `export.json` | The export file: what the phone app saves and imports, what `GET /v1/export` returns, and the nightly backup |
| `record.json` | One record, as in the export and in sync |
| `kinds/<kind>.<schema>.json` | The `body` of a record, by its `kind` and `schema` number |
| `common.json` | Values that several of them use |

## The export file

```
{"format":"…","version":1,"records":[
{"body":{…},"device_id":"…","edited_at":"2026-03-01T06:30:00.123Z","id":"…","kind":"answer","schema":1},
{"deleted":true,"device_id":"…","edited_at":"…","id":"…","kind":"availability","schema":1}
]}
```

`format` is always `training-app-export`. The [personal-data check](../docs/plan.md#personal-data-check) looks for it, which is why it isn't spelled out in the example.

The same records always give the same bytes, so two files can be compared:

- One record per line, sorted by `kind` and then `id`, both as plain text. Deleted records are included. The file ends with a line break. With no records, the second line is `]}`.
- A record is what `JSON.stringify` gives in JavaScript, with the keys of every object sorted by UTF-16 code unit ([RFC 8785](https://www.rfc-editor.org/rfc/rfc8785)).
- No export date and no server version numbers. They belong to the copy, not to the data.

A reader accepts any order and spacing.

A file that the app saved can end with `],"kept":["…"]}`: the IDs of the readings in it that the user [chose to keep](../docs/architecture.md#a-value-for-each-day). They are marked again when it is brought in. The server's files never have it.

## Rules for every record

- **A field that isn't known is left out.** It is never `null` and never 0. The parts that only the engine reads (`spec`, `opening`, `score_parts`, `from`, `to`, `value`, `output`, `values`, and in a lift `core`, `cuts`, `skipped`, `settings`) can hold any JSON, up to 100 levels deep.
- **Nothing is dropped.** A reader refuses a whole file over an unknown field, kind or version, and says whether a newer app made it.
- **Whole numbers stay within 2^53 − 1**, because JavaScript can't hold larger ones.
- **Text has no NUL character.**
- **Only the kinds that `record.json` lists can be deleted.** A record has a `body` or `deleted`, never both.
- **Some readings are refused by their name:** a `health_day` with the body weight, or with [what gives it away](../docs/health.md#what-gives-the-weight-away). So is one in kilograms. The files that the app saves have only those `health_day` that Apple Health doesn't have and the user chose to keep. It reads all of them, because the server's own export and backups have them.
- **A sign is a list of reports,** sorted by `at` and then `device_id`, each once. It is on while any report has no `cleared`. Two versions merge by keeping every report.
- **Days and times have a `format`,** so a validator that checks formats refuses February 30. Many don't unless asked to.
- **IDs that a schema can't check,** such as a morning check-in's ID that must match its issue and day, are checked by the app and the server. So is the order in a list of reports, session IDs or muscles, that a rep range goes up, that a lift doesn't have the same set twice, that the stretches of a run are in order and there once, and that nothing inside a record is later than its `edited_at`. `vectors/records.json` has a case for each.
- **The server refuses a record that would make a whole file unreadable:** a date that doesn't exist, a leap second, a time before 1970, a whole number past that limit, more than 100 levels, half of a surrogate pair in a text, or a key that is there twice in two spellings. It also refuses a body over 1 MB. It takes the other records of the same sync.

## Changing a format

Add `kinds/<kind>.<next number>.json` and leave the old file. Raise `Kind.schema` in `packages/Store`, and teach `Kind.upToDate` about the older one. Add a migration, and make its pair in `vectors/store/` with `NEW_FIXTURES=1 make store`. Add the file to `server/crates/records/src/kinds.rs` too, and deploy that server before the app that sends it. A new kind needs a schema, a table, and a merge rule in both places, but no new `version` of the file.

`make store` checks that the schemas and the Swift code accept and refuse the same bodies. Both read the cases in `vectors/records.json`, so they refuse and merge the same. `make server` checks that the server has every schema and the same merge rules, and gives back the export in `vectors/store/` byte for byte.
