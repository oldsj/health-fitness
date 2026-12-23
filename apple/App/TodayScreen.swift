import Design
import SwiftUI

/// Today's workout: its name and length, its piece over the open place, and why.
///
/// Nothing here starts or finishes a workout. That happens on the watch, and when the workout is
/// saved the piece lands by itself. After that, and on a rest day from the morning, it shows
/// the week with today in it.
struct TodayScreen: View {
    let week: WeekPiece
    let today: Weekday
    /// One sentence: "Four short nights, so today is easy."
    let reason: String
    /// What to do now: "Ready on your watch". Nil if there is nothing true to say.
    let next: String?
    /// Set inside `withAnimation(.pieceDrop)` when the workout is saved. When the piece has landed,
    /// the day in `week` becomes done.
    let isIn: Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var textSize

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                if let day = week.days.first(where: { $0.weekday == today }) {
                    ScreenTitle(day.name)
                    Text(line(day))
                        .font(.callout.weight(.medium))
                        .foregroundStyle(.quietText)
                        .multilineTextAlignment(.center)
                        .padding(.top, 4)
                    if day.state == .today {
                        VStack(spacing: 0) { open(day) }.transition(.opacity)
                    } else {
                        VStack(spacing: 26) {
                            WeekPicture(week: week)
                            if day.kind == .rest { Reason(reason) }
                        }
                        .padding(.vertical, 26)
                        .transition(.opacity.combined(with: .scale(reduceMotion ? 1 : 0.94)))
                    }
                } else {
                    ScreenTitle("Nothing today")
                    WeekPicture(week: week).padding(.vertical, 26)
                }
            }
            .padding(.horizontal, 22)
            .padding(.vertical, 20)
            .frame(maxWidth: .infinity)
        }
        .background(.paper)
    }

    @ViewBuilder private func open(_ day: DayPiece) -> some View {
        let place = TodayPlace(day: day, isIn: isIn).frame(maxWidth: 164).padding(.vertical, 24)
        // Very large text would push the reason off the screen, so there it comes first.
        if textSize.isAccessibilitySize {
            why.padding(.top, 24)
            place
        } else {
            place
            why
        }
    }

    private var why: some View {
        VStack(spacing: 14) {
            Reason(reason)
            if let next {
                Text(next)
                    .font(.subheadline)
                    .foregroundStyle(.quietText)
                    .multilineTextAlignment(.center)
            }
        }
    }

    private func line(_ day: DayPiece) -> String {
        switch day.state {
        case .skipped: "Skipped. Nothing is owed."
        case .done where day.kind == .rest: "Nothing to do. A walk is fine."
        case .done: "\(day.line) · Done"
        case .today, .planned: day.line
        }
    }
}
