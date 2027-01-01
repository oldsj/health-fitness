import Foundation
import Testing

@testable import Store

private let today = day("2026-03-02")
private let proposalID = Samples.proposal.proposalID

private func store(as role: Store.Role = .phone) throws -> Store {
    let store = try TestFolder().store(as: role)
    try store.insert([Samples.proposal], editedAt: moment("02T07:00"))
    return store
}

/// The same with some of its fields changed.
private func proposal(_ changes: [String: JSON]) throws -> Proposal {
    guard case .object(let fields) = Samples.proposal.json else { fatalError() }
    return try Proposal.read(.object(fields.merging(changes) { $1 }))
}

@Test func aProposalWaitsSevenDaysAndIsThenGone() throws {
    let store = try store()
    func waits(_ text: String) throws -> Bool { try store.read { try $0.proposal(on: day(text)) } != nil }
    #expect(try waits("2026-03-02") && waits("2026-03-08"))
    // It was made where the day had begun already.
    #expect(try waits("2026-03-01"))
    #expect(try !waits("2026-03-09") && !waits("2026-02-20"))

    try store.write(now: at("08T09:00")) { try $0.forgetOldProposal(today: day("2026-03-08")) }
    #expect(try store.read { try $0.saved(Proposal.self) }.count == 1)
    try store.write(now: at("09T09:00")) { try $0.forgetOldProposal(today: day("2026-03-09")) }
    #expect(try store.read { try $0.saved(Proposal.self) }.isEmpty)
    // The server sends it once more, and it stays gone. A new one comes in.
    try store.insert([Samples.proposal], editedAt: moment("02T07:00"))
    #expect(try store.read { try $0.saved(Proposal.self) }.isEmpty)
    let next = try proposal(["proposal_id": Samples.other.json, "made_on": "2026-03-10".json])
    try store.insert([next], editedAt: moment("10T07:00"))
    #expect(try store.read { try $0.proposal(on: day("2026-03-10")) }?.body == next)
}

@Test func aProposalIsAnsweredOnceAndAUseWins() throws {
    let (phone, other) = (try store(), try store())
    try phone.write(now: at("02T08:00")) {
        try $0.answer(proposalID, ProposalAnswer(answeredOn: today, answer: .notNow))
    }
    #expect(try phone.read { try $0.proposal(on: today) } == nil)
    #expect(throws: StoreError.self) {
        try phone.write(now: at("02T08:01")) {
            try $0.answer(proposalID, ProposalAnswer(answeredOn: today, answer: .used))
        }
    }
    // One that a new one took the place of meanwhile.
    #expect(throws: StoreError.self) {
        try other.write(now: at("02T08:02")) {
            try $0.answer(Samples.other, ProposalAnswer(answeredOn: today, answer: .used))
        }
    }
    try other.write(now: at("02T09:00")) {
        try $0.answer(proposalID, ProposalAnswer(answeredOn: today, answer: .used))
    }
    // Both hear of the other's, in any order. The days are in the plan by then.
    let (first, second) = (try phone.read { try $0.records() }, try other.read { try $0.records() })
    try phone.merge(second)
    try other.merge(first)
    for store in [phone, other] {
        #expect(try store.read { try $0.answer(to: proposalID) }?.answer == .used)
    }
}

@Test func nothingOfClaudeIsOnTheWatchOrInACopy() throws {
    #expect(throws: StoreError.self) { try store(as: .watch) }
    let phone = try store()
    try phone.write(now: at("02T08:00")) {
        try $0.answer(proposalID, ProposalAnswer(answeredOn: today, answer: .used))
    }
    let copy = try #require(String(data: phone.export(), encoding: .utf8))
    #expect(!copy.contains("Saturday has more time") && copy.contains("\"proposal_answer\""))
}

@Test func whatClaudeSaysIsOneShortPlainLine() throws {
    func says(_ text: String) throws -> String? { try proposal(["says": text.json]).claudeSays }
    #expect(try says(" One\n\ttwo\u{2028}three ") == "One two three")
    #expect(try says("a\u{202E}b\u{200B}c\u{7}d\u{E0041}") == "abcd")
    #expect(try says(String(repeating: "x", count: 5_000))?.count == 200)
    #expect(try says("\u{200B} \n") == nil)
    // Marks and links are only characters.
    #expect(try says("**Now** [see](https://example.com)") == "**Now** [see](https://example.com)")
}
