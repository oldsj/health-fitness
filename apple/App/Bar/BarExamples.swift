#if DEBUG
    import Design
    import Foundation

    /// Drawn motion for the debug screens. No saved workouts or videos.
    enum BarExample: String, CaseIterable {
        case clean = "Power clean"
        case squat = "Squat"
        case bench = "Incline bench"

        var sets: [BarSet] {
            switch self {
            case .clean:
                [
                    cleans(0, 60, [(1.94, 132, 16), (1.98, 135, 15), (1.91, 129, 18)]),
                    cleans(1, 60, [(1.96, 134, 19), (1.93, 131, 15), (1.95, 132, 17)]),
                    cleans(2, 55, [(2.02, 135, 18), (2.06, 136, 13), (2.01, 134, 16)]),
                ]
            case .squat:
                [
                    lowered(0, 90, [(0.68, 85), (0.63, 83), (0.57, 84)]),
                    lowered(1, 90, [(0.65, 84), (0.64, 85), (0.59, 84)]),
                    lowered(2, 85, [(0.72, 83), (0.68, 82), (0.63, 85)]),
                ]
            case .bench:
                [
                    lowered(0, 45, [(0.48, 81), (0.44, 82), (0.42, 81)]),
                    lowered(1, 45, [(0.46, 82), (0.47, 82), (0.41, 81)]),
                    lowered(2, 40, [(0.51, 81), (0.51, 82), (0.45, 80)]),
                ]
            }
        }

        private var dates: [String] { ["Dec 30", "Dec 23", "Dec 16"] }

        private func cleans(_ set: Int, _ kg: Double, _ readings: [(Double, Double, Double)]) -> BarSet {
            let reps = readings.enumerated().map { index, reading in
                let (peak, top, drop) = reading
                let sway = [0, 1.65, -1.55][(index + set) % 3] + [0, -0.45, 0.3][set]
                return cleanRep(peak, top, drop, sway: sway, interrupted: set == 1 && index == 2)
            }
            return BarSet(
                exercise: rawValue, weight: "\(kg.formatted()) kg", date: dates[set], shape: .clean,
                reps: reps)
        }

        private func lowered(_ set: Int, _ kg: Double, _ readings: [(Double, Double)]) -> BarSet {
            let reps = readings.enumerated().map { index, reading in
                let (average, low) = reading
                let sway = Double(index - 1) * 1.25 + Double(set - 1) * 0.38
                let top = self == .squat ? 149.0 : 124.0
                let depth = top - low
                let down = 1.12 + 0.04 * Double(index)
                let up = depth / (100 * average)
                let side: [Key] = [
                    (0, 0, 0), (0.22, -0.7, -4), (0.58, -3.3 + sway, 0),
                    (0.83, -1 + sway, 13), (1, 2 + sway, 13), (1.23, 3.5 + sway, 0),
                    (1.63, 1.9 + sway, -4), (2, 0.35 + sway * 0.5, 0),
                ]
                // Include the exact bottom and end, with the same time base on each leg.
                let path = (0...400).map { frame -> BarPoint in
                    let rising = frame > 200
                    let t = Double(rising ? frame - 200 : frame) / 200
                    let position = rising ? low + depth * ease(t) : top - depth * ease(t)
                    let speed = depth * 6 * t * (1 - t) / (rising ? up : -down)
                    let x = sideways(side, rising ? 1 + t : t)
                    return BarPoint(
                        time: rising ? down + up * t : down * t, right: x / 100,
                        height: position / 100, speed: speed / 100)
                }
                return BarSet.Rep(
                    path: path, peak: average * 1.5, average: average,
                    top: top / 100, low: low / 100, interrupted: false)
            }
            return BarSet(
                exercise: rawValue, weight: "\(kg.formatted()) kg", date: dates[set], shape: .loweredFirst,
                reps: reps)
        }
    }

    private func cleanRep(_ peak: Double, _ top: Double, _ drop: Double, sway: Double, interrupted: Bool)
        -> BarSet.Rep
    {
        let rise = top - 22.5
        let seconds = rise / (peak * 100 * pull(1).rise)
        let settle = sqrt(drop / 280)
        let side: [Key] = [
            (0, 0, 0), (0.22, 1.4 + sway * 0.25, 12), (0.49, 5.3 + sway, 0),
            (0.62, 4.1 + sway, -22), (0.79, -2.6 + sway, -32), (0.89, -4.5 + sway, 0),
            (1, 0.45 + sway, 45), (1 + settle / seconds, 5.2 + sway * 1.4, 0),
        ]
        let path = (0...300).map { frame -> BarPoint in
            if frame <= 240 {
                let t = Double(frame) / 240
                let motion = pull(t)
                return BarPoint(
                    time: t * seconds, right: sideways(side, t) / 100,
                    height: 0.225 + peak * seconds * motion.rise, speed: peak * motion.speed)
            }
            let t = Double(frame - 240) / 60
            let time = seconds + t * settle
            let descent = t * t * (1.75 + t * (0.5 - 1.25 * t))
            let speed = -drop * t * (3.5 + t * (1.5 - 5 * t)) / settle
            return BarPoint(
                time: time, right: sideways(side, time / seconds) / 100,
                height: (top - drop * descent) / 100, speed: speed / 100)
        }
        return BarSet.Rep(
            path: path, peak: peak, average: peak * pull(0.7).rise / 0.7,
            top: top / 100, low: (top - drop) / 100, interrupted: interrupted)
    }

    private func ease(_ t: Double) -> Double { t * t * (3 - 2 * t) }

    /// Time, sideways position in centimeters, slope.
    private typealias Key = (Double, Double, Double)

    private func sideways(_ keys: [Key], _ time: Double) -> Double {
        for ((a, x, dx), (b, y, dy)) in zip(keys, keys.dropFirst()) where time <= b {
            let t = (time - a) / (b - a)
            return x + (y - x) * ease(t) + (b - a) * t * (1 - t) * ((1 - t) * dx - t * dy)
        }
        return keys.last?.1 ?? 0
    }

    /// Integrate the two pulls so playback and line thickness agree at every instant.
    private func pull(_ time: Double) -> (speed: Double, rise: Double) {
        let keys = [(0.0, 0.0), (0.12, 0.27), (0.34, 0.55), (0.45, 0.50), (0.61, 0.75), (0.70, 1.0)]
        var rise = 0.0
        for ((a, v), (b, w)) in zip(keys, keys.dropFirst()) {
            let t = min(1, (time - a) / (b - a))
            rise += (b - a) * (v * t + (w - v) * t * t * t * (1 - t / 2))
            if time <= b { return (v + (w - v) * ease(t), rise) }
        }
        let t = (time - 0.7) / 0.3
        return (1 - t * t * (1.5 - 0.5 * t), rise + 0.3 * t * (1 - t * t * (0.5 - 0.125 * t)))
    }
#endif
