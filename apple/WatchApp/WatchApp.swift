import HealthKit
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
        AppDelegate.openedByPhone = { [model] in model.wasOpenedByPhone() }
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

/// The system starts the app again after a crash during a workout, or for the button on the phone, and says so here.
private final class AppDelegate: NSObject, WKApplicationDelegate {
    static var recover: () async -> Void = {}
    static var openedByPhone: () -> Void = {}

    /// The phone asks for the app, and never for a workout: the user reads the page here and taps Start. Only a lift that
    /// they have started on the phone is recorded without a tap here.
    func handle(_ workoutConfiguration: HKWorkoutConfiguration) { Self.openedByPhone() }

    func handleActiveWorkoutRecovery() { Task { await Self.recover() } }
}
