import AppLogic
import Store
import SwiftUI

/// Sending to the user's own server: the key, and then how far it is. A build without an address has no such section.
struct ServerRows: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        if let server = model.server { ServerSection(server: server) }
    }

    #if DEBUG
        /// The same rows in the simulator pictures, with no way to enter or send a key.
        static func example(
            _ display: ClaudeDisplay, turnOff: @escaping () -> Void,
            removed: @escaping (ClaudeAccessState.StillOn) -> Void, sendMore: @escaping () -> Void
        ) -> some View {
            Section {
                ClaudeWarnings(display: display, turnOff: turnOff, removed: removed)
                if display.needsNewList {
                    ServerSection.newList(sendMore: sendMore)
                } else if display.stillOn != nil {
                    // KeyRows reads its environment even when disabled. Leave the model unopened.
                    KeyRows().environment(AppModel()).disabled(true)
                } else {
                    LabeledContent("Still to send", value: "Nothing")
                }
            } header: {
                Text("Your server")
            } footer: {
                if display.stillOn != nil { Text(ServerSection.before) }
            }
        }
    #endif
}

private struct ServerSection: View {
    let server: ServerModel
    @Environment(AppModel.self) private var model

    private var link: ServerLink? { server.link.flatMap { $0.isOn ? $0 : nil } }
    private var problem: ServerProblem? { link?.problem.flatMap(ServerProblem.init) }
    /// The one that is here doesn't work, or there is none.
    private var needsKey: Bool {
        switch problem {
        case .noKey, .unknownPhone, .otherUser: true
        default: link == nil
        }
    }

    var body: some View {
        Section {
            #if DEBUG
                if let claude = model.suggestions.claude {
                    ClaudeWarnings(
                        display: ClaudeDisplay(claude),
                        turnOff: { Task { await model.suggestions.turnOffClaude() } },
                        removed: { warning in
                            Task {
                                await model.suggestions.connectorIsRemoved(warning)
                                if link != nil { await model.suggestions.lookAtClaude() }
                            }
                        })
                }
            #endif
            if let user = link?.asksAbout {
                Text("Is what is on this server yours?").font(.headline)
                Text(
                    """
                    It has somebody's training or readings, but no lift or workout from this iPhone. So this can be \
                    somebody else's key. Nothing was sent, and nothing was taken from there.
                    """)
                Button("It's mine. Bring them together") { model.bringTogether(with: user) }
                Button("It isn't mine. Stop sending") { model.stopSending() }
            } else if let link {
                if link.asksForMore { Self.newList { model.sendMore() } }
                LabeledContent("Sent everything", value: server.isSending ? "Sending…" : link.sentAllAt.words)
                LabeledContent("Still to send", value: link.waiting == 0 ? "Nothing" : "\(link.waiting)")
                if link.newReadings > 0, link.isFullForToday(at: .now) {
                    Text(
                        """
                        Apple Health readings go there in parts, at most \(Writer.mostReadingsADay.formatted()) a day. \
                        The rest follows by itself over the next days. Everything else goes at once.
                        """)
                }
                LabeledContent("Last backup there", value: link.backupAt.words)
                ForEach(link.warnings(now: .now), id: \.self) { warning in
                    Label(warning.words, systemImage: "exclamationmark.triangle")
                }
                if let problem { Text(problem.words) }
                if !link.refused.isEmpty || !link.held.isEmpty { Text(link.refusedWords) }
                if link.hasUnread {
                    Text(
                        "The server has something from a newer version of the app. Update this one to get it."
                    )
                }
                if problem != nil {
                    Button("Try again") { Task { await server.send() } }.disabled(server.isSending)
                }
            }
            if needsKey { KeyRows() }
            if let link, link.asksAbout == nil { Button("Stop sending") { model.stopSending() } }
        } header: {
            Text("Your server")
        } footer: {
            Text(link.map { $0.asksAbout == nil ? after : Self.asking } ?? Self.before)
        }
    }

    @ViewBuilder fileprivate static func newList(sendMore: @escaping () -> Void) -> some View {
        Text("There is more to send now").font(.headline)
        Text(
            """
            You said yes to a shorter list. What is new on it isn't sent before you tap the button. \
            This is all of it:

            \(list)
            """)
        Button("Send all of this there", action: sendMore)
    }

    /// All that goes there, and what doesn't. `Kind.serverList` says which list has a kind first: a change here that
    /// adds anything needs the next number there, so that everyone is asked again.
    private static let list = """
        Your workouts, with times, distance, splits, average heart rate and effort. Every set you lift. Your best \
        times over a distance, and the results you add. Your nights, with sleep, heart rate and HRV. How you \
        feel, your sore spots, and what a doctor or physio said about them. Your answers and notes, your week, \
        your goals, and what the app picked for each day. If you use Claude with this app, what it suggested and \
        what you did with it.

        One value a day for each of your other readings from Apple Health, with the lowest and highest of the day. \
        They are what "What it reads" names, such as steps and other activity, heart, sleep, breathing, blood \
        pressure and blood glucose, height, food, water, caffeine and alcohol, symptoms, sound and daylight.

        What you delete in Apple Health is deleted there only once this app has read Apple Health again. It looks once \
        a day, and about once a week at what is older than 90 days. It can't while it isn't installed, isn't opened or \
        has no access. If much is missing at once, it asks you first. At most \(Writer.mostReadingsADay.formatted()) \
        readings go there in a day, and what you deleted goes first. If a day's are used up, it is deleted there the \
        next day. From the backups there it is gone 30 days later.

        Your weight isn't included, and neither is what gives it away: body mass index, lean mass, body fat, waist, \
        hips, resting and active energy, physical effort and running power. Routes aren't either, or the single \
        readings that a day's value is made from.
        """
    fileprivate static let before = """
        A second copy of your training and of your Apple Health readings, on a server of your own at Cloudflare, \
        sent as you go. These go there:

        \(list)

        Nothing is sent before you tap the button.

        The key is the service token that was made for this iPhone. It is saved on this iPhone and isn't shown again.
        """
    private static let asking = """
        It's yours if you used this app with this server before, on another iPhone or before you installed it again. \
        Once the two are together, they can't be taken apart.
        """
    private static let after = """
        "Stop sending" forgets the key. What is on this iPhone stays, and so does what is on the server.
        """
    private var after: String {
        #if DEBUG
            return Self.after + " It turns Claude off too."
        #else
            return Self.after
        #endif
    }
}

