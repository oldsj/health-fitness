#if DEBUG
    import Design
    import Foundation

    /// Invented people and weeks, to show every screen without real data. Only in debug builds, and
    /// only when the app is launched with an argument:
    ///
    ///     -demo race|strength|starting|back|two|six    whose plan
    ///     -nights short                                short nights, so today is easier
    ///     -step open|done|skipped|finished             how far today, or the week, is
    ///     -screen today|week                           phone only
    ///     -play YES                                    phone only: after two seconds the workout is saved
    enum DemoPlan: String, CaseIterable, Identifiable {
        case race, strength, starting, back, two, six

        var id: Self { self }
        var name: String {
            switch self {
            case .race: "10K race"
            case .strength: "Strength only"
            case .starting: "Getting started"
            case .back: "Coming back"
            case .two: "Two days"
            case .six: "Six days"
            }
        }

        var days: [DayPiece] {
            switch self {
            case .race:
                [
                    DayPiece(.monday, .lift, minutes: 40), DayPiece(.tuesday, .easyRun, minutes: 30),
                    DayPiece(.wednesday, .hardRun, minutes: 40), DayPiece(.thursday, .lift, minutes: 40),
                    DayPiece(.friday, .longRun, minutes: 70), DayPiece(.saturday, .rest),
                    DayPiece(.sunday, .rest),
                ]
            case .strength:
                [
                    DayPiece(.monday, .lift, minutes: 35), DayPiece(.wednesday, .lift, minutes: 35),
                    DayPiece(.friday, .lift, minutes: 35),
                ]
            case .starting:
                [
                    DayPiece(.monday, .walk, minutes: 20),
                    DayPiece(.wednesday, .lift, title: "Light lift", minutes: 12),
                    DayPiece(.friday, .walk, minutes: 20), DayPiece(.sunday, .walk, minutes: 20),
                ]
            case .back:
                [
                    DayPiece(.monday, .ride, title: "Easy ride", minutes: 20),
                    DayPiece(.tuesday, .lift, minutes: 25),
                    DayPiece(.thursday, .ride, title: "Easy ride", minutes: 20),
                    DayPiece(.friday, .walk, minutes: 20),
                    DayPiece(.sunday, .ride, title: "Easy ride", minutes: 20),
                ]
            case .two:
                [DayPiece(.tuesday, .walk, minutes: 20), DayPiece(.saturday, .lift, minutes: 15)]
            case .six:
                DemoPlan.back.days + [DayPiece(.wednesday, .walk, minutes: 20)]
            }
        }

        /// Which of the days is today.
        var now: Int {
            switch self {
            case .strength, .two: 1
            case .race, .starting, .back, .six: 2
            }
        }

        /// Why today is what it is, when nothing had to change.
        var reason: String {
            switch self {
            case .race: "Tuesday was easy, so today is the hard run."
            case .strength: "A day off after Monday's lift, so today you lift again."
            case .starting: "Short and easy, as planned."
            case .back: "Easy, because you are coming back."
            case .two: "Your second day this week."
            case .six: "An easy walk between two rides."
            }
        }

        /// What today turns into after short nights.
        var easier: (kind: PieceKind, minutes: Int?) {
            switch self {
            case .race: (.easyRun, 20)
            case .strength, .starting, .two: (.rest, nil)
            case .back, .six: (.walk, 10)
            }
        }
    }

    struct Demo {
        enum Step: String { case open, done, skipped, finished }

        var plan: DemoPlan { didSet { step = .open } }
        var hasShortNights: Bool { didSet { step = .open } }
        var step: Step

        /// Nil without the launch argument, and then the app has nothing to show.
        init?(_ arguments: UserDefaults = .standard) {
            guard let plan = arguments.string(forKey: "demo").flatMap(DemoPlan.init) else { return nil }
            self.plan = plan
            hasShortNights = arguments.string(forKey: "nights") == "short"
            step = arguments.string(forKey: "step").flatMap(Step.init) ?? .open
        }

        /// The weekday of today, whatever today turned into.
        var today: Weekday { WeekPiece(days: plan.days).days[plan.now].weekday }

        var reason: String { change(of: "today") ?? plan.reason }
        /// Rides and walks are started in Apple's Workout app.
        var startsHere: Bool { week.today.map { ![.ride, .walk].contains($0.kind) } ?? false }
        var next: String { startsHere ? "Ready on your watch" : "Start it in the Workout app" }
        /// The same for the week, only if a day changed.
        var change: String? { change(of: today.name) }

        private func change(of day: String) -> String? {
            guard hasShortNights else { return nil }
            return "Four short nights, so \(day) is \(plan.easier.kind == .rest ? "a rest day" : "easy")."
        }

        var week: WeekPiece {
            var days = WeekPiece(days: plan.days).days
            if hasShortNights {
                let easier = plan.easier
                let kind = days[plan.now].kind
                days[plan.now] = DayPiece(
                    today, easier.kind, minutes: easier.minutes, insteadOf: kind == easier.kind ? nil : kind)
            }
            for index in days.indices {
                if step == .finished || index < plan.now {
                    days[index].state = .done
                } else if index == plan.now {
                    switch step {
                    case .open: days[index].state = days[index].kind == .rest ? .done : .today
                    case .done, .finished: days[index].state = .done
                    case .skipped: days[index].state = .skipped
                    }
                }
            }
            return WeekPiece(days: days)
        }
    }
#endif
