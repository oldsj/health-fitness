import Foundation

/// One time the user reported something that stays until it is cleared: a pain sign, being ill,
/// or an emergency sign.
///
/// Two devices can report the same thing without knowing of each other. It is on while any report
/// isn't cleared, and each one is cleared by itself, so a correction never clears a report the
/// user wasn't shown.
public struct Report: Hashable, Codable, Sendable {
    public struct Clearing: Hashable, Codable, Sendable {
        public enum Reason: String, Hashable, Codable, Sendable, CaseIterable, Comparable {
            /// It was never true, so it counts as never reported.
            case mistake
            case passed
            /// The user confirmed that a doctor says it's OK.
            case doctor

            public static func < (a: Reason, b: Reason) -> Bool {
                allCases.firstIndex(of: a)! < allCases.firstIndex(of: b)!
            }
        }

        public var reason: Reason
        /// The user's local day when they said so.
        public var day: LocalDate
        public var at: Date

        public init(_ reason: Reason, day: LocalDate, at: Date) {
            self.reason = reason
            self.day = day
            self.at = at
        }

        /// If two devices cleared the same report, a doctor's OK stays before "it has passed", and
        /// that before a mistake. Of the same kind, the first. Storage does the same.
        static func stronger(_ a: Clearing?, _ b: Clearing?) -> Clearing? {
            guard let a, let b else { return a ?? b }
            return (a.reason, b.at, b.day) < (b.reason, a.at, a.day) ? b : a
        }
    }

    public var at: Date
    public var deviceID: String
    /// What each reason ends depends on what was reported.
    public var cleared: Clearing?

    public init(at: Date, deviceID: String, cleared: Clearing? = nil) {
        self.at = at
        self.deviceID = deviceID
        self.cleared = cleared
    }

    var isMistake: Bool { cleared?.reason == .mistake }
}

extension [Report] {
    /// One entry for each report, from every copy of it.
    func merged() -> [Report] {
        // A report with nothing cleared is the same value in every copy.
        let copies = Dictionary(grouping: self) { Report(at: $0.at, deviceID: $0.deviceID) }
        let merged = copies.map { report, copies in
            var report = report
            report.cleared = copies.reduce(nil) { .stronger($0, $1.cleared) }
            return report
        }
        return merged.sorted { ($0.at, $0.deviceID) < ($1.at, $1.deviceID) }
    }
}

extension [PainSign: [Report]] {
    /// The signs that are on, with the latest report of each. Only a mistake takes a sign back:
    /// it doesn't end because it passed, and a doctor's OK is a `Visit`.
    var on: [PainSign: Date] {
        compactMapValues { $0.merged().filter { !$0.isMistake }.map(\.at).max() }
    }
}
