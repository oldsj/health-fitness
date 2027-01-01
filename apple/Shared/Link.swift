import AppLogic
import Foundation
import WatchConnectivity

/// The connection between the phone and the watch. It carries what `Exchange` makes and knows nothing of
/// what is in it.
///
/// Create it when the app starts, not with a screen: the system also starts the app in the background to
/// hand over what has arrived.
@MainActor
final class Link: NSObject {
    /// The names in the dictionaries that WatchConnectivity takes.
    private enum Kind: String { case day, records, receipts, hello, onScreen, heart }

    /// Called for everything that comes in.
    var onDay: (Data) -> Void = { _ in }
    var onMessage: (Data) -> Void = { _ in }
    /// The time to send what is left: the connection is ready, or the other app has just come up.
    var onReady: () -> Void = {}
    /// The watch app is on screen, and whether a workout is going on there.
    var onScreen: (_ isBusy: Bool) -> Void = { _ in }
    /// The last day couldn't be delivered.
    var onDayLost: () -> Void = {}
    /// On the watch: what it measures right now. Only the phone asks, and the answer is kept nowhere.
    static var heart: () -> Data? = { nil }

    private var session: WCSession { .default }
    #if DEBUG && targetEnvironment(simulator)
        private let folder = FolderLink()
    #endif

    func start() {
        #if DEBUG && targetEnvironment(simulator)
            if let folder {
                folder.start { [weak self] in self?.receive($1, Kind(rawValue: $0)) }
                return isReadyAgain()
            }
        #endif
        guard WCSession.isSupported() else { return }
        session.delegate = self
        session.activate()
    }

    /// There is another device with the app.
    var isReady: Bool {
        #if DEBUG && targetEnvironment(simulator)
            if folder != nil { return true }
        #endif
        guard WCSession.isSupported(), session.activationState == .activated else { return false }
        #if os(iOS)
            return session.isPaired && session.isWatchAppInstalled
        #else
            return true
        #endif
    }

    #if os(iOS)
        /// What there is to start a workout on. `unknown` until the system has said it.
        enum Watch { case unknown, none, noApp, ready }

        var watch: Watch {
            #if DEBUG && targetEnvironment(simulator)
                // `-watch ready`, `noApp` or `none`, because a phone's simulator has no watch.
                if folder != nil { return .ready }
                switch UserDefaults.standard.string(forKey: "watch") {
                case "none": return .none
                case "noApp": return .noApp
                case "ready": return .ready
                default: break
                }
            #endif
            guard WCSession.isSupported() else { return .none }
            guard session.activationState == .activated else { return .unknown }
            return !session.isPaired ? .none : session.isWatchAppInstalled ? .ready : .noApp
        }
    #endif

    // MARK: Sending

    /// The watch app is on screen now. One that can't go at once is dropped, because later it wouldn't be true.
    func sayOnScreen(isBusy: Bool) {
        let data = Data([isBusy ? 1 : 0])
        guard isReady, !isSentToFolder([data], .onScreen), session.isReachable else { return }
        session.sendMessage(
            [Kind.onScreen.rawValue: data], replyHandler: nil, errorHandler: { @Sendable _ in })
    }

    /// Records, which the system queues until they are delivered, also when this app is closed. If the other
    /// app is open they go at once too. Getting them twice does no harm.
    func send(_ records: [Data]) { send(records, .records) }

    /// Only what is new, such as one set of a lift. What still waits from before goes too.
    func sendToo(_ records: [Data]) { send(records, .records, inPlaceOfWaiting: false) }

    func sayHello(_ hello: Data) { send([hello], .hello) }

    /// Most hold all there is to say, so they take the place of what still waits from before.
    private func send(_ messages: [Data], _ kind: Kind, inPlaceOfWaiting: Bool = true) {
        guard isReady, !isSentToFolder(messages, kind, inPlaceOfWaiting: inPlaceOfWaiting) else { return }
        for transfer in session.outstandingUserInfoTransfers
        where inPlaceOfWaiting && transfer.userInfo[kind.rawValue] != nil { transfer.cancel() }
        for data in messages {
            queue(data, kind)
            guard session.isReachable, data.count <= Exchange.mostBytes else { continue }
            session.sendMessage([kind.rawValue: data], replyHandler: nil, errorHandler: { @Sendable _ in })
        }
    }

    /// One that gets lost does no harm: the records come again, and with them another one.
    func send(receipts data: Data) {
        guard isReady, !isSentToFolder([data], .receipts, inPlaceOfWaiting: false) else { return }
        guard session.isReachable, data.count <= Exchange.mostBytes else { return queue(data, .receipts) }
        session.sendMessage(
            [Kind.receipts.rawValue: data], replyHandler: nil,
            errorHandler: { @Sendable _ in Task { @MainActor in self.queue(data, .receipts) } })
    }

    private func queue(_ data: Data, _ kind: Kind) {
        if data.count > Exchange.mostBytes {
            sendFile(data, kind)
        } else {
            session.transferUserInfo([kind.rawValue: data])
        }
    }

