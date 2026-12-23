/// Stored as `yyyy-mm-dd`. Text that is not a real date fails to decode.
extension LocalDate: Codable {
    public init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        let text = try container.decode(String.self)
        guard let date = LocalDate(text) else {
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "Not a date")
        }
        self = date
    }

    public func encode(to encoder: any Encoder) throws {
        func padded(_ value: Int, _ width: Int) -> String {
            let digits = String(value)
            return String(repeating: "0", count: width - digits.count) + digits
        }
        var container = encoder.singleValueContainer()
        try container.encode("\(padded(year, 4))-\(padded(month, 2))-\(padded(day, 2))")
    }
}
