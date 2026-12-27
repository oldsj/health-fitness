import AppLogic
import Core
import Design
import Store
import SwiftUI
import UniformTypeIdentifiers

/// The user's week and data, and nothing that the app can work out by itself.
struct SettingsScreen: View {
    @State private var isEditing = false
    @State private var isBringingIn = false
    @State private var isBringingInLifts = false
    @State private var copy: CopyFile?
    @Environment(AppModel.self) private var model

    var body: some View {
        List {
            if let week = model.week {
                Section("Your week") {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(week.isOpen ? "Nothing in it yet" : week.mix.words).font(.headline)
                        Text("\(counted(week.freeDays, "free day")), \(week.daysAWeek) training days at most")
                            .font(.subheadline).foregroundStyle(.quietText)
                    }
                    if let guess = model.guess { Text(guess.words).foregroundStyle(.quietText) }
                    Button("Change your week") { isEditing = true }
                }
            }
            Section {
                NavigationLink("What the app found") {
                    Form { FoundRows() }
                        .navigationTitle("What the app found")
                        .navigationBarTitleDisplayMode(.inline)
                }
                LabeledContent("Apple Health read", value: read)
                Button("Save a copy") { copy = model.makeCopy() }
                Button("Bring in a copy") { isBringingIn = true }
                ShareLink(items: model.spreadsheets, preview: { SharePreview($0.name) }) {
                    Text("Share files for a spreadsheet")
                }
                Button("Bring in StrongLifts history") { isBringingInLifts = true }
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
                    Sore spots, check-ins and answers are only on this phone. \(lastCopy)

                    The files for a spreadsheet are your workouts, lift sets, nights and bests, with your \
                    notes. They also say how you felt, your heart rate and HRV, and which app a workout came \
                    from. Sore spots are only in a copy.
                    """)
            }
            LiftImportRows()
            NightlyRows()
            #if DEBUG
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
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $isEditing) { if let week = model.week { WeekEditor(week: week) } }
        .copyImporter(isPresented: $isBringingIn)
        // A view can ask for one kind of file only.
        .background { Color.clear.liftFileImporter(isPresented: $isBringingInLifts) }
        .copyExporter($copy)
    }

    private var hasNothingOlder: Bool { model.known.pastFacts.nothingOlder.contains(.workouts) }

    private var read: String {
        guard model.reading == nil else { return "Reading…" }
        return model.local.health.lastRead?.formatted(date: .abbreviated, time: .shortened) ?? "Not yet"
    }

    private var lastCopy: String {
        guard let last = model.local.lastCopy, last <= .now else {
            return "No copy is saved outside this iPhone yet."
        }
        return "Last copy outside this iPhone: \(last.formatted(date: .abbreviated, time: .omitted))."
    }
}

/// Everything about the week, on one page. Saving it makes all of it the user's own.
private struct WeekEditor: View {
    @State var week: WeekSettings
    /// The days left, as this week would lay them out.
    @State private var picture: WeekPiece?
    @State private var closing: PastSteps.Wait?
    @Environment(AppModel.self) private var model

    var body: some View {
        NavigationStack {
            Form {
                if let closing {
                    Section { Text(closing.closing) }
                } else if model.known.hasPlan, let picture {
                    Section("This week") { WeekView(picture).padding(.vertical, 8) }
                }
                MixRows(week: $week)
                if week.mix.runs > 0 {
                    Section { Toggle("Ride instead of running for now", isOn: $week.ridesForRuns) }
                }
                DayRows(week: $week)
                MissedDayRows(week: $week)
                ClosedDayRows(week: $week)
                Section { Toggle("Two workouts in a day are fine", isOn: $week.allowsTwoWorkouts) }
                DetailRows(week: $week)
            }
            .navigationTitle("Your week")
            .sheetButtons(isReady: week.isPossible) { model.save(week.save) }
            .onChange(of: week, initial: true) {
                picture = model.picture(of: week)
                closing = week.isPossible ? model.closesPick(week.save) : nil
            }
        }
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
