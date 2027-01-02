import AppLogic
import Core
import Design
import Store
import SwiftUI
import UniformTypeIdentifiers

/// The user's week and data, and nothing that the app can work out by itself.
struct SettingsScreen: View {
    @State private var isEditing = false
    @State private var copy: CopyFile?
    @Environment(AppModel.self) private var model
    #if DEBUG
        @Environment(\.scenePhase) private var phase
    #endif

    var body: some View {
        List {
            if let week = model.week {
                Section("Your week") {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(week.isOpen ? "Nothing in it yet" : week.mix.words).font(.headline)
                        Text("\(counted(week.freeDays, "free day")), \(week.mostDays) training days at most")
                            .font(.subheadline).foregroundStyle(.quietText)
                        if week.level != .normal {
                            Text("How much: \(week.level.name)")
                                .font(.subheadline).foregroundStyle(.quietText)
                        }
                    }
                    if let guess = model.guess { Text(guess.words).foregroundStyle(.quietText) }
                    Button("Change your week") { isEditing = true }
                }
            }
            if model.lifts || !model.lifting.workouts.isEmpty {
                Section {
                    Picker(
                        "When rest is over",
                        selection: Binding(get: { model.restReminder }, set: { model.setRestReminder($0) })
                    ) {
                        Text("Nothing").tag(RestReminder.off)
                        Text("Tap").tag(RestReminder.tap)
                        Text("Tap and sound").tag(RestReminder.sound)
                    }
                } header: {
                    Text("Lifting")
                } footer: {
                    Text(
                        """
                        What your watch does once at the end of each rest. It counts your rest either way. You can \
                        change this on your watch too: tap the rest during a lift.
                        """)
                }
                if model.hasWatch || model.local.motion != nil { WristMotionRows() }
            }
            Section {
                NavigationLink("Which cards") { CardsScreen() }
                Toggle(
                    "Show jumps",
                    isOn: Binding(
                        get: { model.cardChoice.showsJumps },
                        set: { shows in model.chooseCards { $0.showJumps(shows) } }))
            } header: {
                Text("Progress")
            } footer: {
                Text("A jump shows once you add one. None of this changes your plan.")
            }
            Section {
                NavigationLink {
                    SourcesScreen()
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Where your data comes from")
                        Text(sources).font(.subheadline).foregroundStyle(.quietText)
                        ReadingOlder()
                    }
                }
                NavigationLink("What the app found") {
                    Form { FoundRows() }
                        .navigationTitle("What the app found")
                        .navigationBarTitleDisplayMode(.inline)
                }
                Button("Save a copy") { copy = model.makeCopy() }
                ShareLink(items: model.spreadsheets, preview: { SharePreview($0.name) }) {
                    Text("Share files for a spreadsheet")
                }
                if !model.known.hasPlan || hasNothingOlder {
                    Toggle(
                        "No older workouts to bring in",
                        isOn: Binding(get: { hasNothingOlder }, set: { model.sayNothingOlder($0) }))
                }
            } header: {
                Text("Your data")
            } footer: {
                Text(
                    """
                    Sets and weights, sore spots, check-ins and answers aren't in Apple Health. A copy has all of \
                    them.

                    The files for a spreadsheet are your workouts, lift sets, nights and bests, with your \
                    notes. They also say how you felt, your heart rate and HRV, and which app a workout came \
                    from. Sore spots are only in a copy.
                    """)
            }
            NightlyRows()
            ServerRows()
            #if DEBUG
                ClaudeAccessRow(model: model.suggestions)
                if model.suggestions.claude?.stillOn == nil, model.suggestions.claude?.alsoOn == nil {
                    ClaudeRow()
                }
                TestRows()
            #endif
            Section {
                NavigationLink("How today's workout is picked") { HowItPicks() }
                if model.known.hasPlan { NavigationLink("The last 30 mornings") { MorningsScreen() } }
                if let days = model.daysLeft {
                    LabeledContent("Days left on this test version", value: "\(days)")
                }
            } header: {
                Text("About")
            } footer: {
                Text("This is a training aid, not medical advice.")
            }
        }
        .navigationTitle("Settings")
        #if DEBUG
            .task(id: ClaudeLookup(phase, model.server?.link)) {
                if phase == .active, TestData.isInvented {
                    await ClaudeLookup(phase, model.server?.link).refresh(model.suggestions)
                }
            }
        #endif
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $isEditing) { if let week = model.week { WeekEditor(week: week) } }
        .copyExporter($copy)
    }

    private var hasNothingOlder: Bool { model.known.pastFacts.nothingOlder.contains(.workouts) }

    /// "Apple Health, StrongLifts"
    private var sources: String {
        [
            "Apple Health", model.liftImports.isEmpty ? nil : "StrongLifts",
            model.local.hasCopy == true ? "a copy" : nil,
        ].compactMap(\.self).joined(separator: ", ") + ", and what you can add"
    }
}

