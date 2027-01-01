import AppLogic
import Core
import Design
import Store
import SwiftUI

enum LiftPanel: String, Identifiable {
    case weight, last, rest, heart, gym, wrong
    var id: String { rawValue }
}

/// This screen owns presentation only. Every button carries the set or exercise that was drawn for it.
struct PhoneLiftScreen: View {
    let phone: PhoneLift
    let backToWeek: () -> Void
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @State private var panel: LiftPanel?
    @State private var finishing = false
    @State private var checksBefore: [RecordID]?

    private var flow: LiftFlow { phone.flow }
    private var checks: [RecordID] { model.known.spots.flatMap { [$0.id] + $0.checks.map(\.id) } }
    private var active: Bool { !model.liftPaused && flow.lift?.state == .live && flow.mayGoOn }
    private var followsHeart: Bool { active && phase == .active && (panel == nil || panel == .heart) }

    var body: some View {
        NavigationStack {
            Group {
                if !model.known.wellbeing.emergencies.isEmpty {
                    NoTraining()
                } else if model.known.hasPossibleClot {
                    Text(PainStatus.possibleClot).font(.headline).foregroundStyle(.stop).padding()
                } else if let lift = flow.lift {
                    contents(lift)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(.paper)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    if flow.screen != .summary || model.liftPaused {
                        Button("Leave lift", systemImage: "chevron.down") { dismiss() }
                            .accessibilityHint("Keeps the lift open above the tabs")
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    if active, flow.current != nil { Button("Finish") { finishing = true } }
                }
            }
        }
        .sheet(item: $panel, onDismiss: afterPanel) { panel in
            switch panel {
            case .heart: LiftHeartPage(phone: phone)
            case .gym:
                GymEditor(
                    gym: model.lifting.gym?.body.gear ?? .usual(WeightUnit(model.week?.weightUnit ?? .kg)))
            case .wrong: FeelsWrongScreen()
            case .rest:
                if let next = flow.planned { LiftRestPage(phone: phone, exercise: next.exercise) }
            case .weight:
                if let lift = flow.lift, let next = flow.planned {
                    LiftWeightPage(phone: phone, lift: lift, next: next)
                }
            case .last:
                if let done = flow.done { LiftRepsPage(phone: phone, done: done) }
            }
        }
        .confirmationDialog("Finish lift?", isPresented: $finishing, titleVisibility: .visible) {
            Button("Finish lift") { finish() }
            Button("Keep going", role: .cancel) {}
        } message: {
            if let lift = flow.lift {
                Text(
                    lift.hasWork
                        ? "\(lift.setsDone). Keep the sets you logged. The rest won’t count as misses."
                        : "No work sets logged. This lift won’t be saved.")
            }
        }
        .task(id: followsHeart) { if followsHeart { await phone.followHeart() } }
        .onChange(of: active) {
            if !active {
                finishing = false
                if panel != .wrong { panel = nil }
            }
        }
        // Finished on the watch. What somebody is saying about a pain stays until they are done.
        .onChange(of: flow.lift == nil) { if flow.lift == nil, panel != .wrong { dismiss() } }
        // A second tap on a button of a sheet isn't for the one below it.
        .onChange(of: panel) { phone.notePage() }
        .onChange(of: flow.current) {
            if panel == .weight || panel == .rest { panel = nil }
        }
        .onChange(of: flow.done) { if panel == .last { panel = nil } }
        .onChange(of: flow.lift?.id) { if panel != .wrong { panel = nil } }
    }

    private func contents(_ lift: LiftSession) -> some View {
        ScrollViewReader { scroll in
            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    if case .apart = phone.inStep {
                        Label("Out of step with your watch", systemImage: "applewatch")
                            .font(.subheadline).foregroundStyle(.quietText)
                    }
                    if phone.isNotSaved { Text("That wasn’t saved. Try again.").font(.headline) }
                    switch flow.screen {
                    case .summary:
                        LiftEnd(phone: phone, lift: lift, done: backToWeek)
                    case .ill:
                        Text("Rest until it passes").sectionHeading()
                        Text("Your sets are saved.")
                        Button("Finish lift") { finishing = true }.buttonStyle(.main)
                    case .stop(let exercises, let ruledOut):
                        stopped(exercises, ruledOut: ruledOut)
                    case .set, .rest, .changeover, .skipped, .nothingLeft:
                        TrainingColumns {
                            VStack(alignment: .leading, spacing: 8) {
                                HStack {
                                    LiftHeart(phone: phone) { panel = .heart }
                                    Spacer()
                                    menu
                                }
                                if case .skipped(let skip) = flow.screen {
                                    skipped(skip)
                                } else if let next = flow.planned {
                                    CurrentLiftSet(phone: phone, lift: lift, next: next, panel: $panel)
                                } else {
                                    end(lift)
                                }
                                LiftQuestion(phone: phone)
                            }
                        } second: {
                            VStack(alignment: .leading, spacing: 12) {
                                LiftSets(phone: phone, lift: lift, panel: $panel)
                                SetsFromNextTime(lift: lift)
                                Button("Something feels wrong", action: wrong).buttonStyle(.quiet)
                            }
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .id("lift")
                .padding(.horizontal, 22).padding(.bottom, 24)
            }
            .scrollBounceBehavior(.basedOnSize)
            .onChange(of: flow.current?.id) { scroll.scrollTo("lift", anchor: .top) }
            .onChange(of: active) { scroll.scrollTo("lift", anchor: .top) }
        }
    }

    private var menu: some View {
        Menu {
            if let next = flow.planned {
                if next.set.role == .warmup {
                    Button("Skip warm-ups") { phone.tap { try $0.skipWarmUps(of: next.set, now: .now) } }
                }
                Button("Change weight") { panel = .weight }
                if next.count != next.set.goal {
                    Button("Back to \(next.exercise.amount(next.set.goal))") {
                        phone.tap { $0.planReps(next.set.goal, of: next.set, now: .now) }
                    }
                }
                Button("Rest and reminder") { panel = .rest }
                let verb = next.exercise.doneWork == 0 ? "Skip" : "Stop"
                Button("\(verb) \(next.exercise.plan.name.lowercasedFirst)") {
                    phone.tap { try $0.skipExercise(of: next.set, now: .now) }
                }
            }
            if !flow.others.isEmpty {
                Menu("Do another first") {
                    ForEach(flow.others) { exercise in
                        Button(exercise.plan.name) { phone.tap { $0.doFirst(exercise, now: .now) } }
                    }
                }
            }
            if !flow.resumable.isEmpty {
                Menu("Resume an exercise") {
                    ForEach(flow.resumable) { exercise in
                        Button(exercise.plan.name) { phone.tap { try $0.resume(exercise, now: .now) } }
                    }
                }
            }
            if let exercise = flow.exerciseToAddTo {
                Button("One more set of \(exercise.plan.name.lowercasedFirst)") {
                    phone.tap {
                        guard $0.exerciseToAddTo?.id == exercise.id else { return nil }
                        return try $0.addSet(now: .now)
                    }
                }
            }
            Button("Your gym") { panel = .gym }
            Button("Something feels wrong", action: wrong)
            Button("Finish lift") { finishing = true }
        } label: {
            Image(systemName: "ellipsis").font(.title3.bold())
                .frame(width: 44, height: 44).background(.quietFill, in: .circle)
        }
        .accessibilityLabel("Exercise options")
    }

    private func end(_ lift: LiftSession) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            ScreenTitle(
                lift.doneSets == lift.plannedSets && lift.hasWork ? "All sets done" : "No sets left")
            Text(lift.setsDone).foregroundStyle(.quietText)
            LastLiftSet(phone: phone, panel: $panel)
            Button("Finish lift") {
                if lift.hasWork { finish() } else { finishing = true }
            }.buttonStyle(LogButton())
            ForEach(flow.resumable) { exercise in
                Button("Resume \(exercise.plan.name.lowercasedFirst)") {
                    phone.tap { try $0.resume(exercise, now: .now) }
                }.buttonStyle(.quiet)
            }
        }
    }

