import Foundation
import JavaScriptCore
import Testing

@testable import Store

/// The server writes the same file with `JSON.stringify`, so both have to agree on every byte.
@Test func writesJSONTheWayJavaScriptDoes() throws {
    let context = JSContext()!
    let stringify = context.evaluateScript(
        """
        (text) => JSON.stringify(JSON.parse(text), (_, value) =>
            value && typeof value === "object" && !Array.isArray(value)
                ? Object.fromEntries(Object.entries(value).sort(([a], [b]) => (a < b ? -1 : 1))) : value)
        """)!
    func check(_ text: String) throws {
        let ours = try JSON(parsing: text).text
        let theirs = stringify.call(withArguments: [text]).toString()!
        try #require(ours == theirs)
    }

    try check(
        #"{"b":[1.0,-0,0.1,true,null],"a":"\u0000\u001f\b\f\n\r\t\"\\\/é e\u0301 🏃\ud83c\udfc3\u2028\u007f","A":{},"é":[]}"#
    )
    let edges = [
        0.1 + 0.2, 1e15, 1e20, 1.5e20, 1e21, 1.25e21, 1e-6, 1.5e-6, 1e-7, 1.5e-7, 5e-324,
        1.7976931348623157e308,
        123_456_789_012_345.6, 9_007_199_254_740_991,
    ]
    var random = SeededRandom(1)
    let any = (0..<3_000).map { _ in Double(bitPattern: random.next()) }.filter(\.isFinite)
    let usual = (0..<3_000).map { _ in Double.random(in: -500...500, using: &random) }
    for number in edges + any + usual { try check("[\(number),\(-number)]") }
}

@Test func refusesTextThatIsNotPlainJSON() {
    let bad = [
        "", "{\"a\":", "[1,]", "[1 2]", "{\"a\":1,}", "{a:1}", "01", "+1", "1.", ".5", "1e999", "NaN", "tru",
        "1 1", "\"a", "\"\n\"", #""\x""#, #""\ud800""#, #""\ud800\u0041""#, #""\u+123""#,
        // These would lose something without a word.
        "9007199254740993", "{\"a\":1,\"a\":2}", String(repeating: "[", count: 5000),
    ]
    for text in bad {
        #expect(throws: StoreError.self, "\(text.prefix(20))") { try JSON(parsing: text) }
    }
    #expect(throws: StoreError.self) { try JSON(parsing: Data([0x22, 0xFF, 0x22])) }
}
