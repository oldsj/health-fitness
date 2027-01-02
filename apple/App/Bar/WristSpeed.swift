import AppLogic
import Design
import Foundation
import Observation
import Store
import SwiftUI

/// The speed of the bar in one set, from the watch on the wrist. Always rough.
struct WristSpeed: Equatable, Sendable {
    /// On the way up, over all reps, in meters per second.
    let average: Double
}

/// Works out the speed from the file of one set. `nil` if it gives no number.
///
/// The calculation isn't joined yet, so for now that is always so.
///
/// - Parameters:
///   - motion: The file, as in `MotionFile`.
///   - reps: As logged. They are only compared, and never change.
nonisolated func wristSpeed(_ motion: Data, _ exercise: WristLift, reps: Int) -> WristSpeed? { nil }

/// The motion that came from the watch. The phone is its home.
@Observable @MainActor
final class WristMotionHome {
    private(set) var sets: Set<RecordID> = []
    private(set) var bytes = 0
    /// Before the first look nobody knows what is here.
    private(set) var isRead = false

    nonisolated private static let folder = MotionFolder(in: DataFolder.url)

    /// Away from the screen. One that the watch sent before it heard of the deletion goes here.
    func look(_ wish: MotionWish?) async {
        let here = await Task.detached(priority: .utility) {
            if let date = wish?.deletedAt { try? Self.folder.removeAll(until: date) }
            Self.folder.trim(to: MotionFolder.mostOnPhone)
            return (sets: Set(Self.folder.setsHere()), bytes: Self.folder.bytes)
        }.value
        (sets, bytes, isRead) = (here.sets, here.bytes, true)
    }

    func delete(until date: Date) throws {
        defer { (sets, bytes) = (Set(Self.folder.setsHere()), Self.folder.bytes) }
        try Self.folder.removeAll(until: date)
    }

    nonisolated static func speed(of set: RecordID, _ exercise: WristLift, reps: Int) async -> WristSpeed? {
        await Task.detached(priority: .userInitiated) {
            (try? Data(contentsOf: folder.file(of: set))).flatMap { wristSpeed($0, exercise, reps: reps) }
        }.value
    }
}

/// A done set whose speed can be worked out from the wrist.
struct LoggedWristSet: Identifiable {
    /// Of the set.
    let id: RecordID
    let exercise: WristLift
    let reps: Int
    /// "Squat, set 2 · 5 × 80 kg"
    let words: String
}

/// On the page of a past lift, a line for each set that the watch recorded.
struct WristRows: View {
    let sets: [LoggedWristSet]
    let isMissing: Bool

    var body: some View {
        ForEach(sets) { WristRow(set: $0) }
        if isMissing { Text("No watch data for this lift").foregroundStyle(.quietText) }
    }
}

private struct WristRow: View {
    let set: LoggedWristSet
    @State private var speed: WristSpeed?

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(set.words)
            Text(words).font(.subheadline).foregroundStyle(.quietText)
        }
        .monospacedDigit()
        .accessibilityElement(children: .combine)
        .task(id: set.id) {
            speed = await WristMotionHome.speed(of: set.id, set.exercise, reps: set.reps)
        }
    }

    private var words: String {
        guard let speed else { return "Recorded by your watch. No speed from it yet." }
        return
            "Rough · \(speed.average.formatted(.number.precision(.fractionLength(2)))) m/s on average, going up"
    }
}

/// The switch, the space and the one button that deletes all of it.
struct WristMotionRows: View {
    @State private var asks = false
    @Environment(AppModel.self) private var model

    var body: some View {
        Section {
            Toggle(
                "Bar speed from your watch",
                isOn: Binding(
                    get: { model.local.motion?.isOn == true }, set: { model.turnWristMotion(on: $0) }))
            if model.local.motion != nil {
                LabeledContent(
                    "Space on this iPhone",
                    value: Int64(model.wristMotion.bytes).formatted(.byteCount(style: .file)))
                Button("Delete all recordings", role: .destructive) { asks = true }
                    .confirmationDialog(
                        "Delete all recordings of your wrist?", isPresented: $asks, titleVisibility: .visible
                    ) {
                        Button("Delete", role: .destructive) { model.deleteWristMotion() }
                    } message: {
                        Text(
                            "They go on this iPhone now, and on your watch as soon as it can be reached. Your lifts stay."
                        )
                    }
            }
        } footer: {
            Text(
                """
                While you lift, your watch records how your wrist moves, to work out how fast the bar goes in squats, \
                bench presses and deadlifts. The recordings of your sets go to this iPhone, and aren't sent anywhere \
                else yet.
                """)
        }
        .task { await model.lookAtWristMotion() }
    }
}
