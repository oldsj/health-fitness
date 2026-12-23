import SwiftUI

@main
struct PhoneApp: App {
    var body: some Scene {
        WindowGroup {
            #if DEBUG
                if let demo = Demo() { DemoTabs(demo: demo) } else { NothingYet() }
            #else
                NothingYet()
            #endif
        }
    }
}
