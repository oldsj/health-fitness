import AppLogic
import Core
import Design
import Store
import SwiftUI

/// Only saved values. Breathing and oxygen are full-day averages, unlike the three sleep readings.
private enum Measure: CaseIterable {
    case breathing, fitness, heart, variability, oxygen, wrist, sleep

    var name: String {
        switch self {
        case .breathing: "Breathing rate"
        case .fitness: "VO₂ max"
        case .heart: "Sleeping heart rate"
        case .variability: "HRV"
        case .oxygen: "Blood oxygen"
        case .wrist: "Wrist temperature"
        case .sleep: "Asleep"
        }
    }

    var unit: String {
        switch self {
        case .breathing: "/min"
        case .fitness: "mL/kg/min"
        case .heart: "bpm"
        case .variability: "ms"
        case .oxygen: "%"
        case .wrist: "°C"
        case .sleep: ""
        }
    }

    var color: PieceKind {
        switch self {
        case .breathing: .easyRun
        case .fitness, .sleep: .rest
        case .heart: .walk
        case .variability: .longRun
        case .oxygen: .ride
        case .wrist: .lift
        }
    }

    @ViewBuilder var icon: some View {
        switch self {
        case .breathing: Image(systemName: "lungs.fill")
        case .fitness: Image(systemName: "wind")
        case .heart: Image(systemName: "heart.fill")
        case .variability: Image(systemName: "waveform.path.ecg")
        case .oxygen: Image(systemName: "drop.fill")
        case .wrist: Image(systemName: "thermometer.medium")
        case .sleep: IconShape(Icon.sleep).frame(width: 17, height: 17)
        }
    }

    func number(_ value: Double) -> String {
        if self == .sleep {
            let minutes = Int((value * 60).rounded())
            return String(format: "%d:%02d", minutes / 60, minutes % 60)
        }
        let digits = self == .breathing || self == .fitness || self == .wrist ? 1 : 0
        return value.formatted(.number.precision(.fractionLength(digits)))
    }

    var dailyKey: String? {
        switch self {
        case .breathing: "RespiratoryRate"
        case .fitness: "VO2Max"
        case .oxygen: "OxygenSaturation"
        case .wrist: "AppleSleepingWristTemperature"
        case .heart, .variability, .sleep: nil
        }
    }

    func series(_ known: Known, days: [HealthDay]) -> [Sample] {
        if dailyKey != nil {
            return days.filter { $0.kind == dailyKey && $0.day.date <= known.today }
                .map { Sample(day: $0.day.date, value: $0.value) }
        }
        let useSDNN = known.nightParts.contains { $0.kind == .hrv(.sdnn) }
        return (known.nights ?? []).compactMap { night in
            let value: Double? =
                switch self {
                case .heart: night.sleepingHeartRate
                case .variability: useSDNN ? night.sdnn : night.rmssd
                case .sleep: night.hoursAsleep
                default: nil
                }
            return value.map { Sample(day: night.day, value: $0) }
        }
    }
}

private struct Sample {
    let day: LocalDate
    let value: Double
}

struct BodyReadings: View {
    @Environment(AppModel.self) private var model
    @State private var days: [HealthDay] = []

    private struct ReadingDate: Equatable {
        let today: LocalDate
        let progress: DayImport.Progress?
    }

    var body: some View {
        let today = model.known.today
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Measure.allCases, id: \.self) { measure in
                ReadingRow(measure: measure, samples: measure.series(model.known, days: days), today: today)
                Divider()
            }
            Text("30 days · 3 months for VO₂ max")
                .font(.footnote.weight(.medium)).foregroundStyle(.quietText).padding(.top, 12)
            Text("Breathing and blood oxygen are daily averages.")
                .font(.footnote).foregroundStyle(.quietText).padding(.top, 4)
        }
        .task(id: ReadingDate(today: today, progress: model.local.days)) {
            let saved = await model.away("Couldn’t read your measurements") { store in
                try store.read { reader in
                    try Measure.allCases.compactMap(\.dailyKey).flatMap { kind in
                        let dates = Day(today.adding(days: -60))...Day(today)
                        return try reader.healthDays(kind, days: kind == "VO2Max" ? nil : dates)
                    }
                }
            }
            if !Task.isCancelled { days = saved ?? [] }
        }
    }
}

private struct ReadingRow: View {
    let measure: Measure
    let samples: [Sample]
    let today: LocalDate
    @Environment(\.dynamicTypeSize) private var size

