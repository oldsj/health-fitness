import Foundation
import Store

/// The one address of the user's server that the app uses.
public struct ServerAddress: Hashable, Sendable {
    let host: String
    let sync: URL
    /// Whether Claude may ask, see `ClaudeAccess`.
    let claude: URL

    /// - Parameter host: From the build settings, such as `training.example.com`, without `https://`: there is no other
    ///   way to it. Empty means that this build has no server.
    public init?(host: String?) {
        guard let host, host.wholeMatch(of: /[0-9A-Za-z]([0-9A-Za-z.\-]*[0-9A-Za-z])?(:[0-9]{1,5})?/) != nil,
            let sync = URL(string: "https://\(host)/v1/sync"),
            let claude = URL(string: "https://\(host)/v1/claude")
        else { return nil }
        (self.host, self.sync, self.claude) = (host.lowercased(), sync, claude)
    }
}

/// Why a try ended without everything being sent. Whatever it is, nothing here is changed or deleted by it.
public enum ServerProblem: String, Error, Sendable {
    /// No connection, or it was cut.
    case noConnection
    /// The server is there and can't answer now, also when it couldn't check the key.
    case notNow
    /// 401: the server, or Cloudflare in front of it, doesn't know this phone.
    case unknownPhone
    /// The key belongs to somebody else's data.
    case otherUser
    /// Something that isn't our server's answer, such as a login page, a redirect or an empty page.
    case oddAnswer
    /// 400, 404 or 413 from our own server. The app and the server don't fit together.
    case notUnderstood
    /// Sending is on, and the key isn't there any more.
    case noKey
    /// Something here couldn't be read or saved.
    case notSaved

    /// Trying again by itself after the next save won't help. The next start of the app or the night still does,
    /// because the owner can have put it right at Cloudflare.
    public var needsUser: Bool {
        switch self {
        case .noConnection, .notNow, .notSaved: false
        case .unknownPhone, .otherUser, .oddAnswer, .notUnderstood, .noKey: true
        }
    }
}

/// One request to `POST /v1/sync` and its answer. What the fields mean is in docs/architecture.md, "Between phone
/// and server".
struct ServerCall: Sendable {
    enum Reply: Equatable {
        case synced(Synced)
        /// The data is in another store than the phone thought. Without a user it counts as somebody else's.
        case storeChanged(store: RecordID, user: RecordID?)
    }

    struct Synced: Equatable {
        enum Result: Equatable {
            case saved(version: Int)
            /// With what the server has, as it came, unless that was too much for one answer.
            case stale(version: Int, record: JSON)
            case staleWithoutCopy
            case refused(reason: String)
        }
        var cursor: Int
        var hasMore: Bool
        /// One for each change that was sent, in the same order.
        var results: [Result]
        var changes: [(version: Int, record: JSON)]
        var backupAt: Moment?
        /// What the server's clock said, if it said it. The phone's can be wrong.
        var saidAt: Date?

        static func == (a: Self, b: Self) -> Bool {
            a.cursor == b.cursor && a.hasMore == b.hasMore && a.results == b.results
                && a.changes.elementsEqual(b.changes, by: ==) && a.backupAt == b.backupAt
        }
    }

    let address: ServerAddress
    let session: URLSession

    /// Nothing is kept: no cookies, no cache and no passwords. And no redirect is followed, because it would take the
    /// key and the records somewhere else.
    static func session(_ configuration: URLSessionConfiguration = .ephemeral) -> URLSession {
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.urlCache = nil
        configuration.urlCredentialStorage = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.timeoutIntervalForRequest = 30
        configuration.timeoutIntervalForResource = 300
        return URLSession(configuration: configuration, delegate: NoRedirects(), delegateQueue: nil)
    }

    /// - Parameters:
    ///   - store: `nil` as long as the server hasn't said it. It then answers with it, and takes nothing.
    ///   - isWithoutReadings: Of what is new there, everything but the readings from Apple Health.
    func sync(
        _ changes: [ServerChange], store: RecordID?, cursor: Int, isWithoutReadings: Bool, key: ServerKey
    ) async throws -> Reply {
        let list = changes.map { #"{"base_version":\#($0.baseVersion),"record":\#($0.text)}"# }
        let skips = isWithoutReadings ? #""skips":["\#(Kind.healthDay.rawValue)"],"# : ""
        let body =
            #"{"store_id":"\#(store?.text ?? "")","cursor":\#(cursor),\#(skips)"changes":[\#(list.joined(separator: ","))]}"#
        let (data, response) = try await send("POST", body, to: address.sync, key: key)
        return try Self.read(data, response, sent: changes.count, store: store, cursor: cursor)
    }

    func send(
        _ method: String, _ body: String?, to url: URL, key: ServerKey
    ) async throws -> (Data, HTTPURLResponse) {
        var request = URLRequest(url: url)
        request.httpMethod = method
        // Only here: `/v1/health` needs no sign-in, so nothing that asks for it may send these.
        request.setValue(key.clientID, forHTTPHeaderField: "CF-Access-Client-Id")
        request.setValue(key.clientSecret, forHTTPHeaderField: "CF-Access-Client-Secret")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = Data(body.utf8)
        }
        let (data, response): (Data, URLResponse)
        do {
            (data, response) = try await session.data(for: request)
        } catch {
            if Task.isCancelled { throw CancellationError() }
            throw ServerProblem.noConnection
        }
        guard let response = response as? HTTPURLResponse else { throw ServerProblem.oddAnswer }
        return (data, response)
    }

