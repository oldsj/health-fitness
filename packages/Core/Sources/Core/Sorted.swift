/// Encodes a set in a fixed order, so the same value always gives the same bytes and hash.
@propertyWrapper
public struct Sorted<Element: Hashable & Comparable & Codable & Sendable>: Hashable, Codable, Sendable {
    public var wrappedValue: Set<Element>

    public init(wrappedValue: Set<Element>) { self.wrappedValue = wrappedValue }

    public init(from decoder: any Decoder) throws {
        wrappedValue = try decoder.singleValueContainer().decode(Set<Element>.self)
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(wrappedValue.sorted())
    }
}
