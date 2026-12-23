import SwiftUI

/// What to do, in one or two short lines, at the top of every test.
struct Todo: View {
    let text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text).font(.title3).fixedSize(horizontal: false, vertical: true)
    }
}

/// How a test ended. Large, and never by color alone, so it can be read in the sun.
struct Verdict: View {
    enum Kind { case yes, no, number }
    let kind: Kind
    let text: String

    static func yes(_ text: String) -> Verdict { Verdict(kind: .yes, text: text) }
    static func no(_ text: String) -> Verdict { Verdict(kind: .no, text: text) }
    static func number(_ text: String) -> Verdict { Verdict(kind: .number, text: text) }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            switch kind {
            case .yes: Label("Yes", systemImage: "checkmark.circle.fill").font(.largeTitle.bold())
            case .no: Label("No", systemImage: "xmark.circle.fill").font(.largeTitle.bold())
            case .number: EmptyView()
            }
            Text(text).font(kind == .number ? .title.bold() : .headline)
        }
        .foregroundStyle(kind == .yes ? .green : kind == .no ? .orange : .primary)
        .accessibilityElement(children: .combine)
    }
}

/// The one thing to tap next.
struct BigButton: View {
    let title: String
    let action: () async -> Void
    @State private var isBusy = false

    init(_ title: String, action: @escaping () async -> Void) {
        self.title = title
        self.action = action
    }

    var body: some View {
        Button {
            isBusy = true
            Task {
                await action()
                isBusy = false
            }
        } label: {
            Text(isBusy ? "Wait…" : title).font(.title3.bold()).frame(maxWidth: .infinity, minHeight: 44)
        }
        .buttonStyle(.borderedProminent)
        .disabled(isBusy)
    }
}

/// A question only the owner can answer, with the time it took to get there.
struct YesNo: View {
    let question: String
    let answer: (Bool) async -> Void

    var body: some View {
        Todo(question)
        BigButton("Yes") { await answer(true) }
        BigButton("No") { await answer(false) }
    }
}

struct AllowHealthRow: View {
    @Environment(ProbeModel.self) private var model
    @State private var result: Verdict?

    var body: some View {
        BigButton("Allow Health") {
            do {
                try await model.allowHealth()
                result = .yes(
                    "Asked. If you missed the sheet, turn everything on in Health, under Sharing, Apps")
            } catch {
                result = .no(plainWords(error))
            }
        }
        result
    }
}

/// "12 min", "8 days".
func howLong(since date: Date, now: Date = Date()) -> String {
    let minutes = max(0, Int(now.timeIntervalSince(date) / 60))
    if minutes < 120 { return "\(minutes) min" }
    if minutes < 48 * 60 { return "\(minutes / 60) hours" }
    return "\(minutes / (24 * 60)) days"
}
