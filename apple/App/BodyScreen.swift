import AppLogic
import Core
import Design
import Store
import SwiftUI

/// Recovery, running and sore spots, each by itself. The load of lifts joins them in a later step.
struct BodyScreen: View {
    @State private var isOpening = false
    @Environment(AppModel.self) private var model

    var body: some View {
        NavigationStack {
            ScrollView {
                TrainingColumns {
                    VStack(alignment: .leading, spacing: 14) {
                        HStack(alignment: .firstTextBaseline) {
                            ScreenTitle("Body")
                            Spacer()
                            Text(model.known.today.text()).font(.subheadline).foregroundStyle(.quietText)
                        }
                        BodyReadings()
                    }
                } second: {
                    VStack(alignment: .leading, spacing: 18) {
                        NavigationLink {
                            RecoveryScreen()
                        } label: {
                            HStack {
                                Text("Recovery").sectionHeading()
                                Spacer()
                                Text(model.pick.facts.recovery?.title ?? "Last night").foregroundStyle(
                                    .quietText)
                                Image(systemName: "chevron.right").imageScale(.small)
                            }
                            .frame(minHeight: 52)
                            .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                        Divider()
                        if let running = model.pick.facts.running {
                            Text("Running").sectionHeading()
                            RunningChart()
                            RunningRows(running: running)
                            Divider()
                        }
                        Text("Sore spots").sectionHeading()
                        spots
                    }
                }
                .padding(.horizontal, 22)
                .padding(.vertical, 16)
            }
            .background(.paper)
            .navigationBarTitleDisplayMode(.inline)
        }
        .sheet(isPresented: $isOpening) { OpenSpotScreen() }
    }

    @ViewBuilder private var spots: some View {
        let spots = model.known.spots.sorted { $0.status.state > $1.status.state }
        if spots.isEmpty { Text("Nothing sore").foregroundStyle(.quietText) }
        ForEach(spots) { spot in
            NavigationLink {
                SpotScreen(id: spot.id)
            } label: {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(spot.name.capitalizedFirst).font(.headline)
                        Label(spot.status.state.words, systemImage: spot.status.state.symbol)
                            .font(.subheadline)
                            .foregroundStyle(spot.status.state == .stop ? SurfaceStyle.stop : .quietText)
                    }
                    Spacer()
                    Image(systemName: "chevron.right").imageScale(.small)
                }
                .frame(minHeight: 52)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
        }
        Button(spots.isEmpty ? "Something is sore" : "Something else is sore") { isOpening = true }
            .buttonStyle(TextButton(fullWidth: true))
            .background(.quietFill, in: .rect(cornerRadius: 14))
    }
}

/// One sore spot over time. With a stop, this is also the screen that says what to do.
struct SpotScreen: View {
    let id: RecordID
    @State private var sheet: Sheet?
    @State private var isClosing = false
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    private enum Sheet: Identifiable {
        case checkIn([CheckInAsk])
        case visit(Saved<Store::Visit>?)

        var id: String {
            switch self {
            case .checkIn: "check-in"
            case .visit(let visit): visit?.id.text ?? "visit"
            }
        }
    }

    var body: some View {
        if let spot = model.known.spots.first(where: { $0.id == id }) {
            content(spot)
        } else {
            // It was closed as a mistake.
            Color.clear.onAppear { dismiss() }
        }
    }

