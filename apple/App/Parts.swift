import Design
import SwiftUI

struct ScreenTitle: View {
    let text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text)
            .font(.system(.largeTitle, weight: .heavy).width(.expanded))
            .tracking(-0.8)
            .foregroundStyle(.mainText)
            .multilineTextAlignment(.center)
            .minimumScaleFactor(0.6)
            .accessibilityAddTraits(.isHeader)
    }
}

/// Why this is the pick, or what changed in the week. Always whole sentences.
struct Reason: View {
    let text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text)
            .font(.headline)
            .foregroundStyle(.mainText)
            .multilineTextAlignment(.center)
            .frame(maxWidth: 320)
    }
}

extension DayPiece {
    /// "Wednesday · 20 min"
    var line: String {
        var parts = [weekday.name]
        if let minutes { parts.append("\(minutes) min") }
        return parts.joined(separator: " · ")
    }
}

/// The days of a week as text. At the accessibility sizes the cells can't grow with it, so
/// this says everything the picture does.
struct DayLines: View {
    let week: WeekPiece

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            ForEach(week.days) { day in
                VStack(alignment: .leading, spacing: 2) {
                    Text(day.weekday.name).font(.headline).foregroundStyle(.mainText)
                    Text(words(day)).foregroundStyle(.quietText)
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(day.spoken)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func words(_ day: DayPiece) -> String {
        var parts = [day.name]
        if day.state != .skipped, let minutes = day.minutes { parts.append("\(minutes) min") }
        if let insteadOf = day.insteadOf { parts.append("instead of \(insteadOf.name.lowercased())") }
        switch day.state {
        case .planned: break
        case .today: parts.append("today")
        case .done: if day.kind != .rest { parts.append("done") }
        case .skipped: parts.append("skipped")
        }
        return parts.joined(separator: ", ")
    }
}

/// The picture of a week and, with very large text, its days in words.
struct WeekPicture: View {
    let week: WeekPiece
    @Environment(\.dynamicTypeSize) private var textSize

    var body: some View {
        VStack(spacing: 30) {
            WeekView(week).accessibilityHidden(textSize.isAccessibilitySize)
            if textSize.isAccessibilitySize { DayLines(week: week) }
        }
    }
}
