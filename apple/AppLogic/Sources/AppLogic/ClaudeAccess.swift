import Foundation
import Store

/// What the page about Claude's own apps says. The yes of the user is about exactly this.
///
/// **Whoever changes what it reads or who gets it has to raise `list`,** here and in `server/crates/tools`. Then it is
/// off for everybody until a new yes.
public enum ClaudeAccessPage {
    static let list = 1

    public static let does =
        "In the Claude app you can ask about your training and have it suggest changes. A suggestion waits here until you use it."
    public static let reads =
        "When you ask Claude something, it can look up your workouts and how hard they were, your lifts and lift workouts, your plan and your race, also older ones. Never your name, your routes or anything you typed as text."
    public static let whoGetsIt =
        "Anthropic, the company that makes Claude. Your server answers whenever Claude asks, also while this app is closed."
    /// After it was turned off.
    public static let afterOff =
        "From now on Claude gets nothing. What it read before is still in your chats there. You can delete those in the Claude app."
}

/// Whether Claude may look at this person's data on their server, as the page and the row in Settings show it.
public struct ClaudeAccessState: Equatable, Sendable {
    public enum Status: Equatable, Sendable {
        /// This phone sends nothing to a server, so there is nothing that Claude could ask.
        case noServer
        /// No answer now, so it isn't shown as off: another phone may have turned it on, or a yes may have arrived whose
        /// answer got lost. With the time when the server last said that it was off, if it did and nothing was sent since.
        case notKnown(wasOff: Date?)
        /// The server just said so.
        case off(WhyOff)
        /// The server said so, and hasn't said anything else since. That may be some time ago, see `isFresh`.
        case on(Yes)
    }

    public enum WhyOff: Equatable, Sendable {
        /// The person's sign-in isn't known to the server yet. The operator does that, and it comes before the yes.
        case notLinked
        /// Nobody said yes, or it was turned off: here, on another phone, or by the server because another person was
        /// linked. With the time of that change. Linking somebody counts as one too, so this doesn't say that it was
        /// ever on.
        case noYes(changedAt: Date?)
        /// The yes was to an older list. The page has the new one.
        case olderList
    }

    public struct Yes: Equatable, Sendable {
        public let since: Date?
        /// What goes out besides what the page says. After a change without an answer, all that may go out.
        public let groups: Set<ClaudeGroup>
        /// When Claude last asked something.
        public let lastAsked: Date?
    }

    public let status: Status
    /// The server answered just now.
    public let isFresh: Bool
    /// Why it didn't answer, or didn't do what was asked.
    public let problem: ServerProblem?
    /// The app and the server have different lists, so this app can't ask for a yes. An update does it. Turning it off
    /// works.
    public let needsUpdate: Bool
    /// "Turn on" and the switches need it. `nil` means that nobody can say yes now.
    public let question: QuestionAboutClaude?
    /// The user stopped sending, and the server hasn't said since that Claude is off. Say it in place of everything else
    /// about Claude, and never show it as off.
    public let stillOn: StillOn?

    public enum StillOn: Equatable, Sendable {
        /// With "Try again", which calls `turnOff`.
        case canTryAgain
        /// The key isn't here any more, or another one is, so this phone can't do it.
        case needsKey

        public var title: String { "Claude may still be on" }
        public var words: String {
            switch self {
            case .canTryAgain:
                "Nothing is sent any more. But your server hasn't said that Claude is off, so Claude may still be able to look up what is there. This app keeps the key until then, and only for this."
            case .needsKey:
                "Nothing is sent any more. But Claude may still be able to look up what is on your server, and this iPhone has no key any more to turn that off. Remove the connector in the Claude app, or paste the key again and turn Claude off."
            }
        }
    }
}

/// The page with exactly what the server said a moment ago. Only this can be answered with a yes, so there is none to a
/// page that nobody saw, or to one that is old.
public struct QuestionAboutClaude: Equatable, Sendable {
    fileprivate let list: Int
    /// As it came, letter by letter: the server compares it.
    fileprivate let since: String?
}

/// What the server last said, and what it may not have heard. Only in `LocalState`, so it is in no sync and no copy.
struct ClaudeAtServer: Codable, Equatable, Sendable {
    struct Answer: Codable, Equatable, Sendable {
        var isOn: Bool
        var isLinked: Bool
        var list: Int
        var since: String?
        /// Of the last yes, also of one to an older list.
        var groups: Set<ClaudeGroup>?
        var lastAsked: String?
        /// By the phone's clock.
        var saidAt: Date
    }
    var answer: Answer?
    /// A yes with these groups was on its way, and no answer came back.
    var sent: Set<ClaudeGroup>?
    /// The `ServerKey.mark` of the key that this is about. Another one can belong to somebody else.
    var key: String?

    /// As far as this phone knows.
    var mayBeOn: Bool { answer?.isOn == true || sent != nil }
}

