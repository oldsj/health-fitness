import Design
import SwiftUI

/// Today's workout: its name and length, its piece over the open place, and why.
///
/// Nothing here starts or finishes a workout. That happens on the watch, and when the workout is
/// saved the piece snaps into the week by itself. After that, and on a rest day from the morning,
/// it shows the week with today in it.
struct TodayScreen<More: View>: View {
    let week: WeekPiece
    let today: Weekday
    /// How to do it, a line each: "6 times 2 minutes hard".
    let how: [String]
    /// What a day of rest says below its name.
    let rest: String
    /// One sentence: "Four short nights, so today is easy."
    let reason: String
    /// What to do now: "Ready on your watch". Nil if there is nothing true to say.
    let next: String?
    /// Set inside `withAnimation(.pieceDrop)` when the workout is saved. When the piece has landed,
    /// the day in `week` becomes done.
    let isIn: Bool
    /// Everything below it.
    @ViewBuilder let more: More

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
                    ForEach(how, id: \.self) {
                        Text($0)
                            .font(.callout)
                            .foregroundStyle(.quietText)
                            .multilineTextAlignment(.center)
                            .padding(.top, 2)
                    }
                    if day.state == .today {
                        open(day).transition(.identity)
                    } else {
                        VStack(spacing: 22) {
                            WeekPicture(week: week)
                            if day.kind == .rest { Reason(reason) }
                        }
                        .padding(.vertical, 14)
                        .transition(.identity)
                    }
                } else {
                    ScreenTitle("Nothing today")
                    WeekPicture(week: week).padding(.vertical, 22)
                }
                more
            }
            .padding(.horizontal, 22)
            .padding(.top, 4)
            .padding(.bottom, 20)
            .frame(maxWidth: .infinity)
        }
        .background(.paper)
    }

    /// The last frame of the snap is the same as the week, in the same place, so the two are
    /// swapped without a transition.
    private func open(_ day: DayPiece) -> some View {
        VStack(spacing: 22) {
            // Very large text would push the reason off the screen, so there it comes first.
            if textSize.isAccessibilitySize { why }
            TodayPlace(day: day, isIn: isIn, week: week)
            if !textSize.isAccessibilitySize { why }
        }
        .padding(.vertical, 14)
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
        .opacity(isIn ? 0 : 1)
        .animation(.easeOut(duration: 0.25), value: isIn)
    }

    private func line(_ day: DayPiece) -> String {
        switch day.state {
        case .skipped: "Skipped. Nothing is owed."
        case .done where day.kind == .rest: rest
        case .done: "\(day.line) · Done"
        case .today, .planned: day.line
        }
    }
}

extension TodayScreen where More == EmptyView {
    init(week: WeekPiece, today: Weekday, reason: String, next: String?, isIn: Bool) {
        self.init(
            week: week, today: today, how: [], rest: "Nothing to do. A walk is fine.", reason: reason,
            next: next, isIn: isIn
        ) { EmptyView() }
    }
}
