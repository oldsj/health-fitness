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
        let asksForMore: Bool

        init(_ phase: ScenePhase, _ link: ServerLink?) {
            self.phase = phase
            turn = link?.turn
            store = link?.storeID
            asksAbout = link?.asksAbout
            sending = link?.isOn == true
            asksForMore = link?.asksForMore == true
        }

        @MainActor func refresh(_ model: SuggestionModel) async {
            // After Stop sending there is no status to fetch. Keep the reason
            // for the last failure until a retry, acknowledgment or new key.
            if !sending, model.claude?.stillOn != nil { return }
            await model.lookAtClaude()
        }
    }

    /// The earlier server comes first. Each action belongs to just its own warning.
    struct ClaudeWarnings: View {
        let display: ClaudeDisplay
        let turnOff: () -> Void
        let removed: (ClaudeAccessState.StillOn) -> Void

        var body: some View {
            ForEach([display.alsoOn, display.stillOn].compactMap(\.self), id: \.self) { warning in
                Text(warning.title).font(.headline).accessibilityAddTraits(.isHeader)
                Text(warning.words)
                if warning == display.stillOn, let problem = display.problem { Text(problem) }
                if warning == .canTryAgain {
                    Button("Try again", action: turnOff).frame(minHeight: 44)
                }
                if warning.canBeRemoved {
                    Button("I removed it") { removed(warning) }
                        .frame(minHeight: 44)
                        .accessibilityHint(
                            warning == .elsewhere
                                ? "Confirms you removed the earlier connector in the Claude app."
                                : "Confirms you removed this server’s connector in the Claude app.")
                }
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
                        if let warning = access.alsoOn ?? access.stillOn {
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

    struct ClaudeDisplay {
        enum Status {
            case noServer, notLinked, needsUpdate, notKnown
            case off(olderList: Bool)
            case on(since: Date?, groups: Set<ClaudeGroup>, lastAsked: Date?, fresh: Bool, needsUpdate: Bool)
        }

        var status: Status
        var alsoOn: ClaudeAccessState.StillOn?
        var stillOn: ClaudeAccessState.StillOn?
        var problem: String?
        var needsNewList = false

        var label: String {
            switch status {
            case .on: "On"
            case .off: "Off"
            case .notKnown: "Not known"
            case .noServer: "No server"
            case .notLinked: "Not linked"
            case .needsUpdate: "Update needed"
            }
        }
    }

    extension ClaudeDisplay {
        init(_ access: ClaudeAccessState) {
            alsoOn = access.alsoOn
            stillOn = access.stillOn
            problem = access.problemWords
            needsNewList = access.needsNewList
            switch access.status {
            case .on(let yes):
                status = .on(
                    since: yes.since, groups: yes.groups, lastAsked: yes.lastAsked, fresh: access.isFresh,
                    needsUpdate: access.needsUpdate)
            case .notKnown: status = .notKnown
            case .noServer: status = .noServer
            case .off where access.needsUpdate: status = .needsUpdate
            case .off(.notLinked): status = .notLinked
            case .off(.olderList): status = .off(olderList: true)
            case .off(.noYes): status = .off(olderList: false)
            }
        }
    }

    enum ClaudeSwitchOff {
        case idle, failed, succeeded
    }

    private struct ClaudeAccessScreen: View {
        let model: SuggestionModel
        @Environment(AppModel.self) private var app
        @Environment(\.scenePhase) private var phase
        @State private var checking = true
        @State private var saving = false
        @State private var switchOff = ClaudeSwitchOff.idle

        var body: some View {
            Group {
                if let access = model.claude {
                    ClaudeAccessContent(
                        display: ClaudeDisplay(access), switchOff: switchOff, canTurnOn: !checking && !saving,
                        turnOn: answer(access.question), turnOff: turnOff, removed: removed,
                        retry: { Task { await refresh() } }
                    ) { ServerRows() }
                    .overlay(alignment: .top) {
                        if checking || saving { ProgressView().allowsHitTesting(false) }
                    }
                }
            }
            .task(id: ClaudeLookup(phase, app.server?.link)) { if phase == .active { await refresh() } }
            .onChange(of: app.server?.link?.turn) { switchOff = .idle }
        }

        private func refresh() async {
            guard !saving else { return }
            checking = true
            await ClaudeLookup(phase, app.server?.link).refresh(model)
            checking = false
        }

        private func removed(_ warning: ClaudeAccessState.StillOn) {
            guard !saving else { return }
            saving = true
            Task {
                await model.connectorIsRemoved(warning)
                saving = false
                // Acknowledging an earlier connector returns the cached state.
                if app.server?.link?.isOn == true { await refresh() }
            }
        }

        /// Capture exactly the question that was on screen when the user agreed.
        private func answer(_ question: QuestionAboutClaude?) -> ((Set<ClaudeGroup>) -> Void)? {
            guard let question else { return nil }
            return { groups in
                guard !saving, !checking, model.claude?.question == question else { return }
                saving = true
                switchOff = .idle
                Task {
                    await model.turnOnClaude(groups, question)
                    saving = false
                }
            }
        }

        private func turnOff() {
            guard !saving else { return }
            saving = true
            Task {
                await model.turnOffClaude()
                switch model.claude?.status {
                case .off: switchOff = .succeeded
                case .on: switchOff = .failed
                default: switchOff = .idle
                }
                saving = false
            }
        }
    }

    struct ClaudeAccessContent<Server: View>: View {
        let display: ClaudeDisplay
        let switchOff: ClaudeSwitchOff
        let canTurnOn: Bool
        let turnOn: ((Set<ClaudeGroup>) -> Void)?
        let turnOff: () -> Void
        let removed: (ClaudeAccessState.StillOn) -> Void
        let retry: () -> Void
        @ViewBuilder let server: () -> Server

        var body: some View {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    ClaudeWarnings(display: display, turnOff: turnOff, removed: removed)
                        .buttonStyle(.quiet)
                    if display.stillOn == nil {
                        if display.alsoOn != nil {
                            Divider()
                            Text("Current server").font(.headline).accessibilityAddTraits(.isHeader)
                        }
                        if display.needsNewList {
                            Text("To use suggestions, first agree to the new list under Your server.")
                            NavigationLink("Your server") {
                                List { server() }
                                    .navigationTitle("Settings")
                                    .navigationBarTitleDisplayMode(.inline)
                            }
                            .buttonStyle(.quiet)
                        }
                        current
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 22)
                .padding(.vertical, 10)
            }
            .background(.paper)
            .navigationTitle("Claude")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar(.hidden, for: .tabBar)
        }

        @ViewBuilder private var current: some View {
            switch display.status {
            case .noServer:
                Text("Set up your server in Settings to use Claude.")
            case .notLinked:
                Text("Ask the person who runs your server to link your sign-in to your training.")
            case .notKnown:
                if !display.needsNewList { noAnswer }
            case .needsUpdate:
                update
            case .off(let olderList):
                if switchOff == .succeeded {
                    if display.alsoOn != nil {
                        Text(
                            "Claude is off on this server. What it read before is still in your chats. You can delete those in the Claude app."
                        )
                    } else {
                        Text(ClaudeAccessPage.afterOff)
                    }
                }
                if !display.needsNewList {
                    if olderList {
                        Text("What Claude can read has changed. Turn it on again if you agree.")
                    }
                    if let turnOn {
                        ClaudeAccessQuestion(canTurnOn: canTurnOn, turnOn: turnOn)
                    } else {
                        noAnswer
                    }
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
                        if switchOff == .failed {
                            VStack(alignment: .leading, spacing: 8) {
                                Text("Claude is still on").font(.headline)
                                Text(display.problem ?? "The server didn’t answer.")
                                Button("Try again", action: turnOff).buttonStyle(.quiet)
                            }
                        } else if !fresh {
                            noAnswer
                        }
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
        let canTurnOn: Bool
        let turnOn: (Set<ClaudeGroup>) -> Void
        @Environment(\.dismiss) private var dismiss
        @Environment(\.dynamicTypeSize) private var size
        @State private var groups: Set<ClaudeGroup> = []

        var body: some View {
            TrainingColumns {
                ClaudeTerms()
            } second: {
                VStack(alignment: .leading, spacing: 2) {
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
                            .disabled(!canTurnOn)
                            .opacity(canTurnOn ? 1 : 0.5)
                    }
                    .buttonStyle(.quiet)
                    .padding(.top, 8)
                }
            }
        }
    }

    private struct ClaudeTerms: View {
        var body: some View {
            VStack(alignment: .leading, spacing: 14) {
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
