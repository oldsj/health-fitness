import AppLogic
import Core
import Design
import Store
import SwiftUI
import UniformTypeIdentifiers

// Lifts from a StrongLifts file: choose the file, look over what it would add, add it, and take it back.

extension View {
    /// Asks for the file, and then shows what is in it.
    func liftFileImporter(isPresented: Binding<Bool>) -> some View {
        modifier(LiftFileImporter(isPresented: isPresented))
    }
}

private struct LiftFileImporter: ViewModifier {
    @Binding var isPresented: Bool
    @State private var draft: LiftImportDraft?
    @Environment(AppModel.self) private var model

    func body(content: Content) -> some View {
        content
            .fileImporter(
                isPresented: $isPresented,
                allowedContentTypes: [.commaSeparatedText, .tabSeparatedText, .plainText]
            ) { result in
                if case .success(let url) = result { Task { draft = await model.readLifts(url) } }
            }
            .sheet(item: $draft) { LiftImportScreen(draft: $0) }
    }
}

/// What the file would add. Nothing is saved before the button.
private struct LiftImportScreen: View {
    @State var draft: LiftImportDraft
    @State private var starts: [LiftImportDraft.Start] = []
    @State private var isAdding = false
    /// How many lifts are in, while they are being added.
    @State private var added = 0
    /// The sheet shows its own, because the screen below it can't.
    @State private var problem: AppModel.Problem?
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            let lifts = draft.lifts.count
            Page(
                title: "From StrongLifts",
                note: "Look it over first. Nothing is saved until you add it, and you can undo it later.",
                button: isAdding
                    ? "Added \(added) of \(lifts)"
                    : lifts == 0 ? "Nothing to add" : "Add \(counted(lifts, "lift"))",
                isReady: draft.isReady && lifts > 0 && !isAdding, action: add
            ) {
                found
                if !draft.twins.isEmpty { twins }
                if !draft.names.isEmpty { names }
                if !draft.offers.isEmpty { offers }
                if !starts.isEmpty { weights }
                notRead
            }
            .closesKeyboard()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }.disabled(isAdding)
                }
            }
        }
        .interactiveDismissDisabled()
        .problemAlert($problem)
        .task(id: Answers(draft)) { starts = draft.isReady ? await model.starts(after: draft) : [] }
    }

    private func add() {
        (isAdding, added) = (true, 0)
        Task {
            let isDone = await model.add(draft) { count in Task { @MainActor in added = max(added, count) } }
            if isDone { dismiss() } else { (problem, model.problem) = (model.problem, nil) }
            isAdding = false
        }
    }

    // MARK: What is in it

    private var found: some View {
        Section {
            if let first = draft.file.lifts.first?.day, let last = draft.file.lifts.last?.day {
                LabeledContent(
                    counted(draft.file.lifts.count, "lift"),
                    value: "\(first.longText()) to \(last.longText())")
            }
            count("New", .new)
            count("Here already", .here)
            count("Changed in StrongLifts, replaced here", .changed)
            count("You changed them here, so they stay", .edited)
            count("You logged them in this app too, left out", .logged)
            if draft.missing > 0 {
                LabeledContent("Here, but not in this file, so they stay", value: "\(draft.missing)")
            }
        } footer: {
            Text(
                "Short sets aren't marked as missed, because the file doesn't say what was planned. If Apple Health has a lift too, it counts once."
            )
        }
    }

    @ViewBuilder private func count(_ name: String, _ fate: LiftImportDraft.Fate) -> some View {
        let count = draft.count(fate)
        if count > 0 { LabeledContent(name, value: "\(count)") }
    }

    /// More than this are asked about at once.
    private static let mostApart = 3

    @ViewBuilder private var twins: some View {
        let apart = draft.apart.count > Self.mostApart ? draft.apart : []
        if !apart.isEmpty {
            Section {
                Picker(
                    "At another time in Apple Health",
                    selection: Binding {
                        draft.apartAreSame
                    } set: {
                        if let areSame = $0 { draft.answerApart(areSame: areSame) }
                    }
                ) {
                    if draft.apartAreSame == nil { Text("Choose").tag(Bool?.none) }
                    Text("The same lifts").tag(Bool?.some(true))
                    Text("Other lifts").tag(Bool?.some(false))
                }
                .pickerStyle(.inline)
                .labelsHidden()
            } header: {
                Text("\(counted(apart.count, "lift")) at another time in Apple Health")
            } footer: {
                Text(
                    "Apple Health has a lift on the same day, but not at the time in the file: \(apart.prefix(4).map { $0.day.longText() }.joined(separator: "; "))\(apart.count > 4 ? " and more" : ""). After a trip to another time zone they are the same. Then each counts once."
                )
            }
        }
        ForEach(draft.twins.filter { twin in !apart.contains { $0.id == twin.id } }) { twin in
            Section {
                Picker(
                    "\(twin.name), \(twin.day.longText())",
                    selection: Binding {
                        twin.answer
                    } set: {
                        if let answer = $0 { draft.answer(answer, for: twin.id) }
                    }
                ) {
                    if twin.answer == nil { Text("Choose").tag(LiftImportDraft.Twin.Answer?.none) }
                    ForEach(twin.others) { other in
                        Text(words(other)).tag(LiftImportDraft.Twin.Answer?.some(.same(other.id)))
                    }
                    Text("None of them").tag(LiftImportDraft.Twin.Answer?.some(.another))
                }
                .pickerStyle(.inline)
                .labelsHidden()
            } header: {
                Text("\(twin.name), \(twin.day.longText())")
            } footer: {
                Text(
                    "\(twin.start.map { "The file says \(clock($0)). " } ?? "")If it is one of these, it counts once."
                )
            }
        }
    }

    private func clock(_ minutes: Int) -> String {
        let calendar = Calendar.current
        let time = calendar.date(bySettingHour: minutes / 60, minute: minutes % 60, second: 0, of: .now)
        return time?.formatted(date: .omitted, time: .shortened) ?? ""
    }

    /// "Lift A in this app, 6:05 PM, 45 min"
    private func words(_ other: LiftImportDraft.Twin.Other) -> String {
        let place = other.name.map { "\($0) in this app" } ?? "In Apple Health"
        let minutes = Int((other.end.timeIntervalSince(other.start) / 60).rounded())
        return "\(place), \(other.start.formatted(date: .omitted, time: .shortened)), \(minutes) min"
    }

    private var names: some View {
        Section {
            ForEach(draft.names.sorted { $0.choice == nil && $1.choice != nil }) { name in
                NavigationLink {
                    ExerciseChoice(draft: $draft, name: name)
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(name.text).font(.headline)
                        Text(words(name)).font(.subheadline)
                            .foregroundStyle(name.choice == nil ? .mainText : .quietText)
                    }
                }
            }
        } header: {
            Text("Exercises")
        } footer: {
            let open = draft.names.count { $0.choice == nil }
            if open > 0 { Text("Choose what \(open == 1 ? "one is" : "\(open) are"), or leave it out.") }
        }
    }

    private func words(_ name: LiftImportDraft.Name) -> String {
        let count = "in \(counted(name.lifts, "lift"))"
        return switch name.choice {
        case nil: "Which exercise is this? \(count.capitalizedFirst)"
        case .leftOut: "Left out, \(count)"
        case .exercise(let id): "\(draft.exercises[id]?.name ?? "Exercise"), \(count)"
        }
    }

    // MARK: What to go on with

    @ViewBuilder private var offers: some View {
        Section {
            Toggle("Go on with these workouts", isOn: $draft.takesOffers)
            if draft.takesOffers {
                ForEach(draft.offers) { offer in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(offer.name).font(.headline)
                        ForEach(offer.slots) { slot in
                            Text("\(name(slot.exerciseID)), \(draft.slot(slot).words)")
                                .font(.subheadline).foregroundStyle(.quietText)
                        }
                    }
                    .accessibilityElement(children: .combine)
                }
            }
        } header: {
            Text("Your workouts")
        } footer: {
            Text("Made from the last time you did each. You can change them on the Lift tab.")
        }
        if draft.takesOffers {
            ForEach($draft.offers) { $offer in
                ForEach($offer.slots) { $slot in
                    if slot.asksAboutTop {
                        Ask(
                            "\(offer.name): \(name(slot.exerciseID)) starts heavy, then gets lighter. Is that the plan?"
                        ) {
                            Choice("Is that the plan?", value: $slot.hasTop)
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder private var weights: some View {
        ForEach(starts) { start in
            let equipment = draft.exercises[start.exerciseID]?.rules.equipment ?? .barbell
            Section {
                WeightRows(
                    equipment: equipment, unit: start.unit,
                    weight: Binding {
                        draft.weights[start.id] ?? start.weight
                    } set: {
                        draft.weights[start.id] = $0
                    })
            } header: {
                Text("\(name(start.exerciseID)), next weight")
            } footer: {
                let last = start.last.map { words($0, equipment, start.isSeconds) + "." }
                let days = draft.weights[start.id] == nil ? start.daysAway : nil
                let why = days.map { "Lighter, because it has been \($0) days." }
                Text([last, why].compactMap(\.self).joined(separator: " "))
            }
        }
    }

    /// "Last on Mar 6, 2026: 5 × 70 kg, 5 × 62.5 kg", or only "45 s, 60 s" with nothing but the body
    private func words(_ last: LiftTrack.LastTime, _ equipment: LiftEquipment, _ isSeconds: Bool) -> String {
        let sets = last.sets.compactMap { set in
            set.reps.map { reps in
                let isBody = equipment == .added && set.lifted?.milli == 0
                let weight = isBody ? nil : set.lifted.map { " × \($0.text(equipment))" }
                return "\(reps)\(isSeconds ? " s" : "")\(weight ?? "")"
            }
        }
        return "Last on \(last.date.longText()): \(sets.joined(separator: ", "))"
    }

    private func name(_ id: RecordID) -> String { draft.exercises[id]?.name ?? "Exercise" }

    // MARK: What isn't brought in

    @ViewBuilder private var notRead: some View {
        let unread = draft.unread
        if !unread.isEmpty || !draft.file.unknownColumns.isEmpty {
            Section {
                ForEach(StrongLiftsFile.Unread.allCases, id: \.self) { what in
                    if let count = unread[what] { LabeledContent(what.words, value: "\(count)") }
                }
                if !draft.file.unknownColumns.isEmpty {
                    LabeledContent(
                        "Columns that the app doesn't know",
                        value: draft.file.unknownColumns.joined(separator: ", "))
                }
            } header: {
                Text("Not brought in")
            } footer: {
                let lines = draft.file.unreadLines
                if !lines.isEmpty {
                    Text(
                        "Look at \(lines.count == 1 ? "line" : "lines") \(lines.prefix(12).map(String.init).joined(separator: ", "))\(lines.count > 12 ? " and more" : "") of the file."
                    )
                }
            }
        }
    }
}

/// What the starting weights depend on.
private struct Answers: Equatable {
    let choices: [LiftImportDraft.Name.Choice?]
    let tops: [Bool?]
    let twins: [LiftImportDraft.Twin.Answer?]
    let takesOffers: Bool

    init(_ draft: LiftImportDraft) {
        choices = draft.names.map(\.choice)
        tops = draft.offers.flatMap { $0.slots.map(\.hasTop) }
        twins = draft.twins.map(\.answer)
        takesOffers = draft.takesOffers
    }
}

/// Which exercise a name in the file is.
private struct ExerciseChoice: View {
    @Binding var draft: LiftImportDraft
    let name: LiftImportDraft.Name
    @State private var search = ""
    @State private var isMaking = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let found = draft.allExercises.filter { $0.matches(search) }
        List {
            Section {
                Button("Leave it out") { choose(.leftOut) }
                Button("Make your own") { isMaking = true }
            }
            Section {
                ForEach(found, id: \.id) { exercise in
                    let isChosen = name.choice == .exercise(exercise.id)
                    Button {
                        choose(.exercise(exercise.id))
                    } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(exercise.saved.name).font(.headline)
                                Text(exercise.saved.rules.equipment.name)
                                    .font(.subheadline).foregroundStyle(.quietText)
                            }
                            Spacer(minLength: 0)
                            if isChosen { Image(systemName: "checkmark").bold().accessibilityHidden(true) }
                        }
                        .foregroundStyle(.mainText)
                    }
                    .accessibilityAddTraits(isChosen ? .isSelected : [])
                }
            }
        }
        .searchable(
            text: $search, placement: .navigationBarDrawer(displayMode: .always), prompt: "Find an exercise"
        )
        .navigationTitle(name.text)
        .navigationBarTitleDisplayMode(.inline)
        .navigationDestination(isPresented: $isMaking) {
            NewExercise(name: name.text) { exercise in
                draft.make(exercise, for: name.id)
                Task { dismiss() }
            }
        }
    }

    private func choose(_ choice: LiftImportDraft.Name.Choice) {
        draft.choose(choice, for: name.id)
        dismiss()
    }
}

