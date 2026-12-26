import AppLogic
import Core
import Design
import SwiftUI

/// From the first launch to Today: one button, Apple's own question, and the past coming in. No forms. What the app
/// wants to know besides, it asks later, one thing at a time (`NextQuestion`).
struct Opening: View {
    @State private var hasArrived = false
    @Environment(AppModel.self) private var model

    var body: some View {
        Group {
            if !model.local.hasBegun {
                FirstPage()
            } else if hasArrived, let past = model.past {
                AfterImport(found: past, goOn: model.finishOpening)
            } else {
                Arriving { hasArrived = true }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(.paper)
    }
}

private struct FirstPage: View {
    @State private var isBringingIn = false
    @Environment(AppModel.self) private var model
    @Environment(\.dynamicTypeSize) private var size

    var body: some View {
        ScrollView {
            VStack(spacing: 28) {
                // Very large text needs the room.
                if !size.isAccessibilitySize { WeekCover().frame(maxWidth: 300) }
                VStack(spacing: 12) {
                    ScreenTitle("Start with your history")
                    Text("Your recent workouts and sleep help pick your daily workout.")
                        .font(.title3)
                        .foregroundStyle(.quietText)
                        .multilineTextAlignment(.center)
                }
            }
            .padding(.horizontal, 22)
            .padding(.vertical, 24)
            .frame(maxWidth: .infinity)
        }
        .scrollBounceBehavior(.basedOnSize)
        .defaultScrollAnchor(.center, for: .alignment)
        .safeAreaInset(edge: .bottom) {
            VStack(spacing: 4) {
                Button(action: model.begin) { Label("Use Apple Health", systemImage: "heart.fill") }
                    .buttonStyle(.main)
                // Only a copy has a week by now.
                if model.week == nil {
                    Button("Bring in a saved copy") { isBringingIn = true }
                        .font(.subheadline)
                        .foregroundStyle(.quietText)
                        .frame(minHeight: 44)
                } else {
                    Text("Your saved copy is in. What is newer comes from Apple Health.")
                        .font(.subheadline)
                        .foregroundStyle(.quietText)
                        .multilineTextAlignment(.center)
                        .frame(minHeight: 44)
                }
            }
            // The largest text would leave no room for what the button is for.
            .dynamicTypeSize(...DynamicTypeSize.accessibility1)
            .padding(.horizontal, 22)
            .padding(.top, 8)
            .background(.paper)
        }
        .copyImporter(isPresented: $isBringingIn)
    }
}

/// The newest weeks as they come in, each with what was done in it. It goes on by itself, as soon as there is
/// something for today.
private struct Arriving: View {
    let goOn: () -> Void
    /// How many weeks are on screen. They come one after the other, also when they are all in at once.
    @State private var shown = 0
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var size

    private static let weeks = 4
    private var known: Known { model.known }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                ScreenTitle("Looking in Apple Health").frame(maxWidth: .infinity)
                VStack(alignment: .leading, spacing: 18) {
                    ForEach(Array(known.pastWeeks(Self.weeks).enumerated()), id: \.element.id) { ago, week in
                        row(week, ago, isIn: ago < shown)
                    }
                }
                if model.couldNotRead {
                    Text("Apple Health can't be read right now.").font(.headline)
                } else {
                    Text("Bringing in your newest weeks first. Older years follow in the background.")
                        .foregroundStyle(.quietText)
                }
            }
            .padding(.horizontal, 22)
            .padding(.vertical, 24)
        }
        .scrollBounceBehavior(.basedOnSize)
        .safeAreaInset(edge: .bottom) {
            if model.couldNotRead {
                VStack(spacing: 4) {
                    Button("Try again") { Task { await model.readHealth(asking: true) } }.buttonStyle(.main)
                    Button("Go on without it", action: model.finishOpening).frame(minHeight: 44)
                }
                .dynamicTypeSize(...DynamicTypeSize.accessibility1)
                .padding(.horizontal, 22)
                .padding(.top, 8)
                .background(.paper)
            }
        }
        .task {
            while !Task.isCancelled, shown < Self.weeks {
                if isRead(shown) || model.isPastIn {
                    withAnimation(reduceMotion ? nil : .spring(duration: 0.45, bounce: 0.25)) { shown += 1 }
                    try? await Task.sleep(for: .milliseconds(reduceMotion ? 150 : 380))
                } else {
                    try? await Task.sleep(for: .milliseconds(60))
                }
            }
            while !Task.isCancelled, !model.isPastIn { try? await Task.sleep(for: .milliseconds(100)) }
            // Long enough to read the last one.
            try? await Task.sleep(for: .milliseconds(700))
            if !Task.isCancelled { goOn() }
        }
    }

    /// All of that week is in.
    private func isRead(_ ago: Int) -> Bool {
        let start = known.today.weekStart.adding(days: -7 * ago)
        return model.local.health.monthsDone > 0 || model.arrivedFrom.map { $0 < start } ?? false
    }

    private func row(_ week: PastWeek, _ ago: Int, isIn: Bool) -> some View {
        let layout =
            size.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8)) : AnyLayout(HStackLayout(spacing: 12))
        return layout {
            VStack(alignment: .leading, spacing: 2) {
                Text(ago == 0 ? "This week" : ago == 1 ? "Last week" : "\(ago) weeks ago").font(.headline)
                Text(isIn ? words(week) : " ").font(.subheadline).foregroundStyle(.quietText)
            }
            if !size.isAccessibilitySize { Spacer(minLength: 0) }
            HStack(spacing: 3) {
                ForEach(Array(week.workouts.prefix(7).enumerated()), id: \.offset) { index, kind in
                    FlatPiece(kind.piece)
                        .frame(height: 30)
                        .scaleEffect(isIn ? 1 : 0.4)
                        .opacity(isIn ? 1 : 0)
                        .animation(
                            reduceMotion
                                ? nil : .spring(duration: 0.4, bounce: 0.3).delay(Double(index) * 0.05),
                            value: isIn)
                }
            }
            .frame(minHeight: 30)
        }
        .opacity(isIn ? 1 : 0.35)
        .accessibilityElement(children: .combine)
        .accessibilityHidden(!isIn)
    }

    /// "3 runs, 2 lifts, 14 mi"
    private func words(_ week: PastWeek) -> String {
        guard !week.workouts.isEmpty else { return "Nothing found" }
        let counts = HealthWorkout.Kind.allCases.filter { week.count($0) > 0 }
            .map { counted(week.count($0), $0.name) }
        let unit = (model.week ?? WeekSettings(locale: .current)).distanceUnit
        return (counts + (week.km > 0 ? [unit.text(km: week.km)] : [])).joined(separator: ", ")
    }
}

extension HealthWorkout.Kind {
    /// Which kind of run it was isn't known.
    fileprivate var piece: PieceKind {
        switch self {
        case .run: .easyRun
        case .ride: .ride
        case .walk: .walk
        case .lift: .lift
        }
    }
}
