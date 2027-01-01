import AppLogic
import Core
import Design
import SwiftUI

/// Always opens the same editor as Settings, including its unsaved preview.
struct ChangeWeek: View {
    @Environment(AppModel.self) private var model
    @State private var editing = false

    var body: some View {
        if let week = model.week {
            Button {
                editing = true
            } label: {
                Text("Change your week")
                    .font(.headline)
            }
            .buttonStyle(TextButton(fullWidth: true, minHeight: 48))
            .multilineTextAlignment(.center)
            .background(.quietFill, in: .rect(cornerRadius: 14))
            .sheet(isPresented: $editing) { WeekEditor(week: week) }
        }
    }
}

/// A day uses the live plan. A move can change several cells while the sheet is up.
struct DayOptions: View {
    let weekday: Weekday
    var showsEditor = true
    /// Today has the button already.
    var showsStart = true
    @State private var moving = false
    @Environment(AppModel.self) private var model

    var body: some View {
        if let cell = model.known.cells(model.pick).first(where: { $0.day.weekday == weekday.rawValue }) {
            VStack(alignment: .leading, spacing: 12) {
                RunLinks(runs: model.known.weekRuns.filter { $0.run.day == cell.day })
                if cell.day == model.known.today, showsStart, let workout = model.startsToday {
                    StartWorkout(workout: workout).frame(maxWidth: .infinity)
                }
                if cell.day == model.known.today, cell.kind == .lift, !model.pick.isDone {
                    LiftLink()
                    if model.liftGoingOn == nil, let lift = model.todaysLift { LiftLines(next: lift) }
                }
                if cell.canMove {
                    Button("Move to another day") { moving = true }
                        .buttonStyle(.quiet)
                        .sheet(isPresented: $moving) { MoveSheet(cell: cell) }
                } else {
                    Text(note(cell)).foregroundStyle(.quietText)
                }
                if showsEditor, cell.day >= model.known.today { ChangeWeek() }
            }
        }
    }

    private func note(_ cell: WeekCell) -> String {
        if cell.state == .skipped { return "This day has passed. Nothing to make up." }
        if cell.kind == .rest, cell.day >= model.known.today {
            return "Rest days can’t move. You can change the days you have free."
        }
        if cell.state == .done { return "A finished day can’t move." }
        return "Change the race date in Plan."
    }
}

/// The week as it is planned now. The design sample also uses this without a database.
struct WeekScreen: View {
    let week: WeekPiece
    let change: String?
    @Environment(AppModel.self) private var model: AppModel?
    @State private var opened: DayPiece?

    var body: some View {
        let current = model?.picture() ?? week
        ScrollView {
            TrainingColumns {
                VStack(spacing: 14) {
                    ScreenTitle(current.isOver ? "Week done" : "This week")
                    WeekPicture(week: current, hasList: true)
                    if model != nil { ChangeWeek() }
                    if let change { Reason(change) }
                }
            } second: {
                VStack(spacing: 0) {
                    ForEach(current.days) { day in
                        Button {
                            opened = day
                        } label: {
                            HStack(spacing: 12) {
                                DayBadge(kind: day.kind, weekday: day.weekday)
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(day.weekday.name).font(.headline)
                                    Text(day.words).font(.subheadline).foregroundStyle(.quietText)
                                }
                                Spacer(minLength: 0)
                                Image(systemName: "chevron.right").imageScale(.small).foregroundStyle(
                                    .quietText)
                            }
                            .multilineTextAlignment(.leading)
                            .frame(minHeight: 58)
                            .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(day.spoken)
                        Divider()
                    }
                }
            }
            .padding(.horizontal, 22)
            .padding(.vertical, 16)
        }
        .background(.paper)
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $opened) { DaySheet(day: $0) }
    }
}
