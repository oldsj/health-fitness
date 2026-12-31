#if DEBUG
    import Design
    import SwiftUI

    /// Today on an invented plan. Nothing is recorded: Start goes straight to the moment the
    /// workout is saved.
    struct DemoToday: View {
        @State var demo: Demo
        @State private var isSaved = false
        @State private var isLanding = false
        @Environment(\.accessibilityReduceMotion) private var reduceMotion

        var body: some View {
            NavigationStack {
                if UserDefaults.standard.string(forKey: "screen") == "week" {
                    WeekPage(week: demo.week)
                } else if let day = demo.week.days.first(where: { $0.weekday == demo.today }) {
                    TodayScreen(
                        day: day, reason: demo.reason, isSaved: isSaved, isIn: isLanding,
                        next: demo.startsHere ? [] : ["Start it in Workout"],
                        start: demo.startsHere ? { Task { await workoutSaved() } } : nil)
                }
            }
        }

        private func workoutSaved() async {
            isSaved = true
            try? await Task.sleep(for: .seconds(0.6))
            withAnimation(reduceMotion ? nil : .pieceDrop) {
                isLanding = true
            } completion: {
                demo.step = .done
            }
        }
    }
#endif
