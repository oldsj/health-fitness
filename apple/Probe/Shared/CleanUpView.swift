import SwiftUI

struct CleanUpView: View {
    @Environment(ProbeModel.self) private var model
    @State private var result: String?

    var body: some View {
        List {
            Todo(Platform.cleanUpText)
            BigButton("Remove all tests") {
                result = await model.removeEverythingHere()
                if !Platform.sendsAnswers { model.connection.askOtherDeviceToRemoveEverything() }
            }
            if let result { Verdict.number(result) }
            Text("The test session is saved by Apple's Workout app, so only you can delete it, in Fitness.")
                .font(.footnote)
        }
        .navigationTitle("Clean up")
    }
}
