import AppLogic
import Core
import HealthKit
import OSLog
import SwiftUI

// How today's workout starts from the phone. What the button does is only here.

extension AppModel {
    /// `nil` when nothing starts today, or while a lift is going on.
    var startsToday: StartToday? { liftGoingOn == nil ? known.start(pick, lift: nextLift) : nil }
}

/// Opens this app on the watch. The workout itself starts there, with a tap: the page there also says what to know first.
///
/// Apple says that the system "launches or wakes" the watch app, and "in the background", so nothing here takes for granted
/// that it is on screen. Only the watch app itself says that.
@Observable @MainActor
final class WatchOpener {
    enum Answer { case opened, isBusy, none }

    /// The watch has this long to say that it is there.
    private static let patience = Duration.seconds(8)

    private(set) var isAsking = false
    private var answer: Answer?
    /// What the phone showed at the tap. The answer isn't about another workout.
    private var asked: PickOnScreen?

    func answer(for pick: Recommendation) -> Answer? { asked == pick.onScreen ? answer : nil }

    func open(_ workout: StartToday, _ pick: Recommendation) async {
        guard !isAsking else { return }
        (isAsking, answer, asked) = (true, nil, pick.onScreen)
        defer { isAsking = false }
        let configuration = HKWorkoutConfiguration()
        configuration.activityType = workout == .run ? .running : .traditionalStrengthTraining
        configuration.locationType = workout == .run ? .outdoor : .indoor
        // Not waited for: with a watch that is off it may never come back.
        Task {
            do {
                try await HKHealthStore().startWatchApp(toHandle: configuration)
                Self.log.notice("asked the watch")
            } catch {
                // The app may still get there, and then says so.
                if answer == nil { answer = Answer.none }
                let error = error as NSError
                Self.log.error("the watch: \(error.domain, privacy: .public) \(error.code, privacy: .public)")
            }
        }
        let end = ContinuousClock.now + Self.patience
        while answer == nil, .now < end { try? await Task.sleep(for: .milliseconds(100)) }
        if answer == nil { answer = Answer.none }
    }

    /// The app is on the watch's screen. It says so whenever it gets there, so it counts only after a tap here. A late
    /// one takes the place of "didn't answer".
    func watchIsOn(isBusy: Bool) {
        if asked != nil { answer = isBusy ? .isBusy : .opened }
    }

    /// When the user comes back to the phone, what the watch said is old.
    func forget() {
        if !isAsking { (answer, asked) = (nil, nil) }
    }

    private static let log = Logger(subsystem: "start", category: "watch")
}

/// A lift starts here or on the watch. A run only on the watch.
struct StartWorkout: View {
    let workout: StartToday
    @Environment(AppModel.self) private var model

    var body: some View {
        if workout == .lift, let phone = model.phoneLift {
            StartLift(phone: phone)
        } else {
            StartButton(workout: workout)
        }
    }
}

/// The button for a workout that starts on the watch, or why there is none and what to do.
struct StartButton: View {
    let workout: StartToday
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(spacing: 6) {
            switch model.watch {
            case .ready, .unknown:
                Button(opener.isAsking ? "Opening on your watch…" : "Start on your watch") {
                    Task { await opener.open(workout, model.pick) }
                }
                .buttonStyle(.main)
                .disabled(opener.isAsking)
                line(answer)
            case .noApp:
                line(
                    "\(app) isn't on your watch yet. Install \(app) from the Watch app on this iPhone.\(orElse)"
                )
            case .none:
                line(
                    "This starts on an Apple Watch. Pair one, then install \(app) from the Watch app on this "
                        + "iPhone.\(orElse)"
                )
            }
        }
    }

    private var opener: WatchOpener { model.watchOpener }

    private var answer: String {
        switch opener.answer(for: model.pick) {
        case nil: "Opens \(app) there. Tap Start on the watch to begin."
        case .opened: "Opened on your watch. Tap Start there."
        case .isBusy: "Your watch is busy with a workout."
        case .some(.none): "Your watch didn't answer. Open \(app) there and tap Start."
        }
    }

    private var orElse: String {
        workout == .run ? " Or start the run in the Workout app. It shows up here by itself." : ""
    }

    private var app: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String ?? "this app"
    }

    private func line(_ text: String) -> some View {
        Text(text).font(.subheadline).foregroundStyle(.quietText).multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// Each exercise of today's lift in a line: "Bench press   5 × 5 · 60 kg".
struct LiftLines: View {
    let next: NextLift
    @Environment(AppModel.self) private var model
    @Environment(\.dynamicTypeSize) private var size

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(next.plan.exercises, id: \.slotID) { exercise in
                let layout =
                    size.isAccessibilitySize
                    ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2))
                    : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 12))
                layout {
                    Text(model.lifting.name(exercise.exerciseID)).font(.headline)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Text(sets(exercise)).monospacedDigit().foregroundStyle(.quietText)
                        .multilineTextAlignment(size.isAccessibilitySize ? .leading : .trailing)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .accessibilityElement(children: .combine)
            }
        }
        .font(.subheadline)
    }

    private func sets(_ exercise: PlannedExercise) -> String {
        let rules = next.book.exercises[exercise.exerciseID]
        let slot = next.book.workout(next.plan.workoutID)?.slots.first { $0.id == exercise.slotID }
        return exercise.lines(
            rules?.equipment ?? .barbell, oneSided: rules?.oneSided ?? false, slot: slot, before: " · "
        ).joined(separator: "\n")
    }
}