/// Every card that Progress has, but for the jumps, which have a switch of their own.
private struct CardsScreen: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let cards = (model.records?.cards ?? []).filter { !$0.isJump }
        List {
            Section {
                ForEach(cards) { card in
                    Toggle(
                        card.title,
                        isOn: Binding(
                            get: { model.cardChoice.shows(card.key) },
                            set: { shows in
                                model.chooseCards { shows ? $0.show(card.key) : $0.hide(card.key) }
                            }))
                }
                if cards.isEmpty, model.records != nil { Text("There are no cards yet.") }
            } footer: {
                Text("A hidden card keeps its results, and new ones still count.")
            }
        }
        .navigationTitle("Which cards")
        .navigationBarTitleDisplayMode(.inline)
        .readsRecords()
    }
}

/// Everything about the week, on one page. What the user changes is their own, and the rest goes on following what they
/// do.
struct WeekEditor: View {
    @State private var week: WeekSettings
    /// What the page showed first.
    private let before: WeekSettings
    /// The days left, as this week would lay them out.
    @State private var picture: WeekPiece?
    @State private var closing: PastSteps.Wait?
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    init(week: WeekSettings) {
        _week = State(initialValue: week)
        before = week
    }

    var body: some View {
        NavigationStack {
            Form {
                if let closing {
                    Section { Text(closing.closing) }
                } else if model.known.hasPlan, let picture {
                    Section("This week") { WeekView(picture).padding(.vertical, 8) }
                }
                if model.guess.hasOwnParts, model.known.showsUsualWeek {
                    Section {
                        Button("Follow what I do") {
                            // If it didn't work, the screen below says so.
                            model.followPast(week, changedFrom: before)
                            dismiss()
                        }
                        .disabled(!week.isPossible)
                    } footer: {
                        Text(
                            """
                            How many of each, your days and their times, your long run day and how long things take \
                            come from your last weeks again. A day that you closed can open if you train on it.
                            """)
                    }
                }
                LevelRows(week: $week)
                MixRows(week: $week)
                MarkRows(week: $week)
                if week.mix.runs > 0 || week.ridesForRuns || before.ridesForRuns {
                    Section { Toggle("Ride instead of running for now", isOn: $week.ridesForRuns) }
                }
                DayRows(week: $week)
                if let guess = model.guess { MoreRows(week: $week, guess: guess) }
                MissedDayRows(week: $week)
                ClosedDayRows(week: $week)
                Section { Toggle("Two workouts in a day are fine", isOn: $week.allowsTwoWorkouts) }
                DetailRows(week: $week)
            }
            .navigationTitle("Your week")
            .sheetButtons(isReady: week.isPossible) { model.save(save) }
            .onChange(of: week, initial: true) {
                picture = model.picture(of: week, changedFrom: before)
                closing = week.isPossible ? model.closesPick(save) : nil
            }
        }
    }

    private func save(_ writer: Writer) throws { try writer.save(week, changedFrom: before) }
}

/// What the user does beyond what the app plans by itself. It is theirs to turn on.
private struct MoreRows: View {
    @Binding var week: WeekSettings
    let guess: WeekGuess

    private var days: Int? {
        guess.usualDays.flatMap { min(WeekSettings.mostDaysAWeek, $0) > week.daysAWeek ? $0 : nil }
    }
    private var doublesUp: Bool { guess.doublesUp && !week.allowsTwoWorkouts }

