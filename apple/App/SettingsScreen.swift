import AppLogic
import Core
import Design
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
                Button("Bring in StrongLifts history") { isBringingInLifts = true }
                if !model.known.hasPlan || hasNothingOlder {
                    Toggle(
                        "No older workouts to bring in",
                        isOn: Binding(get: { hasNothingOlder }, set: { model.sayNothingOlder($0) }))
                }
            } header: {
                Text("Your data")
            } footer: {
                Text("Sore spots, check-ins and answers are only on this phone. \(lastCopy)")
            }
            LiftImportRows()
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
        guard let last = model.local.lastCopy else { return "You haven't saved a copy yet." }
        return "Last copy: \(last.formatted(date: .abbreviated, time: .omitted))."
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

/// What a missed day does to the week, and which of the days without time can be used then.
private struct MissedDayRows: View {
    @Binding var week: WeekSettings

    private var closed: [Weekday] { Weekday.allCases.filter { week.minutes[$0.rawValue - 1] == 0 } }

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
        if !closed.isEmpty {
            Section("Days that aren't free") {
                ForEach(closed, id: \.self) { day in
                    Picker(day.name, selection: isRestDay(day)) {
                        Text("I can't").tag(false)
                        Text("My usual rest day").tag(true)
                    }
                }
            }
        }
    }

    private func isRestDay(_ day: Weekday) -> Binding<Bool> {
        Binding {
            week.restDays.contains(day.rawValue)
        } set: {
            if $0 { week.restDays.insert(day.rawValue) } else { week.restDays.remove(day.rawValue) }
        }
    }
}

// MARK: Copies

struct CopyFile: FileDocument {
    static let readableContentTypes = [UTType.json]
    let data: Data

    init(data: Data) { self.data = data }
    init(configuration: ReadConfiguration) { data = configuration.file.regularFileContents ?? Data() }
    func fileWrapper(configuration: WriteConfiguration) -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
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
            if case .success = result { model.copyWasSaved() }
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
