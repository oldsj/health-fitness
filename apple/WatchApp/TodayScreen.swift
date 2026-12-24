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

    @Environment(\.dynamicTypeSize) private var textSize

    var body: some View {
        // On the smallest watch, and with large text, it scrolls.
        ViewThatFits(in: .vertical) {
            // Smaller if that keeps the check-in's button on the screen.
            page(
                FlatPlace(day: day, isIn: isIn || day.state == .done)
                    .frame(minHeight: check == nil ? 56 : 36, maxHeight: 110))
            ScrollView { page(FlatPlace(day: day, isIn: isIn || day.state == .done).frame(height: 80)) }
        }
        .navigationTitle(day.weekday.short)
        .toolbarTitleDisplayMode(.inline)
    }

    @ViewBuilder private func page(_ place: some View) -> some View {
        if isSaved || day.state != .today {
            VStack(spacing: 6) {
                place
                name
                Text(day.kind == .rest ? reason : day.state == .skipped ? "Skipped" : "Done")
                    .font(day.kind == .rest ? .footnote : .body)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                small
                if let check, isSaved || day.state == .done {
                    Button(check.name, action: check.action).buttonStyle(.main)
                }
            }
            .multilineTextAlignment(.center)
            .scenePadding(.horizontal)
        } else {
            ready
        }
    }

    private var ready: some View {
        VStack(spacing: 8) {
            // Beside the name there is room for the piece, except with very large text.
            let layout =
                textSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(spacing: 4)) : AnyLayout(HStackLayout(spacing: 8))
            layout {
                FlatPiece(day.kind).frame(height: 44)
                VStack(alignment: textSize.isAccessibilitySize ? .center : .leading, spacing: 0) {
                    name
                    if let minutes = day.minutes { Text("\(minutes) min").foregroundStyle(.secondary) }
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
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity)
        .scenePadding(.horizontal)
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
