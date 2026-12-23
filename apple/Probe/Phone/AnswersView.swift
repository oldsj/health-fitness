import SwiftUI

/// Everything answered so far, from both devices.
struct AnswersView: View {
    @Environment(ProbeModel.self) private var model

    var body: some View {
        List {
            Todo("Send this when you are done. It has no health readings.")
            if model.answers.all.isEmpty {
                Text("No answers yet")
            } else {
                ShareLink("Send answers", item: model.answers.all.map(\.line).joined(separator: "\n"))
                    .font(.title3.bold())
                ForEach(model.answers.all) { Text($0.line).font(.callout) }
                Button("Clear answers", role: .destructive) { model.answers.clear() }
            }
        }
        .navigationTitle("Answers")
    }
}
