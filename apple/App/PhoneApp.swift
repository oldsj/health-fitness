import Design
import Store
import SwiftUI

@main
struct PhoneApp: App {
    var body: some Scene {
        WindowGroup {
            #if DEBUG
                if let demo = Demo() { DemoTabs(demo: demo) } else { Root() }
            #else
                Root()
            #endif
        }
    }
}

/// Opens the database, and shows setup or the app.
private struct Root: View {
    @State private var model = AppModel()
    @State private var cover: Cover?
    @Environment(\.scenePhase) private var phase

    var body: some View {
        @Bindable var model = model
        Group {
            switch model.phase {
            case .opening: Rectangle().fill(.paper).ignoresSafeArea()
            case .failed(let error): Failed(error: error)
            case .ready:
                if model.week == nil {
                    SetupFlow()
                } else if !model.local.isSetUp {
                    HealthSetup()
                } else {
                    Tabs()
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
        .onChange(of: phase, initial: true) { if phase == .active { Task { await model.refresh() } } }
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
    var body: some View {
        TabView {
            Tab("Today", systemImage: "hexagon") { TodayPage() }
            Tab("Body", systemImage: "figure.arms.open") { BodyScreen() }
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
