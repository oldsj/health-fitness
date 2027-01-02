import Core
import CryptoKit
import Foundation
import Store

/// The day snapshot as it goes from the phone to the watch.
public struct SentDay: Codable, Equatable, Sendable {
    /// The phone's database.
    public var phone: String
    /// Later than any the phone sent before, even if its clock was set back.
    public var made: Date
    public var snapshot: DaySnapshot
    /// The night that ended on the day of the snapshot, which holds only those before it. `nil` as long as
    /// the phone doesn't have it.
    public var lastNight: NightValues?
    /// Without it the watch could offer what the user swapped for a sore spot.
    public var liftWishes: LiftWishes?
    /// How much of the past the phone has. `nil` from a version that didn't say.
    public var past: PastFacts?
    /// The watch taps the wrist when a rest is over. `nil` is no, also from a version that didn't say.
    public var tapsWhenRestIsOver: Bool?
    /// The phone is new, and its server may have a sore spot. So there is no pick on the watch either. `nil` is no.
    public var waitsForServer: Bool?
    /// Whether the watch records how the wrist moves during a lift, and what of it is to be deleted. `nil` is no.
    public var motion: MotionWish?

    public init(
        phone: RecordID, made: Date, snapshot: DaySnapshot, lastNight: NightValues? = nil,
        liftWishes: LiftWishes? = nil, past: PastFacts? = nil, tapsWhenRestIsOver: Bool = false,
        waitsForServer: Bool = false, motion: MotionWish? = nil
    ) {
        self.phone = phone.text
        self.made = made
        self.snapshot = snapshot
        self.lastNight = lastNight
        self.liftWishes = liftWishes
        self.past = past
        self.tapsWhenRestIsOver = tapsWhenRestIsOver ? true : nil
        self.waitsForServer = waitsForServer ? true : nil
        self.motion = motion
    }

    /// Reads what `Exchange.day` made. Throws if a newer version of the app made it.
    public init(_ data: Data) throws {
        do {
            self = try JSONDecoder().decode(Self.self, from: data.unpacked())
        } catch {
            throw StoreError.fromNewerApp
        }
    }
}

/// What the phone and the watch tell each other besides the day.
struct Message {
    var from: RecordID
    var records: [Record] = []
    var receipts: [Receipt] = []
    /// The watch has no day, or an old one.
    var asksForDay = false
    /// About the lift that the records or receipts are from. A version that doesn't know it leaves it out.
    var lift: LiftNote?

    func data() throws -> Data {
        var fields = [
            "from": from.json, "records": .array(records.map(\.json)),
            "receipts": .array(receipts.map(\.json)), "asks_for_day": .bool(asksForDay),
        ]
        if let lift { fields["lift"] = try JSON(parsing: JSONEncoder().encode(lift)) }
        return try Data(JSON.object(fields).text.utf8).packed()
    }
}

extension Message {
    /// A record or receipt that can't be read, from a newer version of the app, is left out. Nobody
    /// confirms it, so it is sent again until this app is updated too.
    init(_ data: Data) throws {
        guard case .object(let fields) = try JSON(parsing: data.unpacked()),
            let from = fields["from"].flatMap(RecordID.init(json:))
        else { throw StoreError.damaged("message") }
        func list(_ name: String) -> [JSON] {
            if case .array(let list) = fields[name] { list } else { [] }
        }
        self.from = from
        records = list("records").compactMap { try? Record(json: $0) }
        receipts = list("receipts").compactMap(Receipt.init(json:))
        asksForDay = fields["asks_for_day"] == .bool(true)
        // One that can't be read, from a newer version, is no reason to lose the records.
        lift = fields["lift"].flatMap { try? JSONDecoder().decode(LiftNote.self, from: Data($0.text.utf8)) }
    }
}

