import AppLogic
import Charts
import Core
import Design
import SwiftUI

/// What last night says, compared only with the user's own nights. On Body and as a page of its own.
struct RecoveryRows: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openURL) private var openURL

    /// A night with one or two readings says little.
    private var fewReadings: String {
        guard let count = model.local.health.nights?.hrvReadings(on: model.known.today),
            (1...2).contains(count)
        else { return "" }
        return count == 1 ? " Last night it had only 1 reading." : " Last night it had only 2 readings."
    }

    var body: some View {
        if let report = model.pick.facts.recovery {
            Section("Recovery") {
                Headline(report: report)
                let nights = model.known.lastRecoveries
                // A chart needs three.
                if nights.count(where: { $0.score != nil }) >= 3 {
                    ScoreChart(nights: nights)
                    NavigationLink("Night by night") { NightsScreen(nights: nights) }
                }
            }
            Section {
                ForEach(model.known.nightParts, id: \.kind) { part in
                    if part.kind.isHRV, let apples = model.known.appleHRV {
                        PartRow(
                            part: part, trend: report.trend,
                            note: "From beat to beat. Your score uses this one." + fewReadings)
                        PartRow(
                            part: apples, name: "Apple's HRV",
                            note: """
                                The one to compare with Apple Health and other apps. Your score doesn't use it.
                                """)
                    } else {
                        PartRow(part: part, trend: part.kind.isHRV ? report.trend : nil)
                    }
                }
                LastSleep(nights: model.known.lastSleep, today: model.known.today)
            }
        } else if model.hasHealthQuestion || model.isReadingNights {
            Section("Recovery") { AskForNights() }
        } else {
            Section {
                Text("No sleep found. Check permissions.").font(.headline)
                Button("Open Settings") { openURL(URL(string: UIApplication.openSettingsURLString)!) }
            } header: {
                Text("Recovery")
            } footer: {
                Text(
                    """
                    In the Health app, tap your picture, then Apps. Health never tells an app whether it may \
                    read, so this can also mean that no nights were recorded. A score needs 14 of them.
                    """)
            }
        }
    }
}

/// The same on a page of its own, from Today.
struct RecoveryScreen: View {
    var body: some View {
        List { RecoveryRows() }
            .navigationTitle("Recovery")
            .navigationBarTitleDisplayMode(.inline)
    }
}

/// For someone who set the app up before it read sleep. Without the question, reading is an error.
struct AskForNights: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if model.hasHealthQuestion {
                Text("Last night can count too").font(.headline)
                Text(
                    """
                    The app can now read how you sleep, with your heart rate and its variability at night. Low \
                    recovery then makes a day easier.\(model.whereHealthGoes)
                    """)
                Text("Choose all data, not only the last 30 days.")
                Button("Continue") { Task { await model.readHealth(asking: true) } }
                    .buttonStyle(.main)
                    .disabled(model.reading != nil)
            } else {
                ProgressView(value: model.reading ?? 1) { Text("Reading your last nights, newest first") }
            }
        }
        .padding(.vertical, 4)
    }
}

/// The score with its word, or what stands in its place, and one sentence.
private struct Headline: View {
    let report: RecoveryReport
    @Environment(\.dynamicTypeSize) private var size

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let score = report.score {
                let layout =
                    size.isAccessibilitySize
                    ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2))
                    : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 12))
                layout {
                    Text(score.value, format: .number)
                        .font(.system(.largeTitle, weight: .heavy).width(.expanded))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(score.band.name).font(.title3.weight(.bold))
                        ForEach(score.notes, id: \.self) {
                            Text($0).font(.subheadline).foregroundStyle(.quietText)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            } else {
                Text(report.title).font(.title3.weight(.bold))
            }
            ForEach(report.sentences, id: \.self) { Text($0) }
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
    }
}

/// The score of each night as a dot. The gray band is "Low".
private struct ScoreChart: View {
    let nights: [RecoveryReport]
    @State private var touched: Int?
    @ScaledMetric(relativeTo: .caption) private var height = 170.0
    @Environment(AppModel.self) private var model

    private var config: RecoveryConfig { model.known.config.recovery }
    private var shown: (index: Int, score: RecoveryScore)? {
        let index = touched.map { min(max($0, 0), nights.count - 1) } ?? nights.count - 1
        return nights[index].score.map { (index, $0) }
    }

