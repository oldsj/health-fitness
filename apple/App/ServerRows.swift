import AppLogic
import Store
import SwiftUI

/// Sending to the user's own server: the key, and then how far it is. A build without an address has no such section.
struct ServerRows: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        if let server = model.server { ServerSection(server: server) }
    }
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
            if let link {
                LabeledContent("Sent everything", value: server.isSending ? "Sending…" : link.sentAllAt.words)
                LabeledContent("Still to send", value: link.waiting == 0 ? "Nothing" : "\(link.waiting)")
                LabeledContent("Last backup there", value: link.backupAt.words)
                ForEach(link.warnings(now: .now), id: \.self) { warning in
                    Label(warning.words, systemImage: "exclamationmark.triangle")
                }
                if let problem { Text(problem.words) }
                if !link.refused.isEmpty { Text(link.refused.words) }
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
            if link != nil { Button("Stop sending") { model.stopSending() } }
        } header: {
            Text("Your server")
        } footer: {
            Text(link == nil ? Self.before : Self.after)
        }
    }

    private static let before = """
        A second copy of your training, on a server of your own at Cloudflare, sent as you go. Your nights with \
        heart rate and HRV, how you felt, your notes, your week and your goals go too. Body weight, routes and \
        every other reading from Apple Health stay on this iPhone. Nothing is sent before you tap the button.

        The key is the service token that was made for this iPhone. It stays on this iPhone and isn't shown again.
        """
    private static let after = """
        "Stop sending" forgets the key. What is on this iPhone stays, and so does what is on the server.
        """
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
        Button("Send my training, lifts, sore spots and answers to my own server at Cloudflare") {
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
        case .noKey: "The key isn't on this iPhone any more. Paste it again to go on."
        case .notSaved: "What came from the server couldn't be saved. The app tries again by itself."
        }
    }
}

extension [RefusedRecord] {
    /// "The server didn't take 2 lift entries and 1 gym. They are still here. The server has to be updated."
    fileprivate var words: String {
        let kinds = Dictionary(grouping: self, by: \.kind.words).map { counted($1.count, $0) }.sorted()
        let why = Set(map(\.reason)).sorted().compactMap { reason -> String? in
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
        case .workout: "workout"
        case .runSession: "run"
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
        case .pick, .pickStart: "daily pick"
        }
    }
}