/// One field for both parts of the key, as they are copied from Cloudflare's page.
private struct KeyRows: View {
    @State private var text = ""
    @State private var isStarting = false
    @FocusState private var isEditing: Bool
    @Environment(AppModel.self) private var model

    private var key: ServerKey? { ServerKey(pasted: text) }

    var body: some View {
        // On more than one line, because the page gives two.
        TextField("Paste the key", text: $text, axis: .vertical)
            .lineLimit(1...4)
            .font(.callout.monospaced())
            .autocorrectionDisabled()
            .textInputAutocapitalization(.never)
            .keyboardType(.asciiCapable)
            .privacySensitive()
            .focused($isEditing)
            .onChange(of: text) { old, new in
                // A paste made it whole, and the keyboard would cover the button.
                if new.count > old.count + 20, key != nil { isEditing = false }
            }
        if key == nil, !text.isEmpty {
            Text("It needs both, the Client ID and the Client Secret. Paste one after the other.")
                .foregroundStyle(.quietText)
        }
        Button(
            "Send my training, nights, sore spots, answers and Apple Health readings to my own server at Cloudflare"
        ) {
            guard let key else { return }
            (text, isStarting) = ("", true)
            Task {
                await model.startSending(with: key)
                isStarting = false
            }
        }
        .disabled(key == nil || isStarting)
    }
}

extension Date? {
    fileprivate var words: String { map { $0.formatted(date: .abbreviated, time: .shortened) } ?? "Not yet" }
}

extension ServerWarning {
    fileprivate var words: String {
        switch self {
        case .notAllSent: "Not everything was sent for 2 days. What waits is only on this iPhone."
        case .noBackup: "The server hasn't finished a backup for 2 days."
        }
    }
}

extension ServerProblem {
    fileprivate var words: String {
        switch self {
        case .noConnection: "There was no connection to the server. The app tries again by itself."
        case .notNow: "The server couldn't answer. The app tries again by itself."
        case .unknownPhone:
            """
            The server doesn't know this iPhone. Its key may have ended, or isn't registered yet. Everything is \
            still here. Try again when that is fixed, or paste a new key.
            """
        case .otherUser:
            """
            This key belongs to someone else's data, so nothing was sent and nothing was taken from there. Paste the \
            key that was made for this iPhone.
            """
        case .oddAnswer:
            """
            Something else answered in place of the server, such as a sign-in page. Nothing was taken from it, \
            and everything is still here. If this stays, the key may have ended: stop sending, and paste a new one.
            """
        case .notUnderstood:
            """
            The server couldn't use what this app sent. One of the two probably has to be updated. Everything is \
            still on this iPhone.
            """
        case .noKey: "The key isn't on this iPhone any more. Paste it again to go on."
        case .notSaved: "What came from the server couldn't be saved. The app tries again by itself."
        }
    }
}

extension ServerLink {
    /// "The server didn't take 2 lift entries and 1 gym. They are still here. The server has to be updated."
    fileprivate var refusedWords: String {
        let named = Dictionary(grouping: refused, by: \.kind).mapValues(\.count)
        let counts = held.merging(named, uniquingKeysWith: +)
        let kinds = Dictionary(grouping: counts, by: \.key.words)
            .map { counted($1.map(\.value).reduce(0, +), $0) }.sorted()
        let why = Set(refused.map(\.reason)).sorted().compactMap { reason -> String? in
            switch reason {
            case "newer_app": "The server has to be updated first."
            case ServerSync.cannotRead: "This app has to be updated first."
            case "too_large": "Too large for the server."
            default: "The app asks again every day."
            }
        }
        return (["The server didn't take \(kinds.formatted(.list(type: .and))). Still on this iPhone."] + why)
            .joined(separator: " ")
    }
}

extension Kind {
    /// One of them, in the words of the screens.
    fileprivate var words: String {
        switch self {
        case .profile, .config, .availability: "setting"
        case .goal: "goal"
        case .planWeek, .plannedSession, .firstPlan, .handMove, .issuedPlan: "part of your plan"
        case .notice, .answer: "answer"
        case .dailyMetric: "night"
        case .healthDay: "Apple Health reading"
        case .workout: "workout"
        case .runSession, .runEffort: "run"
        case .result: "result"
        case .dayFeel: "day's feeling"
        case .painIssue: "sore spot"
        case .painCheck: "check-in"
        case .visit: "visit"
        case .userOverride: "change of yours"
        case .gym: "gym"
        case .exercise: "exercise"
        case .routineVersion: "lift workout"
        case .trackEvent: "weight change"
        case .liftEvent: "lift entry"
        case .proposal: "suggestion"
        case .proposalAnswer: "answer"
        case .pick, .pickStart: "daily pick"
        }
    }
}
