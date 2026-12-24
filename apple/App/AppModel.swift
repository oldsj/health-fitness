import AppLogic
import Core
import Foundation
import Observation
import Store
import UIKit

/// The open database, and what the screens show from it.
@Observable @MainActor
final class AppModel {
    enum Phase: Equatable {
        case opening
        case failed(StoreError?)
        case ready
    }

    struct Problem: Identifiable {
        let id = UUID()
        let title: String
        let text: String
    }

    private(set) var phase = Phase.opening
    private(set) var known: Known!
    /// `nil` before setup.
    private(set) var week: WeekSettings?
    private(set) var local: LocalState!
    /// How many months of Health were read, while it is being read.
    private(set) var monthsRead: Int?
    var problem: Problem?
    /// The week has runs. Without them, nothing on screen is about running.
    var runs: Bool { week.map { $0.mix.runs > 0 } ?? false }
    /// The question about Health is on screen, which the cover must not hide.
    private(set) var isAskingHealth = false

    @ObservationIgnored private var store: Store!
    @ObservationIgnored private var file: LocalStateFile!

    /// Everything the app keeps is in this folder.
    static var folder: URL {
        .applicationSupportDirectory.appending(path: "Data", directoryHint: .isDirectory)
    }

    // MARK: Opening

    func open() {
        guard phase != .ready else { return }
        do {
            var folder = Self.folder
            // Readable after the first unlock, so that the watch and Health can be answered later on
            // while the phone is locked. New files in the folder get the same protection.
            try FileManager.default.createDirectory(
                at: folder, withIntermediateDirectories: true,
                attributes: [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication])
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try folder.setResourceValues(values)

            let url = folder.appending(path: "app.sqlite")
            store = try Store(url: url, as: .phone)
            file = LocalStateFile(beside: url, of: store, now: .now)
            try load()
            phase = .ready
        } catch {
            phase = .failed(error as? StoreError)
        }
    }

    /// Works everything out again from what is saved.
    private func load() throws {
        local = file.state
        known = try store.refresh(health: local.health, now: .now, in: .current)
        week = try store.read { try WeekSettings($0) }
    }

    // MARK: Changing something

    /// Saves a change and works everything out again. Returns whether it worked. If it didn't, nothing
    /// was saved and the user reads why.
    @discardableResult
    func save(_ change: (Writer) throws -> Void) -> Bool {
        attempt("That wasn't saved") {
            try store.write(now: .now, change)
            try load()
        }
    }

    /// What the rules would say after a change, without saving it.
    func preview(_ change: (Writer) throws -> Void) -> Known? {
        try? store.preview(health: local.health, now: .now, in: .current, change)
    }

    private func attempt(_ title: String, _ body: () throws -> Void) -> Bool {
        do {
            try body()
            return true
        } catch {
            problem = Problem(title: title, text: error.words)
            return false
        }
    }

    func finishSetup() {
        _ = attempt("That wasn't saved") {
            try file.update { $0.isSetUp = true }
            try load()
        }
    }

    // MARK: Health

    private var source: any HealthSource {
        #if DEBUG
            if let invented = TestData.health { return invented }
        #endif
        return HealthKitSource()
    }

    /// Asks for access if that hasn't happened, and reads what is new.
    func readHealth(asking: Bool = false) async {
        guard phase == .ready, monthsRead == nil else { return }
        monthsRead = local.health.monthsDone
        defer { monthsRead = nil }
        do {
            if asking, let source = source as? HealthKitSource {
                isAskingHealth = true
                defer { isAskingHealth = false }
                try await source.askForAccess()
            }
            let reading = HealthImport(into: store, from: source, file: file)
            try await reading.run(now: .now, in: .current) { done in
                await MainActor.run { self.monthsRead = done }
            }
            try load()
        } catch {
            // Without access, or while the phone is locked, what is here stays as it is. The screens
            // show when Health was last read.
            _ = attempt("Something can't be read") { try load() }
        }
    }

    /// When the app comes to the front, and on a new day.
    func refresh() async {
        open()
        guard phase == .ready else { return }
        _ = attempt("Something can't be read") { try load() }
        if local.isSetUp { await readHealth() }
    }

    /// `nil` in a build that doesn't say when it was made.
    var daysLeft: Int? {
        (Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String)
            .flatMap { AppLogic.daysLeft(ofBuild: $0, today: known.today) }
    }

    // MARK: Copies

    func makeCopy() -> CopyFile? {
        var copy: CopyFile?
        _ = attempt("No copy was made") { copy = CopyFile(data: try store.export()) }
        return copy
    }

    var copyName: String { Store.exportFileName(on: Day(known.today)) }

    func copyWasSaved() {
        _ = attempt("That wasn't saved") {
            try file.update { $0.lastCopy = .now }
            try load()
        }
    }

    func bringIn(_ url: URL) {
        _ = attempt("Nothing was brought in") {
            let isOpen = url.startAccessingSecurityScopedResource()
            defer { if isOpen { url.stopAccessingSecurityScopedResource() } }
            let result = try store.importFile(Data(contentsOf: url))
            try load()
            problem = Problem(
                title: "The copy is in",
                text: "\(result.added) new, \(result.updated) updated, \(result.unchanged) already here.")
        }
    }

    // MARK: The test copy

    #if DEBUG
        func load(_ story: TestData.Story) {
            _ = attempt("The story wasn't loaded") {
                try story.write(into: store, health: local.health, now: .now, calendar: .current)
                try load()
            }
        }

        /// Deletes everything and opens an empty database.
        func startOver() {
            (store, file, phase) = (nil, nil, .opening)
            try? FileManager.default.removeItem(at: Self.folder)
            open()
        }
    #endif
}

extension Error {
    /// What the user reads. The place of the problem is in it, and never a value.
    var words: String {
        switch self as? StoreError {
        case .notAnExport: "This file isn't a copy that this app made."
        case .fromNewerApp: "It was made by a newer version of the app. Update the app first."
        case .damaged(let place): "Something in it can't be right (\(place)). Nothing was changed."
        case .copyFailed: "The copy that is made before an update didn't work, so nothing was changed."
        case .needsApp: "Open the app first."
        case .refused(let why): "The app doesn't allow it: \(why)."
        case nil: localizedDescription
        }
    }
}
