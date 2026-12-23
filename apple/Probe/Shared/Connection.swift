import Foundation
import Observation
import WatchConnectivity

/// Messages between the phone and the watch.
@MainActor @Observable
final class Connection: NSObject {
    /// What the other device has sent, already in our own terms.
    enum Incoming: Sendable {
        case testData(id: String, bytes: Int)
        case testDataSeen(id: String)
        case answer(Answer)
        case planStarted(UUID)
        case removeEverything
    }

    private(set) var isActive = false
    private(set) var problem: String?
    /// Test data the other device has confirmed, by ID.
    private(set) var seen: Set<String> = []
    @ObservationIgnored var onAnswer: (Answer) -> Void = { _ in }
    @ObservationIgnored var onRemove: () -> Void = {}

    /// Call at every launch, so messages that arrive in the background are received.
    func start() {
        guard WCSession.isSupported() else {
            problem = "This device can't talk to a watch"
            return
        }
        WCSession.default.delegate = self
        WCSession.default.activate()
    }

    var isReachable: Bool { WCSession.default.isReachable }

    // MARK: Sending

    /// Queued until delivered, even if the other device is off.
    func send(_ answer: Answer) {
        guard isActive, let data = try? JSONEncoder().encode(answer) else { return }
        WCSession.default.transferUserInfo(["kind": "answer", "answer": data])
    }

    /// Lets the phone recognize a run that was started on the watch.
    func sendStarted(_ plan: UUID) {
        guard isActive else { return }
        WCSession.default.transferUserInfo(["kind": "planStarted", "id": plan.uuidString])
    }

    func askOtherDeviceToRemoveEverything() {
        guard isActive else { return }
        WCSession.default.transferUserInfo(["kind": "remove", "id": UUID().uuidString])
    }

    /// Sends random bytes the way the day snapshot will go. Throws when they are too many.
    func sendTestData(id: String, bytes: Int) throws {
        var random = SystemRandomNumberGenerator()
        var data = Data(capacity: bytes)
        while data.count < bytes {
            withUnsafeBytes(of: random.next()) { data.append(contentsOf: $0) }
        }
        try WCSession.default.updateApplicationContext([
            "kind": "testData", "id": id, "data": Data(data.prefix(bytes)),
        ])
    }

    /// Asks the phone whether it is locked. nil when it can't be reached in time.
    nonisolated func isPhoneLocked() async -> Bool? {
        // Just after launch the connection needs a moment.
        for _ in 0..<30 {
            if WCSession.default.activationState == .activated, WCSession.default.isReachable { break }
            try? await Task.sleep(for: .milliseconds(100))
        }
        guard WCSession.default.activationState == .activated, WCSession.default.isReachable else {
            return nil
        }
        // The handlers run on a queue of WatchConnectivity's own, hence @Sendable.
        return await withCheckedContinuation { continuation in
            WCSession.default.sendMessage(
                ["kind": "isLocked"],
                replyHandler: { @Sendable reply in continuation.resume(returning: reply["locked"] as? Bool) },
                errorHandler: { @Sendable _ in continuation.resume(returning: nil) })
        }
    }

    // MARK: Receiving

    private func handle(_ incoming: Incoming) {
        switch incoming {
        case .testData(let id, _): confirm(id)
        case .testDataSeen(let id): seen.insert(id)
        case .answer(let answer): onAnswer(answer)
        case .planStarted(let id): IssuedPlans.add(id)
        case .removeEverything: onRemove()
        }
    }

    private func confirm(_ id: String) {
        let message = ["kind": "testDataSeen", "id": id]
        guard isReachable else {
            WCSession.default.transferUserInfo(message)
            return
        }
        WCSession.default.sendMessage(
            message, replyHandler: nil,
            errorHandler: { @Sendable _ in WCSession.default.transferUserInfo(message) })
    }

    private nonisolated static func read(_ message: [String: Any]) -> Incoming? {
        let id = message["id"] as? String ?? ""
        switch message["kind"] as? String {
        case "testData": return .testData(id: id, bytes: (message["data"] as? Data)?.count ?? 0)
        case "testDataSeen": return .testDataSeen(id: id)
        case "planStarted": return UUID(uuidString: id).map(Incoming.planStarted)
        case "remove": return .removeEverything
        case "answer":
            guard let data = message["answer"] as? Data else { return nil }
            return (try? JSONDecoder().decode(Answer.self, from: data)).map(Incoming.answer)
        default: return nil
        }
    }

    private nonisolated func receive(_ message: [String: Any]) {
        guard let incoming = Self.read(message) else { return }
        Task { @MainActor in handle(incoming) }
    }
}

// WatchConnectivity calls all of these on a background queue.
extension Connection: WCSessionDelegate {
    nonisolated func session(
        _ session: WCSession, activationDidCompleteWith state: WCSessionActivationState, error: (any Error)?
    ) {
        let problem = error?.localizedDescription
        Task { @MainActor in
            isActive = state == .activated
            self.problem = problem
        }
    }

    #if os(iOS)
        nonisolated func sessionDidBecomeInactive(_ session: WCSession) {}

        /// The owner switched to another watch.
        nonisolated func sessionDidDeactivate(_ session: WCSession) {
            session.activate()
        }
    #endif

    nonisolated func session(_ session: WCSession, didReceiveApplicationContext context: [String: Any]) {
        receive(context)
    }

    nonisolated func session(_ session: WCSession, didReceiveUserInfo userInfo: [String: Any]) {
        receive(userInfo)
    }

    nonisolated func session(_ session: WCSession, didReceiveMessage message: [String: Any]) {
        receive(message)
    }

    /// Only "is the phone locked" wants a reply.
    nonisolated func session(
        _ session: WCSession, didReceiveMessage message: [String: Any],
        replyHandler: @escaping ([String: Any]) -> Void
    ) {
        nonisolated(unsafe) let reply = replyHandler
        Task { @MainActor in
            reply(Platform.isLocked.map { ["locked": $0] } ?? [:])
        }
    }
}