/// Brings the databases of the phone and the watch together, over a connection that can lose a message,
/// repeat it, or bring it late or in another order. What still has to go is kept by `Store`, and stays
/// there until the other device has confirmed it.
///
/// It only makes and reads messages. The app sends them.
public struct Exchange: Sendable {
    /// What each of the two sends to the other. Workouts and settings aren't here: the watch gets what it
    /// needs of them in the day, and reads its own Health.
    ///
    /// To send another kind, add it here. After the update everything there is of it goes out too.
    static let kinds: Set<Kind> = [
        .painIssue, .painCheck, .visit, .dayFeel, .answer, .userOverride, .pick, .pickStart,
        .gym, .exercise, .routineVersion, .trackEvent, .liftEvent, .runSession,
    ]
    /// The most in one message. Apple doesn't say where its limit is.
    public static let mostBytes = 40_000

    let store: Store
    let file: LocalStateFile
    private let sends: Set<Kind>

    public init(_ store: Store, file: LocalStateFile) { self.init(store, file: file, sends: Self.kinds) }

    /// Other kinds than those of this version are only for tests.
    init(_ store: Store, file: LocalStateFile, sends: Set<Kind>) {
        self.store = store
        self.file = file
        self.sends = sends
    }

    private var peer: RecordID? { file.state.peer.flatMap(RecordID.init) }

    // MARK: Sending

    /// Everything the other device hasn't confirmed, in the order it was saved and in parts that fit.
    /// Empty before the two have heard of each other.
    public func unsent(now: Date = .now) throws -> [Data] {
        guard let peer else { return [] }
        try connect(to: peer, now: now)
        // A version from before `LiftFacts` may have left something to do.
        _ = try store.sortOut(file, now: now)
        try store.write(now: now) { try $0.holdBackImports(from: peer) }
        let records = try parts(
            store.read { reader in
                let all = try reader.unsent(to: peer, limit: .max)
                // The watch would end a lift that is only half here. It goes once the server was read.
                let coming = try reader.liftsStillComing(now: now)
                guard !coming.isEmpty else { return all }
                return all.filter { record in Self.lift(of: record).map { !coming.contains($0) } ?? true }
            }, now: now)
        return try records.isEmpty ? unsaid(now) : records
    }

    /// What the other device hasn't repeated of `LiftSync`, by itself.
    private func unsaid(_ now: Date) throws -> [Data] {
        guard let sync = file.state.lifting, let lift = try store.read({ try $0.liveLift() }),
            sync.hasUnsaid(on: lift)
        else { return [] }
        return [try Message(from: store.deviceID, lift: note(on: lift.id, now)).data()]
    }

    private func note(on lift: RecordID?, _ now: Date) throws -> LiftNote? {
        guard let lift = try lift.flatMap({ id in try store.read { try $0.lift(id) } }) else { return nil }
        return try (file.state.lifting ?? LiftSync()).note(on: lift, events: events(of: lift.id), now: now)
    }

    private func events(of lift: RecordID) throws -> Int {
        try store.read { try $0.liftRecords(of: lift, unsentTo: store.deviceID).all }
    }

    static func lift(of record: Record) -> RecordID? { record.lift }

    /// Only what was just saved, so that a set is on its way at once and a long lift isn't sent again with
    /// each of its sets. Until it is confirmed, `unsent` has it too. Without records it is what the user chose during the
    /// lift, if there is something new.
    public func messages(with records: [Record], now: Date = .now) throws -> [Data] {
        guard peer != nil else { return [] }
        return try records.isEmpty ? unsaid(now) : parts(records.filter { sends.contains($0.kind) }, now: now)
    }

    private func parts(_ records: [Record], now: Date) throws -> [Data] {
        guard !records.isEmpty else { return [] }
        let lift = records.lazy.reversed().compactMap(Self.lift).first
        let data = try Message(from: store.deviceID, records: records, lift: note(on: lift, now)).data()
        guard data.count > Self.mostBytes, records.count > 1 else { return [data] }
        let half = middle(of: records)
        return try parts(Array(records[..<half]), now: now) + parts(Array(records[half...]), now: now)
    }

