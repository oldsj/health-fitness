import SwiftUI

/// S3 on the watch: can it list a run without the phone?
struct ListFromWatchView: View {
    @Environment(ProbeModel.self) private var model
    @State private var listed: RunLister.Listed?
    @State private var asked = Date()
    @State private var result: Verdict?

    var body: some View {
        List {
            if let listed {
                YesNo(question: "Open Workout. Is Test W there?") { yes in
                    let seconds = Int(Date().timeIntervalSince(asked))
                    result = yes ? .yes("The watch can list runs") : .no("Not there after \(seconds) seconds")
                    model.record("S3", "listing from the watch: \(yes ? "yes" : "no"), \(seconds) s")
                    await model.lister.remove(listed)
                    self.listed = nil
                }
            } else {
                Todo("This lists a run called Test W, from the watch.")
                BigButton("List Test W") { await list() }
            }
            result
        }
        .navigationTitle("S3 List a run")
    }

    private func list() async {
        if let reason = await model.lister.askForAccess() {
            result = .no(reason)
            model.record("S3", "listing from the watch: \(reason)")
            return
        }
        do {
            let run = try await model.lister.list(TestRuns.listed("Test W", kilometers: 3))
            let count = await model.lister.count()
            asked = Date()
            listed = run
            result = count == 0 ? .no("The system didn't keep it. Look in Workout anyway") : nil
        } catch {
            result = .no("\(error)")
            model.record("S3", "listing from the watch failed: \(error)")
        }
    }
}
