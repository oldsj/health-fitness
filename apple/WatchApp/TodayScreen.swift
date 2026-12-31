import Design
import SwiftUI

/// Today on the watch: the piece with its name and minutes, why, and Start. After the
/// workout, the place that the piece lands in.
struct TodayScreen: View {
    let day: DayPiece
    /// What to know before starting, a line each.
    var notes: [String] = []
    /// One sentence, as on the phone.
    let reason: String
    /// When the phone was last heard from, if that is long ago.
    var last: String?
    /// The workout is saved: show the place, still open.
    let isSaved: Bool
    /// Then set this inside `withAnimation(.pieceDrop)`.
    let isIn: Bool
    /// Below Start: where to start or log a workout that this app doesn't start, such as a ride, and
    /// whether the pick may still change.
    var next: [String] = []
    /// Nil for one of those.
    var start: (() -> Void)?
    /// For a run.
    var startIndoors: (() -> Void)?
    /// The check-in of a sore spot. After the workout it is the main button.
    var check: (name: String, action: () -> Void)?
    /// A run or a lift in place of this one, or on top of what is done.
    var others: [Other] = []
    /// Why one of them isn't there.
    var whyNot: [String] = []

    struct Other: Identifiable {
        /// "Run", "Lift anyway"
        let id: String
        /// What starts: "Easy run, 5 km, about 30 min"
        let line: String
        /// What the rules have against it.
        var against: String?
        /// What to know before it starts.
        var notes: [String] = []
        let start: () -> Void
    }

    @Environment(\.dynamicTypeSize) private var textSize

    var body: some View {
        // On the smallest watch, and with large text, it scrolls.
        ViewThatFits(in: .vertical) {
            // Smaller if that keeps the check-in's button on the screen.
            page(
                FlatPlace(day: day, isIn: isIn || day.state == .done)
                    .frame(minHeight: check == nil ? 56 : 36, maxHeight: 110))
            // Smaller above Run and Lift, so that they are close.
            ScrollView {
                page(
                    FlatPlace(day: day, isIn: isIn || day.state == .done)
                        .frame(height: others.isEmpty || isSaved ? 80 : 44))
            }
        }
        .navigationTitle(day.weekday.short)
        .toolbarTitleDisplayMode(.inline)
    }

    @ViewBuilder private func page(_ place: some View) -> some View {
        if isSaved || day.state != .today {
            VStack(spacing: 6) {
                place
                name
                Text(result)
                    .font(day.kind == .rest ? .footnote : .body)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                small
                if let check, isSaved || day.state == .done {
                    Button(check.name, action: check.action).buttonStyle(.main)
                }
                if !isSaved { otherStarts }
            }
            .multilineTextAlignment(.center)
            .scenePadding(.horizontal)
        } else {
            ready
        }
    }

    private var result: String {
        if day.state == .skipped { return "No workout" }
        if day.kind == .rest { return reason }
        return day.amount.map { "Done · \($0)" } ?? "Done"
    }

    private var ready: some View {
        VStack(spacing: 8) {
            // Beside the name there is room for the piece, except with very large text.
            let layout =
                textSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(spacing: 4)) : AnyLayout(HStackLayout(spacing: 8))
            layout {
                FlatPiece(day.kind, weekday: day.weekday).frame(height: 44)
                VStack(alignment: textSize.isAccessibilitySize ? .center : .leading, spacing: 0) {
                    name
                    if let amount = day.amount { Text(amount).foregroundStyle(.secondary) }
                }
            }
            Text(reason)
                .font(.footnote)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            small
            if let start {
                Button("Start", action: start)
                    .buttonStyle(MainButton(fill: AnyShapeStyle(day.kind.color), ink: day.kind.ink))
                    .handGestureShortcut(.primaryAction)
            }
            if let startIndoors {
                Button(action: startIndoors) {
                    Text("On a treadmill").font(.footnote.weight(.semibold))
                        .frame(maxWidth: .infinity, minHeight: 30)
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
            }
            ForEach(next, id: \.self) { Text($0).font(.footnote).foregroundStyle(.secondary) }
            if let check { Button(check.name, action: check.action).buttonStyle(.quiet) }
            otherStarts
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity)
        .scenePadding(.horizontal)
    }

    @ViewBuilder private var otherStarts: some View {
        ForEach(others) { other in
            VStack(spacing: 4) {
                if let against = other.against { line(against) }
                Button(action: other.start) {
                    VStack(spacing: 0) {
                        Text(other.id)
                        Text(other.line).font(.footnote).foregroundStyle(.secondary)
                    }
                    .fixedSize(horizontal: false, vertical: true)
                }
                .buttonStyle(.quiet)
                ForEach(other.notes, id: \.self) { line($0) }
            }
            .padding(.top, 4)
        }
        ForEach(whyNot, id: \.self) { line($0) }
    }

    private func line(_ text: String) -> some View {
        Text(text).font(.footnote).fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder private var small: some View {
        ForEach(notes, id: \.self) { Text($0).font(.footnote) }
        if let last { Text(last).font(.footnote).foregroundStyle(.secondary) }
    }

    private var name: some View {
        Text(day.name)
            .font(.system(.headline, weight: .heavy).width(.expanded))
            .lineLimit(2)
            .minimumScaleFactor(0.7)
            .accessibilityAddTraits(.isHeader)
    }
}