    /// On the phone: what the watch measures right now. `nil` when it can't be reached. Nothing of it waits in a queue.
    func askForHeart() async -> Data? {
        guard isReady, session.activationState == .activated, session.isReachable else { return nil }
        return await withCheckedContinuation { answer in
            // WatchConnectivity calls one of the two, once.
            session.sendMessage(
                [Kind.heart.rawValue: Data()],
                replyHandler: { @Sendable in answer.resume(returning: $0[Kind.heart.rawValue] as? Data) },
                errorHandler: { @Sendable _ in answer.resume(returning: nil) })
        }
    }

    /// The day. Only the last one matters, so it takes the place of one that hasn't gone yet. Returns
    /// whether it is on its way.
    func send(day data: Data) -> Bool {
        guard isReady else { return false }
        if isSentToFolder([data], .day) { return true }
        if data.count <= Exchange.mostBytes,
            (try? session.updateApplicationContext([Kind.day.rawValue: data])) != nil
        {
            return true
        }
        // Too large for the system.
        for transfer in daysOnTheirWay { transfer.cancel() }
        return sendFile(data, .day)
    }

    private var daysOnTheirWay: [WCSessionFileTransfer] {
        session.outstandingFileTransfers.filter {
            $0.file.metadata?["kind"] as? String == Kind.day.rawValue
        }
    }

    @discardableResult
    private func sendFile(_ data: Data, _ kind: Kind) -> Bool {
        let url = DataFolder.url.appending(path: "sending-\(UUID().uuidString)")
        guard (try? data.write(to: url)) != nil else { return false }
        session.transferFile(url, metadata: ["kind": kind.rawValue])
        return true
    }

    /// Only in the simulator.
    private func isSentToFolder(_ messages: [Data], _ kind: Kind, inPlaceOfWaiting: Bool = true) -> Bool {
        #if DEBUG && targetEnvironment(simulator)
            guard let folder else { return false }
            folder.send(messages, kind.rawValue, inPlaceOfWaiting: inPlaceOfWaiting)
            return true
        #else
            return false
        #endif
    }

    // MARK: Receiving

    /// Returns when everything that has arrived is handled, so that the system doesn't stop the app before.
    func finishReceiving() async {
        for _ in 0..<100 {
            if session.activationState == .activated, !session.hasContentPending { break }
            try? await Task.sleep(for: .milliseconds(100))
        }
        // The last of it may still be on its way from the queue of WatchConnectivity to here.
        try? await Task.sleep(for: .milliseconds(200))
    }

    private nonisolated func receive(_ data: Data?, _ kind: Kind?) {
        guard let data, let kind else { return }
        Task { @MainActor in
            switch kind {
            case .day: onDay(data)
            case .records, .receipts, .hello: onMessage(data)
            case .onScreen: onScreen(data.first == 1)
            case .heart: break
            }
        }
    }

    private nonisolated func receive(_ message: [String: Any]) {
        for (name, value) in message { receive(value as? Data, Kind(rawValue: name)) }
    }

    private nonisolated func isReadyAgain() { Task { @MainActor in onReady() } }
}

// WatchConnectivity calls all of these on a queue of its own.
extension Link: WCSessionDelegate {
    nonisolated func session(
        _ session: WCSession, activationDidCompleteWith state: WCSessionActivationState, error: (any Error)?
    ) { isReadyAgain() }

    #if os(iOS)
        nonisolated func sessionDidBecomeInactive(_ session: WCSession) {}
        /// The user switched to another watch.
        nonisolated func sessionDidDeactivate(_ session: WCSession) { session.activate() }
        /// The app was installed on the watch, or removed.
        nonisolated func sessionWatchStateDidChange(_ session: WCSession) { isReadyAgain() }
    #endif

    nonisolated func sessionReachabilityDidChange(_ session: WCSession) {
        if session.isReachable { isReadyAgain() }
    }

    nonisolated func session(_ session: WCSession, didReceiveApplicationContext context: [String: Any]) {
        receive(context)
    }
    nonisolated func session(_ session: WCSession, didReceiveUserInfo userInfo: [String: Any]) {
        receive(userInfo)
    }
    nonisolated func session(_ session: WCSession, didReceiveMessage message: [String: Any]) {
        receive(message)
    }
    /// Only `askForHeart` wants an answer.
    nonisolated func session(
        _ session: WCSession, didReceiveMessage message: [String: Any],
        replyHandler: @escaping ([String: Any]) -> Void
    ) {
        nonisolated(unsafe) let reply = replyHandler
        Task { @MainActor in reply(Self.heart().map { [Kind.heart.rawValue: $0] } ?? [:]) }
    }
    /// The system deletes the file when this returns.
    nonisolated func session(_ session: WCSession, didReceive file: WCSessionFile) {
        receive(
            try? Data(contentsOf: file.fileURL),
            (file.metadata?["kind"] as? String).flatMap(Kind.init(rawValue:)))
    }

    nonisolated func session(
        _ session: WCSession, didFinish fileTransfer: WCSessionFileTransfer, error: (any Error)?
    ) {
        try? FileManager.default.removeItem(at: fileTransfer.file.fileURL)
        guard error != nil, fileTransfer.file.metadata?["kind"] as? String == Kind.day.rawValue else {
            return
        }
        // One that a newer day took the place of isn't lost.
        Task { @MainActor in if daysOnTheirWay.isEmpty { onDayLost() } }
    }
}
