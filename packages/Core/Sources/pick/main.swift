import Core
import Foundation
import Vectors

// Prints the picks of a file of invented days: `swift run pick ../../vectors/days.json [id ...]`

let arguments = CommandLine.arguments.dropFirst()
guard let path = arguments.first else {
    print("Usage: swift run pick <vector file> [id ...]")
    exit(2)
}

func text(_ workout: Workout) -> String {
    var parts = [workout.title.lowercased()]
    if workout.lift?.mode == .light { parts.append("light") }
    if workout.lift?.hasLightLegs == true { parts.append("legs light") }
    if workout.isFree {
        parts.append(
            workout.run?.mostKm.map { "\(($0 * 100).rounded() / 100) km at most" } ?? "as far as they like")
    } else if let run = workout.run {
        parts.append(
            DistanceUnit.km.roundedDown(km: run.km, isGrowing: true) == run.km
                ? "\(run.km) km" : "about \(run.km) km")
        for block in run.blocks where block.repeats > 1 || block.steps[0].kind == .hard {
            let steps = block.steps.map { step in
                if case .seconds(let seconds) = step.length {
                    return
                        "\(step.kind.rawValue) \(seconds % 60 == 0 ? "\(seconds / 60) min" : "\(seconds) s")"
                }
                return step.kind.rawValue
            }
            parts.append("\(block.repeats) × (\(steps.joined(separator: ", ")))")
        }
        if run.noHills { parts.append("no hills") }
    }
    if let minutes = workout.minutes { parts.append("\(minutes) min") }
    if let avoid = workout.lift?.avoid, !avoid.isEmpty {
        parts.append("skip anything that works: \(avoid.map(\.rawValue).joined(separator: ", "))")
    }
    if let easy = workout.lift?.goEasy, !easy.isEmpty {
        parts.append("go lighter on: \(easy.map(\.rawValue).joined(separator: ", "))")
    }
    return parts.joined(separator: ", ")
}

let weekdays = ["Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun"]

func show(_ story: DayStory, _ pick: Recommendation) {
    print("\(story.id). \(story.title)")
    print("  Pick     \(text(pick.pick))\(pick.isByHand ? " (chosen by hand)" : "")")
    if let second = pick.second {
        print("  Then     \(text(second.workout))\(second.hoursAfter.map { ", \($0) hours later" } ?? "")")
    }
    if let optional = pick.optional { print("  If you like: \(text(optional))") }
    print("  Why      \(pick.reason.text) [\(pick.reason.rule.name)]")
    for line in pick.wouldChange { print("  Changes  \(line)") }
    if let goal = pick.goal {
        print("  Race     \(goal.countdown), \(goal.isBestEffort ? "best effort" : goal.verdict.rawValue)")
    }
    let week = zip(weekdays, pick.week.days).map { name, day in
        let planned = [day.main, day.second?.workout].compactMap(\.self).filter { $0.kind != .rest }.map {
            let km = $0.run.map { " \($0.km)" } ?? ""
            return $0.title.lowercased() + km
        }
        let all = day.done.map { "\($0.rawValue.replacing("run_", with: "")) ✓" } + planned
        return "\(name) \(all.isEmpty ? "–" : all.joined(separator: " + "))"
    }
    print("  Week     \(week.joined(separator: " | "))")
    let options = pick.alternatives.map { text($0.workout) }
    if !options.isEmpty { print("  Or       \(options.joined(separator: "; "))") }
    for own in pick.yourOwn ?? [] {
        print("  Yours    \(text(own.workout))\(own.note.map { ". \($0.text)" } ?? "")")
    }
    for other in pick.somethingElse {
        print("  Else     \(text(other.workout))\(other.note.map { ". \($0.text)" } ?? "")")
    }
    for missing in pick.leftOut ?? [] { print("  Not      \(missing.reason.text)") }
    print(
        "  Rules    \(pick.rulesFired.map(\.rule.rawValue).joined(separator: " ")), \(pick.confidence.rawValue) confidence\n"
    )
}

do {
    let stories = try DayStory.read(Data(contentsOf: URL(filePath: path)))
    let wanted = Set(arguments.dropFirst())
    for story in stories where wanted.isEmpty || wanted.contains(story.id) {
        show(story, try story.inputs().decide())
    }
} catch {
    print("Can't read \(path): \(error)")
    exit(1)
}
