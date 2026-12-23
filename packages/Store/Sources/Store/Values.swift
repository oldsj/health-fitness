import Core
import CryptoKit
import Foundation

/// A type that can be one field of a record.
public protocol FieldValue: Sendable {
    /// `nil` if the JSON is anything but exactly what `json` would give.
    init?(json: JSON)
    var json: JSON { get }
}

/// A field that is an object with fields of its own.
public protocol FieldGroup: FieldValue {
    static var keys: Set<String> { get }
    init(_ fields: Fields) throws
}

extension FieldGroup {
    public init?(json: JSON) {
        guard let fields = Fields(json, keys: Self.keys), let value = try? Self(fields) else { return nil }
        self = value
    }
}

/// An instant in UTC, to the millisecond, written as `2026-03-01T06:30:00.123Z`.
public struct Moment: Hashable, Comparable, Sendable, FieldValue {
    /// Since 1970. From 1970 to 9999, so the text always has the same length and sorts by time.
    public let milliseconds: Int64

    private static let last: Int64 = 253_402_300_799_999

    /// A date outside 1970 to 9999 becomes the nearest one inside.
    public init(_ date: Date) {
        let value = (date.timeIntervalSince1970 * 1000).rounded(.down)
        milliseconds = Int64(min(max(value, 0), Double(Self.last)))
    }

    private init(milliseconds: Int64) {
        self.milliseconds = min(milliseconds, Self.last)
    }

    public init?(_ text: String) {
        guard text.utf8.count == 24, let thousandths = Int64(text.dropFirst(20).prefix(3)),
            let date = try? Date(text.prefix(19) + "Z", strategy: .iso8601)
        else { return nil }
        milliseconds = Int64(date.timeIntervalSince1970) * 1000 + thousandths
        guard milliseconds >= 0, self.text == text else { return nil }
    }

    public var date: Date { Date(timeIntervalSince1970: Double(milliseconds) / 1000) }

    public var text: String {
        let seconds = Date(timeIntervalSince1970: Double(milliseconds / 1000)).formatted(.iso8601)
        let thousandths = String(milliseconds % 1000)
        return seconds.dropLast() + "." + String(repeating: "0", count: 3 - thousandths.count)
            + thousandths + "Z"
    }

    /// The next moment there is. An edit is always later than the version it was made on, even if
    /// the clock was set back or the other device's clock is ahead.
    var next: Moment { Moment(milliseconds: milliseconds + 1) }

    public static func < (a: Moment, b: Moment) -> Bool { a.milliseconds < b.milliseconds }

    public init?(json: JSON) {
        guard case .string(let text) = json else { return nil }
        self.init(text)
    }
    public var json: JSON { .string(text) }
}

/// The user's local calendar day, written as `2026-03-01`.
public struct Day: Hashable, Comparable, Sendable, FieldValue {
    public let date: LocalDate

    public init(_ date: LocalDate) { self.date = date }

    public init?(_ text: String) {
        guard let date = LocalDate(text) else { return nil }
        self.date = date
    }

    public var text: String {
        func padded(_ number: Int, _ width: Int) -> String {
            let digits = String(number)
            return String(repeating: "0", count: width - digits.count) + digits
        }
        return "\(padded(date.year, 4))-\(padded(date.month, 2))-\(padded(date.day, 2))"
    }

    var isMonday: Bool {
        date.days(since: LocalDate(year: 2024, month: 1, day: 1)!) % 7 == 0
    }

    public static func < (a: Day, b: Day) -> Bool { a.date < b.date }

    public init?(json: JSON) {
        guard case .string(let text) = json else { return nil }
        self.init(text)
    }
    public var json: JSON { .string(text) }
}

/// A UUID in lower case. It says nothing about the record it names.
public struct RecordID: Hashable, Comparable, Sendable, FieldValue {
    public let text: String

    public init(_ uuid: UUID) { text = uuid.uuidString.lowercased() }

    public init?(_ text: String) {
        guard let uuid = UUID(uuidString: text), uuid.uuidString.lowercased() == text else { return nil }
        self.text = text
    }

    public static func new() -> RecordID { RecordID(UUID()) }