    var body: some View {
        Chart {
            RectangleMark(
                yStart: .value("Low from", config.lowFrom), yEnd: .value("Low to", config.readyFrom)
            )
            .foregroundStyle(.quietText.opacity(0.14))
            .accessibilityHidden(true)
            ForEach(Array(nights.enumerated()), id: \.offset) { index, night in
                if let score = night.score {
                    PointMark(x: .value("Night", index), y: .value("Recovery", score.value))
                        .symbol {
                            Circle()
                                .fill(index == shown?.index ? SurfaceStyle.mainText : .quietText)
                                .stroke(Color(.secondarySystemGroupedBackground), lineWidth: 2)
                                .frame(width: index == shown?.index ? 15 : 11)
                        }
                        .annotation(position: .top, spacing: 2) {
                            if index == shown?.index {
                                Text(score.value, format: .number).font(.caption.weight(.bold))
                            }
                        }
                        .accessibilityLabel(night.day.text())
                        .accessibilityValue("\(score.value), \(score.band.name)")
                }
            }
        }
        .chartXScale(domain: -0.5...Double(nights.count) - 0.5)
        .chartYScale(domain: 0...100)
        .chartXSelection(value: $touched)
        .chartXAxis {
            AxisMarks(values: [0, nights.count - 1]) { mark in
                AxisValueLabel(anchor: mark.index == 0 ? .topLeading : .topTrailing) {
                    Text(mark.index == 0 ? nights[0].day.text() : "Today").foregroundStyle(.quietText)
                }
            }
        }
        .chartYAxis {
            AxisMarks(position: .leading, values: [0, config.lowFrom, config.readyFrom, 100]) {
                AxisGridLine()
                AxisValueLabel().foregroundStyle(.quietText)
            }
            AxisMarks(position: .trailing, values: bands.map(\.middle)) { mark in
                AxisValueLabel { Text(bands[mark.index].name).foregroundStyle(.quietText) }
            }
        }
        .frame(height: height)
        .padding(.vertical, 8)
        // The words beside it would push the dots together. The list has every value.
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
    }

    private var bands: [(name: String, middle: Int)] {
        [
            (RecoveryBand.veryLow.name, config.lowFrom / 2),
            (RecoveryBand.low.name, (config.lowFrom + config.readyFrom) / 2),
            (RecoveryBand.ready.name, (config.readyFrom + 100) / 2),
        ]
    }
}

/// Every value of the chart, the newest first.
private struct NightsScreen: View {
    let nights: [RecoveryReport]

    var body: some View {
        List(nights.reversed(), id: \.day) { night in
            LabeledContent {
                Text(night.title)
            } label: {
                Text(night.day.text())
                if let hours = night.hoursAsleep { Text("Slept \(hoursAndMinutes(hours))") }
                if night.missedSleep { Text("Not the whole night was recorded") }
            }
        }
        .navigationTitle("Night by night")
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// One of the three parts, on a track with the user's usual range.
private struct PartRow: View {
    let part: NightPart
    var trend: HRVTrend?
    var name: String?
    var note: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            LabeledContent {
                Text(part.value.map(part.kind.text) ?? "Not known").font(.headline)
            } label: {
                Text(name ?? part.kind.name).font(.headline).foregroundStyle(.mainText)
            }
            if let note { Text(note).font(.subheadline).foregroundStyle(.quietText) }
            if let usual = part.usual {
                if let value = part.value { Track(value: value, usual: usual) }
                Text("Usually \(part.kind.text(usual))").font(.subheadline).foregroundStyle(.quietText)
            }
            if let trend {
                Text(
                    """
                    Average of the last \(trend.nights) nights: \(part.kind.text(exp(trend.average))), \
                    \(trend.isLow ? "low for a whole week" : "about as usual")
                    """
                )
                .font(.subheadline)
                .foregroundStyle(.quietText)
            }
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
    }
}

/// The thick part is the usual range. A value far outside it stops at the end.
private struct Track: View {
    let value: Double
    let usual: ClosedRange<Double>

    var body: some View {
        GeometryReader { frame in
            let width = frame.size.width
            let share = (value - usual.lowerBound) / (usual.upperBound - usual.lowerBound)
            ZStack(alignment: .leading) {
                Capsule().fill(.quietText.opacity(0.18)).frame(height: 6)
                Capsule().fill(.quietText.opacity(0.55)).frame(width: 0.44 * width, height: 6)
                    .offset(x: 0.28 * width)
                Circle().fill(.mainText).stroke(Color(.secondarySystemGroupedBackground), lineWidth: 2).frame(
                    width: 16
                )
                .offset(x: min(max((0.28 + 0.44 * share) * width, 8), width - 8) - 8)
            }
            .frame(maxHeight: .infinity)
        }
        .frame(height: 20)
        .accessibilityHidden(true)
    }
}

/// Last night and the three before it, which the sleep part of the score is made of.
private struct LastSleep: View {
    let nights: [(day: LocalDate, hours: Double?)]
    let today: LocalDate

