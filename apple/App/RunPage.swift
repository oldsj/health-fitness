import AppLogic
import Charts
import Core
import Design
import Store
import SwiftUI

/// On a day with two runs the start times tell them apart.
struct RunsOnDay: View {
    let weekday: Weekday
    @Environment(AppModel.self) private var model

    var body: some View {
        let runs = model.known.weekRuns.filter { $0.run.day.weekday == weekday.rawValue }
        if runs.count == 1, let run = runs.first {
            RunPage(run: run)
        } else {
            ScrollView {
                VStack { RunLinks(runs: runs) }.padding(22)
            }
            .navigationTitle(weekday.name)
        }
    }
}

struct RunLinks: View {
    let runs: [FinishedRun]
    @Environment(AppModel.self) private var model

    var body: some View {
        ForEach(runs) { run in
            NavigationLink {
                RunPage(run: run)
            } label: {
                HStack {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(run.title).font(.headline)
                        let unit = model.week?.distanceUnit ?? .km
                        Text(
                            [run.start, run.km.map { unit.distance($0) }, duration(run.seconds)]
                                .compactMap(\.self).joined(separator: " · ")
                        )
                        .foregroundStyle(.quietText)
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right").imageScale(.small).accessibilityHidden(true)
                }
                .multilineTextAlignment(.leading)
                .frame(minHeight: 52)
                .contentShape(.rect)
                .accessibilityElement(children: .combine)
            }
            .buttonStyle(.plain)
        }
    }
}

extension FinishedRun {
    fileprivate var start: String {
        var style = Date.FormatStyle.dateTime.hour().minute()
        style.timeZone = timeZone
        return run.start.formatted(style)
    }

    fileprivate var title: String {
        switch run.kind {
        case .quality: "Quality run"
        case .long: "Long run"
        case .easy: "Easy run"
        case .race: "Race"
        case nil: indoor.map { $0 ? "Indoor run" : "Outdoor run" } ?? "Run"
        }
    }

    fileprivate var piece: PieceKind {
        switch run.kind {
        case .quality, .race: .hardRun
        case .long: .longRun
        default: .easyRun
        }
    }

    fileprivate var outcome: String? {
        switch ending {
        case .feltWrong: return "You stopped because something felt wrong."
        case .early: return "You ended the run early."
        case .lost: return "The watch stopped recording before the end."
        default: break
        }
        let fast = parts.filter { $0.role == .hard || $0.role == .quick }
        if !fast.isEmpty {
            let done = fast.count { $0.result == .done }
            let skipped = fast.count { $0.result == .skipped }
            let added = fast.count { $0.result == .added }
            let short = fast.count { $0.result == .short }
            return [
                counted(done, "repeat") + " done", skipped > 0 ? "\(skipped) skipped" : nil,
                added > 0 ? "\(added) added" : nil, short > 0 ? "\(short) cut short" : nil,
            ].compactMap(\.self).joined(separator: ", ") + "."
        }
        if parts.contains(where: { $0.result == .skipped }) { return "You skipped part of the run." }
        if parts.contains(where: { $0.result == .short }) { return "You cut a part short." }
        return nil
    }

    fileprivate var summary: String {
        if let outcome { return outcome }
        if let averageHR { return "Your heart rate averaged \(Int(averageHR.rounded())) bpm." }
        if ending == .done { return "You finished the run." }
        return "Recorded in Apple Health."
    }
}

private func duration(_ seconds: Double) -> String {
    let value = Int(seconds.rounded())
    guard value >= 3600 else { return clock(value) }
    return "\(value / 3600):" + (value % 3600 < 600 ? "0" : "") + clock(value % 3600)
}

extension Profile.DistanceUnit {
    fileprivate func distance(_ km: Double) -> String {
        "\(value(ofKm: km).formatted(.number.precision(.fractionLength(2)))) \(symbol)"
    }

    fileprivate func pace(_ perKm: Double) -> String { duration(perKm * km(from: 1)) }
}

struct RunPage: View {
    let run: FinishedRun
    @Environment(AppModel.self) private var model
    @Environment(\.horizontalSizeClass) private var width
    @Environment(\.dynamicTypeSize) private var size
    @State private var readings: RunReadings?
    @State private var position: String?

    private var unit: Profile.DistanceUnit { model.week?.distanceUnit ?? .km }
    private var wide: Bool { width == .regular && !size.isAccessibilitySize }
    private var splits: [RunSession.Split] {
        let saved = run.splits(each: unit.km(from: 1))
        return saved.isEmpty ? readings?.splits ?? [] : saved
    }