    var body: some View {
        if days != nil || doublesUp {
            Section {
                Button("Plan that much") {
                    if let days { week.daysAWeek = min(WeekSettings.mostDaysAWeek, days) }
                    if doublesUp { week.allowsTwoWorkouts = true }
                }
            } footer: {
                Text("Your last weeks show more: \(more). The app doesn't plan that by itself.")
            }
        }
    }

    /// "training on 6 days a week, and sometimes two workouts on one day"
    private var more: String {
        [
            days.map { $0 > 6 ? "training every day" : "training on \($0) days a week" },
            doublesUp ? "sometimes two workouts on one day" : nil,
        ].compactMap(\.self).joined(separator: ", and ")
    }
}

/// How much activity a day and a week hold.
private struct LevelRows: View {
    @Binding var week: WeekSettings
    @Environment(AppModel.self) private var model

    var body: some View {
        Section {
            Picker("How much", selection: $week.level) {
                ForEach(TrainingLevel.allCases, id: \.self) { level in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(level.name)
                        Text(level.line).font(.subheadline).foregroundStyle(.quietText)
                    }
                    .tag(level)
                }
            }
            .pickerStyle(.inline)
            .labelsHidden()
        } header: {
            Text("How much")
        } footer: {
            Text([about, noScore].compactMap(\.self).joined(separator: " "))
        }
    }

    private let about = """
        This is about all your activity together, not how heavy you lift. Sore spots and distance limits stay the \
        same.
        """

    private var noScore: String? {
        guard week.level == .aggressive else { return nil }
        switch model.pick.facts.recovery?.status {
        case .none, .calibrating:
            return "There is no recovery score yet, so your days stay as on Normal until there is."
        case .scored(let score) where score.isProvisional:
            return "Your recovery score needs 28 nights to go by, so your days stay as on Normal until then."
        default: return nil
        }
    }
}

extension TrainingLevel {
    fileprivate var line: String {
        switch self {
        case .relaxed: "Fewer days, and an easy day when recovery is low."
        case .normal: "Your week as you set it below."
        case .aggressive:
            "Fewer fixed days off. Your recovery score picks them, and easy extras are offered."
        }
    }
}

/// What the user likes, and what they only do because it is needed.
private struct MarkRows: View {
    @Binding var week: WeekSettings

    var body: some View {
        Section {
            ForEach(kinds, id: \.part) { part, name in
                Picker(name, selection: $week.marks[part]) {
                    Text("No mark").tag(WeekSettings.Mark?.none)
                    Text("I like this").tag(WeekSettings.Mark?.some(.liked))
                    Text("Only what's needed").tag(WeekSettings.Mark?.some(.onlyNeeded))
                }
            }
        } header: {
            Text("What you like")
        } footer: {
            Text(
                week.marks[.lifts] == .onlyNeeded
                    ? """
                    Lifts: at most two a week, with 6 sets each and the same weights. That should hold your strength \
                    for some months. The app says so if a main lift gets weaker.
                    """
                    : "Extras are what you like first, and never what's only needed.")
        }
    }

    /// What is in the week, and what has a mark all the same.
    private var kinds: [(part: PlanConfig.Part, name: String)] {
        let all: [(part: PlanConfig.Part, name: String, count: Int)] = [
            (.runs, "Runs", week.mix.runs), (.rides, "Rides", week.mix.ride),
            (.lifts, "Lifts", week.mix.lift), (.walks, "Walks", week.mix.walk),
        ]
        return all.filter { $0.count > 0 || week.marks[$0.part] != nil }.map { ($0.part, $0.name) }
    }
}

/// What a missed day does to the week.
private struct MissedDayRows: View {
    @Binding var week: WeekSettings

    var body: some View {
        Section {
            Picker("After a missed day", selection: $week.daysCanMove) {
                Text("Days can move").tag(true)
                Text("Keep my days").tag(false)
            }
        } footer: {
            Text(
                week.daysCanMove
                    ? """
                    A missed day counts as rest. What was planned can move to a later day, also to your next \
                    usual rest day. The week never gets longer or harder.
                    """
                    : """
                    A missed day counts as rest, and every workout keeps its day. On your next usual rest day \
                    you can have the missed one as an extra.
                    """)
        }
    }
}