    var body: some View {
        DisclosureGroup("Sleep of the last four nights") {
            ForEach(nights, id: \.day) { night in
                LabeledContent(
                    night.day == today ? "Last night" : "The night to \(night.day.name(on: today))",
                    value: night.hours.map(hoursAndMinutes) ?? "Not known")
            }
        }
    }
}

// MARK: Words

/// "7 h 20 min"
func hoursAndMinutes(_ hours: Double) -> String {
    let minutes = Int((hours * 60).rounded())
    return minutes < 60 ? "\(minutes) min" : "\(minutes / 60) h \(minutes % 60) min"
}

extension RecoveryBand {
    var name: String {
        switch self {
        case .ready: "Ready"
        case .low: "Low"
        case .veryLow: "Very low"
        }
    }
}

extension NightPart.Kind {
    var isHRV: Bool { if case .hrv = self { true } else { false } }

    var name: String {
        switch self {
        case .hrv: "Heart rate variability"
        case .heartRate: "Sleeping heart rate"
        case .sleep: "Sleep"
        }
    }

    func text(_ value: Double) -> String {
        switch self {
        case .hrv: "\(Int(value.rounded())) ms"
        case .heartRate: "\(Int(value.rounded())) a minute"
        case .sleep: hoursAndMinutes(value)
        }
    }

    /// "38 to 53 ms"
    func text(_ range: ClosedRange<Double>) -> String {
        guard self != .sleep else { return "\(text(range.lowerBound)) to \(text(range.upperBound))" }
        return "\(Int(range.lowerBound.rounded())) to \(text(range.upperBound))"
    }
}

extension RecoveryScore {
    /// Small, beside the word.
    fileprivate var notes: [String] {
        var notes: [String] = []
        if isPartial {
            notes.append(
                heartBand == nil
                    ? "Partial, only from sleep"
                    : hrv == nil ? "Partial, without heart rate variability" : "Partial, without heart rate")
        }
        if isProvisional { notes.append("Still learning what is usual for you") }
        return notes.isEmpty ? ["A usual night is about 70"] : notes
    }

    /// Why it is what it is.
    fileprivate var sentence: String {
        if isLowFromSleep {
            return shortNights == 1
                ? "One of the last four nights was short, and that's why."
                : "\(shortNights) of the last four nights were short, and that's why."
        }
        // One standard deviation is where the usual range on the track ends.
        var causes: [String] = []
        if let hrv, hrv.z <= -1 { causes.append("your heart rate variability was lower than usual") }
        if let heartRate, heartRate.z <= -1 { causes.append("your heart beat faster than usual") }
        if let sleep, sleep.z <= -1 { causes.append("you've slept less than usual") }
        guard causes.isEmpty else {
            return causes.formatted(.list(type: .and)).capitalizedFirst + "."
        }
        return band == .ready
            ? "Last night was about as usual for you." : "Last night was a little below usual."
    }
}

extension RecoveryReport {
    /// "72, Ready", or what stands in place of a score.
    var title: String {
        switch status {
        case .scored(let score): "\(score.value), \(score.band.name)"
        case .waiting: "Not here yet"
        case .calibrating(let nights): "\(nights) of 14 nights"
        case .noNight: "No sleep recorded"
        case .noReadings: "No score"
        }
    }

    fileprivate var sentences: [String] {
        var lines: [String] = []
        switch status {
        case .scored(let score): lines.append(score.sentence)
        case .waiting: lines.append("Waiting for last night's sleep. Today may change once.")
        case .calibrating: lines.append("After 14 nights the app knows what is usual for you.")
        case .noNight: lines.append("Today goes by how you feel.")
        case .noReadings: lines.append("Not enough heart readings last night, so today goes by how you feel.")
        }
        if missedSleep { lines.append("Your watch didn't record the whole night.") }
        return lines
    }

    /// The small line on Today. `nil` if there is nothing to say yet.
    var line: String? {
        if missedSleep { return "Your watch didn't record the whole night." }
        switch status {
        case .waiting: return "Waiting for last night's sleep. This may change once."
        case .noNight: return "No sleep recorded last night."
        default: return hoursAsleep.map { "Slept \(hoursAndMinutes($0))" }
        }
    }

    /// Beside "Sleep" on Today.
    var sleepWords: String {
        hoursAsleep.map(hoursAndMinutes)
            ?? (missedSleep
                ? "Your watch didn't record the whole night"
                : status == .waiting ? "Not here yet" : "No sleep recorded last night")
    }
}
