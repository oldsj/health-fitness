import SwiftUI

/// S4. The same screen on both devices.
struct LastNightView: View {
    @Environment(ProbeModel.self) private var model
    @State private var night: HealthReader.LastNight?
    @State private var back: HealthReader.HowFarBack?
    @State private var locked: Bool?
    @State private var problem: String?

    var body: some View {
        List {
            Todo("Open this when you wake up. On the watch first, before you unlock the phone.")
            if let problem {
                Verdict.no(problem)
            } else if let night {
                if night.isComplete {
                    Verdict.yes("Last night is on this device")
                } else {
                    Verdict.no("Something is missing. Try again in 15 minutes")
                }
                LabeledContent("Sleep parts", value: "\(night.sleepSegments)")
                LabeledContent("Heart rates asleep", value: "\(night.heartRates)")
                LabeledContent("Beat series asleep", value: "\(night.beatSeries)")
                LabeledContent("HRV values asleep", value: "\(night.hrvValues)")
                if let ended = night.sleepEnded {
                    LabeledContent("Sleep ended", value: "\(howLong(since: ended)) ago")
                }
                if let newest = night.newestHeartRate {
                    LabeledContent("Newest heart rate", value: "\(howLong(since: newest)) ago")
                }
                LabeledContent("Phone locked", value: locked.map { $0 ? "Yes" : "No" } ?? "Can't tell")
            }
            if let back {
                LabeledContent(
                    "Data goes back", value: back.oldestSample.map { howLong(since: $0) } ?? "None")
                LabeledContent("System limit", value: limit(back.systemLimit))
                LabeledContent(
                    "You shared", value: back.sharedFrom.map { howLong(since: $0) } ?? "All, or none")
            }
            BigButton("Check again") { await check() }
        }
        .navigationTitle("S4 Last night")
        .task { await check() }
    }

    private func limit(_ date: Date) -> String {
        date < Date(timeIntervalSinceNow: -20 * 365 * 24 * 3600) ? "None" : howLong(since: date)
    }

    private func check() async {
        locked = await Platform.isPhoneLocked(model.connection)
        let phone = locked.map { $0 ? "phone locked" : "phone unlocked" } ?? "phone lock not known"
        do {
            let found = try await model.health.lastNight()
            night = found
            back = try await model.health.howFarBack()
            problem = nil
            func word(_ count: Int) -> String { count > 0 ? "yes" : "no" }
            let reach = back?.oldestSample.map { "data goes back \(howLong(since: $0))" } ?? "no older data"
            model.record(
                "S4",
                "sleep \(word(found.sleepSegments)), heart rate \(word(found.heartRates)), "
                    + "beats \(word(found.beatSeries)), HRV \(word(found.hrvValues)), \(phone), \(reach)")
        } catch {
            problem = plainWords(error)
            model.record("S4", "could not read: \(plainWords(error)), \(phone)")
        }
    }
}
