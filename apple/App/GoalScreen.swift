import AppLogic
import Core
import Design
import SwiftUI

/// The road to race day: the verdict, and every week until then.
struct GoalScreen: View {
    @State private var sheet: Sheet?
    @State private var isRemoving = false
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    private enum Sheet: Identifiable {
        case change, waysOn
        var id: Self { self }
    }

    private var unit: WeekSettings.DistanceUnit { model.week?.distanceUnit ?? .km }

    var body: some View {
        List {
            if let race = model.known.race {
                let plan = model.known.plan(for: race)
                Section {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(race.title(unit).capitalizedFirst).font(.title2.weight(.heavy))
                        Text("\(race.day.text()) · \(race.aim)").foregroundStyle(.quietText)
                        if let goal = model.pick.goal { Text(goal.countdown).foregroundStyle(.quietText) }
                    }
                    VerdictRows(plan: plan)
                    if !plan.offers.isEmpty, !race.riskAccepted {
                        Button("See the ways on") { sheet = .waysOn }
                    }
                }
                if !plan.weeks.isEmpty { weeks(plan) }
                Section {
                    Button("Change the race") { sheet = .change }
                    Button("Stop training for it", role: .destructive) { isRemoving = true }
                }
            }
        }
        .navigationTitle("Your race")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $sheet) { GoalSheet(race: model.known.race, showsVerdict: $0 == .waysOn) }
        .confirmationDialog(
            "Stop training for this race?", isPresented: $isRemoving, titleVisibility: .visible
        ) {
            Button("Stop training for it", role: .destructive) {
                if model.save({ try $0.endGoal() }) { dismiss() }
            }
        } message: {
            Text("Your own week comes back at once. What you did stays.")
        }
    }

    private func weeks(_ plan: RacePlan) -> some View {
        let most = plan.weeks.map(\.weekKm).max() ?? 0
        return Section {
            ForEach(plan.weeks, id: \.start) { week in
                VStack(alignment: .leading, spacing: 6) {
                    let name = Text(
                        week.start == model.known.today.weekStart ? "This week" : week.start.shortText()
                    ).font(.headline)
                    let phase = Text(week.name).font(.subheadline).foregroundStyle(.quietText)
                    ViewThatFits(in: .horizontal) {
                        HStack(alignment: .firstTextBaseline) {
                            name
                            Spacer()
                            phase
                        }
                        VStack(alignment: .leading) {
                            name
                            phase
                        }
                    }
                    Bar(share: most > 0 ? week.weekKm / most : 0, isPale: week.phase != .build)
                    Text(week.words(unit)).font(.subheadline)
                }
                .accessibilityElement(children: .combine)
            }
        } header: {
            Text("Week by week")
        } footer: {
            Text("Worked out again every day, from what you really ran.")
        }
    }
}

private struct Bar: View {
    let share: Double
    let isPale: Bool

    var body: some View {
        GeometryReader { space in
            Capsule().fill(.mainText).opacity(isPale ? 0.35 : 1)
                .frame(width: max(8, space.size.width * share))
        }
        .frame(height: 8)
        .accessibilityHidden(true)
    }
}

// MARK: On Today

/// The countdown with the verdict, and what there is to say once before the race.
struct GoalRows: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        if let goal = model.pick.goal {
            if goal.daysLeft == 0, model.pick.pick.kind == .race { RaceDay() }
            if let before = model.known.beforeRace {
                VStack(alignment: .leading, spacing: 10) {
                    Text("Before your race").font(.headline)
                    if let risk = before.risk { Text(risk) }
                    if !before.advice.isEmpty {
                        Text("The app advises not to start.").font(.headline)
                        ForEach(before.advice, id: \.self) { Text($0.words) }
                        Text("It's your call.")
                    }
                    Button("I've read it") {
                        model.save { try $0.readBeforeRace(before.key, model.known) }
                    }
                    .font(.headline)
                    .frame(maxWidth: .infinity, minHeight: 50)
                }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(.quietFill, in: .rect(cornerRadius: 16))
            }
            NavigationLink {
                GoalScreen()
            } label: {
                GoalLine(goal: goal)
            }
            .buttonStyle(.plain)
        }
    }
}

/// "9 weeks to your 10K", and the verdict with its icon.
struct GoalLine: View {
    let goal: GoalFacts

    var body: some View {
        let verdict = VerdictWords(goal.verdict, isBestEffort: goal.isBestEffort)
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(goal.countdown).font(.headline)
                Label(verdict.text, systemImage: verdict.symbol).foregroundStyle(.quietText)
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right").imageScale(.small).accessibilityHidden(true)
        }
        .padding(14)
        .background(.quietFill, in: .rect(cornerRadius: 16))
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
    }
}

/// How to run it.
private struct RaceDay: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Your race plan").font(.headline)
            Text(
                model.known.race?.targetSeconds == nil || model.pick.goal?.isBestEffort == true
                    ? "Start slower than feels right, and keep the first half easy."
                    : "Start no faster than your target. If the first half feels hard, let the time go.")
            if model.pick.pick.run?.isRunWalk == true {
                Text("Take the walking breaks from the first one on, before you're tired.")
            }
            if !model.known.spots.filter({ $0.status.state != .resolved }).isEmpty {
                Text("If a sore spot goes over its limit, walk. If you limp or it gives way, stop.")
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.quietFill, in: .rect(cornerRadius: 16))
    }
}

// MARK: The test copy

#if DEBUG
    /// Races that would take weeks to get to.
    struct InventedRaces: View {
        @Environment(AppModel.self) private var model

        var body: some View {
            Menu {
                button("10K today", 10, 0)
                button("10K in 5 days", 10, 5)
                button("Marathon in 5 days, best effort", 42.195, 5, goesAhead: true)
                button("10K two days ago", 10, -2)
            } label: {
                Text("Set an invented race").frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(.rect)
            }
        }

        private func button(_ name: String, _ km: Double, _ days: Int, goesAhead: Bool = false) -> some View {
            Button(name) {
                let today = model.known.today
                var race = RaceGoal(km: km, day: today.adding(days: days), setOn: today.adding(days: -42))
                race.riskAccepted = goesAhead
                let risk = goesAhead ? model.known.plan(for: race).risk(in: .km) : nil
                model.save { [race] in try $0.setRace(race, shownRisk: risk) }
            }
        }
    }
#endif