    /// The fields of a 200 or a 409 from our server. Anything else is no answer.
    static func fields(_ data: Data, _ response: HTTPURLResponse) throws -> [String: JSON] {
        switch response.statusCode {
        case 401: throw ServerProblem.unknownPhone
        case 429, 500...: throw ServerProblem.notNow
        default: break
        }
        guard response.mimeType == "application/json", case .object(let fields)? = try? JSON(parsing: data)
        else { throw ServerProblem.oddAnswer }
        switch (response.statusCode, fields["error"]) {
        case (200, _), (409, _): break
        case (400, .string("bad_request")), (404, .string("not_found")), (413, .string("too_large")):
            throw ServerProblem.notUnderstood
        default: throw ServerProblem.oddAnswer
        }
        return fields
    }

    /// Takes only what our server would say, whole.
    static func read(
        _ data: Data, _ response: HTTPURLResponse, sent: Int, store: RecordID?, cursor: Int
    ) throws -> Reply {
        let fields = try fields(data, response)
        let said = fields["store_id"].flatMap(RecordID.init(json:))
        if response.statusCode == 409 {
            guard fields["error"] == .string("store_changed"), let said else {
                throw ServerProblem.oddAnswer
            }
            return .storeChanged(store: said, user: fields["user_id"].flatMap(RecordID.init(json:)))
        }
        guard let store, said == store, var synced = Synced(fields), synced.results.count == sent,
            synced.isPossible(after: cursor)
        else { throw ServerProblem.oddAnswer }
        synced.saidAt = response.value(forHTTPHeaderField: "Date").flatMap { try? Date($0, strategy: .http) }
        return .synced(synced)
    }
}

extension ServerCall.Synced {
    fileprivate init?(_ fields: [String: JSON]) {
        guard let cursor = fields["cursor"].flatMap(Int.init(json:)),
            let hasMore = fields["more"].flatMap(Bool.init(json:)),
            case .array(let results) = fields["results"], case .array(let changes) = fields["changes"]
        else { return nil }
        (self.cursor, self.hasMore) = (cursor, hasMore)
        self.results = results.compactMap(Result.init)
        self.changes = changes.compactMap { change in
            guard case .object(let fields) = change, let record = fields["record"], case .object = record,
                let version = fields["version"].flatMap(Int.init(json:))
            else { return nil }
            return (version, record)
        }
        guard self.results.count == results.count, self.changes.count == changes.count else { return nil }
        switch fields["last_backup_at"] {
        case nil, .null: backupAt = nil
        case let at?:
            guard let at = Moment(json: at) else { return nil }
            backupAt = at
        }
    }

    /// New records come in the order of their versions, and only ones that the phone hasn't seen. Something else would
    /// make it skip some, or ask forever.
    fileprivate func isPossible(after old: Int) -> Bool {
        let versions = [old] + changes.map(\.version)
        guard zip(versions, versions.dropFirst()).allSatisfy(<), versions.last! <= cursor else {
            return false
        }
        // It gives at least one copy if there is any, or the phone would send the same again and again.
        let isAnswered = results.contains { if case .staleWithoutCopy = $0 { false } else { true } }
        return (!hasMore || cursor > old) && (results.isEmpty || isAnswered)
    }
}

extension ServerCall.Synced.Result {
    fileprivate init?(_ json: JSON) {
        guard case .object(let fields) = json else { return nil }
        let version = fields["version"].flatMap(Int.init(json:)).flatMap { $0 > 0 ? $0 : nil }
        switch (fields["status"], version, fields["record"]) {
        case (.string("saved"), let version?, _): self = .saved(version: version)
        case (.string("stale"), let version?, let record?): self = .stale(version: version, record: record)
        case (.string("stale"), nil, nil): self = .staleWithoutCopy
        case (.string("refused"), _, _):
            guard let reason = fields["reason"].flatMap(String.init(json:)) else { return nil }
            self = .refused(reason: reason)
        default: return nil
        }
    }
}

/// The answer to a request is then the redirect itself.
private final class NoRedirects: NSObject, URLSessionTaskDelegate {
    func urlSession(
        _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest
    ) async -> URLRequest? { nil }
}
