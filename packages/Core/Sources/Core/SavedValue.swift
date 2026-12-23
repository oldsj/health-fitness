/// A saved setting of any shape, to put saved settings on top of the defaults.
enum SavedValue: Codable {
    case bool(Bool)
    case whole(Int)
    case number(Double)
    case text(String)
    case list([SavedValue])
    case group([String: SavedValue])

    /// Any key, so that unknown ones can be read too.
    private struct Key: CodingKey {
        let stringValue: String
        var intValue: Int? { nil }

        init(stringValue: String) { self.stringValue = stringValue }
        init?(intValue: Int) { nil }
    }

    init(from decoder: any Decoder) throws {
        if let saved = try? decoder.container(keyedBy: Key.self) {
            var group: [String: SavedValue] = [:]
            for key in saved.allKeys where try !saved.decodeNil(forKey: key) {
                group[key.stringValue] = try saved.decode(SavedValue.self, forKey: key)
            }
            self = .group(group)
        } else if var saved = try? decoder.unkeyedContainer() {
            var list: [SavedValue] = []
            while !saved.isAtEnd { list.append(try saved.decode(SavedValue.self)) }
            self = .list(list)
        } else {
            let saved = try decoder.singleValueContainer()
            if let value = try? saved.decode(Bool.self) {
                self = .bool(value)
            } else if let value = try? saved.decode(Int.self) {
                self = .whole(value)
            } else if let value = try? saved.decode(Double.self) {
                self = .number(value)
            } else {
                self = .text(try saved.decode(String.self))
            }
        }
    }

    func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .bool(let value): try container.encode(value)
        case .whole(let value): try container.encode(value)
        case .number(let value): try container.encode(value)
        case .text(let value): try container.encode(value)
        case .list(let value): try container.encode(value)
        case .group(let value): try container.encode(value)
        }
    }

    /// Groups are combined key by key. Anything else, a list too, is replaced as a whole.
    func replaced(by saved: SavedValue) -> SavedValue {
        guard case .group(let mine) = self, case .group(let theirs) = saved else { return saved }
        return .group(mine.merging(theirs) { $0.replaced(by: $1) })
    }
}
