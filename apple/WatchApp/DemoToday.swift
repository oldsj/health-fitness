#if DEBUG
    import Design
    import SwiftUI

    /// Today on an invented plan. Nothing is recorded: Start goes straight to the moment the
    /// workout is saved.
    struct DemoToday: View {
        @State var demo: Demo
        @State private var isSaved = false
        @State private var isLanding = false

        var body: some View {
            NavigationStack {
                if let day = demo.week.days.first(where: { $0.weekday == demo.today }) {
                    TodayScreen(
                        day: day, reason: demo.reason, isSaved: isSaved, isIn: isLanding,
                        start: demo.startsHere ? { Task { await workoutSaved() } } : nil)
                }
            }
            .sensoryFeedback(.impact, trigger: demo.step) { _, step in step == .done }
        }

        private func workoutSaved() async {
            isSaved = true
            try? await Task.sleep(for: .seconds(0.6))
            withAnimation(.pieceDrop) {
                isLanding = true
            } completion: {
                demo.step = .done
            }
        }
    }
#endif
