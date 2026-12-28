import AppLogic
import Core
import Design
import Store
import SwiftUI

/// "I saw someone": what a doctor or physio said about one sore spot.
struct VisitScreen: View {
    let spot: Known.Spot
    let old: Saved<Store::Visit>?

    @State private var date = Date.now
    @State private var seenBy: Store::Visit.SeenBy?
    @State private var pain: Int?
    @State private var result: Store::Visit.Result?
    @State private var limits = Store::Visit.Limits()
    @State private var longest: Double?
    @State private var hasEnd = false
    @State private var end = Date.now
    @State private var ridingOK: Bool?
    @State private var tissue: Store::Tissue?
    @State private var signs: Set<PainSign>
    @State private var isWithdrawing = false
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    init(spot: Known.Spot, correcting old: Saved<Store::Visit>?) {
        self.spot = spot
        self.old = old
        _signs = State(initialValue: spot.openSigns)
        guard let visit = old?.body else { return }
        _date = State(initialValue: visit.date.date.date)
        _seenBy = State(initialValue: visit.seenBy)
        _pain = State(initialValue: visit.painAtVisit)
        _result = State(initialValue: visit.result)
        _limits = State(initialValue: visit.limits ?? .init())
        if let end = visit.noRunUntil ?? visit.limitsUntil {
            _hasEnd = State(initialValue: true)
            _end = State(initialValue: end.date.date)
        }
        _ridingOK = State(initialValue: visit.ridingOK)
        _tissue = State(initialValue: visit.tissue)
        _signs = State(initialValue: Set(visit.signs.compactMap(PainSign.init)))
    }

    private var unit: WeekSettings.DistanceUnit { model.week?.distanceUnit ?? .km }
    /// An end date on or before the visit would be a typing mistake, so it can't be chosen.
    private var firstEnd: Date { LocalDate(date).adding(days: 1).date }

    var body: some View {
        NavigationStack {
            Form {
                Section { DatePicker("When", selection: $date, in: ...Date.now, displayedComponents: .date) }
                Ask("Who was it?") {
                    Choice(
                        label: "Who", value: $seenBy,
                        options: [("Doctor", .doctor), ("Physio", .physio), ("Other", .other)])
                }
                Ask("How sore was it that day?") { PainScale(label: "Pain that day", value: $pain) }
                Ask("What did they say?") {
                    Choice(
                        label: "What they said", value: $result,
                        options: [
                            (model.runs ? "OK to run" : "OK to train", .ok),
                            ("OK with limits", .okWithLimits),
                            (model.runs ? "No running" : "No training on it yet", .noRunning),
                        ])
                }
                if result == .okWithLimits { limitRows }
                if result == .noRunning { noRunningRows }
                if !offered.isEmpty { signRows }
                Section {
                    Picker("What it is", selection: $tissue) {
                        Text("They didn't say").tag(Store::Tissue?.none)
                        Text("A tendon").tag(Optional(Store::Tissue.tendon))
                        Text("A joint").tag(Optional(Store::Tissue.joint))
                        Text("A muscle").tag(Optional(Store::Tissue.muscle))
                        Text("The edge of the shin bone").tag(Optional(Store::Tissue.boneEdge))
                        Text("A bone injury").tag(Optional(Store::Tissue.boneStress))
                    }
                }
                if isReady, let status {
                    Ask("What that means", note: "The app can't check a visit. It goes by what you enter.") {
                        ResultLabel(status: status, runs: model.runs)
                        ForEach(model.allowed(status), id: \.self) { Text($0) }
                    }
                }
                if old != nil {
                    Section {
                        Button("This visit didn't happen", role: .destructive) { isWithdrawing = true }
                    }
                }
            }
            .onAppear { longest = limits.longestKm.map(unit.value) }
            .navigationTitle("I saw someone")
            .sheetButtons(isReady: isReady, staysInSight: true) { model.save(save) }
            .confirmationDialog(
                "Take this visit back?", isPresented: $isWithdrawing, titleVisibility: .visible
            ) {
                Button("Take it back", role: .destructive) {
                    guard let old else { return }
                    let withdrawn = Store::Visit(
                        issueID: old.body.issueID, date: old.body.date, seenBy: old.body.seenBy,
                        result: .withdrawn)
                    if model.save({ try $0.saveVisit(withdrawn, correcting: old) }) { dismiss() }
                }
            }
        }
    }

    @ViewBuilder private var limitRows: some View {
        Section("Their limits") {
            if model.runs, spot.record.issue.area.affectsRunning {
                LabeledContent("Longest run, \(unit.symbol)") {
                    TextField("None", value: $longest, format: .number)
                        .keyboardType(.decimalPad)
                        .multilineTextAlignment(.trailing)
                }
                Picker("Runs a week", selection: $limits.runsPerWeek) {
                    Text("No limit").tag(Int?.none)
                    ForEach(1...6, id: \.self) { Text("\($0)").tag(Optional($0)) }
                }
                Toggle("No hard runs", isOn: isOn($limits.noSpeed))
                Toggle("No hills", isOn: isOn($limits.noHills))
            }
            Picker("Most pain while you train", selection: $limits.painMax) {
                Text("They didn't say").tag(Int?.none)
                ForEach(0...5, id: \.self) { Text("\($0)").tag(Optional($0)) }
            }
            skipRows
            endRows("Until a date")
        }
    }

