import ProbeLogic
import SwiftUI

@main
struct ProbeApp: App {
    // A plain property, not @State: it has to exist right at launch, also when Health or the watch
    // wakes the app in the background and no screen is drawn.
    private let model = ProbeModel()

    init() {
        try? LiftClips().clear()
    }

    var body: some Scene {
        WindowGroup {
            HomeView().environment(model)
        }
    }
}
