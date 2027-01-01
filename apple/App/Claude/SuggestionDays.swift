#if DEBUG
    import AppLogic
    import Core
    import Design
    import SwiftUI

    extension Suggestion.Day {
        var weekday: Weekday { Weekday(rawValue: day.weekday)! }

        /// Some refusals, such as an easy run with hard steps, have no workout
        /// the app can make. It can still name the change to this day alone.
        func refusedChange(in suggestion: Suggestion) -> String? {
            guard state == .cannot, asked == nil else { return nil }
            return suggestion.changes.first { $0.days == [day] }?.text
        }

        /// A refusal applies to both ends of a move, even when the check
        /// never needed to ask about the second day.
        private func blockedBy(_ days: [Self]) -> Self? {
            guard state == .cannot, !goesWith.isEmpty else { return nil }
            if case .notPossible = word { return nil }
            return days.first { other in
                guard goesWith.contains(other.day), other.state == .cannot else { return false }
                if case .notPossible = other.word { return true }
                return false
            }
        }

        func verdict(in days: [Self]) -> String {
            switch state {
            case .same: "Unchanged"
            case .leftOut: "Left out"
            case .cannot where word == nil && blockedBy(days) == nil: "Not checked"
            case .cannot: "Not possible"
            case .taken: word?.title ?? "Not checked"
            }
        }

        var together: String? {
            guard !goesWith.isEmpty else { return nil }
            let names = ([day] + goesWith).sorted().map { Weekday(rawValue: $0.weekday)!.name }
            return "\(names.formatted(.list(type: .and))) move together."
        }

        func piece(
            _ workouts: [Core::Workout]?, _ unit: WeekSettings.DistanceUnit, in days: [Self],
            color: Bool = true
        )
            -> DayPiece
        {
            let workout = workouts?.first
            var piece = DayPiece(weekday, workout?.kind.piece ?? .rest)
            let spoken = [weekday.name, summary(workouts, unit), verdict(in: days)].joined(separator: ", ")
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

        func reasons(in days: [Self]) -> [String] {
            guard state == .taken || state == .cannot else { return [] }
            var lines = word?.reasons.map(\.line) ?? []
            if let other = blockedBy(days) {
                lines.append("The change on \(other.day.text()) isn’t possible.")
            } else if state == .cannot && word == nil {
                lines.append("This day hasn’t been checked.")
            }
            return lines
        }

        func notes(_ unit: WeekSettings.DistanceUnit, in days: [Self]) -> [String] {
            var lines = reasons(in: days)
            if case .madeSmaller = word, let asked {
                lines.append("Claude suggested \(summary(asked, unit).lowercased()).")
            }
            if state == .cannot, let before { lines.append("Keeps \(summary(before, unit).lowercased()).") }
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
            let week = WeekPiece(
                days: days.map { $0.piece($0.after, unit, in: days, color: $0.state == .taken) })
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
        let suggestion: Suggestion?
        let toggle: () -> Void
        let explain: () -> Void
        @Environment(\.dynamicTypeSize) private var size

        var body: some View {
            if let suggestion {
                let verdict = day.verdict(in: suggestion.days)
                let layout =
                    size.isAccessibilitySize
                    ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0))
                    : AnyLayout(HStackLayout(spacing: 4))
                layout {
                    if day.canBeLeftOut {
                        Button(action: toggle) {
                            description(suggestion)
                        }
                        .buttonStyle(.plain)
                        .accessibilityValue(day.state == .taken ? "Included" : "Left out")
                        .accessibilityHint(day.state == .taken ? "Leave out" : "Include again")
                    } else {
                        description(suggestion)
                    }
                    Button(action: explain) {
                        HStack(spacing: 3) {
                            Text(verdict)
                                .font(.subheadline.weight(day.word == .fits ? .medium : .semibold))
                            Image(systemName: "chevron.right").font(.caption2.bold())
                        }
                        .foregroundStyle(day.word == .fits ? SurfaceStyle.quietText : .mainText)
                        .frame(minWidth: 44, minHeight: 44, alignment: .trailing)
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("\(day.weekday.name), \(verdict)")
                    .accessibilityHint("Show details and reasons")
                }
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
            } else {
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
            }
        }

        private func description(_ suggestion: Suggestion) -> some View {
            let workouts = day.state == .leftOut || day.state == .cannot ? day.asked : day.after
            let layout =
                size.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 3))
                : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 6))
            return HStack(spacing: 7) {
                if day.canBeLeftOut || !size.isAccessibilitySize {
                    InclusionMark(day: day)
                }
                VStack(alignment: .leading, spacing: 3) {
                    layout {
                        if let refusedChange = day.refusedChange(in: suggestion) {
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
                    let reasons = day.reasons(in: suggestion.days)
                    if !reasons.isEmpty {
                        Text(reasons.joined(separator: "\n"))
                            .font(.subheadline)
                            .lineLimit(nil)
                            .fixedSize(horizontal: false, vertical: true)
                    }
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
        let suggestion: Suggestion
        @Environment(\.dismiss) private var dismiss

        var body: some View {
            NavigationStack {
                ScrollView {
                    TrainingColumns {
                        VStack(spacing: 10) {
                            Text(day.verdict(in: suggestion.days)).sectionHeading()
                            PieceView(day.piece(day.after, unit, in: suggestion.days)).frame(maxWidth: 154)
                                .accessibilityHidden(
                                    true)
                            Text(day.summary(day.after, unit)).font(.headline)
                        }
                        .frame(maxWidth: .infinity)
                    } second: {
                        VStack(alignment: .leading, spacing: 10) {
                            if let refusedChange = day.refusedChange(in: suggestion) {
                                Text(refusedChange).font(.headline)
                            } else if day.state == .cannot || day.state == .leftOut, let asked = day.asked {
                                Text("Claude suggested \(day.summary(asked, unit).lowercased()).")
                            }
                            Text(day.notes(unit, in: suggestion.days).joined(separator: " "))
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
