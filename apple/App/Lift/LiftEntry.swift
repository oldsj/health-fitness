import AppLogic
import Core
import Design
import Store
import SwiftUI

extension EnvironmentValues {
    @Entry var liftPresented: Binding<Bool> = .constant(false)
}

extension AppModel {
    var liftPaused: Bool { !known.wellbeing.emergencies.isEmpty || known.hasPossibleClot }

    var canOpenLift: Bool { !liftPaused && phoneLift?.flow.lift != nil }
}

/// The bar belongs to the tabs, so leaving the lift or relaunching the app reaches the same set.
struct LiftBar: View {
    let phone: PhoneLift
    @Environment(\.liftPresented) private var presented

    var body: some View {
        Button {
            presented.wrappedValue = true
        } label: {
            HStack(spacing: 10) {
                IconShape(PieceKind.lift).frame(width: 24, height: 24)
                if phone.flow.mayGoOn, let next = phone.flow.planned {
                    let number = next.exercise.numberOfSet(next.set)
                    let total = next.exercise.sets.count { $0.role == next.set.role }
                    ViewThatFits(in: .horizontal) {
                        Text("Lift, \(next.position.lowercasedFirst)").fixedSize()
                        Text("Lift, set \(number) of \(total)").fixedSize()
                        Text("Lift, \(next.short)").fixedSize()
                        Text("Lift")
                    }
                    .accessibilityLabel("Lift, \(next.exercise.plan.name), \(next.position)")
                } else {
                    Text(phone.flow.screen == .summary ? "Lift done" : "Lift in progress")
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.up").imageScale(.small)
            }
            .font(.subheadline.bold())
            .padding(.horizontal, 16)
            .frame(maxWidth: .infinity, minHeight: 44).contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityHint("Opens your lift")
    }
}

struct StartLift: View {
    let phone: PhoneLift
    @State private var asking = false
    @State private var starting = false
    @State private var changed = false
    @Environment(AppModel.self) private var model
    @Environment(\.liftPresented) private var presented

    var body: some View {
        if let today = phone.flow.next, today.canStart, !model.liftPaused, !model.known.wellbeing.isIll {
            VStack(spacing: 4) {
                Button("Start lift", systemImage: "play.fill") {
                    if phone.flow.reminder == nil { asking = true } else { start(today) }
                }
                .buttonStyle(.main)
                .disabled(starting)
                .confirmationDialog(
                    "Remind you when rest ends?", isPresented: $asking, titleVisibility: .visible
                ) {
                    ForEach(RestReminder.allCases, id: \.self) { choice in
                        Button(choice.label) { start(today, reminder: choice) }
                    }
                }
                if model.watch == .ready || model.watch == .unknown {
                    let opener = model.watchOpener
                    Button(opener.isAsking ? "Opening on your watch…" : "Start on your watch only") {
                        Task { await opener.open(.lift, model.pick) }
                    }
                    .buttonStyle(TextButton()).font(.subheadline.weight(.semibold))
                    .disabled(opener.isAsking || starting)
                    switch opener.answer(for: model.pick) {
                    case .opened: Text("Tap Start on your watch.")
                    case .isBusy: Text("Your watch is busy with a workout.")
                    case .some(.none): Text("Your watch didn’t answer. Open the app there and tap Start.")
                    case nil: EmptyView()
                    }
                }
                if phone.isNotSaved { Text("That wasn’t saved. Try again.").font(.headline) }
                if changed { Text("Today has changed. Check your lift before you start.") }
            }
            .multilineTextAlignment(.center)
            .font(.subheadline).foregroundStyle(.quietText)
        }
    }

    private func start(_ shown: LiftToday, reminder: RestReminder? = nil) {
        guard !starting else { return }
        starting = true
        changed = false
        let day = model.known.today
        Task {
            defer { starting = false }
            if let reminder {
                await phone.choose(reminder)
                guard !phone.isNotSaved else { return }
            } else {
                await phone.askForNotifications()
            }
            #if DEBUG
                let mayAsk = !TestData.isInvented || UserDefaults.standard.bool(forKey: "askHealth")
            #else
                let mayAsk = true
            #endif
            if mayAsk, await phone.hasToAsk() { await phone.ask() }
            if model.canOpenLift {
                presented.wrappedValue = true
                return
            }
            guard day == model.known.today, phone.flow.next == shown, !model.liftPaused,
                !model.known.hasPlan || model.startsToday == .lift
            else {
                changed = true
                return
            }
            if phone.start(shown, model.known.hasPlan ? model.pick : nil, model.known) {
                presented.wrappedValue = true
            }
        }
    }
}

extension RestReminder {
    var label: String {
        switch self {
        case .off: "Off"
        case .tap: "Tap"
        case .sound: "Tap and sound"
        }
    }
}

extension LiftSession.Exercise {
    func numberOfSet(_ set: LiftSession.Set) -> Int {
        (sets.filter { $0.role == set.role }.firstIndex { $0.id == set.id } ?? 0) + 1
    }

    func position(_ set: LiftSession.Set, short: Bool = false) -> String {
        if set.role == .top { return "Top set" }
        let label = "\(set.role.name) \(numberOfSet(set))"
        return short ? label : label + " of \(sets.count { $0.role == set.role })"
    }

    var holds: Bool { plan.slot.target.isSeconds }
    func amount(_ reps: Int) -> String { holds ? counted(reps, "second") : counted(reps, "rep") }
}

extension LiftFlow.Reps {
    var position: String { exercise.position(set) }
    var short: String { exercise.position(set, short: true).lowercasedFirst }
}
