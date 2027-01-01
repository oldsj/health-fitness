import Core
import Foundation
import Store

/// Which cards Progress shows, and which one comes first. It is kept as an `Answer`, as `RestReminder` is. No pick looks
/// at it, and it changes no plan.
public struct CardChoice: Hashable, Sendable {
    /// By the names of the cards, also those that this version doesn't know.
    private var pinned: String?
    private var hidden: Set<String> = []
    /// Jumps show once one was typed in, unless the user switched them off.
    public private(set) var showsJumps = true

    public init() {}

    public func isPinned(_ key: RecordKey) -> Bool { pinned == key.name }
    public func shows(_ key: RecordKey) -> Bool {
        !hidden.contains(key.name) && (showsJumps || !key.isJump)
    }

    /// One at a time. `nil` takes the pin away.
    public mutating func pin(_ key: RecordKey?) {
        pinned = key?.name
        if let key { show(key) }
    }

    public mutating func show(_ key: RecordKey) {
        hidden.remove(key.name)
        if key.isJump { showsJumps = true }
    }

    /// A hidden card can't be the first one.
    public mutating func hide(_ key: RecordKey) {
        hidden.insert(key.name)
        if isPinned(key) { pinned = nil }
    }

    public mutating func showJumps(_ shows: Bool) {
        showsJumps = shows
        if !shows, pinned?.hasPrefix("jump_") == true { pinned = nil }
    }

    /// The pinned one first. The others keep their order.
    public func cards(of all: [RecordCard]) -> [RecordCard] {
        let shown = all.filter { shows($0.key) }
        return shown.filter { isPinned($0.key) } + shown.filter { !isPinned($0.key) }
    }

    fileprivate init?(json: JSON) {
        guard case .object(let fields) = json else { return nil }
        pinned = fields["pinned"].flatMap(String.init(json:))
        if case .array(let names)? = fields["hidden"] { hidden = Set(names.compactMap(String.init(json:))) }
        showsJumps = fields["jumps"].flatMap(Bool.init(json:)) ?? true
    }

    fileprivate var json: JSON {
        var fields: [String: JSON] = [
            "hidden": .array(hidden.sorted().map(JSON.string)), "jumps": .bool(showsJumps),
        ]
        if let pinned { fields["pinned"] = .string(pinned) }
        return .object(fields)
    }
}

extension RecordKey {
    fileprivate var isJump: Bool { if case .jump = self { true } else { false } }

    /// Part of saved data, such as `run_5k`, `run_5k_treadmill` or `jump_broad_tape`.
    fileprivate var name: String {
        switch self {
        case .run(let distance, let isTreadmill): distance.rawValue + (isTreadmill ? "_treadmill" : "")
        case .lift(let id): "lift_" + id
        case .jump(let kind, let method): "\(kind.rawValue)_\(method.rawValue)"
        case .easyRuns(let isTreadmill): "easy_runs" + (isTreadmill ? "_treadmill" : "")
        case .walksAndRides: "walks_rides"
        case .longestRun: "longest_run"
        }
    }
}

extension Reader {
    public func cardChoice() throws -> CardChoice {
        try latest(Answer.progressCards).last.flatMap { CardChoice(json: $0.body.value) } ?? CardChoice()
    }
}

extension Writer {
    public func save(_ choice: CardChoice, on day: LocalDate, now: Date) throws {
        try say(Answer.progressCards, choice.json, on: day, now: now)
    }
}