// MARK: Copies

/// A copy every night, in a folder that the user picks. Nothing is saved before that.
private struct NightlyRows: View {
    @State private var isPicking = false
    @Environment(AppModel.self) private var model

    private var nightly: NightlyCopies? { model.local.nightly }

    var body: some View {
        Section {
            if let nightly {
                LabeledContent("Folder", value: nightly.folder)
                LabeledContent("Last one", value: last)
                if let problem = nightly.problem { Text(problem.words) }
            }
            LabeledContent("Last copy outside this iPhone", value: outside)
            // Both also work while a copy waits for a server that doesn't answer.
            Button(nightly == nil ? "Choose a folder" : "Choose another folder") { isPicking = true }
                .fileImporter(isPresented: $isPicking, allowedContentTypes: [.folder]) { result in
                    if case .success(let folder) = result { Task { await model.saveNightly(in: folder) } }
                }
            if nightly != nil {
                Button("Stop saving every night") { model.stopNightly() }
            }
        } header: {
            Text("A copy every night")
        } footer: {
            Text(
                """
                The app saves a copy of everything there every night. It removes its own after 14 days, but \
                never the last 7. A copy holds health information, also about sore spots, for anyone who can \
                open the folder. One that is only on this iPhone is lost with it, so the app still reminds you \
                to save one somewhere else.
                """)
        }
    }

    /// Whether there is a second copy, and from when.
    private var outside: String {
        if model.local.hasUndatedCopy { return "Date not known" }
        guard let last = model.local.lastCopy, last <= .now else { return "None yet" }
        return last.formatted(date: .abbreviated, time: .omitted)
    }

    private var last: String {
        if model.isSavingNightly { return "Saving…" }
        return nightly?.last?.formatted(date: .abbreviated, time: .shortened) ?? "Not yet"
    }
}

extension NightlyCopies.Problem {
    fileprivate var words: String {
        switch self {
        case .folderGone: "The folder is gone, or can't be reached now. Choose it again, or another one."
        case .folderRefused:
            """
            This app can't use the folder any more. It keeps health information out of iCloud, and it can't \
            rule that out there. Choose one under On My iPhone or on a server.
            """
        case .notSaved: "The last try didn't work. Earlier copies are still there."
        }
    }
}

struct CopyFile: FileDocument {
    static let readableContentTypes = [UTType.json]
    let data: Data

    init(data: Data) { self.data = data }
    init(configuration: ReadConfiguration) { data = configuration.file.regularFileContents ?? Data() }
    func fileWrapper(configuration: WriteConfiguration) -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}

/// One file for a spreadsheet, made as soon as an app takes it.
struct SpreadsheetFile: Transferable {
    let sheet: Spreadsheet
    let store: Store
    let today: LocalDate

    var name: String { sheet.fileName(on: today) }

    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(exportedContentType: .commaSeparatedText) { file in
            try file.store.read { try file.sheet.file($0, today: file.today) }
        }
        .suggestedFileName { $0.name }
    }
}

extension View {
    /// Asks where to save the copy as soon as there is one.
    func copyExporter(_ copy: Binding<CopyFile?>) -> some View { modifier(CopyExporter(copy: copy)) }
    func copyImporter(isPresented: Binding<Bool>) -> some View {
        modifier(CopyImporter(isPresented: isPresented))
    }
}

private struct CopyExporter: ViewModifier {
    @Binding var copy: CopyFile?
    @Environment(AppModel.self) private var model

    func body(content: Content) -> some View {
        content.fileExporter(
            isPresented: Binding(get: { copy != nil }, set: { if !$0 { copy = nil } }), document: copy,
            contentType: .json, defaultFilename: model.copyName
        ) { result in
            if case .success(let url) = result { model.copyWasSaved(at: url) }
        }
    }
}

private struct CopyImporter: ViewModifier {
    @Binding var isPresented: Bool
    @Environment(AppModel.self) private var model

    func body(content: Content) -> some View {
        content.fileImporter(isPresented: $isPresented, allowedContentTypes: [.json]) { result in
            if case .success(let url) = result { model.bringIn(url) }
        }
    }
}
