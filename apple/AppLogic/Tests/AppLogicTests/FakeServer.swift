import Foundation
import Synchronization
import Testing

@testable import AppLogic
@testable import Store

/// Plays the server and the network, by the rules in docs/architecture.md, "Between phone and server". Each has a host
/// of its own. The real server is tried with the app itself: see the verify skill.
final class FakeServer: Sendable {
    enum Cut { case beforeTheServer, beforeTheAnswer }

    struct State {
        var user = RecordID.new()
        var store = RecordID.new()
        var last = 0
        var rows: [String: (version: Int, record: JSON)] = [:]
        /// The Client IDs that are registered.
        var phones: Set<String> = []
        var backupAt: String?
        /// What its clock says, as in `Date` of an answer.
        var date: String?
        /// A kind that this version of the server doesn't know.
        var refuses: Kind?
        var page = 500
        /// What happens to the next requests. `nil` is nothing special.
        var cuts: [Cut?] = []
        /// In place of the answer.
        var says: (@Sendable () -> (status: Int, headers: [String: String], body: String))?
        /// Happens once, while the next request is on its way.
        var meanwhile: (@Sendable () -> Void)?
        /// What the keys of other users reach, by their Client IDs.
        var others: [String: FakeServer] = [:]
        /// What `/v1/claude` goes by.
        var claude = Claude()
        /// What came in, whole.
        var requests: [(URLRequest, body: String)] = []
    }
    /// The yes for Claude, as the real one keeps it.
    struct Claude {
        var list = 1
        var isLinked = true
        /// Of the last change, also to off.
        var since: String?
        var yes: (list: Int, share: JSON)?
        private var changes = 0

        mutating func change(_ yes: (list: Int, share: JSON)?) {
            changes += 1
            (self.yes, since) = (yes, "2026-03-18T17:00:00.\(100 + changes)Z")
        }
    }
    let state = Mutex(State())
    let host = "\(UUID().uuidString.lowercased()).example.com"

    init(phones: [ServerKey] = [invented]) {
        state.withLock { $0.phones = Set(phones.map(\.clientID)) }
        FakeNet.servers.withLock { $0[host] = self }
    }

    static let invented = ServerKey(
        clientID: String(repeating: "1a", count: 16) + ".access",
        clientSecret: "invented-" + String(repeating: "2b", count: 32))
    /// Of another user.
    static let another = ServerKey(
        clientID: String(repeating: "3c", count: 16) + ".access",
        clientSecret: "invented-" + String(repeating: "4d", count: 32))

    func set(_ change: (inout sending State) -> Void) { state.withLock { change(&$0) } }
    var requests: [String] { state.withLock { $0.requests.map(\.body) } }
    /// The records in it, as an export has them.
    var records: [String] { state.withLock { $0.rows.values.map(\.record.text) }.sorted() }

    static func key(_ record: JSON) -> String {
        guard case .object(let fields) = record else { return "" }
        return "\(fields["kind"]?.text ?? "") \(fields["id"]?.text ?? "")"
    }

    /// As an edit from another phone, or from a newer version of the app.
    func put(_ record: JSON) {
        state.withLock { state in
            state.last += 1
            state.rows[Self.key(record)] = (state.last, record)
        }
    }

    // MARK: Answering

    fileprivate func answer(_ request: URLRequest, _ body: Data) -> (HTTPURLResponse, Data)? {
        let id = request.value(forHTTPHeaderField: "CF-Access-Client-Id") ?? ""
        if let other = state.withLock({ $0.others[id] }) { return other.answer(request, body) }
        let meanwhile = state.withLock { state in
            defer { state.meanwhile = nil }
            return state.meanwhile
        }
        meanwhile?()
        return state.withLock { state in
            state.requests.append((request, String(decoding: body, as: UTF8.self)))
            let cut = state.cuts.isEmpty ? nil : state.cuts.removeFirst()
            if cut == .beforeTheServer { return nil }
            var said: (status: Int, headers: [String: String], body: String)
            if let says = state.says {
                said = says()
            } else {
                let isClaude = request.url?.path() == "/v1/claude"
                let (status, answer) =
                    isClaude ? Self.claude(request, body, &state) : Self.sync(request, body, &state)
                said = (status, ["Content-Type": "application/json"], answer.text)
                said.headers["Date"] = state.date
            }
            if cut == .beforeTheAnswer { return nil }
            return (
                HTTPURLResponse(
                    url: request.url!, statusCode: said.status, httpVersion: nil, headerFields: said.headers)!,
                Data(said.body.utf8)
            )
        }
    }

