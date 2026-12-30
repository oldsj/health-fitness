#if DEBUG
    import Core
    import Foundation

    /// A view of the answers from Core for one exercise, distance or jump method.
    struct ProgressCard: Identifiable {
        let key: RecordKey
        let rows: [DemoResult]
        var bestID: String?
        var change: Change?
        var next: String?
        var start = false
        var estimates: [String: Double] = [:]
        var repBests: [RepBest] = []
        var status: [String: RunResult.Status] = [:]

        var id: RecordKey { key }
        var best: DemoResult? { rows.first { $0.id == bestID } }
        var frequency: Int {
            let days = RecordConfig().recentDays
            return rows.count { RecordHistory.today.days(since: $0.day) < days }
        }

        var lately: String? {
            if start { return "Your starting point" }
            guard let change else { return nil }
            let month = change.earlierDay.date.formatted(.dateTime.month(.wide))
            switch change.verdict {
            case .aboutTheSame: return "About the same"
            case .lower:
                return key.event.distance == nil ? "Lower than in \(month)" : "Slower than in \(month)"
            case .better:
                let word = key.event.distance != nil ? "faster" : key.event.isLift ? "higher" : "farther"
                return "\(change.wholePercent)% \(word) since \(month)"
            }
        }

        var sentence: String {
            guard let lately else {
                return best.map { "Your best was \($0.value) on \($0.day.shortText())." } ?? "No best yet."
            }
            guard let change else { return lately + "." }
            let what =
                key.event.isLift ? "Your estimated max" : key.event == .jump ? "Your jump" : "Your time"
            if change.verdict == .aboutTheSame { return "\(what) is about the same." }
            return "\(what) is \(lately.lowercasedFirst)."
        }

        var question: DemoResult? {
            rows.first { if case .asks = status[$0.id] { return true } else { return false } }
        }

        func detail(_ row: DemoResult) -> String {
            if row.answer == false { return "Not a record" }
            switch status[row.id] {
            case .notARecord: return "Not a record"
            case .replaced: return "Using your time"
            case .impossible: return "Check the time"
            case .asks: return "Waiting for you"
            default: return bestID == row.id ? "Best" : ""
            }
        }

        var points: [DemoResult] {
            rows.filter { row in
                if key.event.isLift { return estimates[row.id] != nil }
                return key.event == .jump || status[row.id] == .counts
            }
        }

        func value(_ row: DemoResult) -> Double { estimates[row.id] ?? Double(row.milli) / 1000 }

        func label(_ value: Double) -> String {
            if key.event.distance != nil { return clock(Int(value.rounded())) }
            return value.formatted(.number.precision(.fractionLength(0...1)))
        }

        func reading(_ row: DemoResult) -> String {
            guard let estimate = estimates[row.id] else { return row.value }
            return "\(label(estimate)) kg from \(row.value)"
        }
    }

    extension ResultMethod {
        var label: String {
            switch self {
            case .race: "Race"
            case .handTimed: "Timed by hand"
            case .watch: "From your watch"
            case .treadmill: "Treadmill"
            case .tape: "Tape"
            case .wallReach: "Reach on a wall"
            case .mat: "Mat"
            case .phoneApp: "Phone app"
            case .ownVideo: "Video"
            case .lifted: "Lifted"
            case .other: "Other"
            }
        }
    }

    extension RecordLine {
        func text(for row: DemoResult) -> String {
            let value: String
            switch result {
            case .lift(let mark): value = "\(counted(mark.reps, "rep")) at \(mark.weight.text)"
            case .run(let time): value = "\(row.event.rawValue) in \(clock(time.milliseconds / 1000))"
            case .jump(let jump): value = "\(number(jump.milli)) \(jump.unit.rawValue)"
            }
            switch kind {
            case .newBest: return "New best: \(value)"
            case .bestInAYear: return "Best in a year: \(value)"
            case .startingPoint: return "Your starting point"
            case .firstAtDistance: return "First \(row.event.rawValue) here"
            }
        }
    }
#endif
