import Design
import SwiftUI

/// The same group stays in the scroll view as it moves from above the details to beside them.
struct TodayScreen<Notice: View>: View {
    let week: WeekPiece
    let today: Weekday
    let how: [String]
    let rest: String
    let reason: String?
    let next: String?
    let isIn: Bool
    var showWeek = false
    var select: ((DayPiece) -> Void)?
    @ViewBuilder let notice: Notice

    var body: some View {
        VStack(spacing: 6) {
            if let day = week.days.first(where: { $0.weekday == today }) {
                VStack(spacing: 4) {
                    ScreenTitle(day.name)
                    Text(line(day))
                        .font(.callout.weight(.medium))
                        .foregroundStyle(.quietText)
                        .multilineTextAlignment(.center)
                }
                if let reason { Reason(reason) }
                ForEach(how, id: \.self) {
                    Text($0).font(.callout).foregroundStyle(.quietText)
                        .multilineTextAlignment(.center)
                }
                notice
                if day.state == .today && (!showWeek || WeekLook.current != .layered) {
                    TodayPlace(day: day, isIn: isIn, week: week)
                        .frame(maxWidth: WeekLook.current == .layered ? 166 : 240)
                        .padding(.vertical, WeekLook.current == .layered ? 4 : 0)
                        .transition(.identity)
                } else {
                    WeekPicture(week: week, select: select)
                        .frame(maxWidth: 240)
                        .transaction { $0.animation = nil }.geometryGroup().transition(.identity)
                }
                if day.state == .today, let next {
                    Text(next)
                        .font(.subheadline)
                        .foregroundStyle(.quietText)
                        .multilineTextAlignment(.center)
                        .opacity(isIn ? 0 : 1)
                        // The front of the puzzle swings through this space as
                        // the week comes in. Clear the start hint before it does.
                        .transaction { if WeekLook.current != .layered { $0.animation = nil } }
                }
            }
        }
        .frame(maxWidth: .infinity)
        .fixedSize(horizontal: false, vertical: true)
    }

    private func line(_ day: DayPiece) -> String {
        switch day.state {
        case .skipped: "No workout"
        case .done where day.kind == .rest && day.title == nil: rest
        case .done: "\(day.line) · Done"
        case .today, .planned: day.line
        }
    }
}

extension WeekPiece {
    func hasReason(on day: Weekday) -> Bool {
        days.contains { $0.weekday == day && ($0.state == .today || $0.kind == .rest && $0.title == nil) }
    }
}
