import Design
import SwiftUI

/// The week as it is planned now, with one sentence if a day changed.
struct WeekScreen: View {
    let week: WeekPiece
    /// "Four short nights, so Wednesday is easy." Nil when the week is as planned.
    let change: String?

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                ScreenTitle(week.isOver ? "Week done" : "This week")
                if let today = week.today {
                    Text("Today · \(today.name)")
                        .font(.callout.weight(.medium))
                        .foregroundStyle(.quietText)
                        .multilineTextAlignment(.center)
                        .padding(.top, 4)
                }
                WeekPicture(week: week).padding(.vertical, 26)
                if let change { Reason(change) }
            }
            .padding(.horizontal, 22)
            .padding(.vertical, 20)
            .frame(maxWidth: .infinity)
        }
        .background(.paper)
    }
}
