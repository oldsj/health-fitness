import AppLogic
import Core
import Design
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
    /// Today's, worked out again after every change. As long as the past isn't enough for one (`Known.hasPlan`)
    /// the screens show only the facts in it.
    private(set) var pick: Recommendation!
    /// What can be recorded without it.
    private(set) var own: OwnWorkouts!
    /// `nil` before setup.
    private(set) var week: WeekSettings?
    private(set) var local: LocalState!
    /// The user's workouts, gym and lifts.
    private(set) var lifting: Lifting!
    /// Today's lift. `nil` without workouts, or when no lift is allowed.
    private(set) var nextLift: NextLift?
    /// How much of Health was read, from 0 to 1, while it is being read.
    private(set) var reading: Double?
    /// How far back it got with everything older, while that is being read. The app works meanwhile.
    private(set) var readingBackTo: LocalDate?
    /// What is here of the past so far. Only until setup is done, for the pages before that.
    private(set) var past: PastFound?
    /// The user set the app up before it read sleep, and wasn't asked about that yet.
    private(set) var hasHealthQuestion = false
    var problem: Problem?
    /// An import is being taken back.
    var isUndoing = false
    /// The day on which the user was last asked whether they want a harder workout than the pick.
    var warnedOn: LocalDate?
    /// The week has runs, or a race is set, which brings its own. Without them, nothing on screen is about
    /// running.
    var runs: Bool { week.map { $0.mix.runs > 0 || known.race != nil } ?? false }
    /// What a sore spot allows today.
    func allowed(_ status: PainStatus) -> [String] {
        week.map { status.allowed(in: $0, runs: runs, lifting) } ?? []
    }
    /// The question about Health is on screen, which the cover must not hide.
    private(set) var isAskingHealth = false

    @ObservationIgnored private var store: Store!
    @ObservationIgnored private var file: LocalStateFile!
    @ObservationIgnored private var exchange: Exchange!
    @ObservationIgnored private let link = Link()
    @ObservationIgnored private var older: Task<Void, Never>?
    /// There is a watch with the app, so a run starts there.
    private(set) var hasWatch = false

    // MARK: Opening

    func open() {
        guard phase != .ready else { return }
        do {
            let url = try DataFolder.make().appending(path: "app.sqlite")
            store = try Store(url: url, as: .phone)
            file = LocalStateFile(beside: url, of: store, now: .now)
            exchange = Exchange(store, file: file)
            try load(isReading: true)
            phase = .ready
        } catch {
            phase = .failed(error as? StoreError)
        }
    }

    /// Works everything out again from what is saved.
    ///
    /// - Parameter isReading: Health is about to be read. A pick without it isn't kept.
    private func load(isReading: Bool = false) throws {
        local = file.state
        known = try store.refresh(health: local.health, now: .now, in: .current)
        week = try store.read { try WeekSettings($0) }
        pick = known.decide()
        own = known.ownWorkouts()
        try store.read { reader in
            lifting = try Lifting(reader)
            nextLift =
                known.hasPlan
                ? try reader.nextLift(lifting, for: pick, wishes: local.liftWishes, now: .now)
                : try reader.nextLift(
                    lifting, own, on: known.today, wishes: local.liftWishes, now: .now)
        }
        // One that nobody saw would become a plan that wasn't followed.
        if local.isSetUp, !isReading, known.hasPlan {
            try store.write(now: .now) { try $0.keep(pick, known) }
        }
        sendToWatch(day: !isReading)
    }

    /// The week that a pick belongs to, as a picture.
    func picture(_ pick: Recommendation? = nil) -> WeekPiece {
        WeekPiece(
            days: known.cells(pick ?? self.pick).map { cell in
                var day = DayPiece(cell)
                // What today's lift takes, not what the week is planned with.
                if pick == nil, cell.kind == .lift, day.state == .today, let nextLift {
                    day.minutes = nextLift.plan.minutes
                }
                return day
            })
    }

    /// The most to run today, or why no run is possible.
    var mostToRun: String {
        guard known.hasPlan else {
            let unit = week?.distanceUnit ?? .km
            if let km = own.race?.run?.km { return unit.text(km: km) }
            return own.run.map { unit.limit(km: $0.mostKm) } ?? own.runNote?.text ?? "No run"
        }
        if pick.isDone { return "Done for today" }
        guard !pick.limits.allowsNoRun, let cap = pick.facts.running?.capKm else { return "No run" }
        return (week?.distanceUnit ?? .km).limit(
            km: min(cap, pick.limits.maxRunKm ?? .infinity), isGrowing: pick.goal != nil)
    }

    /// The usual week, once four weeks are known. Before that it would be a guess.
    var usualWeekKm: Double? {
        known.steps.waits.contains { $0.step == .load } ? nil : pick.facts.running?.usualWeekKm
    }

    /// This week with other settings.
    func picture(of week: WeekSettings) -> WeekPiece? {
        guard week.isPossible, let known = preview(week.save) else { return nil }
        return WeekPiece(days: known.cells(known.decide()).map(DayPiece.init))
    }

    /// For a change that would close the daily pick: how long until it is back. A week of only lifts can have
    /// a pick from lifts alone, and any other can't.
    func closesPick(_ change: (Writer) throws -> Void) -> PastSteps.Wait? {
        known.hasPlan ? preview(change)?.waitForPlan : nil
    }

    /// Health is being read and has something to say about today, so there is no pick yet.
    var isCatchingUp: Bool {
        reading != nil && (known.history.through < known.today || known.nights != nil && !hasReadLastNight)
    }

    private var hasReadLastNight: Bool { local.health.nights?.lastRead == known.today }

    /// All nights are being read, for the first time.
    var isReadingNights: Bool {
        reading != nil && !hasHealthQuestion && local.health.nights?.isComplete != true
    }

    /// The night isn't in Health yet, and may still come.
    var isWaitingForLastNight: Bool { pick.facts.recovery?.status == .waiting }

    // MARK: Changing something

    /// Saves a change and works everything out again. Returns whether it worked. If it didn't, nothing
    /// was saved and the user reads why.
    @discardableResult
    func save(_ change: (Writer) throws -> Void) -> Bool {
        attempt("That wasn't saved") {
            try store.write(now: .now, change)
            try load(isReading: reading != nil)
        }
    }

    /// The user's own word on whether there are workouts from before the ones that are here.
    func sayNothingOlder(_ isSo: Bool) {
        save { try $0.answer(Question.nothingOlder(.workouts), .bool(isSo), on: known.today) }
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

    /// The same for work that takes a while, such as years of lifts. The screen goes on meanwhile.
    func change(_ title: String, _ change: @escaping @Sendable (Writer) throws -> Void) async -> Bool {
        guard await away(title, { try $0.write(now: .now, change) }) != nil else { return false }
        return attempt("Something can't be read") { try load(isReading: reading != nil) }
    }

    /// Reads or writes away from the screen. `nil` if it didn't work, and then the user reads why.
    func away<Value: Sendable>(_ title: String, _ body: @escaping @Sendable (Store) throws -> Value) async
        -> Value?
    {
        guard let store else { return nil }
        let result = await Task.detached { Result { try body(store) } }.value
        if case .failure(let error) = result { problem = Problem(title: title, text: error.words) }
        return try? result.get()
    }

    // MARK: Lifting

    /// What came from another app's files.
    var liftImports: [LiftImport] {
        // Read again after every change, because `lifting` is new then.
        _ = lifting
        return (try? store.read { try $0.liftImports() }) ?? []
    }

    /// Saves a workout with its exercises, weights and gym. Throws only `WeightQuestion`, when there is
    /// something to ask first.
    func save(_ draft: WorkoutDraft, keeping: Set<RecordID>) throws(WeightQuestion) -> Bool {
        var question: WeightQuestion?
        let isSaved = attempt("That wasn't saved") {
            do {
                try store.write(now: .now) { try $0.save(draft, keeping: keeping) }
                try load(isReading: reading != nil)
            } catch let open as WeightQuestion {
                question = open
            }
        }
        if let question { throw question }
        return isSaved
    }

    /// Changes what the user asked of today's lift.
    func wish(_ change: (inout LiftWishes) -> Void) {
        var wishes =
            local.liftWishes.flatMap { $0.day == known.today ? $0 : nil } ?? LiftWishes(day: known.today)
        change(&wishes)
        _ = attempt("That wasn't saved") {
            try file.update { $0.liftWishes = wishes }
            try load(isReading: reading != nil)
        }
    }

    /// A lift with every set, and what it did to the weights.
    func lift(_ id: RecordID) -> (LiftSession, [LiftResult])? {
        try? store.read { reader in try reader.lift(id).map { ($0, try reader.results(of: id)) } }
    }

    func finishSetup() {
        _ = attempt("That wasn't saved") {
            try file.update { $0.isSetUp = true }
            try load()
        }
    }

    // MARK: Health

    /// Asks for access if that hasn't happened, and reads what is new.
    func readHealth(asking: Bool = false) async {
        guard phase == .ready, reading == nil else { return }
        // What is new comes first. The older past goes on after it.
        older?.cancel()
        readingBackTo = nil
        // Access may have come since. A workout of our own would hide that.
        if asking, known.pastGap(local.health, in: .current) == .nothingFound {
            try? file.update { $0.health.readAgain() }
        }
        showProgress()
        let health = HealthKitSource()
        var sources: (workouts: any HealthSource, nights: any NightSource) = (health, health.nights)
        var isInvented = false
        #if DEBUG
            if let invented = TestData.health { (sources, isInvented) = (invented, true) }
        #endif
        // Without access, or while the phone is locked, what is here stays as it is. The screens show
        // when Health was last read.
        if !isInvented {
            if asking {
                isAskingHealth = true
                try? await health.askForAccess()
                isAskingHealth = false
            }
            hasHealthQuestion = (try? await health.hasNewQuestion()) ?? hasHealthQuestion
        }
        let past = PastImport(into: store, workouts: sources.workouts, nights: sources.nights, file: file)
        try? await past.readRecent(now: .now, in: .current, hasNights: !hasHealthQuestion) {
            await self.showProgress(past)
        }
        reading = nil
        _ = attempt("Something can't be read") { try load() }
        look(at: past)
        // In the background the system gives the app only a moment.
        if UIApplication.shared.applicationState != .background { readOlder(past) }
    }

    /// Goes on with everything older than what the pick needs. It stops with the app, and the next time goes on
    /// from there.
    private func readOlder(_ past: PastImport) {
        let before = older
        older = Task(priority: .utility) {
            await before?.value
            try? await past.readOlder(now: .now, in: .current) { await self.wentBack(to: $0, past) }
            // Only the last one ends it.
            guard !Task.isCancelled else { return }
            readingBackTo = nil
            look(at: past)
        }
    }

    private func wentBack(to day: LocalDate, _ past: PastImport) {
        guard !Task.isCancelled else { return }
        readingBackTo = day
        look(at: past)
    }

    private func look(at past: PastImport) {
        if !local.isSetUp { self.past = try? past.found(now: .now, in: .current) }
    }

    /// How much is here from before the days that the pick looks at.
    var olderData: (workouts: Int, nights: Int, from: Day?)? {
        guard let read = local.health.knownFrom(in: .current) else { return nil }
        let from = max(read, known.today.adding(days: 1 - DayLog.daysKept))
        return try? store.read { try $0.older(than: Day(from)) }
    }

    private func showProgress(_ past: PastImport? = nil) {
        let health = file.state.health
        let done = health.monthsDone + (health.nights?.partsDone ?? 0)
        reading = Double(done) / Double(HealthImport.months + NightImport.parts)
        // Last night is in, and older ones may still take a while.
        if isCatchingUp, health.nights?.lastRead == known.today { try? load(isReading: true) }
        // Before setup is done there is something to show from the first month on.
        if let past, !local.isSetUp {
            try? load(isReading: true)
            look(at: past)
        }
    }

    /// When the app comes to the front, and on a new day.
    func refresh() async {
        open()
        guard phase == .ready else { return }
        _ = attempt("Something can't be read") { try load(isReading: local.isSetUp) }
        if local.isSetUp { await readHealth() }
    }

    /// `nil` in a build that doesn't say when it was made.
    var daysLeft: Int? {
        (Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String)
            .flatMap { AppLogic.daysLeft(ofBuild: $0, today: known.today) }
    }

    // MARK: The watch

    /// Call it when the app starts, also in the background, where the watch can wake it.
    func connectWatch() {
        link.onMessage = { [weak self] in self?.receive($0) }
        link.onDayLost = { [weak self] in try? self?.exchange?.dayWasLost() }
        link.onReady = { [weak self] in self?.sendToWatch(day: self?.reading == nil) }
        link.start()
    }

    /// What the watch hasn't confirmed yet, and the day if it says something new.
    ///
    /// - Parameter again: The watch asked for the day.
    private func sendToWatch(day: Bool, again: Bool = false) {
        hasWatch = link.isReady
        guard hasWatch, phase == .ready, local.isSetUp else { return }
        // What can't be sent now stays on the list.
        if let records = try? exchange.unsent(), !records.isEmpty { link.send(records) }
        guard day, let new = try? dayToSend(again: again) else { return }
        if link.send(day: new.data) { try? exchange.sent(new.sent) }
    }

    private func dayToSend(again: Bool) throws -> (data: Data, sent: LocalState.LastDay)? {
        #if DEBUG
            if let old = TestData.oldDay(known) { return try exchange.day(old, again: again, now: .now) }
        #endif
        return try exchange.day(
            known.snapshot, lastNight: known.lastNight, wishes: local.liftWishes, past: known.pastFacts,
            again: again, now: .now)
    }

    private func receive(_ message: Data) {
        open()
        guard phase == .ready, let received = try? exchange.receive(message, now: .now) else { return }
        if let reply = received.reply { link.send(receipts: reply) }
        if received.hasChanges {
            _ = attempt("Something can't be read") { try load(isReading: reading != nil) }
        } else if received.isNewDevice {
            sendToWatch(day: false)
        }
        guard received.asksForDay, local.isSetUp else { return }
        Task {
            // In the background the system stops the app as soon as it has nothing to do.
            let task = UIApplication.shared.beginBackgroundTask()
            await readHealth()
            sendToWatch(day: true, again: true)
            UIApplication.shared.endBackgroundTask(task)
        }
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
            let result = try store.bringIn(Data(contentsOf: url))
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

        /// As if today's workout had come in from Health.
        func doTodaysWorkout() {
            let (kind, minutes) = (pick.pick.kind, pick.pick.minutes ?? 30)
            guard kind != .rest else { return }
            save { writer in
                try writer.save(
                    Store::Workout(
                        type: kind.isRun ? "run" : kind.rawValue,
                        startedAt: Moment(.now.addingTimeInterval(-Double(minutes) * 60)),
                        endedAt: Moment(.now),
                        day: Day(known.today), tz: TimeZone.current.identifier,
                        sourceBundle: "com.example.test", km: pick.pick.run?.km))
            }
        }

        /// As if the next lift had been done, with every rep or with the last set short.
        func doNextLift(missing: Bool) {
            guard let next = nextLift else { return }
            save { try $0.doLift(next, missing: missing, day: Day(known.today)) }
        }

        /// Sends the watch another day, after `TestData.dayAge` changed.
        func sendDay() { sendToWatch(day: true, again: true) }

        /// Deletes everything and opens an empty database. The test copy on the watch does the same when it
        /// gets a day from the new one.
        func startOver() {
            older?.cancel()
            (exchange, store, file, phase) = (nil, nil, nil, .opening)
            try? FileManager.default.removeItem(at: DataFolder.url)
            open()
        }
    #endif
}

extension Error {
    /// What the user reads. The place of the problem is in it, and never a value.
    var words: String {
        if let refusal = self as? StrongLiftsFile.Refusal { return refusal.words }
        return switch self as? StoreError {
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
