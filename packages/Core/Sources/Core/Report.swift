import Foundation

/// One time the user reported something that stays until it is cleared: a pain sign, being ill,
/// or an emergency sign.
///
/// Two devices can report the same thing without knowing of each other. It is on while any report
/// isn't cleared, and each one is cleared by itself, so a correction never clears a report the
/// user wasn't shown.
public struct Report: Hashable, Codable, Sendable {
    public struct Clearing: Hashable, Codable, Sendable {
        public enum Reason: String, Hashable, Codable, Sendable, CaseIterable {
            /// It was never true, so it counts as never reported.
            case mistake
            case passed
            /// The user confirmed that a doctor says it's OK.
            case doctor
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
    }

    public var at: Date
    public var deviceID: String
    /// Every clearing there is, because devices can clear it for different reasons. What each
    /// reason ends depends on what was reported.
    public var clearings: [Clearing]

    public init(at: Date, deviceID: String, cleared: Clearing? = nil) {
        self.at = at
        self.deviceID = deviceID
        clearings = cleared.map { [$0] } ?? []
    }

    var isMistake: Bool { clearings.contains { $0.reason == .mistake } }

    /// The first day it was cleared for one of these reasons.
    func clearedOn(_ reasons: Set<Clearing.Reason>) -> LocalDate? {
        clearings.filter { reasons.contains($0.reason) }.map(\.day).min()
    }
}

extension [Report] {
    /// One entry for each report, with the clearings from every copy of it.
    func merged() -> [Report] {
        // A report with nothing cleared is the same value in every copy.
        let copies = Dictionary(grouping: self) { Report(at: $0.at, deviceID: $0.deviceID) }
        let merged = copies.map { report, copies in
            var report = report
            report.clearings = Set(copies.flatMap(\.clearings)).sorted {
                ($0.at, $0.day, $0.reason.rawValue) < ($1.at, $1.day, $1.reason.rawValue)
            }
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