/// The yes that lets Claude's own apps ask the server, over `/v1/claude`. See "A new yes for the connector" in
/// docs/questions.md.
///
/// The server decides, and this only shows and changes what it says. So it is never shown as off without an answer, and
/// a yes never counts before the server has it. `ClaudeChoice`, the yes to a text that the user shares by hand, has
/// nothing to do with it.
public actor ClaudeAccess {
    /// Nothing went out, because it was too late for it.
    private struct NotAsked: Error {}

    private let store: Store
    private let file: LocalStateFile
    private let address: ServerAddress
    private let vault: any KeyVault
    private let session: URLSession
    private var running: Task<ClaudeAccessState, Never>?

    public init(_ store: Store, _ file: LocalStateFile, address: ServerAddress, vault: any KeyVault) {
        self.init(store, file, address: address, vault: vault, session: ServerCall.session())
    }

    /// Another session is only for tests.
    init(
        _ store: Store, _ file: LocalStateFile, address: ServerAddress, vault: any KeyVault,
        session: URLSession
    ) {
        (self.store, self.file, self.address) = (store, file, address)
        (self.vault, self.session) = (vault, session)
    }

    /// What is known without asking, for the moment until `look` has an answer.
    public nonisolated var last: ClaudeAccessState { shown(isFresh: false, nil) }

    /// Asks the server. Call it each time the page or Settings opens, and when the app comes back to either.
    public func look() async -> ClaudeAccessState {
        // One that is going on says it too, and says it after whatever was asked for before.
        if let running { return await running.value }
        return await run { try await self.ask("GET", nil, as: $0, $1) }
    }

    /// "Turn on", or another switch while it is on.
    ///
    /// If it changed on the server since the page was made, nothing is turned on: the state says what is there now, with a
    /// new question. The same after a yes that did arrive and whose answer got lost, and then it is on.
    public func turnOn(_ groups: Set<ClaudeGroup>, _ question: QuestionAboutClaude) async -> ClaudeAccessState
    {
        let share = groups.intersection(ClaudeGroup.withSwitch)
        return await run { link, key in
            let before = self.file.state.claudeAtServer
            // Before it goes out, because the app can end before an answer comes. With what an earlier one had, which can
            // have arrived too.
            do {
                try self.file.update {
                    $0.claudeAtServer = .init(
                        answer: before?.answer, sent: share.union(before?.sent ?? []), key: key.mark)
                }
            } catch {
                throw ServerProblem.notSaved
            }
            let body = JSON.object([
                "list": question.list.json, "share": .array(share.map(\.rawValue).sorted().map(JSON.string)),
                "since": question.since.map(JSON.string) ?? .null,
            ])
            do {
                try await self.ask("PUT", body.text, as: link, key)
            } catch
                where error is NotAsked || [.unknownPhone, .notUnderstood].contains(error as? ServerProblem)
            {
                // It was never sent, or it was refused, so this one can't have arrived.
                try? self.file.update { $0.claudeAtServer = before }
                throw error
            }
        }
    }

    /// It counts from the next question of Claude. Without an answer it still shows as on, and has to be tried again.
    ///
    /// Also right after `ServerSync.stop`, which keeps the key for this if Claude may be on. Once the server has said
    /// that it is off, the key goes.
    public func turnOff() async -> ClaudeAccessState {
        await run(isTurningOff: true) { link, key in
            try await self.ask("DELETE", nil, as: link, key)
            // If that doesn't work, the next start of the app does it.
            if !link.isOn, self.file.state.claudeAtServer?.mayBeOn != true, self.isStill(link) {
                try? self.vault.remove()
            }
        }
    }

    // MARK: Asking

    /// One after the other, so that an old answer never comes after a newer one. What the user asks for doesn't wait for
    /// an answer that it makes old.
    private func run(
        isTurningOff: Bool = false, _ work: @escaping @Sendable (ServerLink, ServerKey) async throws -> Void
    ) async -> ClaudeAccessState {
        let before = running
        before?.cancel()
        let task = Task {
            _ = await before?.value
            do {
                // Before the server has said whose data it has, the key can be somebody else's.
                guard let link = self.link ?? (isTurningOff ? self.stopped : nil),
                    !link.isOn || link.storeID != nil
                else { return self.shown(isFresh: false, nil) }
                try await work(link, self.key(for: link))
                return self.shown(isFresh: true, nil)
            } catch {
                let isOver = error is CancellationError || error is NotAsked
                return self.shown(isFresh: false, isOver ? nil : error as? ServerProblem ?? .notSaved)
            }
        }
        running = task
        let state = await task.value
        if running == task { running = nil }
        return state
    }

    /// `nil` as long as nothing is sent to a server, or the user has to say first whose data it has.
    private nonisolated var link: ServerLink? {
        guard let link = try? store.read({ try $0.server() }), link.isOn, link.host == address.host,
            link.asksAbout == nil, link.problem != ServerProblem.otherUser.rawValue
        else { return nil }
        return link
    }

    /// After "Stop sending", as long as Claude may still be on.
    private nonisolated var stopped: ServerLink? {
        guard file.state.claudeAtServer?.mayBeOn == true, let link = try? store.read({ try $0.server() }),
            !link.isOn
        else { return nil }
        return link
    }

    private nonisolated func isStill(_ link: ServerLink) -> Bool {
        if link.isOn { return self.link?.turn == link.turn }
        guard let now = try? store.read({ try $0.server() }) else { return false }
        return !now.isOn && now.turn == link.turn
    }

    private nonisolated func key(for link: ServerLink) throws -> ServerKey {
        let kept: ServerKey?
        // Before the first unlock after a restart it can't be read, which is no reason to say that it is gone.
        do { kept = try vault.read() } catch { throw ServerProblem.notNow }
        // After "Stop sending" only the key that the yes was given with, and only where it was given: another one can be
        // somebody else's, whose Claude this phone must not turn off.
        guard let kept,
            link.isOn || link.host == address.host && kept.mark == file.state.claudeAtServer?.key
        else { throw ServerProblem.noKey }
        return kept
    }

    private nonisolated func ask(
        _ method: String, _ body: String?, as link: ServerLink, _ key: ServerKey
    ) async throws {
        // After `turnOn` has saved that a yes goes out. So whoever stops sending either finds that, or is found here.
        guard !Task.isCancelled, isStill(link) else { throw NotAsked() }
        let call = ServerCall(address: address, session: session)
        let (data, response) = try await call.send(method, body, to: address.claude, key: key)
        let fields = try ServerCall.fields(data, response)
        if response.statusCode == 409 {
            // It changed meanwhile, or the lists are different. What is there now says which.
            guard method == "PUT", [.string("changed"), .string("other_list")].contains(fields["error"])
            else {
                throw ServerProblem.oddAnswer
            }
            do { return try await ask("GET", nil, as: link, key) } catch is NotAsked {
                throw CancellationError()
            }
        }
        guard let answer = ClaudeAtServer.Answer(fields, saidAt: .now) else { throw ServerProblem.oddAnswer }
        // The user stopped sending meanwhile, maybe to begin again with the key of somebody else.
        guard isStill(link) else { throw CancellationError() }
        do { try file.update { $0.claudeAtServer = .init(answer: answer, key: key.mark) } } catch {
            throw ServerProblem.notSaved
        }
    }

    private nonisolated func shown(isFresh: Bool, _ problem: ServerProblem?) -> ClaudeAccessState {
        let (kept, isHere) = (file.state.claudeAtServer, link != nil)
        func date(_ text: String?) -> Date? { text.flatMap { Moment(json: .string($0)) }?.date }
        let status: ClaudeAccessState.Status
        switch kept?.answer {
        case let answer? where answer.isOn:
            // Also if nothing is sent any more: the server has the data, and its yes.
            status = .on(
                .init(
                    since: date(answer.since), groups: (answer.groups ?? []).union(kept?.sent ?? []),
                    lastAsked: date(answer.lastAsked)))
        case _ where kept?.sent != nil:
            status = .notKnown(wasOff: nil)
        case _ where !isHere:
            status = .noServer
        case let answer? where isFresh:
            let why: ClaudeAccessState.WhyOff =
                answer.groups == nil ? .noYes(changedAt: date(answer.since)) : .olderList
            status = .off(answer.isLinked ? why : .notLinked)
        case let answer:
            status = .notKnown(wasOff: answer?.saidAt)
        }
        let stillOn = stopped.map { link -> ClaudeAccessState.StillOn in
            do { _ = try key(for: link) } catch ServerProblem.noKey { return .needsKey } catch {}
            return .canTryAgain
        }
        let answer = isFresh && isHere ? kept?.answer : nil
        let isSameList = answer?.list == ClaudeAccessPage.list
        return ClaudeAccessState(
            status: status, isFresh: answer != nil, problem: problem,
            needsUpdate: answer != nil && !isSameList,
            question: answer.flatMap { answer in
                answer.isLinked && isSameList
                    ? QuestionAboutClaude(list: ClaudeAccessPage.list, since: answer.since) : nil
            }, stillOn: stillOn)
    }
}

extension ClaudeAtServer.Answer {
    /// Takes only what our server would say.
    fileprivate init?(_ fields: [String: JSON], saidAt: Date) {
        func text(_ name: String) -> String?? {
            switch fields[name] {
            case nil, .null: .some(nil)
            case .string(let text): .some(text)
            default: nil
            }
        }
        guard let isOn = fields["on"].flatMap(Bool.init(json:)),
            let isLinked = fields["linked"].flatMap(Bool.init(json:)),
            let list = fields["list"].flatMap(Int.init(json:)), fields["since"] != nil,
            let since = text("since"), let lastAsked = text("last_asked_at")
        else { return nil }
        if case .array(let names)? = fields["share"] {
            let groups = names.compactMap { String(json: $0).flatMap(ClaudeGroup.init) }
            // A newer server can have groups that this app doesn't know. With this app's own list it can't.
            guard groups.count == names.count || list != ClaudeAccessPage.list else { return nil }
            self.groups = Set(groups)
        } else if isOn {
            return nil
        }
        (self.isOn, self.isLinked, self.list) = (isOn, isLinked, list)
        (self.since, self.lastAsked, self.saidAt) = (since, lastAsked, saidAt)
    }
}
