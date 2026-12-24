import SwiftUI

#if os(watchOS)
    import WatchKit
#endif

@main
struct ProbeWatchApp: App {
    // A plain property, not @State: it has to exist right at launch, also when Health or the phone
    // wakes the app in the background and no screen is drawn.
    private let model = ProbeModel()
    #if os(watchOS)
        @WKApplicationDelegateAdaptor private var delegate: Delegate

        init() {
            // Also after a crash that the system says nothing about, such as an empty battery.
            let recorder = model.recorder
            Delegate.recover = { Task { await recorder.recover(after: .system) } }
            Task { await recorder.recover(after: .launch) }
        }
    #endif

    var body: some Scene {
        WindowGroup {
            WatchHomeView().environment(model)
        }
    }
}

#if os(watchOS)
    /// The system opens the app again after a crash in a workout, and says so here.
    private final class Delegate: NSObject, WKApplicationDelegate {
        static var recover: () -> Void = {}

        func handleActiveWorkoutRecovery() { Self.recover() }
    }
#endif
