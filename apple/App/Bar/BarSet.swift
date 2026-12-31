#if DEBUG
    import Design
    import Foundation

    /// The only result the screens need. Seconds, meters and meters per second.
    /// Right is positive in the picture, independent of the lifter's side.
    struct BarSet: Sendable {
        enum Shape: Sendable { case clean, loweredFirst }

        struct Rep: Sendable {
            let path: [BarPoint]
            let peak: Double
            let average: Double
            let top: Double
            /// Catch for a clean, bottom for a lift that goes down first.
            let low: Double
            let interrupted: Bool
            /// Seconds, without a pause at the bottom, as the reader timed them. `nil` for an example or a clean.
            var down: Double?
            var up: Double?

            var duration: Double { (path.last?.time ?? 0) - (path.first?.time ?? 0) }
            var bottom: BarPoint? { path.min { $0.height < $1.height } }
        }

        let exercise: String
        let weight: String?
        let date: String
        let shape: Shape
        let reps: [Rep]
        /// `nil` for an invented example.
        var reading: BarReading?
        /// The reps in the lift.
        var logged: Int?

        var isExample: Bool { reading == nil }
        /// The video and the lift don't agree. Nothing in the lift changes.
        var mismatch: String? {
            guard let logged, logged != reps.count else { return nil }
            return
                "The video shows \(repWords(reps.count)), and you logged \(logged). Your lift stays as it is."
        }
        var metric: String { shape == .clean ? "Peak speed" : "Average speed up" }
        var details: String { shape == .clean ? "Heights and drop" : "Depth and time" }

        func speed(_ index: Int) -> String {
            let rep = reps[index]
            return (shape == .clean ? rep.peak : rep.average).formatted(.number.precision(.fractionLength(2)))
        }

        func words(_ index: Int) -> String {
            let rep = reps[index]
            let reading = "Rep \(index + 1). \(metric) \(speed(index)) meters per second."
            let top = Int((rep.top * 100).rounded())
            let low = Int((rep.low * 100).rounded())
            let path =
                shape == .clean
                ? "Pulled to \(top) centimeters and caught at \(low) centimeters."
                : "Down \(top - low) centimeters and back up."
            return reading + " " + path + (rep.interrupted ? " The plate was briefly out of view." : "")
        }
    }

    extension BarSet {
        init(_ logged: LoggedBarSet, _ reading: BarReading) {
            self.init(
                exercise: logged.exercise, weight: logged.weight, date: logged.day, shape: reading.shape,
                reps: reading.reps, reading: reading, logged: logged.reps)
        }
    }
#endif