    private func content(_ spot: Known.Spot) -> some View {
        let status = spot.status
        let isOpen = status.state != .resolved
        return List {
            Section {
                VStack(alignment: .leading, spacing: 8) {
                    Label(
                        status.state == .stop ? status.result(runs: model.runs) : status.state.words,
                        systemImage: status.state.symbol
                    )
                    .font(.title2.weight(.bold))
                    .foregroundStyle(status.state == .stop ? SurfaceStyle.stop : .mainText)
                    Text(reasons(status)).font(.headline)
                }
                .padding(.vertical, 4)
                ForEach(model.allowed(status), id: \.self) { Text($0) }
                ForEach(status.suggestions, id: \.self) { Text($0.words).foregroundStyle(.quietText) }
            }
            if isOpen, status.area.canBeHeart { Section { Text(BodyArea.canBeHeart) } }
            if isOpen {
                Section {
                    Button("Check in") { sheet = .checkIn(spot.asks(model.known, now: .now)) }
                    Button("I saw someone") { sheet = .visit(nil) }
                }
            }
            checks(spot)
            visits(spot)
            Section("Over time") {
                ForEach(changes(spot), id: \.self) { change in
                    LabeledContent(change.state.words, value: change.day.text())
                }
            }
            if isOpen, model.known.canCorrect(spot.record.issue.openedOn) {
                Section { Button("I added this by mistake", role: .destructive) { isClosing = true } }
            }
        }
        .navigationTitle(spot.name.capitalizedFirst)
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $sheet) { sheet in
            switch sheet {
            case .checkIn(let asks): CheckInScreen(spot: spot, asks: asks)
            case .visit(let visit): VisitScreen(spot: spot, correcting: visit)
            }
        }
        .confirmationDialog("Remove this sore spot?", isPresented: $isClosing, titleVisibility: .visible) {
            Button("Remove it", role: .destructive) {
                model.save {
                    try $0.closeIssue(
                        spot.id, shown: spot.issue.body, checks: spot.checks, today: Day(model.known.today))
                }
            }
        }
    }

    /// Every sign that keeps it at a stop, or else the one reason.
    private func reasons(_ status: PainStatus) -> String {
        guard status.state == .stop, !status.stopSigns.isEmpty else { return status.cause.words }
        return status.stopSigns.map(\.reason).joined(separator: " ")
    }

    private func changes(_ spot: Known.Spot) -> [PainRecord.Change] {
        spot.record.changes(through: model.known.today, log: model.known.log, config: model.known.config)
            .reversed()
    }

    @ViewBuilder
    private func checks(_ spot: Known.Spot) -> some View {
        if !spot.checks.isEmpty {
            Section("Check-ins") {
                ForEach(spot.checks.suffix(14).reversed(), id: \.id) { check in
                    let ask = spot.change(check, model.known)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(
                            check.body.day.date.text()
                                + (check.body.moment == .morning ? "" : ", after training")
                        )
                        .font(.headline)
                        Text(words(check.body)).foregroundStyle(.quietText)
                        if let ask { Button("Change this check-in") { sheet = .checkIn([ask]) } }
                    }
                }
            }
        }
    }

    private func words(_ check: PainCheck) -> String {
        let signs = (check.signs ?? [:]).on.compactMap(PainSign.init).filter { $0 != .severePain }.sorted()
        return [
            check.during.map { "\($0.value) while training" },
            check.thisMorning.map { "\($0.value) that morning" },
        ].compactMap(\.self).joined(separator: ", ").capitalizedFirst
            + signs.map { "\n" + $0.choice }.joined()
    }

    @ViewBuilder
    private func visits(_ spot: Known.Spot) -> some View {
        let all = model.known.visits
        let corrected = Set(all.compactMap(\.body.replacesID))
        let visits = all.filter {
            $0.body.issueID == spot.id && $0.body.result != .withdrawn && !corrected.contains($0.id)
        }
        if !visits.isEmpty {
            Section {
                ForEach(visits.sorted { $0.body.date > $1.body.date }, id: \.id) { visit in
                    Button {
                        sheet = .visit(visit)
                    } label: {
                        LabeledContent {
                            Text(visit.body.date.date.text())
                        } label: {
                            Text(visit.body.words).foregroundStyle(.mainText)
                        }
                    }
                }
            } header: {
                Text("Visits")
            } footer: {
                Text("The app can't check a visit. It goes by what you enter. Tap one to correct it.")
            }
        }
    }
}
