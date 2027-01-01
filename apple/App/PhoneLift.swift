import AppLogic
import Core
import Foundation
import Observation
import Store
import UIKit
import UserNotifications

/// A lift on the phone, with or without a watch. What is on the screen and what a tap does is in `LiftFlow`, the same as
/// on the watch. This adds what only a phone has: its haptics, its timer, its place in Health, and the watch beside it.
///
/// In a debug build `-phoneLift YES` turns it on.
///
/// A screen draws `flow` and calls `tap` with one of its functions, for the set that it drew:
///
///     lift.tap { try $0.log(set, now: .now) }
@Observable @MainActor
final class PhoneLift {
    private(set) var flow: LiftFlow
    /// The last tap didn't reach the disk.
    private(set) var isNotSaved = false
    /// Whether the watch shows the same. Only `apart` is worth a word.
    private(set) var inStep = InStep.alone
    /// What the watch measures. `nil` when it can't be asked. It is kept nowhere.
    private(set) var heart: LiveHeart?

    let health = HealthKitLifts()
    @ObservationIgnored private let store: Store
    @ObservationIgnored private let saver: LiftsToHealth
    @ObservationIgnored private let send: ([Record]) -> Void
    @ObservationIgnored private let openWatch: () -> Void
    @ObservationIgnored private let askForHeart: () async -> Data?
    @ObservationIgnored private let hasChanged: () -> Void
    @ObservationIgnored private var timer: Task<Void, Never>?
    @ObservationIgnored private var stepTimer: Task<Void, Never>?
    @ObservationIgnored private var saving: Task<Void, Never>?
    @ObservationIgnored private var alarm = RestAlarm()
    /// The rest that the user is to be reminded of.
    @ObservationIgnored private var waiting: LiftSession.Break?
    /// An emergency or a possible blood clot. Nothing calls the user back to the lift.
    @ObservationIgnored private var isPaused = false

    private static let reminder = "rest"

    /// - Parameters:
    ///   - send: Gets what was just saved, for the watch.
    ///   - openWatch: Opens the app on the watch, which then records the lift. The lift never waits for it.
    ///   - askForHeart: Asks the watch.
    ///   - hasChanged: Works out today again after a lift has begun or ended.
    init(
        _ store: Store, _ file: LocalStateFile, send: @escaping ([Record]) -> Void,
        openWatch: @escaping () -> Void, askForHeart: @escaping () async -> Data?,
        hasChanged: @escaping () -> Void
    ) {
        (self.store, self.send, self.hasChanged) = (store, send, hasChanged)
        (self.openWatch, self.askForHeart) = (openWatch, askForHeart)
        flow = LiftFlow(store, file)
        saver = LiftsToHealth(store, health, file)
        flow.longestRest = UserDefaults.standard.string(forKey: "rest").flatMap(Int.init)
    }

    // MARK: Looking

    /// With every look at today.
    func look(_ known: Known, _ pick: Recommendation, _ own: OwnWorkouts) throws {
        isPaused = !known.wellbeing.emergencies.isEmpty || known.hasPossibleClot
        try flow.look(
            known, known.hasPlan ? pick : nil, own, isIll: known.wellbeing.isIll, now: .now)
        if !tap({ try $0.endIfLeftOpen(now: .now) }) { schedule() }
        saveToHealth()
    }

    /// After every message from the watch, before the rest of the app works out the day again: that takes longer than a
    /// screen may.
    func heard() {
        guard let known = flow.known, flow.lift?.state == .live else { return }
        // What can't be read now, the next look reads.
        _ = try? flow.look(known, nil, nil, isIll: known.wellbeing.isIll, now: .now)
        schedule()
    }

    // MARK: Taps

    /// Returns whether it did something. Only once that is on the disk, the haptic plays.
    @discardableResult
    func tap(_ change: (inout LiftFlow) throws -> LiftFlow.Outcome?) -> Bool {
        // A copy, because the tap may read the one that is on the screen.
        var new = flow
        do {
            let outcome = try change(&new)
            flow = new
            guard let outcome else { return false }
            isNotSaved = false
            if outcome.touch == .restOver { restIsOver() } else { outcome.touch?.play() }
            send(outcome.records)
            schedule()
            if outcome.touch == .started { openWatch() }
            if outcome.touch == .started || outcome.ended != nil || outcome.isOver { hasChanged() }
            return true
        } catch {
            isNotSaved = true
            UINotificationFeedbackGenerator().notificationOccurred(.error)
            return false
        }
    }

    /// Starts today's lift, or joins the one that is going on. The same stops hold as on the watch. Only from a tap, never
    /// while the app opens: an error there would say that the data can't be read.
    @discardableResult
    func start(_ today: LiftToday, _ pick: Recommendation?, _ known: Known) -> Bool {
        tap { try $0.start(today, pick, known, now: .now) }
    }

    /// Another page or question has come up, so a tap may have been meant for the one before.
    func notePage() { flow.notePage(.now) }

    /// Something was said to be sore during the lift. If the rules can't tell which exercise loads it, the user is asked.
    func askToStop() {
        flow.askToStop(because: true)
        schedule()
    }

