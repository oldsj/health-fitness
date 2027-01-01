import AppLogic
import Core
import Design
import Store
import SwiftUI

struct HistoryPage: View {
    @Environment(AppModel.self) private var model
    @State private var selection: RecordKey?
    @State private var showingAll = false
    @State private var editor: ResultEntry?
    @Environment(\.horizontalSizeClass) private var width
    @Environment(\.dynamicTypeSize) private var size

    private var wide: Bool { width == .regular && !size.isAccessibilitySize }

    var body: some View {
        let cards = model.cardChoice.cards(of: model.records?.cards ?? [])
        let selected = cards.first { $0.key == selection }
        NavigationStack {
            HStack(alignment: .top, spacing: 0) {
                progress(cards, active: wide ? (selected ?? cards.first)?.key : nil)
                if wide, let card = selected ?? cards.first {
                    Divider()
                    detail(card)
                }
            }
            .background(.paper)
            .navigationBarTitleDisplayMode(.inline)
            // The same selection drives a push on the closed phone and the second column when open. A fold doesn't
            // dismiss a result sheet or discard a chosen card.
            .navigationDestination(
                isPresented: Binding(
                    get: { !wide && selected != nil },
                    set: { if !$0 && !wide { selection = nil } }
                )
            ) {
                if let selected { detail(selected) }
            }
        }
        .sheet(item: $editor) { entry in
            ResultEditor(entry: entry) { saved in
                Task {
                    // Its card may be a new one.
                    await model.readRecords()
                    model.chooseCards { $0.show(saved) }
                    if wide || selection != nil { selection = saved }
                    let cards = model.cardChoice.cards(of: model.records?.cards ?? [])
                    if !cards.prefix(5).contains(where: { $0.key == saved }) {
                        showingAll = true
                    }
                }
            }
        }
        .foregroundStyle(.mainText)
        .readsRecords()
    }

    private func detail(_ card: RecordCard) -> some View {
        // The first card is on the right without a tap. A pin moves cards, and this one stays.
        RecordDetail(card: card, editor: $editor) { selection = card.key }
            .id(card.key)
            .frame(maxWidth: .infinity)
            .background(.paper)
    }

    private func progress(_ cards: [RecordCard], active: RecordKey?) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                let top =
                    size.isAccessibilitySize
                    ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0)) : AnyLayout(HStackLayout())
                top {
                    ScreenTitle("Progress")
                    if !size.isAccessibilitySize { Spacer(minLength: 4) }
                    Button {
                        editor = ResultEntry(new: model)
                    } label: {
                        Label("Add a result", systemImage: "plus").font(.headline)
                    }
                    .buttonStyle(TextButton())
                }
                .padding(.bottom, 8)
                PlaceQuestion().padding(.bottom, 8)
                if cards.isEmpty, model.records != nil {
                    Text(
                        model.records?.cards.isEmpty == true
                            ? "Your first results show up here by themselves."
                            : "All cards are hidden. Settings has them under Which cards."
                    )
                    .foregroundStyle(.quietText)
                    .padding(.bottom, 10)
                }
                ForEach(cards.prefix(showingAll ? cards.count : 5)) { card in
                    Button {
                        selection = card.key
                    } label: {
                        ProgressRow(card: card, active: active == card.key)
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(active == card.key ? .isSelected : [])
                    Divider()
                }
                if cards.count > 5 {
                    Button {
                        showingAll.toggle()
                    } label: {
                        HStack {
                            Text(showingAll ? "Show fewer" : "All")
                            Image(systemName: showingAll ? "chevron.up" : "chevron.down").imageScale(.small)
                        }.font(.headline)
                    }
                    .buttonStyle(TextButton(fullWidth: true))
                }
                let past = pastWorkouts
                if !past.isEmpty {
                    Text("Past workouts").sectionHeading().padding(.top, 10).padding(.bottom, 6)
                    ForEach(past) { workout in
                        NavigationLink {
                            switch workout.what {
                            case .run(let run): RunPage(run: run)
                            case .lift(let lift): PastLiftScreen(id: lift.id)
                            }
                        } label: {
                            PastWorkoutRow(workout: workout, unit: model.week?.distanceUnit ?? .km)
                        }
                        .buttonStyle(.plain)
                        Divider()
                    }
                }
            }
            .padding(.horizontal, 22)
            .padding(.vertical, 18)
        }
        .frame(maxWidth: .infinity)
    }

    /// The last few, the newest first.
    private var pastWorkouts: [PastWorkout] {
        let runs = model.known.recentRuns.map {
            PastWorkout(what: .run($0), day: $0.run.day, start: $0.run.start)
        }
        let lifts = model.lifting.past.prefix(6).map {
            PastWorkout(what: .lift($0), day: $0.day.date, start: $0.startedAt.date)
        }
        return Array((runs + lifts).sorted { ($0.day, $0.start) > ($1.day, $1.start) }.prefix(6))
    }
}

