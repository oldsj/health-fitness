import AppLogic
import BackgroundTasks
import Core
import Design
import Foundation
import Observation
import Store
import UIKit

#if DEBUG
    import Invented
#endif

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
    /// `nil` before the past was first read. Until the user or their past has said what is in it, it is open.
    private(set) var week: WeekSettings?
    /// What of it the user hasn't said yet. `nil` if nothing is a guess.
    private(set) var guess: WeekGuess?
    /// See `Reader.hasOldAnswers`.
    @ObservationIgnored private var hasOldAnswers = false
    private(set) var local: LocalState!
    /// The user's workouts, gym and lifts.
    private(set) var lifting: Lifting!
    /// The lift under way, on either device, with the sets that have come in so far. Each is sent as soon as it is logged.
    private(set) var liftGoingOn: LiftSession?
    /// Today's lift. `nil` without workouts, or when no lift is allowed.
    private(set) var nextLift: NextLift?
    /// All of them, for the reminder to save a copy.
    private var liftCount = 0
    /// What the watch does when a rest is over.
    private(set) var restReminder = RestReminder.off
    private(set) var cardChoice = CardChoice()
    /// How many are in the copy that is being saved by hand.
    @ObservationIgnored private var liftsInCopy = 0
    /// How much of Health was read, from 0 to 1, while it is being read.
    private(set) var reading: Double?
    /// How far back it got with everything older, while that is being read. The app works meanwhile.
    private(set) var readingBackTo: LocalDate?
    /// What is here of the past so far. Only for the opening.
    private(set) var past: PastFound?
    /// The first time, while the newest month comes in: how far back its workouts are here.
    private(set) var arrivedFrom: LocalDate?
    /// The user set the app up before it read sleep, and wasn't asked about that yet.
    private(set) var hasHealthQuestion = false
    /// There are kinds that Apple's question was never asked about, such as after an update.
    private(set) var canAskForMore = false
    /// The opening shows the page for adding another source.
    var isAddingSource = false
    /// Why the end of the opening couldn't be saved.
    private(set) var openingProblem: String?
    private(set) var isOpeningSkipped = false
    var problem: Problem?
    /// An import is being taken back.
    var isUndoing = false
    /// The week has runs, or a race is set, which brings its own. Without them, nothing on screen is about
    /// running. An open week can still have some.
    var runs: Bool { week.map { $0.mix.runs > 0 || $0.isOpen || known.race != nil } ?? false }
    /// The same for lifts.
    var lifts: Bool { week.map { $0.mix.lift > 0 || $0.isOpen } ?? false }
    /// What a sore spot allows today.
    func allowed(_ status: PainStatus) -> [String] {
        week.map { status.allowed(in: $0, runs: runs, lifting) } ?? []
    }
    /// The question about Health is on screen, which the cover must not hide.
    private(set) var isAskingHealth = false

    private var hasTriedHealth = false
    /// Health has given nothing for a while, and no error either. Until it does, the app goes on without it.
    private(set) var isStalled = false
    @ObservationIgnored private var hasProgress = false
    @ObservationIgnored private var read: Task<Void, Never>?
    @ObservationIgnored private let healthNews = HealthNews()
    /// Both only go up. They tell whether a read began after the last news.
    @ObservationIgnored private var newsHeard = 0
    @ObservationIgnored private var readsBegun = 0
    @ObservationIgnored private var isReadingNews = false
    private var isBusy: Bool { reading != nil && !isStalled }
    /// Something was changed during a read. Its pick still has to be kept, and the watch has to get it.
    @ObservationIgnored private var hasOpenChange = false

    @ObservationIgnored private var store: Store!
    @ObservationIgnored private var file: LocalStateFile!
    @ObservationIgnored private var exchange: Exchange!
    /// `nil` in a build without the address of a server.
    private(set) var server: ServerModel?
    @ObservationIgnored private let link = Link()
    @ObservationIgnored private var older: Task<Void, Never>?
    @ObservationIgnored private var isReadingOlder = false
    @ObservationIgnored private let longRead = LongRead()
    /// The user's bests, as of `recordsChanged`. `nil` until a screen shows some of them.
    private(set) var records: RecordLog?
    /// Goes up with everything that can change them.
    private(set) var recordsChanged = 0
    /// Every run in Health was looked at since the app started.
    @ObservationIgnored private var areRunsRead = false
    /// The time that they are being worked out, and the one after it. There are never more than these two.
    @ObservationIgnored private var recordsNow: Task<Void, Never>?
    @ObservationIgnored private var recordsNext: Task<Void, Never>?
    /// Goes up with what the user said about them, which doesn't wait for a long read. And how far `records` is.
    @ObservationIgnored private var recordsSaid = 0
    @ObservationIgnored private var recordsKnown = 0
    private(set) var watch = Link.Watch.unknown
    /// There is a watch with the app, so a run starts there.
    var hasWatch: Bool { watch == .ready }
    let watchOpener = WatchOpener()
    let wristMotion = WristMotionHome()
    /// Many readings that are here and not in Apple Health any more. The user says what becomes of them.
    private(set) var missingDays: MissingHealthDays?
    /// The lift on this phone, with or without a watch. `nil` until the data is open.
    private(set) var phoneLift: PhoneLift?
    #if DEBUG
        let suggestions = SuggestionModel()
    #endif

    // MARK: Opening

    func open() {
        guard phase != .ready else { return }
        do {
            let url = try DataFolder.make().appending(path: "app.sqlite")
            store = try Store(url: url, as: .phone)
            file = LocalStateFile(beside: url, of: store, now: .now)
            exchange = Exchange(store, file: file)
            server = ServerModel(store, file) { [weak self] in self?.serverHadNews() }
            openPhoneLift()
            #if DEBUG
                suggestions.open(store, file) { [weak self] in try self?.loadChange() }
                if TestData.hasRecords, try store.read({ try $0.all(SavedResult.self) }).isEmpty {
                    try InventedRecords.save(into: store, now: .now, calendar: .current)
                    if TestData.recordYears > 0 {
                        try InventedRecords.saveYears(
                            TestData.recordYears, into: store, now: .now, calendar: .current)
                    }
                }
                if TestData.hasLifts, try store.read({ try $0.workouts() }).isEmpty {
                    try store.write(now: .now) { try InventedLifts.save($0) }
                }
            #endif
            try load(isReading: true)
            phase = .ready
        } catch {
            phase = .failed(error as? StoreError)
        }
    }

    /// Works everything out again from what is saved.
    ///
    /// - Parameters:
    ///   - isReading: Health is about to be read. A pick without it isn't kept.
    ///   - isUnseen: The app does this by itself in the background.
    private func load(isReading: Bool = false, isUnseen: Bool = false) throws {
        local = file.state
        // If that fails, the next look tries again.
        try? store.endLiftsLeftOpen(now: .now, in: .current)
        try? store.takeRestWishes(on: LocalDate(.now), now: .now)
        known = try store.refresh(health: local.health, now: .now, in: .current)
        (week, guess, hasOldAnswers) = try store.read {
            (try WeekSettings($0), try $0.weekGuess(), try $0.hasOldAnswers())
        }
        pick = known.decide()
        own = known.ownWorkouts()
        try store.read { reader in
            lifting = try Lifting(reader)
            liftGoingOn = try reader.liveLift()
            liftCount = try reader.liftCount()
            restReminder = try reader.restReminder(wasOn: local.tapsWhenRestIsOver == true) ?? .off
            cardChoice = try reader.cardChoice()
            missingDays = try reader.missingHealthDays()
            nextLift =
                known.hasPlan
                ? try reader.nextLift(
                    lifting, for: pick, wishes: known.liftWishes(local.liftWishes), now: .now)
                : try reader.nextLift(
                    lifting, own, on: known.today, wishes: local.liftWishes, now: .now)
        }
        try phoneLift?.look(known, pick, own)
        // One that nobody saw would become a plan that wasn't followed.
        if local.isSetUp, !isReading, !isUnseen, known.hasPlan {
            try store.write(now: .now) { try $0.keep(pick, known) }
        }
        #if DEBUG
            suggestions.look(known)
        #endif
        sendToWatch(day: !isReading)
        server?.look(isLifting: liftGoingOn != nil)
        recordsChanged += 1
        if !isReading { hasOpenChange = false }
    }

    private func openPhoneLift() {
        phoneLift = PhoneLift(store, file) { [weak self] records in
            guard let self, let messages = try? exchange.messages(with: records) else { return }
            link.sendToo(messages)
        } openWatch: { [weak self] in
            guard let self else { return }
            Task { await self.watchOpener.open(.lift, self.pick) }
        } askForHeart: { [weak self] in
            await self?.link.askForHeart()
        } hasChanged: { [weak self] in
            _ = self?.attempt("Something can't be read") { try self?.loadChange() }
        }
    }

    /// After a change here or on the watch. During a read, the end of that read keeps the pick.
    private func loadChange(isUnseen: Bool = false) throws {
        if isBusy { hasOpenChange = true }
        try load(isReading: isBusy, isUnseen: isUnseen)
    }

    /// After much came in at once.
    private func loadMany(isUnseen: Bool = false) throws {
        try loadChange(isUnseen: isUnseen)
        // Lifts from a file can be a past with a usual week, or another one.
        if local.isSetUp, week?.isOpen == true || guess != nil || hasOldAnswers { try guessWeek() }
    }

    /// The week that a pick belongs to, as a picture.
    func picture(_ pick: Recommendation? = nil) -> WeekPiece {
        WeekPiece(
            days: known.cells(pick ?? self.pick).map { cell in
                var day = DayPiece(cell)
                // Once a lift starts, use its own plan even if the next lift changes.
                if pick == nil, cell.kind == .lift, day.state == .today,
                    let sets = liftGoingOn?.plannedSets ?? nextLift?.plan.workSets
                {
                    day.sets = sets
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
        guard !limits.allowsNoRun, let cap = pick.facts.running?.capKm else { return "No run" }
        return (week?.distanceUnit ?? .km).limit(
            km: min(cap, limits.maxRunKm ?? .infinity), isGrowing: pick.goal != nil)
    }

    /// What the app keeps to today. A workout of the user's own goes past it, and it still says so.
    var limits: Core::Limits {
        pick.pick.own == nil ? pick.limits : known.decide(choosing: nil).limits
    }

    /// The usual week, once four weeks are known. Before that it would be a guess.
    var usualWeekKm: Double? {
        known.steps.waits.contains { $0.step == .load } ? nil : pick.facts.running?.usualWeekKm
    }

    /// This week with other settings.
    func picture(of week: WeekSettings, changedFrom before: WeekSettings) -> WeekPiece? {
        guard week.isPossible, let known = preview({ try $0.save(week, changedFrom: before) }) else {
            return nil
        }
        return WeekPiece(days: known.cells(known.decide()).map(DayPiece.init))
    }

    /// For a change that would close the daily pick: how long until it is back. A week of only lifts can have
    /// a pick from lifts alone, and any other can't.
    func closesPick(_ change: (Writer) throws -> Void) -> PastSteps.Wait? {
        known.hasPlan ? preview(change)?.waitForPlan : nil
    }

    /// Health is being read and has something to say about today, so there is no pick yet.
    var isCatchingUp: Bool {
        isBusy && (known.history.through < known.today || known.nights != nil && !hasReadLastNight)
    }

    private var hasReadLastNight: Bool { local.health.nights?.lastRead == known.today }

    /// The first time, until all workouts that the pick looks at are in. It can still change by them.
    var isReadingPast: Bool { isBusy && local.health.lastRead == nil }

    /// All nights are being read, for the first time.
    var isReadingNights: Bool {
        isBusy && !hasHealthQuestion && local.health.nights?.isComplete != true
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
            try loadChange()
        }
    }

    /// What the user said about one part of the week, or `nil` for something that is no guess. What they haven't
    /// said stays one.
    @discardableResult
    func save(_ week: WeekSettings, saying part: WeekGuess.Part?) -> Bool {
        attempt("That wasn't saved") {
            try store.save(week, saying: part, now: .now)
            try loadChange()
        }
    }

    /// Makes the parts of the week that are the user's own follow the past again.
    func followPast(_ week: WeekSettings, changedFrom before: WeekSettings) {
        _ = attempt("That wasn't saved") {
            try store.write(now: .now) { try $0.followPast(week, changedFrom: before, locale: .current) }
            // First the week, so that no pick is kept from the old one.
            try load(isReading: true)
            try guessWeek()
            try loadChange()
        }
    }

    /// Has the week follow the past, but for what the user has said about it.
    private func guessWeek() throws {
        guard try store.guessWeek(known, locale: .current) else { return }
        try load(isReading: true)
    }

    /// The user's own word on whether there are workouts from before the ones that are here.
    func sayNothingOlder(_ isSo: Bool) {
        save { try $0.answer(Question.nothingOlder(.workouts), .bool(isSo), on: known.today) }
    }

    /// On the watch it can be changed too, and the later one counts.
    func setRestReminder(_ reminder: RestReminder) {
        save { try $0.save(reminder, on: LocalDate(.now), now: .now) }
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
        return attempt("Something can't be read") { try loadMany() }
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

    // MARK: Records

    /// Works the bests out again, away from the screen. `View.readsRecords` calls it whenever that is due. What was
    /// saved before the call is in them when it returns.
    func readRecords() async {
        if recordsNext == nil {
            let before = recordsNow
            recordsNext = Task {
                await before?.value
                await waitForRecords()
                (recordsNow, recordsNext) = (recordsNext, nil)
                await workOutRecords()
            }
        }
        await recordsNext?.value
    }

    /// While Health is read, much comes in for minutes, and nobody needs every step of it.
    private func waitForRecords() async {
        guard records != nil else { return }
        for _ in 0..<100 {
            try? await Task.sleep(for: .milliseconds(100))
            guard isReadingOlder || isBusy, recordsKnown == recordsSaid else { return }
        }
    }

    private func workOutRecords() async {
        guard phase == .ready else { return }
        let (known, lifting, state, said) = (known!, lifting!, file.state, recordsSaid)
        let areAllHere = state.older?.hasAllWorkouts == true
        let areRunsRead = areRunsRead
        let new = await away("Something can't be read") { store in
            let areRunsRead =
                try areAllHere && (areRunsRead || store.read { try EffortImport.isDone($0, state) })
            return try RecordLog(store, known, lifting, areRunsRead: areRunsRead)
        }
        // One from before the user's last word would take it back on the screen for a moment. The next one is due.
        guard let new, said == recordsSaid else { return }
        (records, recordsKnown) = (new, said)
        // Something was saved meanwhile, and some of it may be missing. Whoever still looks at them asks again.
        if !new.isWhole { recordsChanged += 1 }
    }

    /// What the user says about their bests. No pick looks at it, so nothing else is worked out again.
    @discardableResult
    func changeRecords(_ change: (Writer) throws -> Void) -> Bool {
        attempt("That wasn't saved") {
            try store.write(now: .now, change)
            recordsSaid += 1
            recordsChanged += 1
            sendToWatch(day: false)
            server?.look(isLifting: liftGoingOn != nil)
        }
    }

    /// Which cards Progress shows. Nothing is worked out again for it.
    func chooseCards(_ change: (inout CardChoice) -> Void) {
        var choice = cardChoice
        change(&choice)
        guard choice != cardChoice else { return }
        _ = attempt("That wasn't saved") {
            try store.write(now: .now) { try $0.save(choice, on: known.today, now: .now) }
            cardChoice = choice
            sendToWatch(day: false)
            server?.look(isLifting: liftGoingOn != nil)
        }
    }

    /// - Parameters:
    ///   - about: A run, or one exercise in a lift.
    ///   - isRecord: "It's right" or "Not a record". `nil` takes the last answer back.
    @discardableResult
    func answer(_ about: RecordID, isRecord: Bool?) -> Bool {
        changeRecords {
            try $0.answer(
                Question.notARecord, isRecord.map { .bool(!$0) } ?? .string("open"), on: known.today,
                about: about)
        }
    }

    /// Where old runs were that Health doesn't say it of. `nil` takes the answer back.
    @discardableResult
    func say(_ place: RunPlace?, of runs: [RecordID]) -> Bool {
        changeRecords { try $0.say(place, of: runs, on: known.today) }
    }

    /// The best stretches of runs that weren't looked at yet.
    private func readEfforts(days: Int? = nil, skipsSeen: Bool) async throws {
        var source: any DistanceSource = HealthKitDistances()
        #if DEBUG
            if let invented = TestData.distances { source = invented }
        #endif
        try await EffortImport(into: store, from: source, file: file).run(
            days: days, skipsSeen: skipsSeen, now: .now, in: .current
        ) { await self.foundTimes() }
    }

    private func foundTimes() { recordsChanged += 1 }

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
                try loadChange()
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
            try loadChange()
        }
    }

    /// A lift with every set, and what it did to the weights.
    func lift(_ id: RecordID) -> (LiftSession, [LiftResult])? {
        try? store.read { reader in try reader.lift(id).map { ($0, try reader.results(of: id)) } }
    }

    // MARK: The opening

    /// All that today's pick looks at is here, but for the nights. If there is a pick, it is the real one.
    var isPastIn: Bool {
        guard past != nil, known.isPastRead else { return false }
        // One that was read on another day has to get to today first, unless Health can't be read now.
        return known.history.through >= known.today || hasTriedHealth && reading == nil || isStalled
    }

    /// There is a week to show for today, and nothing about it that comes before a workout.
    var hasWeekToShow: Bool {
        known.hasPlan && known.wellbeing.emergencies.isEmpty && !known.hasNewSoreSpot
            && !known.spots.contains { $0.status.state == .stop || $0.status.needsCheckIn }
    }

    /// Health gave an error, for example because the phone was locked meanwhile. Without access it gives nothing.
    var couldNotRead: Bool { hasTriedHealth && reading == nil && local.health.lastRead == nil }

    /// The button on the first page. From here on the next launch goes on by itself.
    func begin() {
        _ = attempt("That wasn't saved") {
            try file.update { $0.isOpeningBegun = true }
            local = file.state
        }
        Task { await readHealth(asking: true) }
    }

    /// From here on every launch opens on Today, also if the app is closed before that is on screen. What isn't
    /// read by now follows in the background. If it can't be saved, the opening says so, and has a way on.
    func finishOpening() {
        guard !local.isSetUp else { return }
        do {
            try file.update { $0.isSetUp = true }
            try load(isReading: true)
            try guessWeek()
            if !isBusy { try load() }
            openingProblem = nil
        } catch {
            openingProblem = error.words
        }
    }

    /// To Today without that. The next launch tries again.
    func skipOpening() { isOpeningSkipped = true }

    // MARK: Health

    /// Asks for access if that hasn't happened, and reads what is new.
    ///
    /// - Parameter again: The user is back. A read that got no answer makes way for a new one, and so does one that
    ///   the app began by itself: the phone may have been locked then.
    func readHealth(asking: Bool = false, again: Bool = false) async {
        await beginReading(asking: asking, again: again)?.value
    }

    /// There is only ever one. `nil` if another one is going on.
    private func beginReading(asking: Bool, again: Bool, isNews: Bool = false) -> Task<Void, Never>? {
        guard phase == .ready, reading == nil || again && (isStalled || isReadingNews) else { return nil }
        (readsBegun, isReadingNews) = (readsBegun + 1, isNews)
        read?.cancel()
        isStalled = false
        // What is new comes first. The older past goes on after it.
        stopOlder()
        // Access may have come since. A workout of our own would hide that.
        if asking, known.pastGap(local.health, in: .current) == .nothingFound {
            try? file.update { $0.health.readAgain() }
        }
        showProgress()
        let read = Task { await readNow(asking: asking, isNews: isNews) }
        self.read = read
        return read
    }

    /// Call it when the app starts, also in the background, where Health can wake it.
    func connectHealth() {
        #if DEBUG
            if TestData.health != nil { return }
        #endif
        healthNews.onNews = { [weak self] in await self?.readNews() }
        healthNews.start()
    }

    /// Health has something new. Reads it as on opening, and the watch gets the new day. It comes back when that
    /// is done or its time is up, also if Health never answers.
    private func readNews() async {
        open()
        guard phase == .ready, local.isSetUp else { return }
        newsHeard += 1
        let (news, begun) = (newsHeard, readsBegun)
        let time = BackgroundTime()
        defer { time.end() }
        // The system gives about 30 seconds.
        var left = 20
        func pause() async {
            try? await Task.sleep(for: .seconds(1))
            left -= 1
        }
        // A night or a workout is news of several kinds at once, and the last one reads for all of them. A read
        // that is going on may be past it already.
        repeat { await pause() } while isBusy && news == newsHeard && left > 0 && !time.isOver
        guard news == newsHeard, begun == readsBegun, !isBusy, !time.isOver else { return }
        guard beginReading(asking: false, again: true, isNews: true) != nil else { return }
        let own = readsBegun
        while isBusy, own == readsBegun, left > 0, !time.isOver { await pause() }
        // What is left of the time goes to what is older. It stops after a part, wherever that is.
        while isReadingOlder, own == readsBegun, left > 0, !time.isOver { await pause() }
        if own == readsBegun, UIApplication.shared.applicationState == .background, !longRead.isRunning {
            stopOlder()
        }
        // It would go on from there whenever the app wakes up next, maybe on another day. So the next one takes
        // its place.
        guard isBusy, own == readsBegun else { return }
        if UIApplication.shared.applicationState == .background { isStalled = true }
    }

    /// If it is canceled, another one is on its way and everything here is up to that one.
    ///
    /// - Parameter isNews: Health said that there is something, and nobody asked for it.
    private func readNow(asking: Bool, isNews: Bool) async {
        let watch = Task { await goOnWhenStalled() }
        defer { watch.cancel() }
        let health = HealthKitSource()
        var sources: (workouts: any HealthSource, nights: any NightSource, days: any DaySource) = (
            health, health.nights, health.days
        )
        var isInvented = false
        #if DEBUG
            if let invented = TestData.health {
                (sources, isInvented) = (invented, true)
                canAskForMore = TestData.hasMoreToAsk
                if asking { wasAskedForMore() }
            }
        #endif
        // Without access, or while the phone is locked, what is here stays as it is. The screens show
        // when Health was last read.
        if !isInvented {
            if asking {
                isAskingHealth = true
                try? await health.askForAccess()
                isAskingHealth = false
                try? file.update { $0.healthWasAsked() }
                local = file.state
                // The user can leave from here on, and all of it goes on coming in.
                if UIApplication.shared.applicationState != .background { longRead.begin() }
            }
            hasHealthQuestion = (try? await health.hasNewQuestion()) ?? hasHealthQuestion
            // For what it was asked about just now.
            healthNews.start()
        }
        guard !Task.isCancelled else { return }
        let past = PastImport(
            into: store, workouts: sources.workouts, nights: sources.nights, days: sources.days, file: file)
        let hasNights = !hasHealthQuestion
        let isRead: Void? = try? await past.readRecent(now: .now, in: .current, hasNights: hasNights) {
            await self.showProgress(past, backTo: $0)
        }
        guard !Task.isCancelled else { return }
        (reading, hasTriedHealth, isStalled) = (nil, true, false)
        // The phone is locked. The day stays as it is, here and on the watch, until the next time. Only what was
        // changed meanwhile goes on.
        if isNews, isRead == nil, !hasOpenChange { return longRead.end(isDone: false) }
        _ = attempt("Something can't be read") {
            // First the week, so that no pick is kept from an older guess.
            if week?.isOpen != false || guess != nil || hasOldAnswers {
                try load(isReading: true)
                try guessWeek()
            }
            let isBackground = UIApplication.shared.applicationState == .background
            try load(isUnseen: isNews && isBackground && !hasOpenChange)
        }
        look(at: past)
        // Nothing that the pick needs waits for this.
        if !isInvented { Task { canAskForMore = (try? await health.hasMoreToAsk()) ?? canAskForMore } }
        // In the background the system gives the app only a moment, unless Health woke it or the user asked for all
        // of it just now.
        if UIApplication.shared.applicationState != .background || isNews || longRead.isRunning {
            readOlder(past, isWake: isNews)
        } else {
            longRead.end(isDone: false)
        }
    }

    /// Health may never answer. After 20 seconds in which nothing came in, it is as after an error, and what still
    /// comes counts then. It counts by itself, so that the time in the background isn't in it.
    private func goOnWhenStalled() async {
        var quiet = 0
        // An opening can take the place of a read that has no answer yet.
        let own = readsBegun
        while !Task.isCancelled, !isStalled, own == readsBegun {
            try? await Task.sleep(for: .seconds(1))
            quiet = hasProgress || isAskingHealth ? 0 : quiet + 1
            hasProgress = false
            if quiet == 20, reading != nil, own == readsBegun {
                isStalled = true
                try? load()
            }
        }
    }

    /// Goes on with everything older than what the pick needs, and with the kinds that it doesn't need. It stops with
    /// the app or when the phone is locked for a while, and the next time goes on from there.
    private func readOlder(_ past: PastImport, isWake: Bool) {
        let before = older
        isReadingOlder = true
        longRead.onStop = { [weak self] in
            if UIApplication.shared.applicationState == .background { self?.stopOlder() }
        }
        older = Task(priority: .utility) {
            await before?.value
            // Only the run that was just done. The rest waits for everything older: the system ends a long read that
            // shows no progress.
            try? await readEfforts(days: EffortImport.freshDays, skipsSeen: isWake)
            let isDone: Void? = try? await past.readOlder(now: .now, in: .current, isWake: isWake) {
                await self.wentBack($0, past)
            }
            // Only the last one ends it.
            guard !Task.isCancelled else { return }
            readingBackTo = nil
            local = file.state
            longRead.end(isDone: isDone != nil && local.older?.finishedAt != nil)
            look(at: past)
            missingDays = try? store.read { try $0.missingHealthDays() }
            // What was deleted there goes to the server too.
            server?.look(isLifting: liftGoingOn != nil)
            // Those of the last days had their look just now.
            let areAllRead: Void? = try? await readEfforts(skipsSeen: true)
            guard !Task.isCancelled else { return }
            (isReadingOlder, areRunsRead) = (false, areAllRead != nil)
            recordsChanged += 1
        }
    }

    private func stopOlder() {
        older?.cancel()
        isReadingOlder = false
    }

    private func wentBack(_ part: OlderImport.Part, _ past: PastImport) {
        guard !Task.isCancelled else { return }
        readingBackTo = part.backTo
        longRead.show(part.share, backTo: part.backTo.monthText())
        look(at: past)
    }

    /// Everything once more, for someone who sees that something is missing. What is here stays meanwhile.
    func readAllAgain() async {
        try? store.write(now: .now) { try $0.takeWhatHealthHas() }
        try? file.update {
            $0.health.readAgain()
            $0.days?.readAgain(today: LocalDate(.now))
            $0.efforts = $0.efforts ?? .init()
            $0.efforts?.readAgain()
        }
        await readHealth(asking: true)
    }

    /// The page about reading more comes up by itself, once, and never before something that matters today.
    var offersMore: Bool {
        canAskForMore && local.isSetUp && reading == nil && (local.askedVersion ?? 0) < HealthKind.askVersion
            && !hasHealthQuestion && known.wellbeing.emergencies.isEmpty && !hasUrgentQuestion
    }

    /// Something that comes before every other question: a sore spot, or what was done today.
    var hasUrgentQuestion: Bool {
        known.hasNewSoreSpot || !known.liftsToAskAbout.isEmpty
            || known.spots.contains { $0.status.state == .stop || $0.status.needsCheckIn }
    }

    func wasAskedForMore() {
        guard local.askedVersion != HealthKind.askVersion else { return }
        try? file.update { $0.askedVersion = HealthKind.askVersion }
        local = file.state
    }

    /// The oldest day of a workout or a night.
    var pastFrom: LocalDate? {
        // Read again as more comes in.
        _ = (known, readingBackTo)
        return try? store.read { try $0.past().from?.date }
    }

    func healthDays() async -> [String: HealthDaysHere] {
        let all = await away("Something can't be read") { try $0.read { try $0.healthDaysHere() } } ?? []
        return Dictionary(uniqueKeysWithValues: all.map { ($0.kind, $0) })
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

    private func showProgress(_ past: PastImport? = nil, backTo: Date? = nil) {
        hasProgress = true
        let health = file.state.health
        let done = health.monthsDone + (health.nights?.partsDone ?? 0)
        reading = Double(done) / Double(HealthImport.months + NightImport.parts)
        if let backTo { arrivedFrom = LocalDate(backTo) }
        // Last night is in, and older ones may still take a while.
        if isCatchingUp, health.nights?.lastRead == known.today { try? load(isReading: true) }
        // The first time, the opening shows every part, and Today what changes with all the workouts.
        guard let past, !local.isSetUp || local.health.lastRead == nil && health.lastRead != nil else {
            return
        }
        try? load(isReading: true)
        try? guessWeek()
        look(at: past)
    }

    /// When the app comes to the front, and on a new day.
    func refresh() async {
        open()
        guard phase == .ready else { return }
        watchOpener.forget()
        _ = attempt("Something can't be read") { try load(isReading: local.hasBegun) }
        // Beside the rest. Nothing waits for the server.
        server?.activate()
        // The opening goes on where it stopped, also if that was before Apple's question.
        if local.hasBegun { await readHealth(asking: !local.isSetUp, again: true) }
        await askForNextNight()
        await saveNightlyCopy()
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
        link.onScreen = { [watchOpener] in watchOpener.watchIsOn(isBusy: $0) }
        link.onMotion = { [weak self] in
            self?.open()
            Task { await self?.lookAtWristMotion() }
        }
        link.start()
    }

    func lookAtWristMotion() async {
        guard phase == .ready else { return }
        await wristMotion.look(file.state.motion)
    }

    func turnWristMotion(on isOn: Bool) { changeWristMotion { $0.turn(on: isOn, now: .now) } }

    /// The watch hears of it with the day, and deletes its own.
    func deleteWristMotion() {
        let now = Date.now
        changeWristMotion { $0.delete(now: now) }
        _ = attempt("Not all of it was deleted") { try wristMotion.delete(until: now) }
    }

    private func changeWristMotion(_ change: (inout MotionWish) -> Void) {
        var wish = file.state.motion ?? MotionWish()
        change(&wish)
        _ = attempt("That wasn't saved") {
            try file.update { $0.motion = wish }
            try loadChange()
        }
    }

    /// What the watch hasn't confirmed yet, and the day if it says something new.
    ///
    /// - Parameter again: The watch asked for the day.
    private func sendToWatch(day: Bool, again: Bool = false) {
        watch = link.watch
        guard hasWatch, phase == .ready, local.isSetUp else { return }
        // What can't be sent now stays on the list.
        if let records = try? exchange.unsent(), !records.isEmpty { link.send(records) }
        guard day, exchange.isDay(known), let new = try? dayToSend(again: again) else { return }
        if link.send(day: new.data) { try? exchange.sent(new.sent) }
    }

    private func dayToSend(again: Bool) throws -> (data: Data, sent: LocalState.LastDay)? {
        #if DEBUG
            if let old = TestData.oldDay(known) { return try exchange.day(old, again: again, now: .now) }
        #endif
        return try exchange.day(
            known.snapshot, lastNight: known.lastNight, wishes: known.liftWishes(local.liftWishes),
            past: known.pastFacts,
            // For a watch with a version that knows no more than this.
            tapsWhenRestIsOver: restReminder != .off, waitsForServer: known.waitsForServer,
            motion: local.motion, again: again, now: .now)
    }

    private func receive(_ message: Data) {
        open()
        guard phase == .ready, let received = try? exchange.receive(message, now: .now) else { return }
        if let reply = received.reply { link.send(receipts: reply) }
        phoneLift?.heard()
        if received.hasChanges {
            _ = attempt("Something can't be read") { try loadChange() }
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

    // MARK: The server

    /// Something came from it. It goes on to the watch from here.
    private func serverHadNews() {
        let isUnseen = UIApplication.shared.applicationState == .background
        _ = attempt("Something can't be read") { try loadMany(isUnseen: isUnseen) }
    }

    /// Where Health data is sent, for the texts that name it. Never a promise about where it stays.
    var whereHealthGoes: String {
        guard let link = server?.link, link.isOn else { return "" }
        return link.asksForMore
            ? " Your workouts and nights are sent to your own server."
            : " Your workouts, your nights and one value a day of your other readings are sent to your own server. "
                + "Your weight isn't, and neither is what gives it away, such as BMI, waist and energy burned."
    }

    /// The user's answer about `missingDays`.
    func answerMissingDays(keep: Bool) { save { try $0.answerMissingHealthDays(keep: keep) } }

    func startSending(with key: ServerKey) async {
        guard let server else { return }
        guard await server.turnOn(key) else {
            problem = Problem(title: "Nothing was sent", text: "The key couldn't be saved. Try again.")
            return
        }
        await askForNextNight()
    }

    /// The user said that what is on the server is their own.
    func bringTogether(with user: RecordID) {
        _ = attempt("That wasn't saved") { try server?.isOwn(user) }
    }

    /// The user said yes to the list as it is now, with more on it than when they turned it on.
    func sendMore() {
        _ = attempt("That wasn't saved") { try server?.agree() }
    }

    func stopSending() {
        _ = attempt("That wasn't saved") {
            try server?.stop()
            // Today no longer waits for what is there.
            if known.waitsForServer { try loadChange() }
        }
        cancelNight()
        #if DEBUG
            if server?.link?.isOn != true { Task { await suggestions.sendingHasStopped() } }
        #endif
    }

    // MARK: Copies

    /// `nil` as long as it can wait.
    var needsCopy: LocalState.CopyNeed? {
        local.needsCopy(now: .now, lifts: liftCount, server: server?.link)
    }

    func makeCopy() -> CopyFile? {
        var copy: CopyFile?
        _ = attempt("No copy was made") {
            liftsInCopy = try store.read { try $0.liftCount() }
            copy = CopyFile(data: try store.export())
        }
        return copy
    }

    /// Each is made when it is shared.
    var spreadsheets: [SpreadsheetFile] {
        Spreadsheet.allCases.map { SpreadsheetFile(sheet: $0, store: store, today: known.today) }
    }

    var copyName: String { Store.exportFileName(on: Day(known.today)) }

    func copyWasSaved(at url: URL) {
        _ = attempt("That wasn't saved") {
            try file.update {
                $0.copyWasSaved(in: url.resolvingSymlinksInPath().path, at: .now, lifts: liftsInCopy)
            }
            try loadChange()
        }
    }

    // MARK: A copy every night

    /// The same as in Info.plist.
    nonisolated static let nightlyTask = "\(Bundle.main.bundleIdentifier ?? "").nightly"
    /// The folders that a copy is being saved in. One on a server that doesn't answer can take long, and the
    /// user can pick another one meanwhile.
    private var savingNightly: Set<UUID> = []
    var isSavingNightly: Bool { local.nightly.map { savingNightly.contains($0.id) } ?? false }

    /// The first copy is made at once, so the user sees that it works.
    func saveNightly(in folder: URL) async {
        let copy = NightlyCopy(of: store, file: file)
        let isPicked = changeNightly("This app can't use that folder") { try copy.pick(folder) }
        guard isPicked else { return }
        await askForNextNight()
        await saveNightlyCopy()
    }

    func stopNightly() {
        let copy = NightlyCopy(of: store, file: file)
        _ = changeNightly("That wasn't saved") { try copy.stop() }
        cancelNight()
    }

    private func changeNightly(_ title: String, _ change: () throws -> Void) -> Bool {
        let before = file.state.nightly
        let isDone = attempt(title) {
            try change()
            local = file.state
        }
        let copy = NightlyCopy(of: store, file: file)
        if isDone { Task.detached(priority: .utility) { copy.clean(before) } }
        return isDone
    }

    /// If this night has none yet. What went wrong is on the Settings page, and the next time tries again.
    private func saveNightlyCopy() async {
        guard phase == .ready, let nightly = file.state.nightly, !savingNightly.contains(nightly.id) else {
            return
        }
        // Before the first wait, or a second one could begin beside it.
        savingNightly.insert(nightly.id)
        defer { savingNightly.remove(nightly.id) }
        guard nightly.isDue(now: .now, in: .current) else { return }
        let copy = NightlyCopy(of: store, file: file)
        _ = await Task.detached(priority: .utility) { try? copy.save(now: .now, in: .current) }.value
        local = file.state
    }

    /// The app has something to do every night: a copy to save, or something to send.
    private var hasNights: Bool { file.state.nightly != nil || server?.link?.isOn == true }

    private func cancelNight() {
        if !hasNights { BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: Self.nightlyTask) }
    }

    /// The system decides when, and whether at all.
    private func askForNextNight() async {
        guard phase == .ready, hasNights else { return }
        let request = BGAppRefreshTaskRequest(identifier: Self.nightlyTask)
        request.earliestBeginDate = NightlyCopies.next(after: .now, in: .current)
        try? await BGTaskScheduler.shared.submitTaskRequest(request)
    }

    /// Without a screen. The database opens with the phone locked, once it was unlocked after a restart.
    func saveInTheNight() async {
        open()
        await askForNextNight()
        // A folder on a server that doesn't answer must not hold up the other one.
        async let isSent: Void? = server?.send()
        await saveNightlyCopy()
        _ = await isSent
    }

    func bringIn(_ url: URL) {
        _ = attempt("Nothing was brought in") {
            let isOpen = url.startAccessingSecurityScopedResource()
            defer { if isOpen { url.stopAccessingSecurityScopedResource() } }
            let data = try Data(contentsOf: url)
            let result = try store.bringIn(data)
            let lifts = try Store.liftCount(inExport: data)
            let day = Store.exportDay(ofFile: url.lastPathComponent).flatMap {
                Calendar(identifier: .gregorian).date(
                    from: DateComponents(year: $0.date.year, month: $0.date.month, day: $0.date.day))
            }
            try file.update {
                $0.hasCopy = true
                $0.copyWasBroughtIn(
                    from: url.resolvingSymlinksInPath().path, lifts: lifts, madeOn: day, now: .now)
            }
            try loadChange()
            problem = Problem(
                title: "The copy is in",
                text: "\(result.added) new, \(result.updated) updated, \(result.unchanged) already here.")
        }
    }

    // MARK: Claude

    // Not in a release build yet: see ClaudePage.swift.
    #if DEBUG
        /// Once, at the end of the opening. Nothing about pain waits for it.
        var asksAboutClaude: Bool {
            TestData.isInvented && !local.hasAnsweredClaude && known.wellbeing.emergencies.isEmpty
                && !known.hasNewSoreSpot
                && !known.spots.contains { $0.status.state == .stop || $0.status.needsCheckIn }
        }

        func turnOnClaude(_ groups: Set<ClaudeGroup>) -> Bool { changeClaude { $0.turnOnClaude(groups) } }
        func turnOffClaude() -> Bool { changeClaude { $0.turnOffClaude() } }

        private func changeClaude(_ change: (inout LocalState) -> Void) -> Bool {
            attempt("That wasn't saved") {
                try file.update(change)
                local = file.state
            }
        }

        /// `nil` while it is off.
        func textForClaude() -> String? {
            guard TestData.isInvented, let allowed = file.state.claude else { return nil }
            return try? store.read { try known.textForClaude(allowed, pick, $0) }
        }
    #endif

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
        ///
        /// - Parameter sets: Only so many, and it goes on, as if on the watch.
        func doNextLift(missing: Bool, sets: Int? = nil) {
            guard let next = nextLift else { return }
            _ = attempt("That wasn't saved") {
                try store.doLift(
                    next, missing: missing, stopsAfter: sets, day: Day(known.today), now: .now)
                try loadChange()
            }
        }

        /// Sends the watch another day, after `TestData.dayAge` changed.
        func sendDay() { sendToWatch(day: true, again: true) }

        /// Deletes everything and opens an empty database. The test copy on the watch does the same when it
        /// gets a day from the new one.
        func startOver() {
            older?.cancel()
            try? server?.stop()
            (exchange, server, store, file, phase) = (nil, nil, nil, nil, .opening)
            try? FileManager.default.removeItem(at: DataFolder.url)
            open()
        }
    #endif
}

extension Error {
    /// What the user reads. The place of the problem is in it, and never a value.
    var words: String {
        if let refusal = self as? StrongLiftsFile.Refusal { return refusal.words }
        if self is NightlyCopy.Refusal {
            return """
                It keeps health information out of iCloud, and it can't rule that out there. That can also \
                happen with a folder of another app. Choose one under On My iPhone or on a server.
                """
        }
        return switch self as? StoreError {
        case .notAnExport: "This file isn't a copy that this app made."
        case .fromNewerApp: "It was made by a newer version of the app. Update the app first."
        case .damaged(let place): "Something in it can't be right (\(place)). Nothing was changed."
        case .copyFailed: "The copy that is made before an update didn't work, so nothing was changed."
        case .noSpace: "This device is too full. Free up some space and try again. Nothing was changed."
        case .needsApp: "Open the app first."
        case .refused(let why): "The app doesn't allow it: \(why)."
        case nil: localizedDescription
        }
    }
}