    private var current: Sample? {
        samples.last.flatMap { $0.day == today || measure == .fitness ? $0 : nil }
    }

    /// Middle 80% of the previous 60 days. A range doesn't exist until 14 readings do.
    private var usual: ClosedRange<Double>? {
        let values = samples.filter { $0.day < today && today.days(since: $0.day) <= 60 }.map(\.value)
            .sorted()
        guard values.count >= 14 else { return nil }
        let tail = values.count / 10
        return values[tail]...values[values.count - tail - 1]
    }

    private func description(_ range: ClosedRange<Double>?) -> String {
        guard let current else {
            return switch measure {
            case .fitness: "No estimate"
            case .oxygen, .breathing: "No reading today"
            default: "Not measured last night"
            }
        }
        if measure == .fitness { return current.day.longText() }
        guard let range else { return "No range yet" }
        if current.value > range.upperBound { return "Higher than usual" }
        if current.value < range.lowerBound { return "Lower than usual" }
        return "Usual"
    }

    var body: some View {
        let range = usual
        let span = measure == .fitness ? 90 : 30
        let points = samples.filter { today.days(since: $0.day) < span }
        HStack(spacing: 8) {
            measure.icon.font(.subheadline.bold()).foregroundStyle(measure.color.ink)
                .frame(width: 30, height: 34).background(measure.color.color, in: BadgeShape())
                .accessibilityHidden(true)
            let layout =
                size.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6))
                : AnyLayout(HStackLayout(spacing: 6))
            layout {
                VStack(alignment: .leading, spacing: 3) {
                    Text(measure.name).font(.subheadline.bold())
                    Text(description(range)).font(.caption).foregroundStyle(.quietText)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                VStack(alignment: size.isAccessibilitySize ? .leading : .trailing, spacing: 3) {
                    if let current {
                        HStack(alignment: .firstTextBaseline, spacing: 2) {
                            Text(
                                measure == .sleep
                                    ? hoursAndMinutes(current.value) : measure.number(current.value)
                            )
                            .font(.headline.bold())
                            if !measure.unit.isEmpty { Text(measure.unit).font(.caption.weight(.medium)) }
                        }
                        if let range {
                            Text("\(measure.number(range.lowerBound))–\(measure.number(range.upperBound))")
                                .font(.caption).foregroundStyle(.quietText)
                        }
                    } else {
                        Text("—").font(.headline)
                    }
                }
                .monospacedDigit()
            }
            if size <= .large {
                Trend(points: points, range: range, today: today, span: span, hasCurrent: current != nil)
                    .frame(width: 62, height: 24).accessibilityHidden(true)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(minHeight: 54)
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
    }
}

private struct Trend: View {
    let points: [Sample]
    let range: ClosedRange<Double>?
    let today: LocalDate
    let span: Int
    let hasCurrent: Bool

    var body: some View {
        Canvas { context, size in
            let values = points.map(\.value) + (range.map { [$0.lowerBound, $0.upperBound] } ?? [])
            guard let low = values.min(), let high = values.max() else { return }
            func y(_ value: Double) -> CGFloat {
                high == low ? size.height / 2 : 4 + (high - value) / (high - low) * (size.height - 8)
            }
            if let range {
                let band = CGRect(
                    x: 0, y: y(range.upperBound), width: size.width,
                    height: max(1, y(range.lowerBound) - y(range.upperBound)))
                context.fill(Path(roundedRect: band, cornerRadius: 2), with: .color(.secondary.opacity(0.16)))
            }
            var line = Path()
            var previous: LocalDate?
            for sample in points {
                let age = today.days(since: sample.day)
                let x = 4 + (size.width - 8) * (1 - Double(age) / Double(span - 1))
                let point = CGPoint(x: x, y: y(sample.value))
                if let previous, span == 90 || sample.day.days(since: previous) == 1 {
                    line.addLine(to: point)
                } else {
                    line.move(to: point)
                }
                previous = sample.day
                let radius: CGFloat = hasCurrent && sample.day == points.last?.day ? 3.5 : 0.9
                context.fill(
                    Path(
                        ellipseIn: CGRect(
                            x: x - radius, y: point.y - radius,
                            width: 2 * radius, height: 2 * radius)), with: .foreground)
            }
            context.stroke(line, with: .foreground, lineWidth: 1.5)
        }
    }
}
