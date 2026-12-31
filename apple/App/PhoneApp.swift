import Design
import Store
import SwiftUI

@main
struct PhoneApp: App {
    /// Here and not in a view, because the watch and Health can wake the app in the background, without a screen.
    private let model = AppModel()

    init() {
        #if DEBUG
            if Demo() != nil { return }
        #endif
        model.connectWatch()
        model.connectHealth()
    }

    var body: some Scene {
        WindowGroup {
            #if DEBUG
                if let demo = Demo() { DemoTabs(demo: demo) } else { Root(model: model) }
            #else
                Root(model: model)
            #endif
        }
        .backgroundTask(.appRefresh(AppModel.nightlyTask)) { await model.saveInTheNight() }
    }
}

/// Opens the database, and shows the opening or the app.
private struct Root: View {
    @Bindable var model: AppModel
    @State private var cover: Cover?
    /// The opening is on screen, until it goes on to Today. After a launch the app is set up or it isn't.
    @State private var isOpening = false
    @Environment(\.scenePhase) private var phase

    var body: some View {
        Group {
            switch model.phase {
            case .opening: Rectangle().fill(.paper).ignoresSafeArea()
            case .failed(let error): Failed(error: error)
            case .ready:
                if model.local.isSetUp || model.isOpeningSkipped, !isOpening {
                    Tabs().transition(.opacity)
                } else {
                    Opening { withAnimation(.easeOut(duration: 0.35)) { isOpening = false } }
                        .onAppear { isOpening = true }
                        .transition(.opacity)
                }
            }
        }
        .environment(model)
        .tint(.primary)
        .problemAlert($model.problem)
        .onAppear {
            cover = cover ?? Cover { model.isAskingHealth }
            model.open()
        }
        .onChange(of: phase, initial: true) {
            if phase == .active { Task { await model.refresh() } }
            // The weeks come together once. Someone who comes back wants Today.
            // Unless they left to get a file.
            if phase == .background, model.phase == .ready, model.local.isSetUp, !model.isAddingSource {
                isOpening = false
            }
        }
        .task {
            // Midnight, or another time zone.
            for await _ in NotificationCenter.default.notifications(
                named: UIApplication.significantTimeChangeNotification
            ).map({ _ in () }) { await model.refresh() }
        }
    }
}

/// The rest of the tabs in docs/ui.md come with their steps. One with nothing in it isn't shown.
private struct Tabs: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        TabView {
            Tab("Today", systemImage: "puzzlepiece") { TodayPage() }
            Tab("Plan", systemImage: "calendar") { PlanScreen() }
            Tab("Body", systemImage: "figure.arms.open") { BodyScreen() }
            if model.lifts || !model.lifting.workouts.isEmpty {
                Tab("Lift", systemImage: "dumbbell") { LiftScreen() }
            }
            #if DEBUG
                if TestData.isInvented && UserDefaults.standard.bool(forKey: "records") {
                    Tab("History", systemImage: "clock.arrow.circlepath") { HistoryPage() }
                }
            #endif
        }
    }
}

private struct Failed: View {
    let error: StoreError?
    @Environment(AppModel.self) private var model

    var body: some View {
        ContentUnavailableView {
            Text("The app can't open its data")
        } description: {
            Text(
                error == .fromNewerApp
                    ? "It was saved by a newer version of the app. Update the app."
                    : "Nothing was deleted. Try again, and if that doesn't help, restart the phone.")
        } actions: {
            Button("Try again") { model.open() }.buttonStyle(.main)
        }
    }
}
