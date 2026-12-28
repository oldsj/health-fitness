import Foundation
import Store
import Testing

@testable import AppLogic

/// A phone, and a folder that the copies can go to.
private final class Nights {
    let phone: Phone
    let folder: URL
    var nightly: NightlyCopy

    init() throws {
        phone = try Phone()
        folder = try Self.folder()
        nightly = NightlyCopy(of: phone.store, file: phone.file)
    }
    deinit { try? FileManager.default.removeItem(at: folder) }

    static func folder(_ path: String = "") throws -> URL {
        let url = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString + path)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }
    var state: NightlyCopies? { phone.file.state.nightly }
    func names() throws -> [String] { try FileManager.default.contentsOfDirectory(atPath: folder.path) }
    func save(_ night: Double) throws {
        try nightly.save(now: now.addingTimeInterval(night * 86_400), in: zone)
    }
}

/// A copy that isn't whole goes, and what was there before stays, however old it is.
@Test func aFailedNightLeavesTheLastGoodCopy() throws {
    let nights = try Nights()
    // Without a folder there is nothing to do.
    try nights.save(0)
    #expect(nights.state == nil)

    // One that the user saved here by hand, on the same day.
    let theirs = nights.folder.appending(path: Store.exportFileName(on: Day(today)))
    try Data("theirs".utf8).write(to: theirs)
    try nights.nightly.pick(nights.folder)
    #expect(nights.state?.isDue(now: now, in: zone) == true)
    try nights.save(0)
    let first = try #require(nights.state?.copies.first?.name)
    #expect(try nights.names().count == 2 && nights.state?.isDue(now: now, in: zone) == false)
    let good = try nights.phone.store.export()

    // Cut off without an error, and with one.
    nights.nightly.write = { data, url in try data.prefix(data.count / 2).write(to: url) }
    #expect(throws: (any Error).self) { try nights.save(20) }
    nights.nightly.write = { data, url in
        try data.prefix(10).write(to: url)
        throw CocoaError(.fileWriteOutOfSpace)
    }
    #expect(throws: (any Error).self) { try nights.save(21) }
    #expect(try nights.names().count == 2)
    #expect(try Data(contentsOf: nights.folder.appending(path: first)) == good)
    #expect(nights.state?.problem == .notSaved && nights.state?.last == now)

    nights.nightly = NightlyCopy(of: nights.phone.store, file: nights.phone.file)
    try nights.save(22)
    #expect(try nights.names().count == 3 && Data(contentsOf: theirs) == Data("theirs".utf8))
    #expect(nights.state?.problem == nil && nights.phone.file.state.lastCopy == nights.state?.last)

    try FileManager.default.removeItem(at: nights.folder)
    try nights.save(23)
    #expect(nights.state?.problem == .folderGone)
}

/// After a long gap the last 7 stay. An old one goes only if it is still what the app saved.
@Test func onlyOurOwnOldCopiesGo() throws {
    let nights = try Nights()
    try nights.nightly.pick(nights.folder)
    for night in 0...8 { try nights.save(Double(night)) }
    let copies = try #require(nights.state?.copies)
    // The user saves a copy by hand and replaces the first one with it.
    let theirs = nights.folder.appending(path: copies[0].name)
    try Data("theirs".utf8).write(to: theirs)

    try nights.save(60)
    let kept = try #require(nights.state?.copies)
    #expect(kept.count == 7 && Array(kept.dropLast()) == Array(copies.suffix(6)))
    #expect(try Set(nights.names()) == Set(kept.map(\.name) + [copies[0].name]))
    #expect(try Data(contentsOf: theirs) == Data("theirs".utf8))
}

/// Health data stays out of iCloud, also when a folder moves there later, and when the system can't say.
@Test func aFolderThatMayBeInICloudIsRefused() throws {
    let nights = try Nights()
    let system = nights.nightly.isInCloud
    #expect(try !system(nights.folder))
    #expect(throws: (any Error).self) { try system(nights.folder.appending(path: "missing")) }
    let answers: [@Sendable (URL) throws -> Bool] = [
        { _ in true }, { _ in throw CocoaError(.fileReadUnknown) },
    ]
    for answer in answers {
        nights.nightly.isInCloud = answer
        #expect(throws: NightlyCopy.Refusal.self) { try nights.nightly.pick(nights.folder) }
    }
    nights.nightly.isInCloud = system
    let drive = try Nights.folder("/Mobile Documents/Copies")
    defer { try? FileManager.default.removeItem(at: drive) }
    #expect(throws: NightlyCopy.Refusal.self) { try nights.nightly.pick(drive) }
    #expect(nights.state == nil)

    try nights.nightly.pick(nights.folder)
    nights.nightly.isInCloud = { _ in true }
    try nights.save(0)
    #expect(try nights.state?.problem == .folderRefused && nights.names().isEmpty)
}

/// The copy that was on its way to the first folder doesn't count for the second one.
@Test func anotherFolderCanBePickedDuringASave() throws {
    let nights = try Nights()
    let other = try Nights.folder()
    defer { try? FileManager.default.removeItem(at: other) }
    let second = nights.nightly
    try nights.nightly.pick(nights.folder)
    nights.nightly.write = { data, url in
        try data.write(to: url)
        try second.pick(other)
    }
    try nights.save(0)
    let state = try #require(nights.state)
    #expect(state.folder == other.lastPathComponent && state.copies.isEmpty && state.unfinished.isEmpty)
    #expect(try nights.names().isEmpty && nights.phone.file.state.lastCopy == nil)

    // Nothing is written if they stop before that.
    try nights.nightly.pick(nights.folder)
    nights.nightly.isInCloud = { _ in
        try second.stop()
        return false
    }
    nights.nightly.write = { _, url in Issue.record("A copy was written to \(url.lastPathComponent)") }
    try nights.save(1)
    #expect(try nights.state == nil && nights.names().isEmpty)
}

