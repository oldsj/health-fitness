import AppLogic
import Core
import Design
import SwiftUI

/// What the app still wants to know about the week, one thing at a time and below today's workout. Which one is
/// next is in `Known.openQuestions`.
struct NextQuestion: View {
    @State private var changing: WeekGuess.Part?
    @Environment(AppModel.self) private var model

    var body: some View {
        if let week = model.week, let question = model.nextQuestion {
            let guess = model.guess
            Group {
                switch question {
                case .wasRace(let run):
                    QuestionCard(
                        "Was your \(week.distanceUnit.text(km: run.km)) run on \(run.day.text()) a race?",
                        note: "It's much longer than your others. A race doesn't raise the most to run."
                    ) {
                        button("Yes") { save(run, wasRace: true) }
                        button("No") { save(run, wasRace: false) }
                    }
                case .mix:
                    QuestionCard("You usually \(week.mix.usually)\(guess?.more ?? ""). \(keep(guess))") {
                        button("Yes") { model.save(week.with(guess), saying: .mix) }
                        button("Change") { changing = .mix }
                    }
                case .longestRun: LongestRunQuestion()
                case .time:
                    ask("\(week.timeWords) Does that fit?", week, .time)
                case .longRunDay(let days):
                    ask("Your long run is usually on \(names(days)). Keep that?", week, .longRunDay)
                case .liftsTrainLegs:
                    QuestionCard(
                        "Do your lift days always train legs?", note: "If not, the app asks after each lift."
                    ) {
                        button("Yes") { save(week) { $0.liftsTrainLegs = true } }
                        button("No") { save(week) { $0.liftsTrainLegs = false } }
                    }
                }
            }
            .sheet(item: $changing) { PartEditor(part: $0, week: week) }
        }
    }

    private func ask(_ text: String, _ week: WeekSettings, _ part: WeekGuess.Part) -> some View {
        QuestionCard(text) {
            button("Yes") { model.save(week, saying: part) }
            button("Change") { changing = part }
        }
    }

    private func button(_ name: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { Text(name).frame(maxWidth: .infinity) }
    }

    private func save(_ week: WeekSettings, _ change: (inout WeekSettings) -> Void) {
        var week = week
        change(&week)
        model.save(week, saying: nil)
    }

    private func keep(_ guess: WeekGuess?) -> String {
        guess?.usualDays == 7 ? "Keep that, with one day off?" : "Keep that?"
    }

    private func save(_ run: PossibleRace, wasRace: Bool) {
        model.save { try $0.answer(Question.wasRace, .bool(wasRace), on: model.known.today, about: run.id) }
    }

    private func names(_ days: [Int]) -> String {
        days.compactMap { Weekday(rawValue: $0)?.name }.formatted(.list(type: .or))
    }
}

extension AppModel {
    /// Nothing else asks at the same time. A sore spot always comes first, and so does what was done today.
    var nextQuestion: OpenQuestion? {
        let asksAlready =
            known.hasNewSoreSpot || !known.liftsToAskAbout.isEmpty || hasHealthQuestion
            || known.spots.contains { $0.status.state == .stop || $0.status.needsCheckIn }
        // A guess can still change while the past comes in.
        guard let week, !asksAlready, !isReadingPast else { return nil }
        let question = known.openQuestions(week, guess).first
        // What they want in their week is a question itself. Only the limits of today are more than that.
        if known.needsWeek, case .wasRace = question { return question }
        return known.needsWeek ? nil : question
    }
}

/// A question with its answers below it.
struct QuestionCard<Answers: View>: View {
    let text: String
    let note: String?
    let answers: Answers
    @Environment(\.dynamicTypeSize) private var size

    init(_ text: String, note: String? = nil, @ViewBuilder answers: () -> Answers) {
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

/// The rows of the settings for one part of the week.
private struct PartEditor: View {
    let part: WeekGuess.Part
    @State var week: WeekSettings
    @Environment(AppModel.self) private var model

    var body: some View {
        NavigationStack {
            Form {
                switch part {
                case .mix: MixRows(week: $week)
                case .time: DayRows(week: $week)
                case .longRunDay: LongRunRows(week: $week)
                }
            }
            .navigationTitle(title)
            .sheetButtons(isReady: week.isPossible) { model.save(week, saying: part) }
        }
    }

    private var title: String {
        switch part {
        case .mix: "Your week"
        case .time: "Your days"
        case .longRunDay: "Your long run"
        }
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
    /// "run 3 times and lift twice"
    fileprivate var usually: String {
        [(runs, "run"), (ride, "ride"), (lift, "lift"), (walk, "walk")].filter { $0.0 > 0 }.map {
            count, verb in
            "\(verb) \(count == 1 ? "once" : count == 2 ? "twice" : "\(count) times")"
        }.formatted(.list(type: .and))
    }
}

extension WeekGuess {
    /// What the app wouldn't do by itself: ", on 6 days a week and sometimes twice on one day"
    fileprivate var more: String? {
        let more = [
            usualDays.map { $0 > 6 ? "every day" : "on \($0) days a week" },
            doublesUp ? "sometimes twice on one day" : nil,
        ].compactMap(\.self)
        return more.isEmpty ? nil : ", " + more.joined(separator: " and ")
    }
}

extension WeekSettings {
    /// With what the question about the mix says. The app never plans more than 6 days.
    fileprivate func with(_ guess: WeekGuess?) -> WeekSettings {
        var week = self
        if let days = guess?.usualDays { week.daysAWeek = min(6, days) }
        if guess?.doublesUp == true { week.allowsTwoWorkouts = true }
        return week
    }

    /// The times are the app's own, so the words don't say that they are the user's.
    fileprivate var timeWords: String {
        let (weekdays, weekend) = (Set(minutes[..<5]), Set(minutes[5...]))
        let time =
            if Set(minutes).count == 1 {
                "up to \(minutes[0]) min on any day"
            } else if weekdays.count == 1, weekend.count == 1 {
                "up to \(minutes[0]) min on weekdays and \(minutes[5]) min on weekends"
            } else {
                "up to \(minutes.min()!) to \(minutes.max()!) min, depending on the day"
            }
        return "The app plans \(time)."
    }
}
