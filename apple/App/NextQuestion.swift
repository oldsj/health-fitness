import AppLogic
import Core
import Design
import Store
import SwiftUI

/// What the app asks because a limit follows from it, one thing at a time and below today's workout. Which one is next
/// is in `Known.openQuestions`.
struct NextQuestion: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        if let week = model.week, let question = model.nextQuestion {
            switch question {
            case .wasRace(let run):
                QuestionCard(
                    "Was your \(week.distanceUnit.text(km: run.km)) run on \(run.day.text()) a race?",
                    note: "The most to run follows from it."
                ) {
                    button("Yes") { save(run, wasRace: true) }
                    button("No") { save(run, wasRace: false) }
                    button("It isn't right") {
                        model.save {
                            try $0.answer(
                                Question.wrongDistance, .bool(true), on: model.known.today, about: run.id)
                        }
                    }
                }
            case .longestRun: LongestRunQuestion()
            }
        }
    }

    private func button(_ name: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { Text(name).frame(maxWidth: .infinity) }
    }

    private func save(_ run: PossibleRace, wasRace: Bool) {
        model.save { try $0.answer(Question.wasRace, .bool(wasRace), on: model.known.today, about: run.id) }
    }
}

extension AppModel {
    /// Nothing else asks at the same time. A sore spot always comes first, and so does what was done today, and a rest
    /// day that a missed one opened.
    var nextQuestion: OpenQuestion? {
        let asksAlready =
            hasUrgentQuestion || hasHealthQuestion
            || known.hasPlan && (pick.missedDay?.isOpen == true || pick.missedDay?.extra != nil)
        // The past can still answer it while it comes in.
        guard let week, !asksAlready, !isReadingPast else { return nil }
        let question = known.openQuestions(week).first
        // What they want in their week is a question itself. Only the limits of today are more than that.
        if known.needsWeek, case .wasRace = question { return question }
        return known.needsWeek ? nil : question
    }

    /// What the app plans with, on the day that it changed: "From your last weeks: about 3 runs and 2 lifts.
    /// This follows what you do." Lifts that they did fewer of aren't from those weeks, so it says those apart.
    /// Nothing to answer, and gone the next day.
    var weekLine: String? {
        guard let week, let guess, guess.changed == known.today, guess.parts.contains(.mix), known.hasPlan,
            !isReadingPast
        else { return nil }
        guard guess.holdsLifts else {
            return "From your last weeks: \(week.mix.usually). This follows what you do."
        }
        var past = week.mix
        past.lift = 0
        let lifts = week.mix.lift == 1 ? "1 lift" : "\(week.mix.lift) lifts"
        return (past.isEmpty ? "" : "From your last weeks: \(past.usually). ")
            + "Your week has \(lifts) until you change it."
    }
}

/// Much is here and on the server that Apple Health doesn't have any more. Nothing of it goes before the user says so.
struct MissingDaysQuestion: View {
    let missing: MissingHealthDays
    @State private var isDeleting = false
    @Environment(AppModel.self) private var model

    private var isOnServer: Bool { model.server?.link?.isOn == true }
    /// "1204 values, such as Steps and Heart rate"
    private var what: String {
        let titles = HealthKind.all.filter { kind in missing.kinds.contains { kind.names.contains($0.kind) } }
            .map(\.title)
        return counted(missing.days, "value")
            + (titles.isEmpty ? "" : ", such as \(titles.prefix(2).formatted(.list(type: .and)))")
    }

    var body: some View {
        QuestionCard(
            "Keep readings that Apple Health doesn't have?",
            note: """
                The app has \(what), from \(missing.from.date.longText()) to \
                \(missing.through.date.longText()). Apple Health on this iPhone doesn't have them now. If you didn't \
                delete them yourself, keep them.
                """
        ) {
            Button {
                model.answerMissingDays(keep: true)
            } label: {
                Text("Keep").frame(maxWidth: .infinity)
            }
            Button {
                isDeleting = true
            } label: {
                Text("Delete").frame(maxWidth: .infinity)
            }
        }
        .confirmationDialog(
            isOnServer ? "Delete them here and on your server?" : "Delete them here too?",
            isPresented: $isDeleting, titleVisibility: .visible
        ) {
            Button("Delete \(counted(missing.days, "value"))", role: .destructive) {
                model.answerMissingDays(keep: false)
            }
        } message: {
            Text("This can't be undone.")
        }
    }
}

/// A question with its answers below it.
struct QuestionCard<Answers: View>: View {
    let text: String
    let note: String?
    let answers: Answers
    @Environment(\.dynamicTypeSize) private var size

    init(
        _ text: String, note: String? = nil, @ViewBuilder answers: () -> Answers
    ) {
        (self.text, self.note, self.answers) = (text, note, answers())
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(text).font(.headline)
            if let note { Text(note).foregroundStyle(.quietText) }
            let layout =
                size.isAccessibilitySize
                ? AnyLayout(VStackLayout(spacing: 8)) : AnyLayout(HStackLayout(spacing: 8))
            layout { answers }.buttonStyle(.bordered).controlSize(.large)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.quietFill, in: .rect(cornerRadius: 16))
    }
}

/// In place of the pick, when there is enough of the past for one but no usual week in it.
struct WeekWanted: View {
    @State private var asksRunsOrRides = false
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(spacing: 14) {
            ScreenTitle("What do you want in your week?")
            Text("Your history shows no usual week. Choose a start, and change any number later in Settings.")
                .foregroundStyle(.quietText)
                .multilineTextAlignment(.center)
            VStack(spacing: 8) { ForEach(StartingMix.allCases, id: \.self, content: button) }
        }
        .confirmationDialog("Runs or rides?", isPresented: $asksRunsOrRides, titleVisibility: .visible) {
            Button("Runs") { save(StartingMix.bitOfBoth.mix()) }
            Button("Rides") { save(StartingMix.bitOfBoth.mix(rides: true)) }
        }
    }

    private func button(_ mix: StartingMix) -> some View {
        Button {
            if mix == .bitOfBoth { asksRunsOrRides = true } else { save(mix.mix()) }
        } label: {
            HStack(spacing: 14) {
                Image(systemName: mix.symbol).font(.title3).frame(width: 32).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(mix.name).font(.headline)
                    Text(mix.words).font(.subheadline).foregroundStyle(.quietText)
                }
                .multilineTextAlignment(.leading)
                Spacer(minLength: 0)
            }
            .foregroundStyle(.mainText)
            .padding(14)
            .background(.quietFill, in: .rect(cornerRadius: 16))
        }
        .buttonStyle(.plain)
    }

    private func save(_ mix: WeekMix) {
        var week = model.week ?? WeekSettings(locale: .current)
        week.mix = mix
        model.save(week, saying: .mix)
    }
}

extension WeekMix {
    /// "about 3 runs, a lift and 4 walks"
    fileprivate var usually: String {
        let parts = [(runs, "run"), (ride, "ride"), (lift, "lift"), (walk, "walk")].filter { $0.0 > 0 }
        let words = parts.map { count, name in count == 1 ? "a \(name)" : counted(count, name) }
        return (parts.contains { $0.0 > 1 } ? "about " : "") + words.formatted(.list(type: .and))
    }
}
