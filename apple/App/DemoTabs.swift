#if DEBUG
    import Design
    import SwiftUI

    /// The screens on an invented plan. Whatever the watch or a night does in the real app is
    /// in the menu here, so that the screens themselves have no button that fakes a workout.
    struct DemoTabs: View {
        enum Screen: String { case today, week }

        @State private var demo: Demo
        @State private var screen: Screen
        @State private var isLanding = false
        @Environment(\.accessibilityReduceMotion) private var reduceMotion
        @State private var opened: DayPiece?

        init(demo: Demo) {
            _demo = State(initialValue: demo)
            let open = UserDefaults.standard.string(forKey: "open")
            _opened = State(initialValue: demo.week.days.first { $0.weekday.short == open })
            _screen = State(
                initialValue: UserDefaults.standard.string(forKey: "screen").flatMap(Screen.init) ?? .today)
        }

        var body: some View {
            if let example = UserDefaults.standard.string(forKey: "suggestion") {
                SuggestionDemo(example: example, demo: demo)
            } else {
                tabs
            }
        }

        private var tabs: some View {
            TabView(selection: $screen) {
                Tab("Today", systemImage: "puzzlepiece", value: .today) {
                    page {
                        ScrollView {
                            TodayScreen(
                                week: demo.week, today: demo.today, how: [],
                                rest: "Nothing to do. A walk is fine.",
                                reason: demo.week.hasReason(on: demo.today) ? demo.reason : nil,
                                next: demo.next, isIn: isLanding
                            ) { EmptyView() }
                            .padding(.horizontal, 22)
                        }
                        .background(.paper)
                    }
                }
                Tab("Week", systemImage: "puzzlepiece.extension", value: .week) {
                    page { WeekScreen(week: demo.week, change: demo.change) }
                }
            }
            .tint(.primary)
            .sheet(item: $opened) { DaySheet(day: $0) }
            .task {
                guard UserDefaults.standard.bool(forKey: "play") else { return }
                try? await Task.sleep(for: .seconds(2))
                workoutSaved()
            }
        }

        private func workoutSaved() {
            guard demo.week.today != nil, !isLanding else { return }
            withAnimation(reduceMotion ? nil : .pieceDrop) {
                isLanding = true
            } completion: {
                demo.step = .done
                isLanding = false
            }
        }

        private func page(@ViewBuilder _ content: () -> some View) -> some View {
            NavigationStack {
                content()
                    .toolbar {
                        ToolbarItem(placement: .topBarLeading) { menu }
                        ToolbarItem(placement: .topBarTrailing) {
                            Text("Invented").font(.footnote).foregroundStyle(.quietText).fixedSize()
                                .padding(.horizontal, 6)
                        }
                        .sharedBackgroundVisibility(.hidden)
                    }
                    .toolbarTitleDisplayMode(.inline)
            }
        }

        private var menu: some View {
            Menu {
                Picker("Plan", selection: $demo.plan) {
                    ForEach(DemoPlan.allCases) { Text($0.name).tag($0) }
                }
                Toggle("Short nights", isOn: $demo.hasShortNights)
                Section("What happens today") {
                    Button("The workout is saved", action: workoutSaved).disabled(demo.week.today == nil)
                    Button("Skipped") { demo.step = .skipped }
                    Button("The week is over") { demo.step = .finished }
                    Button("Start again") { demo.step = .open }
                }
            } label: {
                HStack(spacing: 4) {
                    Text(demo.plan.name).fontWeight(.semibold)
                    Image(systemName: "chevron.down").imageScale(.small)
                }
            }
        }
    }
#endif
