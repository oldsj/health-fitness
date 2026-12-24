import SwiftUI

struct WatchHomeView: View {
    var body: some View {
        NavigationStack {
            List {
                AllowHealthRow()
                NavigationLink("S1 Start the run") { StartRunView() }
                NavigationLink("S2 After the run") { FinishedRunView() }
                NavigationLink("S3 List a run") { ListFromWatchView() }
                NavigationLink("S4 Last night") { LastNightView() }
                #if os(watchOS)
                    NavigationLink("S10 Our recorder") { RecorderView() }
                #endif
                NavigationLink("Wake-ups") { WakeUpsView() }
                NavigationLink("Clean up") { CleanUpView() }
            }
            .navigationTitle("Test app")
        }
    }
}
