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
    /// Another source has much more sleep for the same night, so this one missed part of it,
    /// for example because the watch ran out of power.
    public private(set) var missedSleep = false
    /// Other sleep that ended on the same day, from one source. 0 if none was recorded: a nap
    /// the watch missed can only make a day easier.
    public private(set) var napHours = 0.0

    /// The first moment asleep.
    public var start: Date { asleep[0].lowerBound }
    /// The last moment asleep.
    public var end: Date { asleep[asleep.count - 1].upperBound }
    /// `nil` if the source missed part of the night. Unknown is not a short night.
    public var hoursAsleep: Double? { missedSleep ? nil : recordedHours }
    /// What the source recorded, even if it missed part of the night.
    var recordedHours: Double { asleep.hours }

    /// The night of each day that has one, oldest first.
    ///
    /// The longest session that ends on a day is its night. If a preferred source, such as
    /// the watch, recorded the same night, its session is used instead. Sources never mix.
    /// A short session later in the day is a nap, so a day may have sleep but no night. Naps are
    /// kept with the night of their day.
    public static func nights(
        from segments: [SleepSegment], config: RecoveryConfig = RecoveryConfig()
    ) -> [SleepNight] {
        let sessions = Dictionary(grouping: segments, by: \.source).values
            .flatMap { Self.sessions(ofOneSource: $0, config: config) }
        let nights = sessions.filter { $0.isNight(config) }
        return Dictionary(grouping: nights, by: \.day).values
            .compactMap { sameDay -> SleepNight? in
                guard let longest = sameDay.max(by: { isLess($0, $1, config) }),
                    var night = sameDay.filter({ $0.overlaps(longest) }).min(by: { a, b in
                        a.source == b.source
                            ? isLess(b, a, config) : config.rank(a.source) < config.rank(b.source)
                    })
                else { return nil }
                night.missedSleep = sessions.contains {
                    $0.source != night.source && $0.overlaps(night)
                        && $0.recordedHours - night.recordedHours >= config.missedSleepHours
                }
                let naps = sessions.filter { $0.day == night.day && !$0.overlaps(night) }
                let source = naps.map(\.source).min { config.rank($0) < config.rank($1) }
                night.napHours = naps.filter { $0.source == source }.reduce(0) { $0 + $1.recordedHours }
                return night
            }
            .sorted { $0.day < $1.day }
    }

    private func isNight(_ config: RecoveryConfig) -> Bool {
        guard recordedHours < config.minNightHours else { return true }
        return LocalMoment(end, in: timeZone).map { $0.hour < config.shortNightEndsBeforeHour } ?? false
    }

    private func overlaps(_ other: SleepNight) -> Bool { start < other.end && other.start < end }

    /// Less time asleep. A tie goes to the later session, then to the preferred source.
    private static func isLess(_ a: SleepNight, _ b: SleepNight, _ config: RecoveryConfig) -> Bool {
        if a.recordedHours != b.recordedHours { return a.recordedHours < b.recordedHours }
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
