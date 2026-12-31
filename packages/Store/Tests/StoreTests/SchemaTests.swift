import Foundation
import Synchronization
import Testing

@testable import Store

/// Checks JSON against the files in `schemas/`. Knows only the keywords used there, and fails on
/// any other so that a rule can't be skipped without notice.
struct SchemaChecker {
    let folder = repo.appending(path: "schemas")
    /// Each file is read once. The checks below ask for them many thousand times.
    private static let files = Mutex<[URL: JSON]>([:])

    private func read(_ url: URL) throws -> JSON {
        try Self.files.withLock { files in
            if let file = files[url] { return file }
            let file = try JSON(parsing: Data(contentsOf: url))
            files[url] = file
            return file
        }
    }

    func accepts(_ value: JSON, _ file: String) throws -> Bool {
        let url = folder.appending(path: file)
        return try accepts(value, try read(url), in: url)
    }

    private func accepts(_ value: JSON, _ schema: JSON, in file: URL) throws -> Bool {
        if case .bool(let accepts) = schema { return accepts }
        guard case .object(let rules) = schema else { throw StoreError.damaged("schema") }
        for (keyword, rule) in rules {
            guard try passes(value, keyword, rule, rules, in: file) else { return false }
        }
        return true
    }

    private func passes(
        _ value: JSON, _ keyword: String, _ rule: JSON, _ rules: [String: JSON], in file: URL
    ) throws -> Bool {
        switch (keyword, rule, value) {
        case ("$schema", _, _), ("$id", _, _), ("$defs", _, _), ("description", _, _): return true
        case ("$ref", .string(let ref), _):
            let parts = ref.split(separator: "#", omittingEmptySubsequences: false)
            let target =
                parts[0].isEmpty
                ? file : file.deletingLastPathComponent().appending(path: parts[0]).standardized
            var schema = try read(target)
            for key in parts.dropFirst().joined().split(separator: "/") {
                guard case .object(let object) = schema, let next = object[String(key)] else {
                    throw StoreError.damaged("no \(ref)")
                }
                schema = next
            }
            return try accepts(value, schema, in: target)
        case ("type", .string(let type), _):
            return switch (type, value) {
            case ("object", .object), ("array", .array), ("string", .string), ("number", .number),
                ("boolean", .bool):
                true
            case ("integer", .number(let number)): number == number.rounded()
            default: false
            }
        case ("enum", .array(let values), _): return values.contains(value)
        case ("const", _, _): return rule == value
        case ("format", .string("date"), .string(let text)): return Day(text) != nil
        case ("format", .string("date-time"), .string(let text)): return Moment(text) != nil
        case ("exclusiveMinimum", .number(let limit), .number(let number)): return number > limit
        case ("minimum", .number(let limit), .number(let number)): return number >= limit
        case ("maximum", .number(let limit), .number(let number)): return number <= limit
        case ("pattern", .string(let pattern), .string(let text)): return try text.contains(Regex(pattern))
        case ("minItems", .number(let limit), .array(let items)): return Double(items.count) >= limit
        case ("items", _, .array(let items)): return try items.allSatisfy { try accepts($0, rule, in: file) }
        case ("required", .array(let keys), .object(let object)):
            return keys.allSatisfy { object[String(json: $0)!] != nil }
        case ("dependentRequired", .object(let needs), .object(let object)):
            return needs.allSatisfy { key, needed in
                object[key] == nil || [String](json: needed)!.allSatisfy { object[$0] != nil }
            }
        case ("properties", .object(let properties), .object(let object)):
            return try object.allSatisfy { key, item in
                try properties[key].map { try accepts(item, $0, in: file) } ?? true
            }
        case ("additionalProperties", _, .object(let object)):
            var known: Set<String> = []
            if case .object(let properties) = rules["properties"] { known = Set(properties.keys) }
            let others = object.filter { !known.contains($0.key) }
            if rule == .bool(false) { return others.isEmpty }
            return try others.values.allSatisfy { try accepts($0, rule, in: file) }
        case ("propertyNames", _, .object(let object)):
            return try object.keys.allSatisfy { try accepts(.string($0), rule, in: file) }
        case ("oneOf", .array(let options), _):
            return try options.filter { try accepts(value, $0, in: file) }.count == 1
        case ("format", .string("date"), _), ("format", .string("date-time"), _), ("exclusiveMinimum", _, _),
            ("minimum", _, _),
            ("maximum", _, _), ("pattern", _, _), ("items", _, _), ("required", _, _),
            ("minItems", _, _),
            ("dependentRequired", _, _), ("properties", _, _), ("additionalProperties", _, _),
            ("propertyNames", _, _):
            return true  // Says nothing about a value of another type.
        default: throw StoreError.damaged("unknown keyword \(keyword)")
        }
    }
}

