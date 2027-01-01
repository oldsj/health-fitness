#if DEBUG
    import AppLogic
    import Design
    import Store
    import SwiftUI

    /// Refresh on a new key and after the first sync identifies the store, even
    /// if Settings or Claude is still open. Routine sync progress can wait.
    struct ClaudeLookup: Equatable {
        let phase: ScenePhase
        let turn: RecordID?
        let store: RecordID?
        let asksAbout: RecordID?
        let sending: Bool

        init(_ phase: ScenePhase, _ link: ServerLink?) {
            self.phase = phase
            turn = link?.turn
            store = link?.storeID
            asksAbout = link?.asksAbout
            sending = link?.isOn == true
        }
    }

    /// Used in both Settings sections. Retry always means turn it off.
    struct ClaudeWarning: View {
        let warning: ClaudeAccessState.StillOn
        let turnOff: () -> Void

        var body: some View {
            Text(warning.title).font(.headline).accessibilityAddTraits(.isHeader)
            Text(warning.words)
            if warning == .canTryAgain {
                Button("Try again", action: turnOff).frame(minHeight: 44)
            }
        }
    }

    /// The server's permission is separate from "Plan with Claude", which shares text by hand.
    struct ClaudeAccessRow: View {
        let model: SuggestionModel

        var body: some View {
            if TestData.isInvented, let access = model.claude {
                Section {
                    NavigationLink {
                        ClaudeAccessScreen(model: model)
                    } label: {
                        if let warning = access.stillOn {
                            Text(warning.title).frame(minHeight: 44)
                        } else {
                            LabeledContent("Claude", value: ClaudeDisplay(access).label)
                                .frame(minHeight: 44)
                        }
                    }
                }
            }
        }
    }

    enum ClaudeDisplay {
        case stillOn(ClaudeAccessState.StillOn)
        case noServer, notLinked, needsUpdate, notKnown
        case off(olderList: Bool)
        case on(since: Date?, groups: Set<ClaudeGroup>, lastAsked: Date?, fresh: Bool, needsUpdate: Bool)

        init(_ access: ClaudeAccessState) {
            if let warning = access.stillOn {
                self = .stillOn(warning)
                return
            }
            switch access.status {
            case .on(let yes):
                self = .on(
                    since: yes.since, groups: yes.groups, lastAsked: yes.lastAsked, fresh: access.isFresh,
                    needsUpdate: access.needsUpdate)
            case .notKnown: self = .notKnown
            case .noServer: self = .noServer
            case .off where access.needsUpdate: self = .needsUpdate
            case .off(.notLinked): self = .notLinked
            case .off(.olderList): self = .off(olderList: true)
            case .off(.noYes): self = .off(olderList: false)
            }
        }

        var label: String {
            switch self {
            case .stillOn(let warning): warning.title
            case .on: "On"
            case .off: "Off"
            case .notKnown: "Not known"
            case .noServer: "No server"
            case .notLinked: "Not linked"
            case .needsUpdate: "Update needed"
            }
        }
    }

    private struct ClaudeAccessScreen: View {
        let model: SuggestionModel
        @Environment(AppModel.self) private var app
        @Environment(\.scenePhase) private var phase
        @State private var checking = true
        @State private var saving = false
        @State private var turnedOff = false

        var body: some View {
            Group {
                if let access = model.claude {
                    ClaudeAccessContent(
                        display: ClaudeDisplay(access), turnedOff: turnedOff,
                        turnOn: answer(access.question), turnOff: turnOff, retry: { Task { await refresh() } }
                    )
                    .disabled(checking || saving)
                    .overlay(alignment: .top) {
                        if checking || saving { ProgressView() }
                    }
                }
            }
            .task(id: ClaudeLookup(phase, app.server?.link)) { if phase == .active { await refresh() } }
        }

        private func refresh() async {
            guard !saving else { return }
            checking = true
            await model.lookAtClaude()
            checking = false
        }

        /// Capture exactly the question that was on screen when the user agreed.
        private func answer(_ question: QuestionAboutClaude?) -> ((Set<ClaudeGroup>) -> Void)? {
            guard let question else { return nil }
            return { groups in
                guard !saving, !checking, model.claude?.question == question else { return }
                saving = true
                turnedOff = false
                Task {
                    await model.turnOnClaude(groups, question)
                    saving = false
                }
            }
        }

        private func turnOff() {
            guard !saving, !checking else { return }
            saving = true
            Task {
                await model.turnOffClaude()
                if case .off = model.claude?.status { turnedOff = true }
                saving = false
            }
        }
    }

    struct ClaudeAccessContent: View {
        let display: ClaudeDisplay
        let turnedOff: Bool
        let turnOn: ((Set<ClaudeGroup>) -> Void)?
        let turnOff: () -> Void
        let retry: () -> Void

        var body: some View {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    switch display {
                    case .stillOn(let warning):
                        ClaudeWarning(warning: warning, turnOff: turnOff)
                            .buttonStyle(.quiet)
                    case .noServer:
                        Text("Set up your server in Settings to use Claude.")
                    case .notLinked:
                        Text("Ask the person who runs your server to link your sign-in to your training.")
                    case .notKnown:
                        noAnswer
                    case .needsUpdate:
                        update
                    case .off(let olderList):
                        if turnedOff { Text(ClaudeAccessPage.afterOff) }
                        if olderList {
                            Text("What Claude can read has changed. Turn it on again if you agree.")
                        }
                        if let turnOn {
                            ClaudeAccessQuestion(turnOn: turnOn)
                        } else {
                            noAnswer
                        }
                    case .on(let since, let groups, let lastAsked, let fresh, let needsUpdate):
                        TrainingColumns {
                            VStack(alignment: .leading, spacing: 14) {
                                Toggle(
                                    "Allow Claude",
                                    isOn: Binding(
                                        get: { true }, set: { if !$0 { turnOff() } }
                                    )
                                )
                                .font(.headline)
                                .frame(minHeight: 52)
                                if !fresh { noAnswer }
                                if needsUpdate { update }
                                if let since {
                                    Text("On since \(stamp(since))")
                                } else {
                                    Text("Start date unknown")
                                }
                                Text("Claude last asked · \(lastAsked.map(stamp) ?? "Never")")
                                Text("Also shared").font(.headline).accessibilityAddTraits(.isHeader)
                                Text(
                                    groups.isEmpty
                                        ? "Nothing else"
                                        : ClaudeGroup.allCases.filter(groups.contains).map(\.accessName)
                                            .formatted(.list(type: .and)))
                            }
                        } second: {
                            if !needsUpdate { ClaudeTerms() }
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 22)
                .padding(.vertical, 16)
            }
            .background(.paper)
            .navigationTitle("Claude")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar(.hidden, for: .tabBar)
        }

        private var noAnswer: some View {
            VStack(alignment: .leading, spacing: 8) {
                Text("The server didn’t answer.")
                Button("Try again", action: retry).buttonStyle(.quiet)
            }
        }

        private var update: some View { Text("Update the app to see what Claude can read.") }

        private func stamp(_ date: Date) -> String {
            date.formatted(date: .abbreviated, time: .shortened)
        }
    }

    private struct ClaudeAccessQuestion: View {
        let turnOn: (Set<ClaudeGroup>) -> Void
        @Environment(\.dismiss) private var dismiss
        @Environment(\.dynamicTypeSize) private var size
        @State private var groups: Set<ClaudeGroup> = []

        var body: some View {
            TrainingColumns {
                ClaudeTerms()
            } second: {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Share this too").font(.headline).accessibilityAddTraits(.isHeader)
                    ForEach(ClaudeGroup.withSwitch, id: \.self) { group in
                        Toggle(
                            group.accessName,
                            isOn: Binding(
                                get: { groups.contains(group) },
                                set: { if $0 { groups.insert(group) } else { groups.remove(group) } }
                            )
                        )
                        .frame(minHeight: 52)
                        Divider()
                    }
                    let layout =
                        size.isAccessibilitySize ? AnyLayout(VStackLayout()) : AnyLayout(HStackLayout())
                    layout {
                        Button("Not now") { dismiss() }
                        Button("Turn on") { turnOn(groups) }
                    }
                    .buttonStyle(.quiet)
                    .padding(.top, 14)
                }
            }
        }
    }

    private struct ClaudeTerms: View {
        var body: some View {
            VStack(alignment: .leading, spacing: 20) {
                Text(ClaudeAccessPage.does)
                paragraph("What it reads", ClaudeAccessPage.reads)
                paragraph("Who gets it", ClaudeAccessPage.whoGetsIt)
            }
            .fixedSize(horizontal: false, vertical: true)
        }

        private func paragraph(_ heading: String, _ text: String) -> some View {
            VStack(alignment: .leading, spacing: 6) {
                Text(heading).font(.headline).accessibilityAddTraits(.isHeader)
                Text(text)
            }
        }
    }

    extension ClaudeGroup {
        fileprivate var accessName: String {
            switch self {
            case .sleepAndHeart: "Sleep and heart"
            case .painAndIllness: "Pain and illness"
            case .weightAndFood: "Weight and food"
            }
        }
    }
#endif