/// Cut off after the copy got its name, and before the app remembered that. It counts, so it is removed one day
/// like the others. What can't be removed now is tried again.
@Test func aCopyThatWasCutOffAtItsEndCounts() throws {
    let nights = try Nights()
    try nights.nightly.pick(nights.folder)
    try nights.save(0)
    let copy = try #require(nights.state?.copies.first)
    let stuck = nights.folder.appending(path: "stuck")
    try Data("half".utf8).write(to: stuck)
    try FileManager.default.setAttributes([.immutable: true], ofItemAtPath: stuck.path)
    defer { try? FileManager.default.setAttributes([.immutable: false], ofItemAtPath: stuck.path) }
    try nights.phone.file.update {
        $0.nightly?.copies = []
        $0.nightly?.unfinished = [.init(name: "gone", copy: copy), .init(name: "stuck")]
    }

    try nights.save(1)
    #expect(nights.state?.copies.count == 2 && nights.state?.copies.first == copy)
    #expect(nights.state?.unfinished.map(\.name) == ["stuck"])

    try FileManager.default.setAttributes([.immutable: false], ofItemAtPath: stuck.path)
    try nights.save(2)
    #expect(try nights.state?.unfinished.isEmpty == true && nights.names().count == 3)
}

/// One that is only on this phone is lost with it, whether it was saved at night or by hand.
@Test func aCopyOnlyOnThisPhoneDoesNotCountForTheReminder() throws {
    let nights = try Nights()
    let onPhone = try Nights.folder("/File Provider Storage/Copies")
    defer { try? FileManager.default.removeItem(at: onPhone) }
    try nights.nightly.pick(onPhone)
    try nights.save(20)
    let later = now.addingTimeInterval(20 * 86_400)
    var state = nights.phone.file.state
    #expect(state.nightly?.last == later)
    state.copyWasSaved(in: onPhone.appending(path: "copy.json").path, at: later, lifts: 0)
    #expect(state.lastCopy == nil && state.needsCopy(now: later, lifts: 0) == .other)

    state.copyWasSaved(in: nights.folder.appending(path: "copy.json").path, at: later, lifts: 0)
    #expect(state.needsCopy(now: later.addingTimeInterval(13 * 86_400), lifts: 0) == nil)
    #expect(state.needsCopy(now: later.addingTimeInterval(14 * 86_400), lifts: 0) == .other)
    // Saved while the clock was far ahead.
    state.copyWasSaved(in: nights.folder.path, at: later.addingTimeInterval(400 * 86_400), lifts: 0)
    #expect(state.needsCopy(now: later, lifts: 0) == .other)
}

/// Nothing else has the sets and weights. So with the first lift the app says at once that there is no copy, and a copy
/// that is only on this phone doesn't end that.
@Test func liftsWithoutACopyDoNotWait() throws {
    var state = try Phone().file.state
    let lifts = 3
    #expect(state.needsCopy(now: now, lifts: 0) == nil)
    #expect(state.needsCopy(now: now, lifts: lifts) == .liftsHaveNone)
    state.copyWasSaved(in: "/File Provider Storage/Copies", at: now, lifts: lifts)
    #expect(state.needsCopy(now: now, lifts: lifts) == .liftsHaveNone)

    state.copyWasSaved(in: "/Server/Copies", at: now, lifts: 0)
    #expect(state.needsCopy(now: now, lifts: lifts) == .liftsHaveNone, "saved before the first lift")
    state.copyWasSaved(in: "/Server/Copies", at: now, lifts: lifts)
    #expect(state.needsCopy(now: now.addingTimeInterval(13 * 86_400), lifts: lifts + 1) == nil)
    #expect(state.needsCopy(now: now, lifts: lifts + 5) == .newLifts, "too many to wait")
    let later = now.addingTimeInterval(14 * 86_400)
    #expect(state.needsCopy(now: later, lifts: lifts) == .other)
    #expect(state.needsCopy(now: later, lifts: lifts + 1) == .newLifts)
    state.copiedLifts = nil
    #expect(state.needsCopy(now: now, lifts: lifts) == .liftsMayBeMissing, "unknown is not a yes")
}

/// The file that a new phone was filled from is a second copy, with the day in its name and never with today's.
@Test func aCopyThatWasBroughtInCountsForItsLifts() throws {
    var state = try Phone().file.state
    let day = now.addingTimeInterval(-3 * 86_400)
    state.copyWasBroughtIn(from: "/File Provider Storage/copy.json", lifts: 3, madeOn: day, now: now)
    #expect(state.needsCopy(now: now, lifts: 3) == .liftsHaveNone, "it is only on this phone")
    state.copyWasBroughtIn(from: "/Server/copy.json", lifts: 3, madeOn: nil, now: now)
    #expect(state.needsCopy(now: now, lifts: 3) == nil && state.lastCopy == nil && state.hasUndatedCopy)
    state.copyWasBroughtIn(from: "/Server/copy.json", lifts: 3, madeOn: day, now: now)
    #expect(state.lastCopy == day && !state.hasUndatedCopy)
    // An older file changes nothing.
    state.copyWasBroughtIn(from: "/Server/old.json", lifts: 9, madeOn: day - 86_400, now: now)
    #expect(state.lastCopy == day && state.needsCopy(now: now, lifts: 8) == .newLifts)

    #expect(Store.exportDay(ofFile: Store.exportFileName(on: Day(today))) == Day(today))
    #expect(Store.exportDay(ofFile: "copy.json") == nil)
}
