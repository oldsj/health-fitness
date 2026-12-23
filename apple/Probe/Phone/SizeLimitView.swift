import SwiftUI
import WatchConnectivity

/// S3, second half: how much data fits in one message to the watch?
struct SizeLimitView: View {
    @Environment(ProbeModel.self) private var model
    @State private var progress: String?
    @State private var result: Verdict?

    /// The plan wants to send up to 40 KB.
    private let sizes = [1, 10, 20, 40, 60, 100, 200, 250, 300, 500, 1000, 2000, 5000]
    private let patience: TimeInterval = 30

    var body: some View {
        List {
            Todo("Open the test app on the watch and keep the screen on. Then tap Start.")
            BigButton("Start") { await run() }
            if let progress { Text(progress).font(.headline) }
            result
        }
        .navigationTitle("S3 Size limit")
    }

    private func run() async {
        result = nil
        let session = WCSession.default
        guard session.activationState == .activated, session.isPaired, session.isWatchAppInstalled else {
            result = .no("The test app isn't on the watch yet")
            return
        }
        var largest = 0
        var delays: [String] = []
        var stop = "never failed"
        for size in sizes {
            progress = "Sending \(size) KB"
            let id = UUID().uuidString
            let sent = Date()
            do {
                try model.connection.sendTestData(id: id, bytes: size * 1000)
            } catch {
                let tooLarge = (error as? WCError)?.code == .payloadTooLarge
                stop = "\(size) KB refused, \(tooLarge ? "too large" : plainWords(error))"
                break
            }
            guard await arrived(id) else {
                stop = "\(size) KB sent but not seen in \(Int(patience)) s"
                break
            }
            largest = size
            delays.append(
                "\(size) KB \(Date().timeIntervalSince(sent).formatted(.number.precision(.fractionLength(1)))) s"
            )
        }
        // The last message stays on disk on both devices, so leave a small one there.
        try? model.connection.sendTestData(id: UUID().uuidString, bytes: 1)
        progress = nil
        result = largest == 0 ? .no(stop) : .number("\(largest) KB arrived. \(stop)")
        model.record(
            "S3",
            "size: largest that arrived \(largest) KB; \(stop); there and back: \(delays.joined(separator: ", "))"
        )
    }

    private func arrived(_ id: String) async -> Bool {
        let end = Date(timeIntervalSinceNow: patience)
        while Date() < end, !Task.isCancelled {
            if model.connection.seen.contains(id) { return true }
            try? await Task.sleep(for: .milliseconds(100))
        }
        return model.connection.seen.contains(id)
    }
}