    /// Closes the summary. Not before the question is answered.
    func close() {
        guard flow.loggedTwice == nil else { return }
        flow.close(now: .now)
        schedule()
        hasChanged()
    }

    /// Before Start, whether Health still has to be asked. Without a watch the phone saves the workout. It is the phone's
    /// answer only: the watch asks for itself, on the screen of the lift.
    func hasToAsk() async -> Bool { await health.isUndecided() }
    /// Whatever the answer is, the lift can start.
    func ask() async { await health.askForAccess() }

    /// What to do when a rest is over, for every lift from now on, on the watch too. `flow.reminder` is `nil` as long as
    /// nobody has said it. The system asks once, and only somebody who chose a reminder.
    func choose(_ reminder: RestReminder) async {
        guard tap({ try $0.setReminder(reminder, now: .now) }), reminder != .off else { return }
        await askForNotifications()
    }

    /// Before Start, for a reminder that was chosen on the watch.
    func askForNotifications() async {
        let center = UNUserNotificationCenter.current()
        guard flow.reminder.map({ $0 != .off }) == true,
            await center.notificationSettings().authorizationStatus == .notDetermined
        else { return }
        _ = try? await center.requestAuthorization(options: [.alert, .sound])
    }

    // MARK: Health

    /// One workout for each lift. Which device saves it is in `LiftsToHealth`.
    private func saveToHealth() {
        guard saving == nil, flow.lift?.state != .live, UIApplication.shared.applicationState != .background
        else { return }
        saving = Task {
            // Locked, or without access: the next look tries again.
            try? await saver.run(now: .now)
            saving = nil
        }
    }

    // MARK: Time

    /// While a screen shows the lift: what the watch measures, every few seconds. Ends with the task of the screen, so
    /// nothing is asked for a phone in a pocket.
    func followHeart() async {
        while !Task.isCancelled {
            let new = await askForHeart().flatMap { try? JSONDecoder().decode(LiveHeart.self, from: $0) }
            heart = new.flatMap { new in flow.lift?.isStarted(as: new.lift) == true ? new : nil }
            try? await Task.sleep(for: .seconds(4))
        }
        heart = nil
    }

    private func schedule() {
        lookAtStep()
        remind()
        timer?.cancel()
        guard !isPaused, let next = flow.nextChange, !next.isLongBreak else { return }
        timer = Task { [weak self] in
            try? await Task.sleep(for: .seconds(max(0, next.at.timeIntervalSinceNow)), tolerance: .zero)
            guard !Task.isCancelled else { return }
            self?.tap { try $0.moveOn(.now, isByItself: true) }
        }
    }

    /// Looks again as long as something is on its way.
    private func lookAtStep() {
        stepTimer?.cancel()
        inStep = flow.inStep(at: .now)
        guard inStep != .alone, inStep != .together else { return }
        stepTimer = Task { [weak self] in
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled else { return }
            self?.lookAtStep()
        }
    }

    /// One notification for the end of the rest, for a locked phone. It goes away as soon as the next set or a tap on the
    /// watch says that nobody waits for it. Only if the user wants to be reminded, and has let the app do it.
    private func remind() {
        let center = UNUserNotificationCenter.current()
        guard !isPaused, let rest = flow.restToRemind, let next = flow.planned,
            alarm.needsNotification(rest, isMeasuring: false, now: .now)
        else {
            // The rest has just ended, and the notification is what says so.
            if let waiting, abs(waiting.end.timeIntervalSinceNow) < 2, !isInFront { return }
            waiting = nil
            center.removePendingNotificationRequests(withIdentifiers: [Self.reminder])
            return center.removeDeliveredNotifications(withIdentifiers: [Self.reminder])
        }
        waiting = rest
        let content = UNMutableNotificationContent()
        content.title = "Rest is over"
        content.body =
            "Next: \(next.exercise.plan.name), \(next.exercise.load(of: next.set, reps: next.count))"
        content.sound = flow.reminder == .sound ? .default : nil
        // The same name, so it takes the place of the one before.
        center.add(
            UNNotificationRequest(
                identifier: Self.reminder, content: content,
                trigger: UNTimeIntervalNotificationTrigger(
                    timeInterval: max(0.1, rest.end.timeIntervalSinceNow), repeats: false)))
    }

    /// The timer says so. In front the phone plays it, and shows no notification. Late means that the app was asleep, and
    /// then the notification was there on time.
    private func restIsOver() {
        guard let waiting, Date.now.timeIntervalSince(waiting.end) < 1,
            alarm.remind(of: waiting, from: .timer, isMeasuring: false, isInFront: isInFront, now: .now)
                == .haptic
        else { return }
        LiftFlow.Outcome.Touch.restOver.play()
    }

    private var isInFront: Bool { UIApplication.shared.applicationState == .active }
}

extension LiftFlow.Outcome.Touch {
    @MainActor fileprivate func play() {
        switch self {
        case .started, .logged, .over: UINotificationFeedbackGenerator().notificationOccurred(.success)
        case .changed: UIImpactFeedbackGenerator(style: .light).impactOccurred()
        case .next, .restOver: UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        }
    }
}
