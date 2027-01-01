#if DEBUG
    import AppLogic
    import Core
    import Design
    import SwiftUI

    extension Suggestion.Day {
        var weekday: Weekday { Weekday(rawValue: day.weekday)! }

        /// Some refusals, such as an easy run with hard steps, have no workout
        /// the app can make. It can still name the change to this day alone.
        func refusedChange(in suggestion: Suggestion?) -> String? {
            guard state == .cannot, asked == nil else { return nil }
            return suggestion?.changes.first { $0.days == [day] }?.text
        }

        var verdict: String {
            switch state {
            case .same: "Unchanged"
            case .leftOut: "Left out"
            case .cannot where word == nil: "Not checked"
            case .cannot: "Not possible"
            case .taken: word?.title ?? "Not checked"
            }
        }

        var together: String? {
            guard !goesWith.isEmpty else { return nil }
            let names = ([day] + goesWith).sorted().map { Weekday(rawValue: $0.weekday)!.name }
            return "\(names.formatted(.list(type: .and))) move together."
        }

        func piece(_ workouts: [Core::Workout]?, _ unit: WeekSettings.DistanceUnit, color: Bool = true)
            -> DayPiece
        {
            let workout = workouts?.first
            var piece = DayPiece(weekday, workout?.kind.piece ?? .rest)
            let spoken = [weekday.name, summary(workouts, unit), verdict].joined(separator: ", ")
            piece.preview = .init(
                amount: workouts == nil ? "Open" : workout?.amount(unit), spoken: spoken,
                isOpen: workouts == nil, isColored: color && workouts != nil)
            return piece
        }

        func summary(_ workouts: [Core::Workout]?, _ unit: WeekSettings.DistanceUnit) -> String {
            guard let workouts else { return "Not planned yet" }
            guard !workouts.isEmpty else { return "Rest" }
            return workouts.map { workout in
                [workout.name, workout.amount(unit)].compactMap { $0 }.joined(separator: " · ")
            }.joined(separator: " + ")
        }

        func notes(_ unit: WeekSettings.DistanceUnit) -> [String] {
            var lines = word?.reasons.map(\.line) ?? []
            if case .madeSmaller = word, let asked {
                lines.append("Claude suggested \(summary(asked, unit).lowercased()).")
            }
            if state == .cannot {
                if word == nil { lines.append("This day hasn’t been checked.") }
                if let before { lines.append("Keeps \(summary(before, unit).lowercased()).") }
            }
            if let together { lines.append(together) }
            return lines
        }
    }

    extension Core::Workout {
        fileprivate func amount(_ unit: WeekSettings.DistanceUnit) -> String? {
            if kind == .lift { return nil }
            if let run { return unit.planned(km: run.km) }
            return minutes.map { "\($0) min" }
        }
    }

    struct SuggestionPuzzle: View {
        let days: [Suggestion.Day]
        let unit: WeekSettings.DistanceUnit
        let updated: Bool
        let open: (Suggestion.Day) -> Void
        @Environment(\.accessibilityReduceMotion) private var reduceMotion
        @Environment(\.horizontalSizeClass) private var width
        @State private var settled = false

        var body: some View {
            let week = WeekPiece(days: days.map { $0.piece($0.after, unit, color: $0.state == .taken) })
            Group {
                if updated {
                    ComingWeek(week, isIn: settled || reduceMotion)
                        .onAppear { withAnimation(reduceMotion ? nil : .weekSnap) { settled = true } }
                } else {
                    WeekView(week) { piece in
                        if let day = days.first(where: { $0.weekday == piece.weekday }) { open(day) }
                    }
                    .accessibilityHidden(true)  // The list has the same days and actions, in order.
                }
            }
            .frame(maxWidth: width == .regular ? 280 : 216)
            .frame(maxWidth: .infinity)
        }
    }

    struct SuggestionDayRow: View {
        let day: Suggestion.Day
        let unit: WeekSettings.DistanceUnit
        let updated: Bool
        let refusedChange: String?
        let toggle: () -> Void
        let explain: () -> Void
        @Environment(\.dynamicTypeSize) private var size

        var body: some View {
            if updated {
                HStack(alignment: .top, spacing: 10) {
                    if let workout = day.after?.first {
                        DayBadge(kind: workout.kind.piece, weekday: day.weekday).accessibilityHidden(true)
                    }
                    VStack(alignment: .leading, spacing: 3) {
                        Text(day.day.text()).font(.headline)
                        Text(day.summary(day.after, unit))
                        if day.state == .taken {
                            Text(day.before == nil ? "New" : "Was \(day.summary(day.before, unit))")
                                .font(.subheadline).foregroundStyle(.quietText)
                        }
                    }
                }
                .padding(.vertical, 8)
                .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
                .accessibilityElement(children: .combine)
            } else {
                let layout =
                    size.isAccessibilitySize
                    ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0))
                    : AnyLayout(HStackLayout(spacing: 4))
                layout {
                    if day.canBeLeftOut {
                        Button(action: toggle) {
                            description
                        }
                        .buttonStyle(.plain)
                        .accessibilityValue(day.state == .taken ? "Included" : "Left out")
                        .accessibilityHint(day.state == .taken ? "Leave out" : "Include again")
                    } else {
                        description
                    }
                    Button(action: explain) {
                        HStack(spacing: 3) {
                            Text(day.verdict)
                                .font(.subheadline.weight(day.word == .fits ? .medium : .semibold))
                            Image(systemName: "chevron.right").font(.caption2.bold())
                        }
                        .foregroundStyle(day.word == .fits ? SurfaceStyle.quietText : .mainText)
                        .frame(minWidth: 44, minHeight: 44, alignment: .trailing)
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("\(day.weekday.name), \(day.verdict)")
                    .accessibilityHint("Show details and reasons")
                }
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
            }
        }

        private var description: some View {
            let workouts = day.state == .leftOut || day.state == .cannot ? day.asked : day.after
            let layout =
                size.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 3))
                : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 6))
            return HStack(spacing: 7) {
                InclusionMark(day: day)
                VStack(alignment: .leading, spacing: 3) {
                    layout {
                        if let refusedChange {
                            Text(refusedChange)
                        } else {
                            Text(size.isAccessibilitySize ? day.weekday.name : day.weekday.short)
                                .fontWeight(.semibold)
                                .accessibilityLabel(day.weekday.name)
                            Text(
                                workouts == nil && day.state == .cannot
                                    ? "Unknown workout" : day.summary(workouts, unit)
                            )
                            .strikethrough(day.state == .leftOut)
                        }
                    }
                    .font(.callout.weight(.medium))
                    if day.state == .leftOut {
                        Text(day.before == nil ? "Still open" : "Keeps \(day.summary(day.before, unit))")
                            .font(.subheadline).foregroundStyle(.quietText)
                    }
                    if let together = day.together {
                        Text(together).font(.subheadline).foregroundStyle(.quietText)
                    }
                }
            }
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .contentShape(.rect)
            .accessibilityElement(children: .combine)
        }
    }

    struct InclusionMark: View {
        let day: Suggestion.Day
        var body: some View {
            Image(systemName: day.state == .taken ? "checkmark.circle.fill" : "circle")
                .font(.title3)
                .foregroundStyle(day.state == .taken ? SurfaceStyle.mainText : .quietText)
                .opacity(day.canBeLeftOut ? 1 : 0)
                .accessibilityHidden(true)
        }
    }

    struct DayExplanation: View {
        let day: Suggestion.Day
        let unit: WeekSettings.DistanceUnit
        let refusedChange: String?
        @Environment(\.dismiss) private var dismiss

        var body: some View {
            NavigationStack {
                ScrollView {
                    TrainingColumns {
                        VStack(spacing: 10) {
                            Text(day.verdict).sectionHeading()
                            PieceView(day.piece(day.after, unit)).frame(maxWidth: 154).accessibilityHidden(
                                true)
                            Text(day.summary(day.after, unit)).font(.headline)
                        }
                        .frame(maxWidth: .infinity)
                    } second: {
                        VStack(alignment: .leading, spacing: 10) {
                            if let refusedChange {
                                Text(refusedChange).font(.headline)
                            } else if day.state == .cannot || day.state == .leftOut, let asked = day.asked {
                                Text("Claude suggested \(day.summary(asked, unit).lowercased()).")
                            }
                            Text(day.notes(unit).joined(separator: " "))
                            if day.state == .taken {
                                Text("Before").font(.headline)
                                Text(day.summary(day.before, unit))
                            }
                        }
                    }
                    .padding(22)
                }
                .background(.paper)
                .navigationTitle(day.day.text())
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { Button(role: .close) { dismiss() } }
            }
            .presentationDetents([.large])
        }
    }
#endif
