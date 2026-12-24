import SwiftUI

@main
struct WatchApp: App {
    /// Here and not in a view, because the phone can wake the app in the background, without a screen.
    private let model = WatchModel()

    init() {
        #if DEBUG
            if Demo() != nil { return }
        #endif
        model.connect()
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
