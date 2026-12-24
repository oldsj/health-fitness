#if os(watchOS)
    import Foundation

    /// Lets the app crash, or an error happen, at the places where a run could be lost or saved twice. Only in
    /// the simulator and never in a release build.
    ///
    ///     simctl launch <watch> <app> -crashAt stopped
    ///     simctl launch <watch> <app> -failAt finishing -failTimes 2
    @MainActor
    enum Rehearsal {
        enum Place: String {
            /// The session runs, and its builder hasn't begun.
            case started
            /// The app asks for the session from before a crash.
            case recovering
            /// The session is stopped, and nothing is saved.
            case stopped
            /// Right before the workout is saved, and right after it.
            case finishing, finished
            /// The same for a workout that is rebuilt from the log.
            case rebuilding, rebuilt
        }

        #if DEBUG && targetEnvironment(simulator)
            private struct Asked: Error {}
            private static var failures = 0

            static func reach(_ place: Place) throws {
                let wishes = UserDefaults.standard
                if wishes.string(forKey: "crashAt") == place.rawValue {
                    fatalError("Asked for with -crashAt \(place.rawValue)")
                }
                if wishes.string(forKey: "failAt") == place.rawValue,
                    failures < wishes.integer(forKey: "failTimes")
                {
                    failures += 1
                    throw Asked()
                }
            }
        #else
            static func reach(_ place: Place) throws {}
        #endif
    }
#endif
