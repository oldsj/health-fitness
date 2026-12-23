import SwiftUI

/// S3, first half: does a run listed on the phone reach the watch, change and go away?
struct ListRunView: View {
    private enum Step { case start, listed, changed, removed, done }

    @Environment(ProbeModel.self) private var model
    @State private var step = Step.start
    @State private var listed: RunLister.Listed?
    @State private var asked = Date()
    @State private var result: Verdict?

    var body: some View {
        List {
            switch step {
            case .start:
                Todo("This puts a run called Test A in the Workout app on your watch.")
                BigButton("List Test A") { await list() }
            case .listed:
                YesNo(question: "Open Workout on the watch. Is Test A there? Give it 2 minutes.") { yes in
                    note("listed run reached the watch", yes)
                    await change()
                }
            case .changed:
                YesNo(question: "Close Workout and open it again. Is Test B there, and Test A gone?") { yes in
                    note("changed run reached the watch", yes)
                    await remove()
                }
            case .removed:
                YesNo(question: "Close Workout and open it again. Is Test B gone too?") { yes in
                    note("removed run left the watch", yes)
                    step = .done
                }
            case .done:
                Todo("Done. Now try S3 on the watch.")
                BigButton("Do it again") { step = .start }
            }
            result
        }
        .navigationTitle("S3 List a run")
    }

    private func list() async {
        if let reason = await model.lister.askForAccess() {
            result = .no(reason)
            model.record("S3", "listing from the phone: \(reason)")
            return
        }
        await put("Test A", kilometers: 3)
        if listed != nil { step = .listed }
    }

    private func change() async {
        if let listed { await model.lister.remove(listed) }
        await put("Test B", kilometers: 4)
        step = .changed
    }

    private func remove() async {
        if let listed { await model.lister.remove(listed) }
        listed = nil
        asked = Date()
        step = .removed
    }

    private func put(_ title: String, kilometers: Double) async {
        do {
            listed = try await model.lister.list(TestRuns.listed(title, kilometers: kilometers))
            asked = Date()
        } catch {
            listed = nil
            result = .no("\(error)")
            model.record("S3", "could not list \(title): \(error)")
        }
    }

    private func note(_ what: String, _ yes: Bool) {
        let seconds = Int(Date().timeIntervalSince(asked))
        result = yes ? .yes("After \(seconds) seconds") : .no("Not after \(seconds) seconds")
        model.record("S3", "\(what): \(yes ? "yes" : "no"), \(seconds) s")
    }
}
