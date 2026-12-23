import SwiftUI

@main
struct WatchApp: App {
    var body: some Scene {
        WindowGroup {
            #if DEBUG
                if let demo = Demo() { DemoToday(demo: demo) } else { NothingYet() }
            #else
                NothingYet()
            #endif
        }
    }
}