    var body: some View {
        let splits = splits
        ScrollView {
            VStack(alignment: .leading, spacing: 26) {
                header
                let layout =
                    wide
                    ? AnyLayout(HStackLayout(alignment: .top, spacing: 32))
                    : AnyLayout(VStackLayout(alignment: .leading, spacing: 26))
                layout {
                    if !run.parts.isEmpty || readings?.pulse.isEmpty == false {
                        VStack(alignment: .leading, spacing: 26) {
                            if !run.parts.isEmpty { parts }
                            if let pulse = readings?.pulse, !pulse.isEmpty {
                                HeartOverRun(pulse: pulse, color: run.piece.chartMark)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    if !splits.isEmpty { splitRows(splits) }
                }
            }
            .padding(.horizontal, 22)
            .padding(.vertical, 18)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .scrollPosition(id: $position, anchor: .top)
        .background(.paper)
        .foregroundStyle(.mainText)
        .navigationTitle(run.run.day.text() + " · " + run.start)
        .navigationBarTitleDisplayMode(.inline)
        .task(id: run.workoutID) {
            readings = nil
            #if DEBUG
                if TestData.isInvented { return }
            #endif
            readings = try? await RunReadings.read(run, each: unit.km(from: 1))
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(run.title)
                        .font(.system(.largeTitle, weight: .heavy).width(.expanded))
                        .tracking(-0.8).accessibilityAddTraits(.isHeader)
                    Text(run.summary).font(.headline)
                }
                Spacer(minLength: 0)
                if !size.isAccessibilitySize {
                    let weekday = Weekday(rawValue: run.run.day.weekday)!
                    PieceView(DayPiece(weekday, run.piece, state: .done))
                        .frame(width: wide ? 96 : 74).accessibilityHidden(true)
                }
            }
            ForEach(model.known.spots.filter { run.soreSpots.contains($0.id) }) { spot in
                Text("You said your \(spot.name) was sore during the run.").font(.body)
            }
            Divider()
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .top, spacing: 12) { numbers }
                VStack(alignment: .leading, spacing: 14) { numbers }
            }
            if let hr = run.averageHR, run.outcome != nil {
                Text("Average heart rate \(Int(hr.rounded())) bpm").foregroundStyle(.quietText)
            }
            Divider()
        }
    }

    @ViewBuilder private var numbers: some View {
        if let km = run.km {
            number(
                "Distance, \(unit.symbol)",
                unit.value(ofKm: km).formatted(.number.precision(.fractionLength(2))))
        }
        if run.seconds > 0 {
            number(run.activeSeconds == nil ? "Elapsed" : "Time", duration(run.seconds))
                .accessibilityLabel(run.activeSeconds == nil ? "Elapsed time" : "Time")
                .accessibilityValue(Duration.seconds(run.seconds.rounded()).formatted(.units()))
        }
        if let pace = run.pace {
            number("Pace /\(unit.symbol)", unit.pace(pace))
                .accessibilityLabel("Pace per \(unit == .km ? "kilometer" : "mile")")
                .accessibilityValue(Duration.seconds((pace * unit.km(from: 1)).rounded()).formatted(.units()))
        }
    }

    private func number(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label).font(.subheadline).foregroundStyle(.quietText)
            Text(value).font(wide ? .largeTitle.bold() : .title.bold()).monospacedDigit()
                .lineLimit(1).minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private var parts: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Parts").sectionHeading()
            RunShape(parts: run.parts, kind: run.piece).padding(.vertical, 14)
            ForEach(Array(run.parts.enumerated()), id: \.offset) { index, part in
                let distance = part.km.flatMap { $0 > 0 ? unit.distance($0) : nil }
                let title = [part.name, distance].compactMap(\.self).joined(separator: " · ")
                detail(title, note: part.target.map(target), value: result(part), extra: measures(part))
                    .id("part\(index)")
            }
        }
        .scrollTargetLayout()
    }

    private func target(_ target: RunSession.Target) -> String {
        switch target {
        case .feel: "By feel"
        case .heartRate(let limit): "Up to \(limit) bpm"
        case .pace(let fast, let slow):
            "Target \(unit.pace(Double(fast)))–\(unit.pace(Double(slow))) /\(unit.symbol)"
        }
    }

    private func result(_ part: RunSession.Part) -> String {
        let time = part.seconds > 0 ? duration(part.seconds) : nil
        return [part.change, time].compactMap(\.self).joined(separator: " · ")
    }

    private func measures(_ part: RunSession.Part) -> String? {
        var items: [String] = []
        if let km = part.km, km > 0, part.seconds > 0 {
            items.append(unit.pace(part.seconds / km) + " /\(unit.symbol)")
        }
        if let hr = part.avgHR { items.append("\(Int(hr.rounded())) bpm") }
        return items.isEmpty ? nil : items.joined(separator: " · ")
    }

    private func splitRows(_ splits: [RunSession.Split]) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Splits").sectionHeading()
            ForEach(Array(splits.enumerated()), id: \.offset) { index, split in
                let whole = abs(unit.value(ofKm: split.km) - 1) < 0.00001
                let name = unit == .km ? "Kilometer" : "Mile"
                let label = whole ? "\(name) \(index + 1)" : "Last \(unit.distance(split.km))"
                let pace =
                    !whole && split.km > 0 ? unit.pace(split.seconds / split.km) + " /\(unit.symbol)" : nil
                detail(
                    label, note: split.avgHR.map { "\(Int($0.rounded())) bpm" },
                    value: duration(split.seconds), extra: pace
                )
                .id("split\(index)")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .scrollTargetLayout()
    }

    private func detail(_ title: String, note: String?, value: String, extra: String?) -> some View {
        let stack = size.isAccessibilitySize
        let layout =
            stack
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
            : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 8))
        return VStack(spacing: 0) {
            layout {
                VStack(alignment: .leading, spacing: 4) {
                    Text(title).font(.headline)
                    if let note { Text(note).font(.subheadline).foregroundStyle(.quietText) }
                }
                if !stack { Spacer(minLength: 0) }
                VStack(alignment: stack ? .leading : .trailing, spacing: 4) {
                    Text(value).font(.headline)
                    if let extra { Text(extra).font(.subheadline).foregroundStyle(.quietText) }
                }
                .multilineTextAlignment(stack ? .leading : .trailing)
                .monospacedDigit()
            }
            .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
            .padding(.vertical, 6)
            Divider()
        }
        .accessibilityElement(children: .combine)
    }
}

