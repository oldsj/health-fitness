import AppLogic
import Design
import SwiftUI

struct ScreenTitle: View {
    let text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text)
            .font(.system(.largeTitle, weight: .heavy).width(.expanded))
            .tracking(-0.8)
            .foregroundStyle(.mainText)
            .multilineTextAlignment(.center)
            .minimumScaleFactor(0.6)
            .accessibilityAddTraits(.isHeader)
    }
}

/// Why this is the pick, or what changed in the week. Always whole sentences.
struct Reason: View {
    let text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text)
            .font(.headline)
            .foregroundStyle(.mainText)
            .multilineTextAlignment(.center)
            .frame(maxWidth: 320)
    }
}

extension DayPiece {
    /// "Wednesday · 20 min"
    var line: String {
        var parts = [weekday.name]
        if let amount { parts.append(amount) }
        return parts.joined(separator: " · ")
    }

    /// "Easy run, 20 min, instead of quality run, today"
    var words: String {
        var parts = [name]
        if state != .skipped, let amount { parts.append(amount) }
        if let insteadOf = insteadOf { parts.append("instead of \(insteadOf.name.lowercased())") }
        switch state {
        case .planned: break
        case .today: parts.append("today")
        case .done: if kind != .rest { parts.append("done") }
        case .skipped: parts.append("no workout")
        }
        return parts.joined(separator: ", ")
    }
}

/// The days of a week as text. At the accessibility sizes the cells can't grow with it, so
/// this says everything the picture does.
struct DayLines: View {
    let week: WeekPiece
    let open: (DayPiece) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            ForEach(week.days) { day in
                Button {
                    open(day)
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(day.weekday.name).font(.headline).foregroundStyle(.mainText)
                        Text(day.words).foregroundStyle(.quietText)
                    }
                    .multilineTextAlignment(.leading)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(day.spoken)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// The picture of a week and, with very large text, its days in words. A tap on a day opens its
/// piece.
struct WeekPicture: View {
    let week: WeekPiece
    var hasList = false
    var select: ((DayPiece) -> Void)?
    @State private var opened: DayPiece?
    @State private var runDay: DayPiece?
    // The design demo has a picture but no database.
    @Environment(AppModel.self) private var model: AppModel?
    @Environment(\.dynamicTypeSize) private var textSize

    var body: some View {
        VStack(spacing: 30) {
            WeekView(week, onTap: open).accessibilityHidden(hasList || textSize.isAccessibilitySize)
            if !hasList, textSize.isAccessibilitySize { DayLines(week: week, open: open) }
        }
        .sheet(item: $opened) { DaySheet(day: $0) }
        .navigationDestination(item: $runDay) { RunsOnDay(weekday: $0.weekday) }
    }

    private func open(_ day: DayPiece) {
        if let select {
            select(day)
        } else if day.state == .done, [.easyRun, .hardRun, .longRun].contains(day.kind),
            model?.known.weekRuns.contains(where: { $0.run.day.weekday == day.weekday.rawValue }) == true
        {
            runDay = day
        } else {
            opened = day
        }
    }
}

/// One day of the week: its whole piece, and what the two layers under it are.
struct DaySheet: View {
    let day: DayPiece
    @Environment(\.dismiss) private var dismiss
    @Environment(AppModel.self) private var model: AppModel?

    var body: some View {
        let day = model?.picture().days.first { $0.weekday == self.day.weekday } ?? self.day
        NavigationStack {
            ScrollView {
                VStack(spacing: 0) {
                    ScreenTitle(day.weekday.name)
                    Text(day.words)
                        .foregroundStyle(.quietText)
                        .multilineTextAlignment(.center)
                        .padding(.top, 2)
                    PieceView(day).frame(maxWidth: 176).padding(.vertical, 18).accessibilityHidden(true)
                    if model != nil {
                        DayOptions(weekday: day.weekday).padding(.bottom, 18)
                    }
                    LayerKey()
                }
                .padding(.horizontal, 22)
                .frame(maxWidth: .infinity)
            }
            .padding(.vertical, 12)
            .scrollBounceBehavior(.basedOnSize)
            .background(.paper)
            .toolbar { Button(role: .close) { dismiss() } }
        }
        .presentationDetents([.large])
    }
}

/// Keep both parts in the same view tree through a fold, including any links and edits.
struct TrainingColumns<First: View, Second: View>: View {
    @ViewBuilder let first: First
    @ViewBuilder let second: Second
    @Environment(\.horizontalSizeClass) private var width
    @Environment(\.dynamicTypeSize) private var size

    var body: some View {
        let wide = width == .regular && !size.isAccessibilitySize
        let layout =
            wide
            ? AnyLayout(HStackLayout(alignment: .top, spacing: 32))
            : AnyLayout(VStackLayout(alignment: .leading, spacing: 24))
        layout {
            first.frame(maxWidth: .infinity, alignment: .leading)
            second.frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

extension Text {
    func sectionHeading() -> some View {
        font(.title2.weight(.heavy)).accessibilityAddTraits(.isHeader)
    }
}

/// The same face as a day in the week, small enough for a single row.
struct DayBadge: View {
    let kind: PieceKind

    var body: some View {
        IconShape(kind).fill(kind.ink)
            .frame(width: 19, height: 19)
            .frame(width: 34, height: 38)
            .background(kind.color, in: BadgeShape())
            .accessibilityHidden(true)
    }
}

struct BadgeShape: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.midX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.height * 0.25))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.height * 0.75))
        path.addLine(to: CGPoint(x: rect.midX, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.height * 0.75))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.height * 0.25))
        path.closeSubpath()
        return path
    }
}
