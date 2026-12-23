import Foundation

/// One night's sleep from one source. This is the only definition of a night: use
/// `SleepNight.nights` wherever something has to be put on a night.
public struct SleepNight: Hashable, Sendable {
    /// The local date of waking up.
    public let day: LocalDate
    /// The time zone at the wake time.
    public let timeZone: TimeZone
    public let source: SampleSource
    /// The times asleep, in order and without overlap. Never empty.
    public let asleep: [ClosedRange<Date>]
    /// HRV readings count from `start` until here.
    public let readingsEnd: Date

    /// The first moment asleep.
    public var start: Date { asleep[0].lowerBound }
    /// The last moment asleep.
    public var end: Date { asleep[asleep.count - 1].upperBound }
    public var hoursAsleep: Double { asleep.hours }

    /// The night of each day that has one, oldest first.
    ///
    /// The longest session that ends on a day is its night. If a preferred source, such as
    /// the watch, recorded the same night, its session is used instead. Sources never mix.
    public static func nights(
        from segments: [SleepSegment], config: RecoveryConfig = RecoveryConfig()
    ) -> [SleepNight] {
        let sessions = Dictionary(grouping: segments, by: \.source).values
            .flatMap { sessions(ofOneSource: $0, config: config) }
        return Dictionary(grouping: sessions, by: \.day).values
            .compactMap { sameDay in
                sameDay.max { isLess($0, $1, config) }.flatMap { longest in
                    sameDay
                        .filter { $0.start < longest.end && longest.start < $0.end }
                        .min { a, b in
                            a.source == b.source
                                ? isLess(b, a, config) : config.rank(a.source) < config.rank(b.source)
                        }
                }
            }
            .sorted { $0.day < $1.day }
    }

    /// Less time asleep. A tie goes to the later session, then to the preferred source.
    private static func isLess(_ a: SleepNight, _ b: SleepNight, _ config: RecoveryConfig) -> Bool {
        if a.hoursAsleep != b.hoursAsleep { return a.hoursAsleep < b.hoursAsleep }
        if a.end != b.end { return a.end < b.end }
        return config.rank(b.source) < config.rank(a.source)
    }

    private static func sessions(
        ofOneSource segments: [SleepSegment], config: RecoveryConfig
    ) -> [SleepNight] {
        var sessions: [(asleep: [ClosedRange<Date>], timeZone: TimeZone)] = []
        for segment in segments.filter({ $0.stage.isAsleep && $0.start < $0.end })
            .sorted(by: { ($0.start, $0.end) < ($1.start, $1.end) })
        {
            let range = segment.start...segment.end
            guard let session = sessions.last, let last = session.asleep.last,
                segment.start.timeIntervalSince(last.upperBound) <= config.sessionGapHours * 3_600
            else {
                sessions.append(([range], segment.timeZone))
                continue
            }
            let index = sessions.count - 1
            if segment.start > last.upperBound {
                sessions[index].asleep.append(range)
            } else if segment.end > last.upperBound {
                sessions[index].asleep[session.asleep.count - 1] = last.lowerBound...segment.end
            }
            if segment.end > last.upperBound { sessions[index].timeZone = segment.timeZone }
        }
        return sessions.indices.compactMap { index in
            let (asleep, timeZone) = sessions[index]
            guard let end = asleep.last?.upperBound, let wake = LocalMoment(end, in: timeZone) else {
                return nil
            }
            var readingsEnd = end.addingTimeInterval(max(0, config.wakeGraceMinutes) * 60)
            if index + 1 < sessions.count {
                readingsEnd = min(readingsEnd, sessions[index + 1].asleep[0].lowerBound)
            }
            return SleepNight(
                day: wake.day, timeZone: timeZone, source: segments[0].source, asleep: asleep,
                readingsEnd: readingsEnd)
        }
    }
}

extension [ClosedRange<Date>] {
    fileprivate var hours: Double {
        reduce(0) { $0 + $1.upperBound.timeIntervalSince($1.lowerBound) } / 3_600
    }
}