    /// Where to cut: as near to the middle as it can be without cutting a lift in two. The other device would show
    /// the first half of an old one as under way.
    private func middle(of records: [Record]) -> Int {
        func lift(_ index: Int) -> RecordID? { Self.lift(of: records[index]) }
        let half = records.count / 2
        let places = (0...half).lazy.flatMap { [half - $0, half + $0] }.filter {
            (1..<records.count).contains($0)
        }
        return places.first { lift($0 - 1) == nil || lift($0 - 1) != lift($0) } ?? half
    }

    /// The watch says that it is there, and asks for a new day if it needs one.
    public func hello(asksForDay: Bool) throws -> Data {
        try Message(from: store.deviceID, asksForDay: asksForDay).data()
    }

    /// Whether what the phone knows is a day for the watch. One from only a part of the past isn't. But a watch that
    /// has a day goes by it until there is another, so it has to hear that there is no plan any more. While a new phone
    /// waits for its server, the day has no pick, and the watch can record.
    public func isDay(_ known: Known) -> Bool {
        known.isPastRead || known.hasPlan || known.waitsForServer || file.state.lastDay != nil
    }

    /// The day for the watch, or `nil` if the last one said the same. Call `sent` once it is on its way.
    ///
    /// - Parameter again: The watch asked for it.
    public func day(
        _ snapshot: DaySnapshot, lastNight: NightValues? = nil, wishes: LiftWishes? = nil,
        past: PastFacts? = nil, tapsWhenRestIsOver: Bool = false, waitsForServer: Bool = false,
        motion: MotionWish? = nil, again: Bool = false, now: Date
    ) throws -> (data: Data, sent: LocalState.LastDay)? {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        var said = SHA256()
        said.update(data: try encoder.encode(snapshot))
        said.update(data: try encoder.encode(lastNight))
        // Only with something in them, so that an update alone doesn't make a day look new.
        if let wishes { said.update(data: try encoder.encode(wishes)) }
        if let past { said.update(data: try encoder.encode(past)) }
        if tapsWhenRestIsOver { said.update(data: Data("tapsWhenRestIsOver".utf8)) }
        if waitsForServer { said.update(data: Data("waitsForServer".utf8)) }
        if let motion { said.update(data: try encoder.encode(motion)) }
        let hash = said.finalize().map { String(format: "%02x", $0) }.joined()
        let last = file.state.lastDay
        if !again, last?.hash == hash { return nil }
        let made = max(now, last?.made.addingTimeInterval(0.001) ?? now)
        let day = SentDay(
            phone: store.deviceID, made: made, snapshot: snapshot, lastNight: lastNight, liftWishes: wishes,
            past: past, tapsWhenRestIsOver: tapsWhenRestIsOver, waitsForServer: waitsForServer, motion: motion
        )
        return (try encoder.encode(day).packed(), LocalState.LastDay(made: made, hash: hash))
    }

    public func sent(_ day: LocalState.LastDay) throws { try file.update { $0.lastDay = day } }

    /// The last day never arrived, so it goes out again the next time.
    public func dayWasLost() throws { try file.update { $0.lastDay?.hash = "" } }

    // MARK: Receiving

    public struct Received: Equatable, Sendable {
        /// Something is new here, so everything has to be worked out again.
        public var hasChanges = false
        /// The receipts to send back.
        public var reply: Data?
        public var asksForDay = false
        /// It is the first message from this device, so what waits here can go to it now.
        public var isNewDevice = false
    }

