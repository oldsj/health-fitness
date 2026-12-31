import AppLogic
import Core
import Design
import Store
import SwiftUI

// Where the past comes from: Apple Health first, and beside it StrongLifts and a copy. In any order, at any time.

/// The two that come from a file, each with a mark once it is in.
struct FileSourceRows: View {
    @State private var isBringingInLifts = false
    @State private var isBringingInCopy = false
    @Environment(AppModel.self) private var model

    var body: some View {
        // Each asks for its own kind of file, and a view can ask for only one.
        row(
            "StrongLifts", "The CSV file that StrongLifts exports", isIn: !model.liftImports.isEmpty
        ) { isBringingInLifts = true }
        .liftFileImporter(isPresented: $isBringingInLifts)
        row(
            "A copy saved by this app", "Everything in it, also from another iPhone",
            isIn: model.local.hasCopy == true
        ) { isBringingInCopy = true }
        .copyImporter(isPresented: $isBringingInCopy)
    }

    private func row(
        _ title: String, _ text: String, isIn: Bool, action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.headline).foregroundStyle(.mainText)
                    Text(isIn ? "It's in. You can add another file." : text)
                        .font(.subheadline)
                        .foregroundStyle(.quietText)
                }
                Spacer(minLength: 12)
                Image(systemName: isIn ? "checkmark" : "plus")
                    .foregroundStyle(isIn ? .mainText : .quietText)
                    .accessibilityHidden(true)
            }
        }
        .accessibilityAddTraits(isIn ? .isSelected : [])
    }
}

/// During the opening, on top of the weeks as they come in.
struct AddSources: View {
    /// The sheet shows its own, because the screen below it can't.
    @State private var problem: AppModel.Problem?
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Page(
                title: "Add another source",
                note: "For what isn't in Apple Health. Add them in any order, now or later in Settings.",
                button: "Done", action: { dismiss() }
            ) {
                Section {
                    FileSourceRows()
                } footer: {
                    Text(
                        "A workout that is in two of them counts once. Apple Health goes on coming in meanwhile."
                    )
                }
            }
            // There is no bar above it.
            .contentMargins(.top, 28, for: .scrollContent)
        }
        .problemAlert($problem)
        .onChange(of: model.problem?.id) {
            guard let new = model.problem else { return }
            (problem, model.problem) = (new, nil)
        }
    }
}

/// All of them in Settings, with how far each one goes.
struct SourcesScreen: View {
    @State private var isAskingMore = false
    @Environment(AppModel.self) private var model

    var body: some View {
        List {
            Section {
                LabeledContent("Last read", value: read)
                if let from = model.pastFrom { LabeledContent("Goes back to", value: from.longText()) }
                ReadingOlder()
                NavigationLink("What it reads") { HealthKindsScreen() }
                if model.canAskForMore { Button("Let the app read more") { isAskingMore = true } }
                Button("Read Apple Health again") { Task { await model.readAllAgain() } }
                    .disabled(model.reading != nil)
            } header: {
                Text("Apple Health")
            } footer: {
                Text(
                    """
                    To change what the app may read, open the Health app, tap your picture, then \
                    Apps.\(model.whereHealthGoes)\(again)
                    """)
            }
            Section {
                FileSourceRows()
            } header: {
                Text("Files")
            } footer: {
                Text("A workout that is in two places counts once, whichever comes in first.")
            }
            LiftImportRows()
        }
        .navigationTitle("Where your data comes from")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $isAskingMore) { MoreHealth() }
    }

    /// Only with a second phone, or after a new install.
    private var again: String {
        guard model.server?.link?.isOn == true else { return "" }
        return """
             "Read Apple Health again" also brings back a reading that was deleted on another iPhone, if Apple \
            Health on this one still has it.
            """
    }

    private var read: String {
        guard model.reading == nil else { return "Reading…" }
        return model.local.health.lastRead?.formatted(date: .abbreviated, time: .shortened) ?? "Not yet"
    }
}

/// "Reading older history: back to March 2021". Gone once everything is in.
struct ReadingOlder: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        if let day = model.readingBackTo {
            Text("Reading older history: back to \(day.monthText())")
                .font(.subheadline)
                .foregroundStyle(.quietText)
        }
    }
}

/// Every kind that the app asks Health for: what is here of it and since when. The numbers get a screen later.
struct HealthKindsScreen: View {
    @State private var here: [String: HealthDaysHere]?
    @Environment(AppModel.self) private var model

    var body: some View {
        List {
            if let here {
                ForEach(HealthKind.Group.allCases, id: \.self) { group in
                    let kinds = HealthKind.all.filter { $0.group == group && $0.here(here) != nil }
                    if !kinds.isEmpty {
                        Section(group.rawValue) {
                            ForEach(kinds, id: \.name) { kind in
                                if let found = kind.here(here) {
                                    LabeledContent {
                                        Text(counted(found.days, "day"))
                                    } label: {
                                        Text(kind.title)
                                        Text("Since \(found.from.date.longText())")
                                    }
                                }
                            }
                        }
                    }
                }
                let others = HealthKind.all.filter { $0.here(here) == nil }
                if !others.isEmpty {
                    Section {
                        Text(others.map(\.title).joined(separator: ", ")).foregroundStyle(.quietText)
                    } header: {
                        Text("Nothing found so far")
                    } footer: {
                        Text(
                            """
                            Either there is nothing in Health, or the app may not read it. Health doesn't tell an \
                            app which of the two.
                            """)
                    }
                }
                Section {
                } footer: {
                    Text(
                        """
                        One value a day of each. Today's workout is picked from your workouts, \
                        sleep, heart rate and its variability, and effort. The rest changes nothing yet. \
                        Not asked for: doctor's records, medications, cycle and sexual health, and mood.
                        """)
                }
            }
        }
        .navigationTitle("What it reads")
        .navigationBarTitleDisplayMode(.inline)
        // Again while more comes in.
        .task(id: model.readingBackTo) { here = await model.healthDays() }
    }
}

extension HealthKind {
    fileprivate func here(_ all: [String: HealthDaysHere]) -> HealthDaysHere? {
        names.lazy.compactMap { all[$0] }.first
    }
}

/// In front of Apple's question, for someone who answered a shorter one in an earlier version. It comes up by itself
/// once, and stays in Settings.
struct MoreHealth: View {
    @State private var goesOn = false
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Page(
                title: "Read more from Apple Health?",
                note: """
                    So far the app reads your workouts and sleep. It can also keep your activity, heart, body, food, \
                    symptoms and more, for your own charts later.
                    """,
                button: "Continue",
                action: {
                    goesOn = true
                    dismiss()
                }
            ) {
                Section {
                    line("puzzlepiece", "Today's workout is picked from the same things as before.")
                    line(
                        "eye.slash",
                        "It doesn't ask for doctor's records, medications, cycle and sexual health, or mood.")
                } footer: {
                    Text(
                        """
                        On Apple's page, turn on what you like and scroll to the end. Then choose all data, not only \
                        the last 30 days.
                        """
                    )
                }
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Not now") { dismiss() } }
            }
        }
        // Apple's page can't come up while this one is still going.
        .onDisappear {
            model.wasAskedForMore()
            if goesOn { Task { await model.readHealth(asking: true) } }
        }
    }

    private func line(_ symbol: String, _ text: String) -> some View {
        Label {
            Text(text)
        } icon: {
            Image(systemName: symbol).foregroundStyle(.mainText)
        }
    }
}
