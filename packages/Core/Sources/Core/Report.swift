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
    /// The user's local day when they said that a doctor allows easy training and nothing more. Only an emergency
    /// sign has it, and it stays on. A version of the app that doesn't know this sees a sign that nobody cleared.
    public var easyOnlySince: LocalDate?

    public init(at: Date, deviceID: String, cleared: Clearing? = nil, easyOnlySince: LocalDate? = nil) {
        self.at = at
        self.deviceID = deviceID
        self.cleared = cleared
        self.easyOnlySince = easyOnlySince
    }

    var isMistake: Bool { cleared?.reason == .mistake }

    /// Called a mistake on the day it was reported or the next. Later on, a mis-tap and a sore
    /// spot that feels fine again look the same.
    ///
    /// - Parameter day: The day it was reported for. One that was added to an older day counts
    ///   from when it was added.
    func wasMistap(reportedOn day: LocalDate) -> Bool {
        guard isMistake, let cleared else { return false }
        return cleared.day <= day.adding(days: 1) || cleared.at.timeIntervalSince(at) < 24 * 3_600
    }
}

extension [Report] {
    /// One entry for each report, from every copy of it.
    func merged() -> [Report] {
        // A report with nothing cleared is the same value in every copy.
        let copies = Dictionary(grouping: self) { Report(at: $0.at, deviceID: $0.deviceID) }
        let merged = copies.map { report, copies in
            var report = report
            report.cleared = copies.reduce(nil) { .stronger($0, $1.cleared) }
            report.easyOnlySince = copies.compactMap(\.easyOnlySince).min()
            return report
        }
        return merged.sorted { ($0.at, $0.deviceID) < ($1.at, $1.deviceID) }
    }
}

extension [PainSign: [Report]] {
    /// The signs that are on, with the latest report of each. Only a mis-tap takes a sign back:
    /// it doesn't end because it passed, and a doctor's OK is a `Visit`.
    func on(reportedOn day: LocalDate) -> [PainSign: Date] {
        compactMapValues { $0.merged().filter { !$0.wasMistap(reportedOn: day) }.map(\.at).max() }
    }
}
