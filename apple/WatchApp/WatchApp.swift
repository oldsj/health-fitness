import SwiftUI

@main
struct WatchApp: App {
    /// Here and not in a view, because the phone can wake the app in the background, without a screen.
    private let model = WatchModel()
    @WKApplicationDelegateAdaptor private var delegate: AppDelegate

    init() {
        #if DEBUG
            if Demo() != nil { return }
        #endif
        model.connect()
        AppDelegate.recover = { [model] in await model.recoverWorkout(after: .system) }
    }

    var body: some Scene {
        WindowGroup {
            #if DEBUG
                if let demo = Demo() { DemoToday(demo: demo) } else { Root(model: model) }
            #else
                Root(model: model)
            #endif
        }
        .backgroundTask(.watchConnectivity) { await model.finishReceiving() }
    }
}

/// The system starts the app again after a crash during a workout, and says so here.
private final class AppDelegate: NSObject, WKApplicationDelegate {
    static var recover: () async -> Void = {}

    func handleActiveWorkoutRecovery() { Task { await Self.recover() } }
}