/// What came from files, each with its way back. Nothing without any.
struct LiftImportRows: View {
    @State private var undoing: LiftImport?
    @Environment(AppModel.self) private var model

    var body: some View {
        let imports = model.liftImports
        if !imports.isEmpty {
            Section {
                ForEach(imports) { batch in
                    LabeledContent {
                        Button("Undo", role: .destructive) { undoing = batch }.disabled(model.isUndoing)
                    } label: {
                        Text(counted(batch.lifts, "lift"))
                        Text(
                            "\(batch.days.lowerBound.date.longText()) to \(batch.days.upperBound.date.longText()), added \(batch.at.date.formatted(date: .abbreviated, time: .omitted))"
                        )
                    }
                }
            } header: {
                Text("From StrongLifts")
            }
            .confirmationDialog(
                "Take these lifts out?",
                isPresented: Binding {
                    undoing != nil
                } set: {
                    if !$0 { undoing = nil }
                },
                titleVisibility: .visible, presenting: undoing
            ) { batch in
                Button("Take out \(counted(batch.lifts, "lift"))", role: .destructive) {
                    Task { await model.undo(batch) }
                }
            } message: { _ in
                Text(
                    "Everything from that file goes, also what you corrected in it. Your workouts, their weights and lifts you logged here stay."
                )
            }
        }
    }
}

