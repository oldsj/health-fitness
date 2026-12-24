import Design
import SwiftUI

/// Today on the watch: the piece with its name and minutes, why, and Start. After the
/// workout, the place that the piece lands in.
struct TodayScreen: View {
    let day: DayPiece
    /// One sentence, as on the phone.
    let reason: String
    /// The workout is saved: show the place, still open.
    let isSaved: Bool
    /// Then set this inside `withAnimation(.pieceDrop)`.
    let isIn: Bool
    /// Nil for a workout that this app doesn't start, such as a ride.
    let start: (() -> Void)?

    @Environment(\.dynamicTypeSize) private var textSize

    var body: some View {
        // On the smallest watch, and with large text, it scrolls.
        ViewThatFits(in: .vertical) {
            page(FlatPlace(day: day, isIn: isIn || day.state == .done).frame(minHeight: 56, maxHeight: 110))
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
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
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
            if let start {
                Button(action: start) {
                    Text("Start").fontWeight(.semibold).foregroundStyle(day.kind.ink)
                }
                .buttonStyle(.borderedProminent)
                .tint(day.kind.color)
            } else {
                Text("Start it in Workout").font(.footnote).foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity)
    }

    private var name: some View {
        Text(day.name)
            .font(.system(.headline, weight: .heavy).width(.expanded))
            .lineLimit(2)
            .minimumScaleFactor(0.7)
            .accessibilityAddTraits(.isHeader)
    }
}
