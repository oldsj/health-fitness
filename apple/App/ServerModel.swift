import AppLogic
import Foundation
import Observation
import Security
import Store

/// Sending to the user's own server, and what Settings says about it. The app does the same without it, and never waits
/// for it. What goes wrong is only in Settings.
@Observable @MainActor
final class ServerModel {
    /// `nil` if sending was never turned on.
    private(set) var link: ServerLink?
    private(set) var isSending = false

    @ObservationIgnored private let store: Store
    @ObservationIgnored private let file: LocalStateFile
    @ObservationIgnored private let sync: ServerSync
    @ObservationIgnored private let onNews: @MainActor () -> Void
    @ObservationIgnored private var lastTry: Date?
    @ObservationIgnored private var next: (at: Date, task: Task<Void, Never>)?
    @ObservationIgnored private var isLifting = false
    @ObservationIgnored private var running: Task<Bool, Never>?
    /// The user turned it on while a try with an older key was on its way out.
    @ObservationIgnored private var startsAgain = false

    /// `nil` in a build without an address.
    ///
    /// - Parameter onNews: Something here changed by what came from the server.
    init?(_ store: Store, _ file: LocalStateFile, onNews: @escaping @MainActor () -> Void) {
        let host = Bundle.main.object(forInfoDictionaryKey: "ServerHost") as? String
        guard let address = ServerAddress(host: host) else { return nil }
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String
        (self.store, self.file) = (store, file)
        self.onNews = onNews
        sync = ServerSync(store, address: address, vault: KeychainVault(), build: build ?? "")
        try? sync.forgetLeftoverKey(claudeFile, now: .now)
        look(isLifting: false)
    }

    /// Reads how far it is, and sends what is new a little later. Call it after every change.
    func look(isLifting: Bool) {
        self.isLifting = isLifting
        link = try? store.read { try $0.server() }
        let problem = link?.problem.flatMap(ServerProblem.init)
        guard let link, link.isOn, link.asksAbout == nil, link.hasNew(at: .now), problem?.needsUser != true
        else { return }
        plan(
            at: ServerTimes.next(after: lastTry, isLifting: isLifting, hasFailed: problem != nil, now: .now))
    }

    /// The app comes to the front.
    func activate() {
        guard let link, link.isOn,
            ServerTimes.isDue(after: lastTry, hasNew: link.hasNew(at: .now), now: .now)
        else { return }
        Task { await send() }
    }

    /// Sends and receives now, also after something that the user has to put right. It ends early if the time in the
    /// background is over or its task is canceled, and nothing is lost by that.
    func send() async {
        guard !isSending, link?.isOn == true else { return }
        (isSending, lastTry) = (true, .now)
        next?.task.cancel()
        next = nil
        // A stop or a set counts at once, also while years of readings are still coming.
        let run = Task { [sync] in await sync.run(onNews: { [weak self] in await self?.onNews() }) }
        running = run
        let time = BackgroundTime { run.cancel() }
        let hasNews = await withTaskCancellationHandler {
            await run.value
        } onCancel: {
            run.cancel()
        }
        (isSending, running) = (false, nil)
        // This looks too.
        if hasNews { onNews() } else { look(isLifting: isLifting) }
        time.end()
        guard startsAgain else { return }
        startsAgain = false
        Task { await send() }
    }

    private func plan(at date: Date) {
        if let next, next.at <= date { return }
        next?.task.cancel()
        let wait = date.timeIntervalSinceNow
        next = (
            date,
            Task { [weak self] in
                // The user can leave right after a save, or the watch woke the app for one.
                let time = wait < 20 ? BackgroundTime() : nil
                defer { time?.end() }
                do { try await Task.sleep(for: .seconds(wait)) } catch { return }
                // Its own task goes on, so it must not be the one that `send` cancels.
                self?.next = nil
                await self?.send()
            }
        )
    }

    // MARK: On and off

    /// The user pasted the key and tapped the button that says what goes where. Returns whether it is on.
    func turnOn(_ key: ServerKey) async -> Bool {
        running?.cancel()
        let isOn = await Task.detached { [sync] in (try? sync.turnOn(key, now: .now)) != nil }.value
        look(isLifting: isLifting)
        guard isOn else { return false }
        if isSending { startsAgain = true } else { Task { await send() } }
        return true
    }

    /// The user said that the data they were asked about is their own.
    func isOwn(_ user: RecordID) throws {
        try sync.isOwn(user, now: .now)
        look(isLifting: isLifting)
        Task { await send() }
    }

    /// The user said yes to the list with more on it than when they turned it on.
    func agree() throws {
        try sync.agree(now: .now)
        look(isLifting: isLifting)
        Task { await send() }
    }

    /// What is here stays, and so does what is there.
    func stop() throws {
        defer {
            running?.cancel()
            next?.task.cancel()
            (next, startsAgain) = (nil, false)
            look(isLifting: isLifting)
        }
        try sync.stop(claudeFile, now: .now)
    }

    /// Only the test copy turns Claude off after that, see `SuggestionModel`. Without it nothing else needs the key.
    private var claudeFile: LocalStateFile? {
        #if DEBUG
            file
        #else
            nil
        #endif
    }
}

/// The key in this phone's Keychain. It can be read once the phone was unlocked after a restart, so that sending works
/// in the night, and it goes to no other device: not with a backup, not with iCloud and not to the watch.
struct KeychainVault: KeyVault {
    struct Failure: Error { let status: OSStatus }

    private var item: [CFString: Any] {
        [
            kSecClass: kSecClassGenericPassword, kSecAttrService: "server", kSecAttrAccount: "key",
            kSecAttrSynchronizable: false,
        ]
    }

    func read() throws -> ServerKey? {
        var found: CFTypeRef?
        let query = item.merging([kSecReturnData: true, kSecMatchLimit: kSecMatchLimitOne]) { $1 }
        let status = SecItemCopyMatching(query as CFDictionary, &found)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = found as? Data else { throw Failure(status: status) }
        return ServerKey(pasted: String(decoding: data, as: UTF8.self))
    }

    func keep(_ key: ServerKey) throws {
        try remove()
        let value = Data("\(key.clientID) \(key.clientSecret)".utf8)
        let new = item.merging([
            kSecValueData: value, kSecAttrAccessible: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
        ]) { $1 }
        let status = SecItemAdd(new as CFDictionary, nil)
        guard status == errSecSuccess else { throw Failure(status: status) }
    }

    func remove() throws {
        let status = SecItemDelete(item as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw Failure(status: status) }
    }
}
