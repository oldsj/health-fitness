import SwiftUI

@main
struct ProbeWatchApp: App {
    // A plain property, not @State: it has to exist right at launch, also when Health or the phone
    // wakes the app in the background and no screen is drawn.
    private let model = ProbeModel()

    var body: some Scene {
        WindowGroup {
            WatchHomeView().environment(model)
        }
    }
}