    /// The same parts give the same ID on every device, so two devices that record the same thing
    /// write to one record. Hashed, so an ID never spells out a body part.
    static func made(from parts: String...) -> RecordID {
        let text = parts.map { "\($0.utf8.count):\($0)" }.joined()
        var bytes = Array(SHA256.hash(data: Data(text.utf8)).prefix(16))
        bytes[6] = bytes[6] & 0x0F | 0x80  // UUID version 8: made by the app's own rule.
        bytes[8] = bytes[8] & 0x3F | 0x80
        return RecordID(bytes.withUnsafeBytes { UUID(uuid: $0.loadUnaligned(as: uuid_t.self)) })
    }

    public static func < (a: RecordID, b: RecordID) -> Bool { a.text < b.text }

    public init?(json: JSON) {
        guard case .string(let text) = json else { return nil }
        self.init(text)
    }
    public var json: JSON { .string(text) }
}

/// An answer with the time it was given, so that each answer in a record merges by itself.
public struct Stamped<Value: FieldValue & Hashable>: Hashable, FieldGroup {
    public let value: Value
    public let at: Moment
    public let deviceID: RecordID

    init(_ value: Value, at: Moment, deviceID: RecordID) {
        self.value = value
        self.at = at
        self.deviceID = deviceID
    }

    public static var keys: Set<String> { ["value", "at", "device_id"] }
    public init(_ fields: Fields) throws {
        value = try fields.need("value")
        at = try fields.need("at")
        deviceID = try fields.need("device_id")
    }
    public var json: JSON {
        .object(["value": value.json, "at": at.json, "device_id": deviceID.json])
    }

    func later(_ other: Self) -> Self {
        (at, deviceID, value.json.text) < (other.at, other.deviceID, other.value.json.text) ? other : self
    }
}

/// Something that stays until it is taken back: a pain sign, being ill, an emergency sign.
///
/// Taking it back covers only the reports the user could see at the time. A report from another
/// device that arrives later still counts.
public struct Flag: Hashable, FieldGroup {
    public enum Reason: String, FieldValue, CaseIterable {
        /// It was never true. Everything is worked out as if it had not been reported.
        case mistake
        case passed
        /// The user confirmed that a doctor says it's OK.
        case doctor
    }

    public struct Clearing: Hashable, FieldGroup {
        /// Covers reports up to this moment.
        public let through: Moment
        public let at: Moment
        /// The user's local day when they said so.
        public let on: Day
        public let reason: Reason

        init(through: Moment, at: Moment, on: Day, reason: Reason) {
            self.through = through
            self.at = at
            self.on = on
            self.reason = reason
        }

        public static let keys: Set = ["through", "at", "on", "reason"]
        public init(_ fields: Fields) throws {
            through = try fields.need("through")
            at = try fields.need("at")
            on = try fields.need("on")
            reason = try fields.need("reason")
        }
        public var json: JSON {
            .object(["through": through.json, "at": at.json, "on": on.json, "reason": reason.json])
        }

        func later(_ other: Self) -> Self {
            (through, at, on, reason.rawValue) < (other.through, other.at, other.on, other.reason.rawValue)
                ? other : self
        }
    }

    /// When it was last reported.
    public let reportedAt: Moment
    public let cleared: Clearing?

    public var isOn: Bool { cleared.map { reportedAt > $0.through } ?? true }

    init(reportedAt: Moment, cleared: Clearing? = nil) {
        self.reportedAt = reportedAt
        self.cleared = cleared
    }

    public static let keys: Set = ["reported_at", "cleared"]
    public init(_ fields: Fields) throws {
        reportedAt = try fields.need("reported_at")
        cleared = try fields.maybe("cleared")
    }
    public var json: JSON { .fields(["reported_at": reportedAt.json, "cleared": cleared?.json]) }

    func merged(with other: Flag) -> Flag {
        let clearings = [cleared, other.cleared].compactMap(\.self)
        return Flag(
            reportedAt: max(reportedAt, other.reportedAt),
            cleared: clearings.dropFirst().reduce(clearings.first) { $0?.later($1) })
    }

    /// Reported again. It wins over a clearing that is already there.
    func reported(at moment: Moment) -> Flag {
        Flag(reportedAt: max(moment, reportedAt, cleared?.through.next ?? moment), cleared: cleared)
    }