// MARK: Words

extension StrongLiftsFile.Unread {
    fileprivate var words: String {
        switch self {
        case .row: "Rows that can't be read"
        case .date: "Rows with a date that can't be read"
        case .future: "Rows with a date to come"
        case .exercise: "Rows without an exercise"
        case .noSets: "Exercises without a set, maybe skipped"
        case .zeroReps: "Sets with no reps"
        case .set: "Sets that can't be read"
        case .time: "Lifts with a time that can't be right"
        case .weight: "Sets without a weight"
        }
    }
}

extension StrongLiftsFile.Refusal {
    var words: String {
        switch self {
        case .notText:
            "This isn't a text file. In StrongLifts, use Settings, Export Data, and choose the CSV file."
        case .empty: "There is nothing in this file."
        case .openQuote(let line):
            "Text in quotes begins on line \(line) and never ends. The file may be cut off. Export it again."
        case .missing(let columns):
            "The first line has to name the columns, in English. Missing: \(columns.formatted(.list(type: .and)))."
        case .unclearUnit:
            "The names of the columns have to say pounds or kilograms, and the same for all of them."
        }
    }
}

// MARK: Reading and saving, away from the screen

extension AppModel {
    /// The file is read where it is. No copy is kept.
    func readLifts(_ url: URL) async -> LiftImportDraft? {
        await away("Nothing was brought in") { store in
            let isOpen = url.startAccessingSecurityScopedResource()
            defer { if isOpen { url.stopAccessingSecurityScopedResource() } }
            let file = try StrongLiftsFile(Data(contentsOf: url), today: LocalDate(.now))
            return try store.read { try LiftImportDraft(file, $0, now: .now, in: .current) }
        }
    }

    func starts(after draft: LiftImportDraft) async -> [LiftImportDraft.Start] {
        await away("The weights can't be worked out") {
            try $0.starts(after: draft, now: .now, tz: TimeZone.current.identifier)
        } ?? []
    }

    /// - Parameter onProgress: Called away from the screen, now and then, with how many are in.
    func add(_ draft: LiftImportDraft, onProgress: @escaping @Sendable (Int) -> Void) async -> Bool {
        await change("Nothing was brought in") {
            try $0.save(draft, tz: TimeZone.current.identifier) { if $0 % 20 == 0 { onProgress($0) } }
        }
    }

    func undo(_ batch: LiftImport) async {
        isUndoing = true
        _ = await change("Nothing was taken out") { try $0.undo(batch) }
        isUndoing = false
    }
}
