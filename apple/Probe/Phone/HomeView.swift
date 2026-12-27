import SwiftUI

struct HomeView: View {
    @Environment(ProbeModel.self) private var model

    var body: some View {
        NavigationStack {
            List {
                Section("First") {
                    AllowHealthRow()
                    if let problem = model.connection.problem { Text(problem) }
                }
                Section("Tests") {
                    NavigationLink("Film a lift") { FilmLiftView() }
                    Text("S1: do this one on the watch")
                    NavigationLink("S2 After the run") { FinishedRunView() }
                    NavigationLink("S3 List a run") { ListRunView() }
                    NavigationLink("S3 Size limit") { SizeLimitView() }
                    NavigationLink("S4 Last night") { LastNightView() }
                }
                Section("Counts") {
                    NavigationLink("Wake-ups") { WakeUpsView() }
                    NavigationLink("Day totals") { DayTotalsView() }
                }
                Section("At the end") {
                    NavigationLink("Answers") { AnswersView() }
                    NavigationLink("Clean up") { CleanUpView() }
                }
            }
            .font(.title3)
            .navigationTitle("Test app")
        }
    }
}