    private func finish() { phone.tap { try $0.finish(now: .now) } }

    private func skipped(_ skip: LiftFlow.Skip) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("\(skip.exercise.plan.name) \(skip.exercise.doneWork == 0 ? "skipped" : "stopped")")
                .sectionHeading()
            Text("Why?").foregroundStyle(.quietText)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 120))]) {
                Button("In use") { explain(.other) }
                Button("No time") { explain(.time) }
                Button("Tired") { explain(.tired) }
                Button("Sore") {
                    if explain(.pain) { panel = .wrong }
                }
            }.buttonStyle(.quiet)
            Button("Undo skip") { phone.tap { try $0.undo(nil, now: .now) } }.buttonStyle(.main)
        }
    }

    @discardableResult private func explain(_ reason: LiftEvent.Reason) -> Bool {
        phone.tap { try $0.explainSkip(reason, now: .now) }
    }

    private func stopped(_ exercises: [LiftSession.Exercise], ruledOut: Bool) -> some View {
        let names = exercises.map { $0.plan.name.lowercasedFirst }.formatted(.list(type: .and))
        let over = !exercises.contains(where: \.isOpen)
        return VStack(alignment: .leading, spacing: 14) {
            Text(over ? "Did \(names) hurt?" : "Stop \(names)" + (ruledOut ? "" : "?")).sectionHeading()
            Text("Your sets are saved. This won’t count as a miss.")
            Button(over ? "Yes" : "Carry on with the rest") {
                phone.tap { try $0.stopExercises(exercises, now: .now) }
            }.buttonStyle(.main)
            if !ruledOut {
                Button(over ? "No, keep going" : "Keep going") { phone.tap { $0.keepGoing(now: .now) } }
                    .buttonStyle(.quiet)
            }
            Button("Finish lift") { finishing = true }.buttonStyle(.quiet)
        }
    }

    private func wrong() {
        checksBefore = checks
        panel = .wrong
    }

    private func afterPanel() {
        phone.notePage()
        if let checksBefore, checksBefore != checks { phone.askToStop() }
        checksBefore = nil
        if flow.lift == nil { dismiss() }
    }
}