    func clearing(through: Moment, at: Moment, on: Day, reason: Reason) -> Flag {
        let new = Clearing(through: through, at: at, on: on, reason: reason)
        return Flag(reportedAt: reportedAt, cleared: cleared?.later(new) ?? new)
    }

    /// The last moment in it, which its record can't be older than.
    var last: Moment { max(reportedAt, cleared?.at ?? reportedAt, cleared?.through ?? reportedAt) }
}

/// Signs by name.
public typealias Signs = [String: Flag]

extension [String: Flag] {
    /// The signs that count now.
    public var on: Set<String> { Set(filter(\.value.isOn).keys) }

    func merged(with other: Signs) -> Signs { merging(other) { $0.merged(with: $1) } }

    /// Applies what the user changed. `shown` is what they were looking at, so a sign they never
    /// saw is kept.
    func edited(to wanted: Set<String>, shown: Signs, at: Moment, on: Day) -> Signs {
        var signs = self
        for name in wanted where !shown.on.contains(name) {
            signs[name] = signs[name]?.reported(at: at) ?? Flag(reportedAt: at)
        }
        for name in shown.on.subtracting(wanted) {
            signs[name] = signs[name]?.clearing(
                through: shown[name]!.reportedAt, at: at, on: on, reason: .mistake)
        }
        return signs
    }
}

/// The fields of a record's body, read one at a time. An error names the field, never its value.
public struct Fields {
    let values: [String: JSON]

    /// `nil` if it isn't an object or has a key that isn't listed.
    init?(_ json: JSON, keys: Set<String>) {
        guard case .object(let values) = json, keys.isSuperset(of: values.keys) else { return nil }
        self.values = values
    }

    func need<Value: FieldValue>(_ key: String) throws -> Value {
        guard let json = values[key], let value = Value(json: json) else { throw StoreError.damaged(key) }
        return value
    }

    /// A field that isn't known is left out. It is never null.
    func maybe<Value: FieldValue>(_ key: String) throws -> Value? {
        guard let json = values[key] else { return nil }
        guard let value = Value(json: json) else { throw StoreError.damaged(key) }
        return value
    }
}

extension JSON: FieldValue {
    public init?(json: JSON) { self = json }
    public var json: JSON { self }

    /// An object without the fields that are `nil`.
    static func fields(_ values: [String: JSON?]) -> JSON { .object(values.compactMapValues(\.self)) }
}

extension String: FieldValue {
    public init?(json: JSON) {
        // SQLite would cut the text at a NUL.
        guard case .string(let text) = json, !text.utf8.contains(0) else { return nil }
        self = text
    }
    public var json: JSON { .string(self) }

    /// A name such as `limp_walking`. Names of signs, areas, questions and notices belong to the
    /// rules, so storage accepts new ones.
    var isName: Bool { wholeMatch(of: /[a-z][a-z0-9_]{0,63}/) != nil }
}

extension Bool: FieldValue {
    public init?(json: JSON) {
        guard case .bool(let value) = json else { return nil }
        self = value
    }
    public var json: JSON { .bool(self) }
}

extension Double: FieldValue {
    public init?(json: JSON) {
        guard case .number(let value) = json else { return nil }
        self = value
    }
    public var json: JSON { .number(self) }
}

extension Int: FieldValue {
    public init?(json: JSON) {
        guard case .number(let value) = json, let whole = Int(exactly: value) else { return nil }
        self = whole
    }
    public var json: JSON { .number(Double(self)) }
}

extension Array: FieldValue where Element: FieldValue {
    public init?(json: JSON) {
        guard case .array(let items) = json else { return nil }
        let values = items.compactMap(Element.init(json:))
        guard values.count == items.count else { return nil }
        self = values
    }
    public var json: JSON { .array(map(\.json)) }
}

extension Dictionary: FieldValue where Key == String, Value: FieldValue {
    public init?(json: JSON) {
        guard case .object(let items) = json else { return nil }
        let values = items.compactMapValues(Value.init(json:))
        guard values.count == items.count else { return nil }
        self = values
    }
    public var json: JSON { .object(mapValues(\.json)) }
}

extension FieldValue where Self: RawRepresentable, RawValue == String {
    public init?(json: JSON) {
        guard case .string(let text) = json else { return nil }
        self.init(rawValue: text)
    }
    public var json: JSON { .string(rawValue) }
}
