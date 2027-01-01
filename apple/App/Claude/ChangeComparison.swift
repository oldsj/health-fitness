#if DEBUG
    import AppLogic
    import Core
    import Design
    import SwiftUI

    /// A move shows the piece where it was and where it would go. A swap or a change
    /// to a day with two workouts needs every day on both sides.
    struct ChangeComparison: View {
        let text: String
        let days: [Suggestion.Day]
        let unit: WeekSettings.DistanceUnit
        let toggle: () -> Void
        @Environment(\.dynamicTypeSize) private var size
        @Environment(\.horizontalSizeClass) private var width

        private var canTake: Bool { days.allSatisfy(\.canBeLeftOut) }
        private var omitted: Bool { days.first?.state == .leftOut }

        var body: some View {
            VStack(alignment: .leading, spacing: 12) {
                if canTake {
                    Button(action: toggle) { comparison }
                        .buttonStyle(.plain)
                        .accessibilityValue(omitted ? "Left out" : "Included")
                        .accessibilityHint(omitted ? "Include again" : "Leave out")
                } else {
                    comparison
                }
                ForEach(days) { day in
                    if !day.canBeLeftOut || day.word?.reasons.isEmpty == false {
                        Text("\(day.day.text()) · \(day.verdict(in: days))").font(.headline)
                        Text(day.notes(unit, in: days).joined(separator: "\n"))
                            .foregroundStyle(.quietText)
                            .lineLimit(nil)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Divider()
            }
        }

        private var comparison: some View {
            let stacked = size.isAccessibilitySize
            let layout = stacked ? AnyLayout(VStackLayout()) : AnyLayout(HStackLayout(spacing: 6))
            return VStack(spacing: 16) {
                layout {
                    side(before: true)
                    Image(systemName: stacked ? "arrow.down" : "arrow.right")
                        .font(.title2).foregroundStyle(.quietText).accessibilityHidden(true)
                    side(before: false)
                }
                if let first = days.first {
                    HStack {
                        if canTake { InclusionMark(day: first) }
                        VStack(alignment: .leading, spacing: 3) {
                            Text(text).font(.headline).strikethrough(omitted)
                            if omitted { Text("Left out").foregroundStyle(.quietText) }
                            if let together = first.together {
                                Text(together).font(.subheadline).foregroundStyle(.quietText)
                            }
                        }
                        .multilineTextAlignment(.leading)
                    }
                }
            }
            .padding(.vertical, width == .regular ? 0 : 18)
            .contentShape(.rect)
        }

        private func side(before: Bool) -> some View {
            let hasMove =
                days.count == 2
                && days.allSatisfy { day in
                    guard let was = day.before, let asked = day.asked else { return false }
                    return (was.isEmpty && asked.count == 1) || (was.count == 1 && asked.isEmpty)
                } && days.filter { $0.before?.isEmpty == true }.count == 1
            return VStack(spacing: 8) {
                Text(before ? "Before" : canTake ? "After" : "Suggested")
                    .font(.callout.weight(.semibold)).foregroundStyle(.quietText)
                ForEach(days) { day in
                    let workouts = before ? day.before : day.state == .taken ? day.after : day.asked
                    if !hasMove || workouts?.isEmpty != true {
                        PieceView(day.piece(workouts, unit, in: days, color: !omitted))
                            .frame(maxWidth: width == .regular ? 148 : 172)
                            .accessibilityHidden(true)
                        Text(day.day.text()).font(.subheadline).foregroundStyle(.quietText)
                        Text(workouts == nil && !before ? "Unknown workout" : day.summary(workouts, unit))
                            .font(.callout.weight(.medium))
                    }
                }
            }
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)
            .accessibilityElement(children: .combine)
        }
    }
#endif
