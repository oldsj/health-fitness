import Core
import Foundation
import Store

extension Store {
    /// Brings in a copy. One whose settings the rules refuse changes nothing, because the app couldn't open
    /// with them.
    public func bringIn(_ copy: Data) throws -> Writer.MergeResult {
        try importFile(copy) { (reader: Reader) in
            do {
                _ = try Core::Config(reader.config()?.body, reader.profile()?.body)
            } catch is DecodingError {
                throw StoreError.damaged("the settings")
            }
        }
    }
}
