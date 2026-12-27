import Core
import Foundation
import Store

extension Store {
    /// Brings in a copy. One whose settings the rules refuse changes nothing, because the app couldn't open
    /// with them.
    ///
    /// Into a week that is still partly a guess, the rest of it comes from the copy. What the user said here stays,
    /// whatever its date is.
    public func bringIn(_ copy: Data) throws -> Writer.MergeResult {
        var here: SaidHere?
        return try importFile(copy) {
            here = try SaidHere($0)
        } after: { writer in
            try here?.save(writer)
            do {
                _ = try Core::Config(writer.reader.config()?.body, writer.reader.profile()?.body)
            } catch is DecodingError {
                throw StoreError.damaged("the settings")
            }
        }
    }
}