private struct PastWorkout: Identifiable {
    enum What {
        case run(FinishedRun)
        case lift(LiftSummary)
    }

    let what: What
    let day: LocalDate
    let start: Date

    var id: String {
        switch what {
        case .run(let run): run.id
        case .lift(let lift): lift.id.text
        }
    }
}

private struct PastWorkoutRow: View {
    let workout: PastWorkout
    let unit: Profile.DistanceUnit

    private var words: (kind: PieceKind, title: String, total: String) {
        switch workout.what {
        case .run(let run):
            (run.piece, run.title, run.km.map { unit.distance($0) } ?? duration(run.seconds))
        case .lift(let lift): (.lift, lift.workoutName, counted(lift.allDoneSets, "set"))
        }
    }

    var body: some View {
        let words = words
        HStack(spacing: 12) {
            DayBadge(kind: words.kind)
            VStack(alignment: .leading, spacing: 2) {
                Text(words.title).font(.headline)
                Text(workout.day.text()).font(.subheadline).foregroundStyle(.quietText)
            }
            Spacer(minLength: 4)
            Text(words.total).monospacedDigit()
            Image(systemName: "chevron.right").imageScale(.small).foregroundStyle(.quietText)
                .accessibilityHidden(true)
        }
        .frame(minHeight: 56)
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
    }
}

private struct ProgressRow: View {
    let card: RecordCard
    let active: Bool
    @Environment(AppModel.self) private var model
    @Environment(\.dynamicTypeSize) private var size

    private var layout: AnyLayout {
        size.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 3))
            : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 5))
    }

    var body: some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 3) {
                layout {
                    HStack(spacing: 5) {
                        Text(card.title)
                        if model.cardChoice.isPinned(card.key) {
                            Image(systemName: "pin.fill").imageScale(.small).foregroundStyle(.quietText)
                                .accessibilityLabel("Pinned")
                        }
                    }
                    .font(.headline)
                    if !size.isAccessibilitySize { Spacer(minLength: 0) }
                    if let (name, value) = card.headline {
                        Text(name).font(.subheadline).foregroundStyle(.quietText)
                        Text(value).font(.headline).monospacedDigit()
                    }
                }
                if let spot = model.known.spots.first(where: { $0.id == card.pausedBy }) {
                    line("Lately", card.paused(by: spot.name))
                } else if let lately = card.lately {
                    line("Lately", lately)
                } else if let earlier = card.earlierMinutes {
                    line("8 weeks earlier", earlier)
                }
                if let next = card.nextText {
                    line("Next", next)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Image(systemName: "chevron.right").imageScale(.small).foregroundStyle(.quietText)
                .accessibilityHidden(true)
        }
        .frame(minHeight: 52)
        .padding(.vertical, 9)
        .padding(.horizontal, 10)
        .background(.quietFill.opacity(active ? 1 : 0), in: .rect(cornerRadius: 14))
        .padding(.horizontal, -10)
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
    }

    private func line(_ name: String, _ value: String) -> some View {
        layout {
            Text(name).foregroundStyle(.quietText)
            if !size.isAccessibilitySize { Spacer(minLength: 4) }
            Text(value)
        }.font(.subheadline)
    }
}
