// Only in debug builds. The owner decides when it goes on their phone.
#if DEBUG
    import AppLogic
    import Core
    import Foundation
    import Observation
    import RustRules
    import Store

    /// What Claude suggested, what the user took from it last, and whether Claude may ask at all.
    @Observable @MainActor
    final class SuggestionModel {
        /// For the row on Today and its page. `nil` if nothing waits.
        private(set) var suggestion: Suggestion?
        /// For "Week updated." and Undo.
        private(set) var used: UsedSuggestion?
        /// `nil` in a build without the address of a server.
        private(set) var claude: ClaudeAccessState?

        @ObservationIgnored private var store: Store!
        @ObservationIgnored private var flow: SuggestionFlow!
        @ObservationIgnored private var access: ClaudeAccess?
        @ObservationIgnored private var known: Known?
        @ObservationIgnored private var onChange: () throws -> Void = {}

        /// - Parameter onChange: Works the day out again, and looks here at the end.
        func open(_ store: Store, _ file: LocalStateFile, onChange: @escaping () throws -> Void) {
            (self.store, self.onChange) = (store, onChange)
            flow = SuggestionFlow(store, file, in: .current, check: RustWeekCheck())
            let host = Bundle.main.object(forInfoDictionaryKey: "ServerHost") as? String
            access = ServerAddress(host: host).map {
                ClaudeAccess(store, file, address: $0, vault: KeychainVault())
            }
            claude = access?.last
            try? flow.forgetOld(now: .now)
            // What is left of "Stop sending", once.
            if claude?.stillOn == .canTryAgain { Task { await sendingHasStopped() } }
        }

        /// After everything that changed the day.
        func look(_ known: Known) {
            self.known = known
            // What can't be read isn't shown, and nothing else waits for it.
            suggestion = (try? flow.look(known)) ?? nil
            used = (try? flow.lastUsed(known)) ?? nil
        }

        // MARK: The page

        func leaveOut(_ day: LocalDate) { change { $0.leaveOut(day, of: $1) } }
        func take(_ day: LocalDate) { change { $0.take(day, of: $1) } }

        private func change(_ change: (inout SuggestionFlow, Suggestion) -> Void) {
            guard let suggestion, let known else { return }
            change(&flow, suggestion)
            look(known)
        }

        /// - Parameter shown: What was on the screen at the tap.
        func use(_ shown: Suggestion) throws -> SuggestionFlow.Outcome {
            let outcome = try flow.use(shown, now: .now)
            refresh(outcome)
            return outcome
        }

        func notNow(_ shown: Suggestion) throws {
            _ = try flow.notNow(shown, now: .now)
            refresh()
        }

        /// Returns `false` if it can't be taken back any more.
        func undo(_ used: UsedSuggestion) throws -> Bool {
            let isUndone = try flow.undo(used, now: .now)
            refresh()
            return isUndone
        }

        /// The transaction has already finished. A failed reread mustn't invite a second save.
        private func refresh(_ outcome: SuggestionFlow.Outcome? = nil) {
            do {
                try onChange()
            } catch {
                if case .changed(let next) = outcome { suggestion = next } else { suggestion = nil }
                used = nil
            }
        }

        // MARK: The yes

        /// Each time the page or Settings opens.
        func lookAtClaude() async { claude = await access?.look() }
        func turnOnClaude(_ groups: Set<ClaudeGroup>, _ question: QuestionAboutClaude) async {
            claude = await access?.turnOn(groups, question)
        }
        /// Also for "Try again" beside `ClaudeAccessState.stillOn`.
        func turnOffClaude() async { claude = await access?.turnOff() }
        /// "I removed it", beside a warning with `canBeRemoved`.
        func connectorIsRemoved(_ warning: ClaudeAccessState.StillOn) async {
            claude = await access?.connectorIsRemoved(warning)
        }
        /// Nobody would think of it after "Stop sending", and then Claude could go on reading what is there.
        func sendingHasStopped() async {
            let time = BackgroundTime()
            claude = await access?.finishTurningOff()
            time.end()
        }
    }
#endif