/// The value with one change somewhere in it: a field left out or added, or a value replaced.
private func changed(_ value: JSON) -> [JSON] {
    let others =
        [
            "null", "true", "-1", "0", "1.5", "11", "1000", #""""#, #""Not a name!""#, #""2026-03-09""#, "[]",
            "{}",
            "[1]", #"{"zz":1}"#, #""a\u0000""#, #""mistake""#, #""passed""#, #""doctor""#, #""withdrawn""#,
            #""ride""#, #""issue_closed""#, #""2026-02-30""#,
            #""2026-03-02T25:00:00.000Z""#,
        ].map(json) + [.number(1e20)]
    switch value {
    case .object(let object):
        var results = others
        for key in object.keys {
            results.append(.object(object.filter { $0.key != key }))
            results += changed(object[key]!).map { .object(object.merging([key: $0]) { $1 }) }
        }
        results.append(.object(object.merging(["zz_unknown": .number(1)]) { $1 }))
        return results
    case .array(let items):
        return others
            + items.indices.flatMap { index in
                changed(items[index]).map { item in
                    var copy = items
                    copy[index] = item
                    return .array(copy)
                }
            }
    default: return others
    }
}

@Test(arguments: Kind.allCases) func schemaAndCodeAcceptTheSameBodies(kind: Kind) throws {
    let checker = SchemaChecker()
    let file = "kinds/\(kind.rawValue).\(kind.schema).json"
    let samples = Samples.all.filter { type(of: $0).kind == kind }.map(\.json)
    #expect(!samples.isEmpty)
    for body in samples {
        #expect(try checker.accepts(body, file))
        for other in changed(body) {
            let codeAccepts = (try? kind.body.read(other).json.text) == other.text
            #expect(try checker.accepts(other, file) == codeAccepts, "\(kind): \(other.text)")
        }
    }
}

@Test func exportMatchesItsSchema() throws {
    let store = try TestFolder().store()
    try Samples.fill(store)
    let file = try JSON(parsing: store.export(withReadings: true))
    #expect(try SchemaChecker().accepts(file, "export.json"))
    guard case .object(let fields) = file, case .array(let records) = fields["records"] else { return }
    #expect(records.count == Samples.all.count + 3)
    for record in records {
        for other in changed(record).filter({ $0 != record }) {
            // A body is checked above, and some IDs have to match it, which no schema can say.
            guard case .object(let a) = record, case .object(let b) = other, a["body"] == b["body"],
                a["id"] == b["id"], a["edited_at"] == b["edited_at"], a["kind"] == b["kind"]
            else { continue }
            let codeAccepts = (try? Record(json: other)) != nil
            let schemaAccepts = try SchemaChecker().accepts(other, "record.json")
            #expect(schemaAccepts || !codeAccepts, "\(other.text)")
        }
    }
}

@Test(arguments: Kind.allCases) func onlySomeKindsCanBeDeleted(kind: Kind) throws {
    let gone = Record(
        kind: kind, id: .new(), editedAt: moment("02T07:00"), deviceID: Samples.device, body: nil)
    let codeAccepts = (try? Record(json: gone.json)) != nil
    #expect(codeAccepts == (kind.body.rule == .latest))
    #expect(try SchemaChecker().accepts(gone.json, "record.json") == codeAccepts)

    // Nothing is deleted and there at once.
    guard case .object(var both) = gone.json else { return }
    both["body"] = Samples.all.first { type(of: $0).kind == kind }!.json
    #expect(throws: StoreError.self) { try Record(json: .object(both)) }
    #expect(try !SchemaChecker().accepts(.object(both), "record.json"))
    both["deleted"] = nil
    #expect(try SchemaChecker().accepts(.object(both), "record.json"))
}
