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
        0.1 + 0.2, 1e15, 1e-6, 1.5e-6, 1e-7, 1.5e-7, 5e-324, 123_456_789_012_345.6, 4_503_599_627_370_495.5,
        9_007_199_254_740_991,
    ]
    var random = SeededRandom(1)
    let any = (0..<3_000).map { _ in Double(bitPattern: random.next()) }.filter {
        JSON.number($0).isPortable
    }
    let usual = (0..<3_000).map { _ in Double.random(in: -500...500, using: &random) }
    for number in edges + any + usual { try check("[\(number),\(-number)]") }
}

@Test func refusesTextThatIsNotPlainJSON() {
    let bad = [
        "", "{\"a\":", "[1,]", "[1 2]", "{\"a\":1,}", "{a:1}", "01", "+1", "1.", ".5", "1e999", "NaN", "tru",
        "-", "1e", "1e+", "--1", "1.e5",
        "1 1", "\"a", "\"\n\"", #""\x""#, #""\ud800""#, #""\ud800\u0041""#, #""\u+123""#,
        // These would lose something without a word.
        "9007199254740993", "1e20", "1.7e308", "{\"a\":1,\"a\":2}", String(repeating: "[", count: 5000),
    ]
    for text in bad {
        #expect(throws: StoreError.self, "\(text.prefix(20))") { try JSON(parsing: text) }
    }
    #expect(throws: StoreError.self) { try JSON(parsing: Data([0x22, 0xFF, 0x22])) }
}

/// Whatever is refused here would otherwise be saved, and then no export could be read again.
@Test func neverSavesWhatItCannotReadBack() throws {
    let folder = try TestFolder()
    let store = try folder.store()
    let date = day("2026-03-04")
    func nested(_ depth: Int) -> JSON { (0..<depth).reduce(.null) { value, _ in .array([value]) } }

    let bad: [JSON] = [
        .number(9.1e15), .number(1e17), .number(1.7e18), .number(1e20), .number(.nan), .number(.infinity),
        .array([.number(-.infinity)]), nested(250), nested(101),
    ]
    for value in bad {
        #expect(throws: StoreError.self) {
            try store.write(now: at("04T07:00")) {
                try $0.save(Answer(day: date, question: "was_race", value: value))
            }
        }
        #expect(throws: StoreError.self) {
            try store.write(now: at("04T07:00")) { try $0.saveConfig(["step": value]) }
        }
        let pick = Pick(
            day: date, kind: .rest, output: .null, engineVersion: "1", configVersion: 1, madeOn: .phone,
            hasLastNight: false, inputCounter: 1)
        #expect(throws: StoreError.self) {
            try store.write(now: at("04T07:00")) { try $0.savePick(pick, inputs: value) }
        }
    }
    #expect(throws: StoreError.self) {
        try store.write(now: at("04T07:00")) {
            try $0.save(Availability(date: date, minutes: 1 << 60, twoSessionsOK: false))
        }
    }
    #expect(try store.read { try $0.records() }.isEmpty)

    // The deepest that is allowed still fits in the file.
    try store.write(now: at("04T07:00")) {
        try $0.save(Answer(day: date, question: "was_race", value: nested(99)))
        try $0.save(Answer(day: date, question: "longest_run_km", value: .number(9_007_199_254_740_991)))
    }
    #expect(try folder.store("copy").importFile(store.export()).added == 2)
}

/// Reading a number once took 60 times as long as reading a text.
@Test func readsNumbersAboutAsFastAsText() throws {
    func time(_ item: (Int) -> String) throws -> UInt64 {
        let data = Data("[\((0..<5_000).map(item).joined(separator: ","))]".utf8)
        let start = clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)
        _ = try JSON(parsing: data)
        return clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID) - start
    }
    let numbers = try time { "\($0).25" }
    let texts = try time { "\"\($0).25\"" }
    #expect(numbers < texts * 15, "\(numbers) and \(texts)")
}
