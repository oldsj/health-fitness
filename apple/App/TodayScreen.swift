import Design
import SwiftUI

/// Today's workout: its name and length, why, and its piece over the open place. All of it is in view at once.
///
/// Nothing here starts or finishes a workout. That happens on the watch, and when the workout is
/// saved the piece snaps into the week by itself. After that, and on a rest day from the morning,
/// it shows the week with today in it.
struct TodayScreen<Notice: View, More: View>: View {
    let week: WeekPiece
    let today: Weekday
    /// How to do it, a line each: "6 times 2 minutes hard".
    let how: [String]
    /// What a day of rest says below its name.
    let rest: String
    /// One sentence: "Four short nights, so today is easy." Nil once the workout is done.
    let reason: String?
    /// What to do now: "Ready on your watch". Nil if there is nothing true to say.
    let next: String?
    /// Set inside `withAnimation(.pieceDrop)` when the workout is saved. When the piece has landed,
    /// the day in `week` becomes done.
    let isIn: Bool
    /// What else the user should see at once, between the words and the picture.
    @ViewBuilder let notice: Notice
    /// Everything below it.
    @ViewBuilder let more: More

    /// What there is to see without scrolling. Unknown until it is on screen.
    @State private var height: CGFloat?
    @Environment(\.dynamicTypeSize) private var textSize

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                if let day = week.days.first(where: { $0.weekday == today }) {
                    // Very large text fills the screen by itself.
                    FirstView(height: textSize.isAccessibilitySize ? nil : height) {
                        VStack(spacing: 12) {
                            words(day)
                            notice
                        }
                        // The last frame of the snap is the same as the week, in the same place, so the two are
                        // swapped without a transition.
                        if day.state == .today {
                            TodayPlace(day: day, isIn: isIn, week: week).transition(.identity)
                        } else {
                            // Its pieces and their words take a new size at once, and all of it moves together.
                            WeekPicture(week: week).transaction { $0.animation = nil }.geometryGroup()
                                .transition(.identity)
                        }
                    }
                    if day.state == .today, let next {
                        Text(next)
                            .font(.subheadline)
                            .foregroundStyle(.quietText)
                            .multilineTextAlignment(.center)
                            .padding(.top, 14)
                            .opacity(isIn ? 0 : 1)
                            .animation(.easeOut(duration: 0.25), value: isIn)
                    }
                } else {
                    ScreenTitle("Nothing today")
                    notice.padding(.top, 12)
                    WeekPicture(week: week).padding(.vertical, 22)
                }
                VStack(spacing: 0) { more }.padding(.top, 14)
            }
            .padding(.horizontal, 22)
            .padding(.top, 4)
            .padding(.bottom, 20)
            .frame(maxWidth: .infinity)
        }
        .onGeometryChange(for: CGFloat.self) {
            $0.size.height
        } action: {
            height = $0
        }
        .background(.paper)
    }

    /// The name, the reason and how to do it.
    private func words(_ day: DayPiece) -> some View {
        VStack(spacing: 0) {
            ScreenTitle(day.name)
            Text(line(day))
                .font(.callout.weight(.medium))
                .foregroundStyle(.quietText)
                .multilineTextAlignment(.center)
                .padding(.top, 4)
            if let reason { Reason(reason).padding(.vertical, 8) }
            ForEach(how, id: \.self) {
                Text($0)
                    .font(.callout)
                    .foregroundStyle(.quietText)
                    .multilineTextAlignment(.center)
                    .padding(.top, 2)
            }
        }
    }

    private func line(_ day: DayPiece) -> String {
        switch day.state {
        case .skipped: "Skipped. Nothing is owed."
        case .done where day.kind == .rest && day.title == nil: rest
        case .done: "\(day.line) · Done"
        case .today, .planned: day.line
        }
    }
}

extension TodayScreen where Notice == EmptyView, More == EmptyView {
    init(week: WeekPiece, today: Weekday, reason: String, next: String?, isIn: Bool) {
        self.init(
            week: week, today: today, how: [], rest: "Nothing to do. A walk is fine.",
            reason: week.hasReason(on: today) ? reason : nil, next: next, isIn: isIn
        ) {
            EmptyView()
        } more: {
            EmptyView()
        }
    }
}

extension WeekPiece {
    /// Whether it still matters why that day is what it is: not after its workout.
    func hasReason(on day: Weekday) -> Bool {
        days.contains { $0.weekday == day && ($0.state == .today || $0.kind == .rest && $0.title == nil) }
    }
}

/// Words, and a picture below them that takes only as much as the first view has left.
private struct FirstView: Layout {
    /// Of the first view. The picture has its own size without it.
    let height: CGFloat?

    /// Between the two and below the picture.
    private static let space: CGFloat = 14
    /// Smaller, nobody could read the picture.
    private static let least: CGFloat = 170

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let (words, picture) = sizes(proposal.width, subviews)
        return CGSize(
            width: proposal.width ?? max(words.width, picture.width),
            height: words.height + picture.height + 2 * Self.space)
    }

    func placeSubviews(
        in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()
    ) {
        let (words, picture) = sizes(bounds.width, subviews)
        subviews[0].place(
            at: CGPoint(x: bounds.midX, y: bounds.minY), anchor: .top, proposal: ProposedViewSize(words))
        subviews[1].place(
            at: CGPoint(x: bounds.midX, y: bounds.minY + words.height + Self.space), anchor: .top,
            proposal: ProposedViewSize(picture))
    }

    private func sizes(_ width: CGFloat?, _ subviews: Subviews) -> (words: CGSize, picture: CGSize) {
        let words = subviews[0].sizeThatFits(ProposedViewSize(width: width, height: nil))
        let picture = subviews[1].sizeThatFits(ProposedViewSize(width: width, height: nil))
        guard let height else { return (words, picture) }
        let left = max(Self.least, height - words.height - 2 * Self.space)
        guard picture.height > left else { return (words, picture) }
        return (words, subviews[1].sizeThatFits(ProposedViewSize(width: width, height: left)))
    }
}
