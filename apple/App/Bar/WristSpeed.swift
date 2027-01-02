import AppLogic
import BarVideo
import Design
import Foundation
import Observation
import Store
import SwiftUI

/// The speed of the bar in one set, from the watch on the wrist. Always rough.
nonisolated enum WristSpeed: Equatable, Sendable {
    /// On the way up, over all reps that the watch saw, in meters per second. `slowdown`: how much slower the last one was
    /// than the fastest, from 0 to 1.
    case rough(average: Double, slowdown: Double, reps: Int)
    /// Why there is no number, in plain words.
    case noNumber(String)

    /// - Parameters:
    ///   - motion: The file, as in `MotionFile`.
    ///   - logged: The reps that the user logged. They never change.
    init(_ motion: Data, _ lift: WristLift, logged: Int) {
        let exercise: WristExercise =
            switch lift {
            case .squat: .squat
            case .benchPress: .benchPress
            case .deadlift: .deadlift
            }
        do {
            let set = try wristSpeed(file: motion, lift: exercise, logged: UInt32(clamping: logged))
            let speeds = set.reps.map(\.averageSpeed)
            self = .rough(
                average: speeds.reduce(0, +) / Double(speeds.count), slowdown: set.slowdown,
                reps: speeds.count)
        } catch let error as BarError {
            self = .noNumber(error.reason)
        } catch { self = .noNumber("Something went wrong while measuring.") }
    }
}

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
            (try? Data(contentsOf: folder.file(of: set))).map { WristSpeed($0, exercise, logged: reps) }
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
        switch speed {
        case nil: return "Recorded by your watch"
        case .noNumber(let reason): return "No speed. \(reason)"
        case .rough(let average, let slowdown, let reps):
            let speed = average.formatted(.number.precision(.fractionLength(2)))
            let slower = slowdown.formatted(.percent.precision(.fractionLength(0)))
            let last = slowdown < 0.005 ? "last rep the fastest" : "last rep \(slower) slower"
            let count = reps == set.reps ? "" : ". The watch counted \(reps) reps."
            return "Rough: \(speed) m/s going up, \(last)\(count)"
        }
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