    @ViewBuilder private var skipRows: some View {
        let exercises = model.lifting.exercisesToSkip
        let avoid = limits.avoid ?? []
        if !exercises.isEmpty {
            DisclosureGroup {
                ForEach(exercises) { Toggle($0.name, isOn: skips($0.id)) }
            } label: {
                let names = model.lifting.skipped(avoid)
                LabeledContent(
                    "Exercises to skip", value: names.isEmpty ? "None" : names.formatted(.list(type: .and)))
            }
        }
        ForEach(model.lifting.typed(avoid), id: \.self) { words in
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("“\(words)”")
                    Text("Not skipped yet. Pick it from the list, then remove this.")
                        .font(.subheadline).foregroundStyle(.quietText)
                }
                Spacer(minLength: 8)
                Button("Remove") { skips(words).wrappedValue = false }.buttonStyle(.borderless)
            }
        }
    }

    private func skips(_ exercise: String) -> Binding<Bool> {
        Binding {
            limits.avoid?.contains(exercise) == true
        } set: { on in
            let others = (limits.avoid ?? []).filter { $0 != exercise }
            let all = on ? others + [exercise] : others
            limits.avoid = all.isEmpty ? nil : all
        }
    }

    @ViewBuilder private var noRunningRows: some View {
        Section {
            endRows("They gave an end date")
        } footer: {
            if !hasEnd { Text("Without one, it lasts until you record another visit.") }
        }
        Ask("Is riding a bike OK?", note: "If they didn't say, choose No.") {
            Choice("Is riding OK?", value: $ridingOK)
        }
    }

    @ViewBuilder
    private func endRows(_ name: String) -> some View {
        Toggle(name, isOn: $hasEnd)
        if hasEnd {
            DatePicker(
                "Until", selection: Binding(get: { max(end, firstEnd) }, set: { end = $0 }), in: firstEnd...,
                displayedComponents: .date)
        }
    }

    private var signRows: some View {
        Section {
            ForEach(offered, id: \.self) { sign in
                Toggle(
                    isOn: Binding(
                        get: { signs.contains(sign) },
                        set: { if $0 { signs.insert(sign) } else { signs.remove(sign) } })
                ) {
                    Text(sign.choice)
                    Text(effect(of: sign)).font(.subheadline).foregroundStyle(.quietText)
                }
            }
        } header: {
            Text("What did they look at?").font(.headline).foregroundStyle(.mainText).textCase(nil)
        }
    }

    private var offered: [PainSign] {
        spot.openSigns.union((old?.body.signs ?? []).compactMap(PainSign.init)).sorted()
    }

    private func effect(of sign: PainSign) -> String {
        let config = model.known.config.pain
        guard sign.canBeQuiet else { return "Still means stop if it comes back." }
        let back = pain.map { " unless the pain reaches \($0 + config.reviewExtraPain)" } ?? ""
        return "Stays quiet for \(config.reviewQuietDays) days\(back.isEmpty ? "" : "," + back)."
    }

    private func isOn(_ value: Binding<Bool?>) -> Binding<Bool> {
        Binding(get: { value.wrappedValue == true }, set: { value.wrappedValue = $0 ? true : nil })
    }

    private var isReady: Bool {
        guard seenBy != nil, pain != nil, let result else { return false }
        return switch result {
        case .okWithLimits: visit?.limits != Store::Visit.Limits()
        case .noRunning: ridingOK != nil
        case .ok, .withdrawn: true
        }
    }

    private var visit: Store::Visit? {
        guard let seenBy, let result else { return nil }
        var visit = Store::Visit(
            issueID: old?.body.issueID ?? spot.id, date: Day(LocalDate(date)), seenBy: seenBy, result: result,
            tissue: tissue, signs: signs.map(\.rawValue).sorted(), painAtVisit: pain)
        let end = hasEnd ? Day(LocalDate(max(end, firstEnd))) : nil
        if result == .noRunning { (visit.noRunUntil, visit.ridingOK) = (end, ridingOK) }
        if result == .okWithLimits {
            var limits = limits
            limits.longestKm = longest.flatMap { $0 > 0 ? unit.km(from: $0) : nil }
            (visit.limits, visit.limitsUntil) = (limits, end)
        }
        return visit
    }

    private func save(_ writer: Writer) throws {
        guard let visit else { return }
        try writer.saveVisit(visit, correcting: old)
    }

    private var status: PainStatus? { model.preview(save)?.spots.first { $0.id == spot.id }?.status }
}
