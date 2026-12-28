// Built, but not shown yet: "Paste a plan" and the check of each day are missing, so a yes would be to something that
// isn't finished. A release build has no page, no row and no way to turn it on. When it goes in is the owner's decision.
#if DEBUG
    import AppLogic
    import Design
    import SwiftUI

    /// Asks once, at the end of the opening: what Claude does, what it reads and who gets it. See "The page that asks"
    /// in docs/questions.md. Whatever the answer is, the page doesn't come back by itself.
    struct ClaudeQuestion: View {
        /// To Today.
        let goOn: () -> Void
        @State private var groups: Set<ClaudeGroup> = []
        @Environment(AppModel.self) private var model
        @Environment(\.dynamicTypeSize) private var size

        var body: some View {
            Form {
                Section {
                } header: {
                    Text("Plan with Claude?")
                        .font(.system(.largeTitle, weight: .heavy).width(.expanded))
                        .foregroundStyle(.mainText)
                        .textCase(nil)
                        .accessibilityAddTraits(.isHeader)
                }
                AboutClaude()
                ClaudeGroups(groups: $groups)
                Section {
                } footer: {
                    Text("The app works fully without this. You can change it in Settings.")
                }
            }
            .scrollContentBackground(.hidden)
            // Or the title is at the edge of the screen.
            .contentMargins(.top, 28, for: .scrollContent)
            .safeAreaInset(edge: .bottom) { answers }
        }

        /// Of the same size and look, because neither is the one to choose.
        private var answers: some View {
            let layout =
                size.isAccessibilitySize
                ? AnyLayout(VStackLayout(spacing: 8)) : AnyLayout(HStackLayout(spacing: 12))
            return layout {
                answer("Not now") {
                    // It goes on also if that can't be saved. The page is only in the opening.
                    _ = model.turnOffClaude()
                    goOn()
                }
                answer("Turn on") { if model.turnOnClaude(groups) { goOn() } }
            }
            // The largest text would leave no room for what the buttons are about.
            .dynamicTypeSize(...DynamicTypeSize.accessibility1)
            .frame(maxWidth: .widestButton)
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 22)
            .padding(.vertical, 8)
            .background(.paper)
        }

        private func answer(_ name: String, _ action: @escaping () -> Void) -> some View {
            Button(action: action) {
                Text(name)
                    .font(.headline)
                    .foregroundStyle(.mainText)
                    .frame(maxWidth: .infinity, minHeight: 52)
                    .background(.quietFill, in: .rect(cornerRadius: 16))
            }
            .buttonStyle(.plain)
        }
    }

    /// The same page in Settings, with one switch that turns all of it off.
    struct ClaudeSettings: View {
        /// On a wide screen, such as an open iPhone Duo, a column in the middle that is easy to read.
        @State private var margin: CGFloat = 0
        @Environment(AppModel.self) private var model

        var body: some View {
            Form {
                Section {
                    Toggle(
                        "Plan with Claude",
                        isOn: Binding(
                            get: { model.local.claude != nil },
                            set: { _ = $0 ? model.turnOnClaude([]) : model.turnOffClaude() }))
                } footer: {
                    Text(
                        model.local.needsNewYesForClaude
                            ? "What Claude would get has changed since you turned this on, so it is off until you do again."
                            : "Turned off, the app writes no text for Claude. What you have shared before isn't taken back."
                    )
                }
                AboutClaude()
                ClaudeGroups(
                    groups: Binding(
                        get: { model.local.claude?.groups ?? [] }, set: { _ = model.turnOnClaude($0) })
                )
                .disabled(model.local.claude == nil)
            }
            .contentMargins(.horizontal, margin > 0 ? margin : nil, for: .scrollContent)
            .onGeometryChange(for: CGFloat.self) {
                ($0.size.width - 600) / 2
            } action: {
                margin = $0
            }
            .navigationTitle("Plan with Claude")
            .navigationBarTitleDisplayMode(.inline)
        }
    }

    /// It may promise only what the app does now.
    private struct AboutClaude: View {
        var body: some View {
            Section {
                part(
                    "What it does",
                    "Claude is an AI. It can suggest a week of training when you ask. That changes nothing in this app."
                )
                part(
                    "What it reads",
                    """
                    Your workouts and lifts of the last 4 weeks, this week's plan, your race and the days you \
                    aren't free. Never your name, your routes or anything you typed as text.
                    """)
                part(
                    "Who gets it",
                    """
                    Anthropic, the company that makes Claude. The app sends nothing by itself. It shows you the \
                    whole text, and you share it with the Claude app.
                    """)
            }
        }

        private func part(_ title: String, _ text: String) -> some View {
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.headline).foregroundStyle(.mainText)
                Text(text).foregroundStyle(.mainText)
            }
            .padding(.vertical, 2)
            .accessibilityElement(children: .combine)
        }
    }

    private struct ClaudeGroups: View {
        @Binding var groups: Set<ClaudeGroup>

        var body: some View {
            Section {
                ForEach(ClaudeGroup.withSwitch, id: \.self) { group in
                    Toggle(
                        isOn: Binding(
                            get: { groups.contains(group) },
                            set: { if $0 { groups.insert(group) } else { groups.remove(group) } })
                    ) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(group.name)
                            Text(group.about).font(.subheadline).foregroundStyle(.quietText)
                        }
                    }
                }
            } header: {
                Text("Share this too")
            }
        }
    }

    extension ClaudeGroup {
        fileprivate var name: String {
            switch self {
            case .sleepAndHeart: "Sleep and heart"
            case .painAndIllness: "Sore spots and illness"
            case .weightAndFood: "Weight and food"
            }
        }

        fileprivate var about: String {
            switch self {
            case .sleepAndHeart: "Your nights, sleeping heart rate, HRV and recovery score."
            case .painAndIllness: "Where it hurts, your check-ins, and days you were ill."
            case .weightAndFood: "Your weight and what you log about food."
            }
        }
    }

    /// The whole text, before anything is shared.
    struct PlanWithClaude: View {
        @State private var text: String?
        @Environment(AppModel.self) private var model

        var body: some View {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    Text(
                        """
                        This is all that Claude gets, and only if you share it. Send it to the Claude app, and say \
                        there what you want from the week.
                        """)
                    if let text {
                        Text(text)
                            .font(.callout)
                            .textSelection(.enabled)
                            .padding(14)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(.quietFill, in: .rect(cornerRadius: 16))
                    }
                    Text("What is in it is under Settings, Plan with Claude.")
                        .font(.subheadline)
                        .foregroundStyle(.quietText)
                }
                .foregroundStyle(.mainText)
                .padding(.horizontal, 22)
                .padding(.vertical, 12)
                .frame(maxWidth: 560)
                .frame(maxWidth: .infinity)
            }
            .background(.paper)
            .safeAreaInset(edge: .bottom) {
                if let text {
                    ShareLink(item: text) { Text("Share this text") }
                        .buttonStyle(.main)
                        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
                        .frame(maxWidth: .infinity)
                        .padding(.horizontal, 22)
                        .padding(.vertical, 8)
                        .background(.paper)
                }
            }
            .navigationTitle("Plan with Claude")
            .navigationBarTitleDisplayMode(.inline)
            .onAppear { text = model.textForClaude() }
        }
    }

    /// In the Plan tab, once it is on. While it is off, nothing there says so.
    struct PlanWithClaudeLink: View {
        @Environment(AppModel.self) private var model

        var body: some View {
            if TestData.isInvented, model.local.claude != nil, model.known.wellbeing.emergencies.isEmpty {
                NavigationLink {
                    PlanWithClaude()
                } label: {
                    HStack {
                        Text("Plan with Claude").font(.headline)
                        Spacer(minLength: 8)
                        Image(systemName: "chevron.right").foregroundStyle(.quietText)
                    }
                    .padding(14)
                    .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
                    .background(.quietFill, in: .rect(cornerRadius: 16))
                }
                .buttonStyle(.plain)
            }
        }
    }

    /// In Settings.
    struct ClaudeRow: View {
        @Environment(AppModel.self) private var model

        var body: some View {
            if TestData.isInvented {
                Section {
                    NavigationLink {
                        ClaudeSettings()
                    } label: {
                        LabeledContent("Plan with Claude", value: model.local.claude == nil ? "Off" : "On")
                    }
                }
            }
        }
    }
#endif
