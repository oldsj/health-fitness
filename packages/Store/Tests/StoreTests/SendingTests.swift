import Foundation
import Testing

@testable import Store

private let today = day("2026-03-04")
private let server = RecordID("0c0c0c0c-0000-4000-8000-0000000000ff")!

private func unsent(_ store: Store, to peer: RecordID) throws -> [Record] {
    try store.read { try $0.unsent(to: peer) }
}

/// The app can die right after a save, before it hands anything to the system to send.
@Test func aSavedSignIsSentAfterACrash() async throws {
    let folder = try TestFolder()
    let phone = try folder.store("phone")
    let phoneID = phone.deviceID
    let path = folder.file("watch").path
    await #expect(processExitsWith: .signal(SIGKILL)) {
        [path = path as String, phone = phoneID.text as String] in
        let watch = try Store(url: URL(filePath: path), as: .watch)
        try watch.write(now: at("04T07:00")) {
            try $0.connect(to: RecordID(phone)!, sending: [.painCheck, .dayFeel])
        }
        try watch.write(now: at("04T07:01")) {
            try $0.savePainCheck(
                issue: Samples.issue, day: today, moment: .morning, signs: ["pop"], today: today)
        }
        kill(getpid(), SIGKILL)
    }
    let watch = try folder.store("watch", as: .watch)
    let records = try unsent(watch, to: phoneID)
    #expect(records.map(\.kind) == [.painCheck])

    // It stays until the phone says it has this version.
    try phone.merge(records, from: watch.deviceID)
    #expect(try unsent(watch, to: phoneID) == records)
    let receipts = records.map(Receipt.init)
    try watch.write(now: at("04T07:05")) {
        try $0.savePainCheck(
            issue: Samples.issue, day: today, moment: .morning, signs: ["gave_way"], today: today)
        try $0.confirm(receipts, from: phoneID)
    }
    let newer = try unsent(watch, to: phoneID)
    #expect(newer.count == 1 && newer != records)
    try watch.write(now: at("04T07:06")) { try $0.confirm(newer.map(Receipt.init), from: phoneID) }
    #expect(try unsent(watch, to: phoneID).isEmpty)
}

@Test func passesOnWhatCameFromAnotherDevice() throws {
    let pair = try Pair()
    let (phone, watch) = (pair.phone, pair.watch)
    try phone.write(now: at("04T06:00")) {
        try $0.saveFeel(.tired, on: today)
        try $0.save(Availability(date: today, minutes: 30, twoSessionsOK: false))
        try $0.connect(to: server, sending: Set(Kind.allCases))
        try $0.connect(to: watch.deviceID, sending: [.dayFeel])
    }
    // A new peer gets what was there, of the kinds it takes.
    #expect(Set(try unsent(phone, to: server).map(\.kind)) == [.dayFeel, .availability])
    #expect(try unsent(phone, to: watch.deviceID).map(\.kind) == [.dayFeel])
    try phone.write(now: at("04T06:01")) { writer in
        for peer in [server, watch.deviceID] {
            try writer.confirm(writer.reader.unsent(to: peer).map(Receipt.init), from: peer)
        }
    }

    let answer = try watch.write(now: at("04T07:00")) {
        try $0.save(Answer(day: today, question: "was_race", value: .bool(true)))
    }
    try phone.merge(answer, from: watch.deviceID)
    #expect(try unsent(phone, to: server) == answer)
    #expect(try unsent(phone, to: watch.deviceID).isEmpty)

    // The watch doesn't know what the phone has for this day, so it gets both together.
    try phone.merge(
        try watch.write(now: at("04T07:01")) { try $0.saveFeel(.ill, on: today) }, from: watch.deviceID)
    #expect(try unsent(phone, to: watch.deviceID).isEmpty)
    try phone.write(now: at("04T07:02")) { try $0.reportEmergency("fainted", on: today) }
    try phone.merge(
        try watch.write(now: at("04T07:03")) { try $0.saveFeel(.fine, on: today) }, from: watch.deviceID)
    let back = try unsent(phone, to: watch.deviceID)
    #expect(back.count == 1)
    try watch.merge(back, from: phone.deviceID)
    #expect(try watch.read { try $0.openReports() }.map(\.what) == [.ill, .emergency("fainted")])

    // A device that is no longer paired leaves nothing behind.
    try phone.write(now: at("04T08:00")) {
        try $0.disconnect(from: watch.deviceID)
        try $0.saveFeel(.fine, on: today)
    }
    #expect(try unsent(phone, to: watch.deviceID).isEmpty)
    #expect(try !unsent(phone, to: server).isEmpty)
}

@Test func aSignGoesOutBeforeThePickThatKnowsIt() throws {
    let store = try TestFolder().store()
    try store.write(now: at("04T06:00")) { try $0.connect(to: server, sending: Set(Kind.allCases)) }
    func feel(_ time: String) throws {
        try store.write(now: at(time)) { try $0.reportEmergency("fainted", on: today) }
    }
    try feel("04T07:00")
    try store.write(now: at("04T07:01")) {
        let pick = Pick(
            day: today, kind: .rest, output: .null, engineVersion: "1", configVersion: 1, madeOn: .phone,
            hasLastNight: false, inputCounter: try $0.reader.inputCounter())
        try $0.savePick(pick, inputs: .null)
    }
    try feel("04T07:02")
    #expect(try unsent(store, to: server).map(\.kind) == [.dayFeel, .pick])
}
