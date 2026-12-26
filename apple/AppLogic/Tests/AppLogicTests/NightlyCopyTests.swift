import Foundation
import Store
import Synchronization
import Testing

@testable import AppLogic

/// A copy that isn't whole goes, and what was there before stays, however old it is. Once one is good again,
/// only our own old ones are removed.
@Test func aFailedNightLeavesTheLastGoodCopy() throws {
    let phone = try Phone()
    let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    func names() throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted()
    }
    func night(_ number: Double) -> Date { now.addingTimeInterval(number * 86_400) }
    var nightly = NightlyCopy(of: phone.store, file: phone.file)

    // Without a folder there is nothing to do.
    try nightly.save(now: now, in: zone)
    #expect(phone.file.state.nightly == nil)

    // One that the user saved here by hand, on the same day.
    let theirs = folder.appending(path: Store.exportFileName(on: Day(today)))
    try Data("theirs".utf8).write(to: theirs)
    try nightly.pick(folder)
    #expect(phone.file.state.nightly?.isDue(now: now, in: zone) == true)
    try nightly.save(now: now, in: zone)
    let first = try #require(phone.file.state.nightly?.copies.first?.name)
    #expect(try names().count == 2 && phone.file.state.nightly?.isDue(now: now, in: zone) == false)
    let good = try phone.store.export()

    // Cut off without an error, and with one.
    nightly.write = { data, url in try data.prefix(data.count / 2).write(to: url) }
    #expect(throws: (any Error).self) { try nightly.save(now: night(20), in: zone) }
    nightly.write = { data, url in
        try data.prefix(10).write(to: url)
        throw CocoaError(.fileWriteOutOfSpace)
    }
    #expect(throws: (any Error).self) { try nightly.save(now: night(21), in: zone) }
    #expect(try names().count == 2 && Data(contentsOf: folder.appending(path: first)) == good)
    #expect(phone.file.state.nightly?.problem == .notSaved && phone.file.state.nightly?.last == now)

    nightly = NightlyCopy(of: phone.store, file: phone.file)
    try nightly.save(now: night(22), in: zone)
    #expect(try names().count == 2 && !names().contains(first))
    #expect(try Data(contentsOf: theirs) == Data("theirs".utf8))
    #expect(phone.file.state.nightly?.problem == nil && phone.file.state.lastCopy == night(22))

    try FileManager.default.removeItem(at: folder)
    try nightly.save(now: night(23), in: zone)
    #expect(phone.file.state.nightly?.problem == .folderGone)
}