    public func receive(_ data: Data, now: Date) throws -> Received {
        let message = try Message(data)
        guard message.from != store.deviceID else { return Received() }
        var received = Received(asksForDay: message.asksForDay, isNewDevice: message.from != peer)
        try connect(to: message.from, now: now)

        func merge(_ records: [Record]) throws {
            try store.write(now: now) { writer in
                let result = try writer.merge(records, from: message.from)
                received.hasChanges = received.hasChanges || result.added + result.updated > 0
            }
        }
        var merged = message.records
        if !merged.isEmpty {
            do {
                try merge(merged)
            } catch {
                // One that can't be merged must not hold up the others.
                merged = merged.filter { (try? merge([$0])) != nil }
            }
        }
        if !message.receipts.isEmpty {
            try store.write(now: now) { try $0.confirm(message.receipts, from: message.from) }
        }
        let isNews = try message.lift.map { try hear($0, now: now) } ?? false
        let lift =
            merged.lazy.reversed().compactMap(Self.lift).first ?? message.lift.flatMap { RecordID($0.lift) }
        // If this fails, nothing is confirmed, so all of it comes again.
        let own = lift == nil ? [] : try store.sortOut(file, now: now)
        received.hasChanges = received.hasChanges || isNews || !own.isEmpty
        // A choice without records has no receipt, so the answer says that it came in, each time.
        let isQuestion =
            message.lift.map { $0.isAnswer != true } == true && message.records.isEmpty
            && message.receipts.isEmpty
        if !merged.isEmpty || isNews || isQuestion {
            var note = try note(on: lift, now)
            note?.isAnswer = true
            received.reply = try Message(
                from: store.deviceID, records: own, receipts: merged.map(Receipt.init), lift: note
            ).data()
        }
        return received
    }

    /// Returns whether it changes what is on the screen.
    private func hear(_ note: LiftNote, now: Date) throws -> Bool {
        guard let lift = RecordID(note.lift) else { return false }
        let events = try events(of: lift)
        var isNews = false
        var sync = file.state.lifting ?? LiftSync()
        isNews = sync.hear(note, events: events, now: now)
        guard sync != file.state.lifting else { return false }
        try file.update { _ = $0.lifting[orNew: LiftSync()].hear(note, events: events, now: now) }
        return isNews
    }

    /// On the watch. Returns whether this day takes the place of the one that was here.
    public func receive(day data: Data, into days: SentDayFile, now: Date) throws -> Bool {
        let isNew = try days.keep(data)
        if isNew, let phone = (try? days.day())?.flatMap({ RecordID($0.phone) }) {
            try connect(to: phone, now: now)
        }
        return isNew
    }

    /// From now on sends to this device, starting with everything there is. There is one phone and one
    /// watch at a time. If the app stops halfway, it all happens again, which does no harm.
    ///
    /// It happens again too when this version of the app sends other kinds than the one that connected.
    /// `Store` makes no list for a kind that wasn't connected, so only this way does what was saved before
    /// the update go out.
    private func connect(to other: RecordID, now: Date) throws {
        let kinds = sends.map(\.rawValue).sorted()
        guard peer != other || file.state.peerKinds != kinds else { return }
        try store.write(now: now) { writer in
            if let peer, peer != other { try writer.disconnect(from: peer) }
            try writer.connect(to: other, sending: sends)
        }
        try file.update {
            // What the one before had said is no answer about this one.
            if $0.peer != other.text {
                $0.lifting?.said = nil
                $0.lifting?.isMissingSince = nil
            }
            ($0.peer, $0.peerKinds) = (other.text, kinds)
        }
    }
}

/// The last day that the phone sent, in a file beside the watch's database.
public struct SentDayFile: Sendable {
    private let url: URL

    public init(beside database: URL) {
        url = database.deletingPathExtension().appendingPathExtension("day")
    }

    /// `nil` before the first one. Throws if a newer version of the app made it.
    public func day() throws -> SentDay? {
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        return try SentDay(Data(contentsOf: url))
    }

    /// Returns whether it was kept. One older than what is here isn't. One that can't be read is, because
    /// then the day here is out of date, and the watch must not pick from it as if nothing had changed.
    func keep(_ data: Data) throws -> Bool {
        if let new = try? SentDay(data), let old = try? day(), old.phone == new.phone, new.made <= old.made {
            return false
        }
        try data.write(to: url, options: .atomic)
        return true
    }
}

extension Data {
    fileprivate func packed() throws -> Data { try (self as NSData).compressed(using: .lzfse) as Data }
    fileprivate func unpacked() throws -> Data { try (self as NSData).decompressed(using: .lzfse) as Data }
}
