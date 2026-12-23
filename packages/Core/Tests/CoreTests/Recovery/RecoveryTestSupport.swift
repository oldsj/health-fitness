import Foundation

@testable import Core

let watch = SampleSource(id: "com.example.watch", isWatch: true)
let phone = SampleSource(id: "com.example.phone", isWatch: false)

let newYork = "America/New_York"
let tokyo = "Asia/Tokyo"

func day(_ text: String) -> LocalDate { LocalDate(text)! }

/// Reads `yyyy-mm-dd hh:mm` as local time in a zone.
func at(_ text: String, _ zone: String = newYork) -> Date {
    let parts = text.split { "- :".contains($0) }.map { Int($0)! }
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: zone)!
    return calendar.date(
        from: DateComponents(
            year: parts[0], month: parts[1], day: parts[2], hour: parts[3], minute: parts[4]))!
}

func asleep(
    _ start: String, _ end: String, _ zone: String = newYork, by source: SampleSource = watch,
    stage: SleepStage = .core
) -> SleepSegment {
    SleepSegment(
        source: source, stage: stage, start: at(start, zone), end: at(end, zone),
        timeZone: TimeZone(identifier: zone)!)
}

/// Beats whose intervals go back and forth, so every difference is `change` ms.
func steadyBeats(from start: Date, change: Double, by source: SampleSource = watch) -> BeatSeries {
    beats(from: start, by: source, (0..<20).map { $0.isMultiple(of: 2) ? 1_000 : 1_000 + change })
}

func beats(from start: Date = at("2026-02-03 02:00"), by source: SampleSource = watch, _ ms: [Double])
    -> BeatSeries
{
    var beats = [Beat(time: 0)]
    for interval in ms { beats.append(Beat(time: beats[beats.count - 1].time + interval / 1_000)) }
    return BeatSeries(source: source, start: start, beats: beats)
}

/// One night a day for the days before 2026-02-20, the latest first.
func pastNights(_ count: Int, _ values: (Int) -> (rmssd: Double?, sdnn: Double?, heartRate: Double?))
    -> [NightValues]
{
    (0..<count).map { index in
        let value = values(index)
        let noon = at("2026-02-19 12:00").addingTimeInterval(Double(-index) * 86_400)
        let date = LocalMoment(noon, in: TimeZone(identifier: newYork)!)!.day
        return NightValues(
            day: date, hoursAsleep: 7.5, rmssd: value.rmssd, sdnn: value.sdnn,
            sleepingHeartRate: value.heartRate)
    }
}

let today = day("2026-02-20")

func lastNight(
    rmssd: Double? = nil, sdnn: Double? = nil, heartRate: Double? = nil, hours: Double = 7.5
) -> NightValues {
    NightValues(
        day: today, hoursAsleep: hours, rmssd: rmssd, sdnn: sdnn, sleepingHeartRate: heartRate)
}
