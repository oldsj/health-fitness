import CryptoKit
import Foundation

/// The phone's own service token for Cloudflare Access, which lets it through to the user's server.
///
/// It isn't `Codable`, and printing it shows nothing, so it can't end up in a file or a log by mistake.
public struct ServerKey: Equatable, Sendable, CustomStringConvertible, CustomDebugStringConvertible,
    CustomReflectable
{
    public let clientID: String
    public let clientSecret: String

    public init(clientID: String, clientSecret: String) {
        self.clientID = clientID
        self.clientSecret = clientSecret
    }

    /// Reads what Cloudflare's page gives when it is copied, in one piece or in two: both values, with or without
    /// the names of their headers. `nil` unless there is exactly one of each.
    public init?(pasted text: String) {
        // The name of the second header can stick to the first value, because a field can drop the line break.
        let values = text.replacing(/cf-access-client-(id|secret)/.ignoresCase(), with: " ")
        let ids = values.matches(of: /[0-9A-Za-z]{1,64}\.access/).map { String($0.output) }
        guard let id = ids.first, ids.allSatisfy({ $0 == id }) else { return nil }
        let secrets = values.replacing(id, with: " ").matches(of: /[0-9A-Za-z_\-]{32,256}/)
            .map { String($0.output) }
        guard let secret = secrets.first, secrets.allSatisfy({ $0 == secret }) else { return nil }
        self.init(clientID: id, clientSecret: secret)
    }

    /// Tells whether another key is the same one, and nothing else. A Client ID is random, so this doesn't lead back to
    /// it.
    var mark: String {
        SHA256.hash(data: Data(clientID.utf8)).prefix(8).map { String(format: "%02x", $0) }.joined()
    }

    public var description: String { "ServerKey" }
    public var debugDescription: String { "ServerKey" }
    public var customMirror: Mirror { Mirror(self, children: []) }
}

/// Where the key is kept: the Keychain in the app, and memory in tests.
public protocol KeyVault: Sendable {
    /// `nil` if there is none. Throws if it can't be read now, such as before the first unlock.
    func read() throws -> ServerKey?
    func keep(_ key: ServerKey) throws
    func remove() throws
}