extension Text {
    fileprivate func sectionHeading() -> some View {
        font(.title2.weight(.heavy)).accessibilityAddTraits(.isHeader)
    }
}

extension RunSession.Part {
    fileprivate var name: String {
        let roleName: String =
            switch role {
            case .warmUp: "Warm-up"
            case .hard: "Hard"
            case .quick: "Quick"
            case .recovery: "Recovery"
            case .run: "Run"
            case .walk: "Walk"
            case .coolDown: "Cool-down"
            }
        return roleName + (number.map { " \($0)" } ?? "")
    }

    fileprivate var change: String? {
        switch result {
        case .done: nil
        case .short: "Ended early"
        case .added: "Added"
        case .skipped: "Skipped"
        }
    }

    fileprivate var height: Double {
        switch role {
        case .hard: 1
        case .quick: 0.85
        case .run: 0.55
        case .warmUp, .coolDown: 0.4
        case .recovery: 0.3
        case .walk: 0.2
        }
    }
}

/// Time goes from left to right. The tops distinguish hard work, running and recovery even without color.
/// A skipped step has a tick where it ended, never the width it was meant to have.
private struct RunShape: View {
    let parts: [RunSession.Part]
    let kind: PieceKind

    var body: some View {
        Canvas { context, size in
            let total = parts.reduce(0) { $0 + $1.seconds }
            guard total > 0 else { return }
            var x = 0.0
            for part in parts {
                let width = size.width * part.seconds / total
                let height = size.height * part.height
                let rect = CGRect(
                    x: x, y: size.height - height, width: max(0, width - min(width / 5, 2)), height: height)
                let color: PieceKind =
                    switch part.role {
                    case .hard, .quick: .hardRun
                    case .walk: .walk
                    case .run: kind
                    default: .easyRun
                    }
                if width > 0 {
                    let path = Path(roundedRect: rect, cornerRadius: min(5, width / 4))
                    context.fill(path, with: .color(color.color))
                    context.stroke(path, with: .color(color.ink.opacity(0.55)), lineWidth: 1)
                }
                x += width
                if part.result == .skipped {
                    var tick = Path()
                    tick.move(to: CGPoint(x: x, y: 0))
                    tick.addLine(to: CGPoint(x: x, y: size.height))
                    context.stroke(
                        tick, with: .style(.mainText), style: StrokeStyle(lineWidth: 2, dash: [4, 3]))
                }
            }
        }
        .frame(height: 72)
        .accessibilityElement()
        .accessibilityLabel(
            parts.map { part in
                [part.name, part.change, "\(Int(part.seconds.rounded())) seconds"].compactMap(\.self)
                    .joined(separator: ", ")
            }.joined(separator: ". "))
    }
}

private struct HeartOverRun: View {
    let pulse: [RunReadings.Pulse]
    let color: SurfaceStyle
    @State private var selected: Int?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Heart rate").sectionHeading()
            let point = pulse.first { $0.minute == selected }
            Text(
                point.map { "Minute \($0.minute) · \($0.bpm) bpm" }
                    ?? "Average heart rate each minute, in bpm."
            )
            .font(.subheadline).foregroundStyle(.quietText)
            Chart(pulse) { reading in
                PointMark(x: .value("Minute", reading.minute), y: .value("Beats per minute", reading.bpm))
                    .symbolSize(selected == reading.minute ? 100 : 40)
                    .foregroundStyle(selected == reading.minute ? .mainText : color)
                    .accessibilityLabel("Minute \(reading.minute)")
                    .accessibilityValue("\(reading.bpm) beats per minute")
            }
            .chartXSelection(value: $selected)
            .chartYScale(domain: .automatic(includesZero: false))
            .frame(height: 138)
            DisclosureGroup("By minute") {
                ForEach(pulse) { reading in
                    LabeledContent("Minute \(reading.minute)", value: "\(reading.bpm) bpm")
                        .monospacedDigit().frame(minHeight: 52)
                }
            }
            .frame(minHeight: 44)
        }
    }
}
