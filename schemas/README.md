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

## Rules for every record

- **A field that isn't known is left out.** It is never `null` and never 0. The parts that only the engine reads (`spec`, `opening`, `score_parts`, `from`, `to`, `value`, `output`, `inputs`, `values`) can hold any JSON.
- **Nothing is dropped.** A reader refuses a whole file over an unknown field, kind or version, and says whether a newer app made it.
- **Whole numbers stay within 2^53 − 1**, because JavaScript can't hold larger ones.
- **The server also refuses** what would make a whole file unreadable: a date that doesn't exist, a whole number past that limit, half of a surrogate pair in a text, more than 100 levels, and a body over 1 MB. It answers for that one record and takes the others.
- **IDs and dates that a schema can't check,** such as a check-in's ID that must match its issue and day, or February 30, are checked by the app.

## Changing a format

Add `kinds/<kind>.<next number>.json` and leave the old file. Raise `Kind.schema` in `packages/Store`, and bring older bodies up to date in `Record.init(json:)`. Add the file to `server/src/records.ts` too, and deploy that server before the app that sends it. A new kind needs a schema, a table, and a merge rule in both places, but no new `version` of the file.

`make store` checks that the schemas and the Swift code accept and refuse the same bodies. `make server` checks that the server has every schema and the same merge rules, and gives back the export in `vectors/store/` byte for byte.