    private static func claude(
        _ request: URLRequest, _ body: Data, _ state: inout State
    ) -> (Int, JSON) {
        func error(_ name: String) -> JSON { .object(["error": .string(name)]) }
        guard state.phones.contains(request.value(forHTTPHeaderField: "CF-Access-Client-Id") ?? "") else {
            return (401, error("unauthorized"))
        }
        switch request.httpMethod {
        case "DELETE": state.claude.change(nil)
        case "PUT":
            guard case .object(let fields)? = try? JSON(parsing: body), let share = fields["share"],
                let since = fields["since"]
            else { return (400, error("bad_request")) }
            guard fields["list"] == state.claude.list.json else { return (409, error("other_list")) }
            guard since == state.claude.since.map(JSON.string) ?? .null else {
                return (409, error("changed"))
            }
            state.claude.change((state.claude.list, share))
        default: break
        }
        let claude = state.claude
        var said: [String: JSON] = [
            "on": .bool(claude.yes?.list == claude.list), "list": claude.list.json,
            "linked": .bool(claude.isLinked), "since": claude.since.map(JSON.string) ?? .null,
        ]
        if let yes = claude.yes { (said["share"], said["last_asked_at"]) = (yes.share, .null) }
        return (200, .object(said))
    }

    private static func sync(_ request: URLRequest, _ body: Data, _ state: inout State) -> (Int, JSON) {
        func error(_ name: String) -> JSON { .object(["error": .string(name)]) }
        guard request.httpMethod == "POST", request.url?.path() == "/v1/sync",
            request.value(forHTTPHeaderField: "CF-Access-Client-Secret") != nil,
            state.phones.contains(request.value(forHTTPHeaderField: "CF-Access-Client-Id") ?? "")
        else { return (401, error("unauthorized")) }
        guard case .object(let fields)? = try? JSON(parsing: body), body.count <= 4 * 1_048_576,
            let cursor = fields["cursor"].flatMap(Int.init(json:)),
            case .array(let changes) = fields["changes"],
            changes.count <= 500
        else { return (400, error("bad_request")) }
        guard fields["store_id"] == .string(state.store.text), cursor <= state.last else {
            return (
                409,
                .object([
                    "error": .string("store_changed"), "store_id": state.store.json,
                    "user_id": state.user.json,
                ])
            )
        }
        let before = state.last
        let results = changes.map { change -> JSON in
            guard case .object(let fields) = change, let json = fields["record"],
                let base = fields["base_version"].flatMap(Int.init(json:))
            else { return .null }
            return take(json, base, &state)
        }
        var skips: [JSON] = []
        if case .array(let kinds) = fields["skips"] { skips = kinds }
        let newer = state.rows.values.filter { row in
            guard cursor < row.version, row.version <= before, case .object(let record) = row.record else {
                return false
            }
            return !skips.contains { $0 == record["kind"] }
        }.sorted { $0.version < $1.version }
        let page = newer.prefix(state.page)
        let hasMore = page.count < newer.count
        return (
            200,
            .object([
                "store_id": state.store.json, "cursor": (hasMore ? page.last!.version : state.last).json,
                "more": .bool(hasMore), "results": .array(results),
                "changes": .array(
                    page.map { .object(["version": $0.version.json, "record": $0.record]) }),
                "last_backup_at": state.backupAt.map(JSON.string) ?? .null, "notices": .array([]),
            ])
        )
    }

    private static func take(_ json: JSON, _ base: Int, _ state: inout State) -> JSON {
        guard let next = try? Record(json: json), next.kind != state.refuses else {
            return .object([
                "status": .string("refused"), "reason": .string("newer_app"), "at": .string("#/kind"),
            ])
        }
        if let old = state.rows[key(json)] {
            if old.record.isIdentical(to: json) {
                return .object(["status": .string("saved"), "version": old.version.json])
            }
            let merged = try? Record(json: old.record).merged(with: next)
            guard base == old.version, merged?.json.isIdentical(to: json) == true else {
                return .object([
                    "status": .string("stale"), "version": old.version.json, "record": old.record,
                ])
            }
        }
        state.last += 1
        state.rows[key(json)] = (state.last, json)
        return .object(["status": .string("saved"), "version": state.last.json])
    }
}

/// Every connection of these tests ends here, whatever its host is. Nothing goes to the real network.
final class FakeNet: URLProtocol {
    static let servers = Mutex<[String: FakeServer]>([:])

    static var session: URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [FakeNet.self]
        return ServerCall.session(configuration)
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        var body = Data()
        if let stream = request.httpBodyStream {
            stream.open()
            var buffer = [UInt8](repeating: 0, count: 65_536)
            while case let count = stream.read(&buffer, maxLength: buffer.count), count > 0 {
                body.append(contentsOf: buffer[..<count])
            }
            stream.close()
        }
        let server = Self.servers.withLock { $0[request.url?.host() ?? ""] }
        guard request.url?.scheme == "https", let (response, data) = server?.answer(request, body) else {
            client?.urlProtocol(self, didFailWithError: URLError(.networkConnectionLost))
            return
        }
        if let to = response.value(forHTTPHeaderField: "Location").flatMap(URL.init) {
            var next = request
            next.url = to
            client?.urlProtocol(self, wasRedirectedTo: next, redirectResponse: response)
        }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: data)
        client?.urlProtocolDidFinishLoading(self)
    }
}

/// In memory, in place of the Keychain.
final class FakeVault: KeyVault {
    private let key = Mutex<ServerKey?>(nil)
    func read() throws -> ServerKey? { key.withLock { $0 } }
    func keep(_ key: ServerKey) throws { self.key.withLock { $0 = key } }
    func remove() throws { key.withLock { $0 = nil } }
}
