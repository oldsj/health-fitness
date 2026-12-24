import AppLogic
import Core
import Design
import Store
import SwiftUI

/// The Today tab: the pick, and below it what the user tells the app every day.
struct TodayPage: View {
    @State private var sheet: Sheet?
    @State private var copy: CopyFile?
    @Environment(AppModel.self) private var model
    @Environment(\.dynamicTypeSize) private var size

    private enum Sheet: Identifiable {
        case feel, wrong, openSpot
        case checkIn(Known.Spot)

        var id: String {
            switch self {
            case .feel: "feel"
            case .wrong: "wrong"
            case .openSpot: "openSpot"
            case .checkIn(let spot): spot.id.text
            }
        }
    }

    private var known: Known { model.known }

    var body: some View {
        NavigationStack {
            Group {
                if known.wellbeing.emergencies.isEmpty { pick } else { NoTraining() }
            }
            .navigationTitle(known.today.text())
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                NavigationLink {
                    SettingsScreen()
                } label: {
                    Label("Settings", systemImage: "ellipsis")
                }
            }
        }
        .sheet(item: $sheet) { sheet in
            switch sheet {
            case .feel: FeelSheet { self.sheet = .wrong }
            case .wrong: FeelsWrongScreen()
            case .openSpot: OpenSpotScreen()
            case .checkIn(let spot): CheckInScreen(spot: spot, asks: spot.asks(known, now: .now))
            }
        }
        .copyExporter($copy)
    }

    /// Step 3 brings the pick. Then `TodayScreen` takes the place of the text, with a `WeekPiece` of
    /// all seven days, and Change today comes below it. The Design package plays the haptic of the
    /// snap. When the snap ends, change to the week without an animation.
    private var pick: some View {
        ScrollView {
            VStack(spacing: 14) {
                #if DEBUG
                    ScreenTitle("No pick yet")
                    Text("The workout for today comes with the next step of the build.")
                        .foregroundStyle(.quietText)
                        .multilineTextAlignment(.center)
                #endif
                rows
            }
            .padding(.horizontal, 22)
            .padding(.vertical, 20)
            .frame(maxWidth: .infinity)
        }
        .background(.paper)
        .safeAreaInset(edge: .bottom) {
            VStack(spacing: 4) {
                // Very large text would leave no room for the pick.
                if size.isAccessibilitySize {
                    Button("How do you feel?") { sheet = .feel }.buttonStyle(.main)
                } else {
                    FeelButtons()
                }
                Button("Something feels wrong") { sheet = .wrong }
                    .frame(maxWidth: .infinity, minHeight: 44)
            }
            .padding(.horizontal, 22)
            .padding(.vertical, 8)
            .background(.paper)
        }
    }

    /// What waits for the user.
    @ViewBuilder private var rows: some View {
        VStack(spacing: 10) {
            ForEach(known.spots.filter { $0.status.state == .stop }) { spot in
                row(
                    spot.name.capitalizedFirst, spot.status.result(runs: model.runs), "hand.raised.fill",
                    .stop
                ) {
                    sheet = .checkIn(spot)
                }
            }
            ForEach(known.spots.filter { $0.status.needsCheckIn && $0.status.state != .stop }) { spot in
                row("How is your \(spot.name)?", "Check in", spot.status.state.symbol) {
                    sheet = .checkIn(spot)
                }
            }
            ForEach(known.liftsToAskAbout, id: \.id) { lift in
                VStack(spacing: 10) {
                    Text("Did you train legs \(lift.body.day.date == known.today ? "today" : "yesterday")?")
                        .font(.headline)
                    HStack {
                        Button("Yes") { answer(true, about: lift.id) }
                        Button("No") { answer(false, about: lift.id) }
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.large)
                }
                .padding(14)
                .frame(maxWidth: .infinity)
                .background(.quietFill, in: .rect(cornerRadius: 16))
            }
            if known.input.hasNewSoreSpot {
                row("Something new is sore", "Describe it", "plus.circle") { sheet = .openSpot }
            }
            if model.local.needsCopy(now: .now) {
                row("Save a copy", "Sore spots and answers are only on this phone", "square.and.arrow.down") {
                    copy = model.makeCopy()
                }
            }
            if let days = model.daysLeft, days <= 30 {
                Text("This test version opens for \(counted(days, "more day")).")
                    .font(.subheadline)
                    .foregroundStyle(.quietText)
            }
        }
        .padding(.top, 10)
    }

    private func answer(_ trainedLegs: Bool, about lift: RecordID) {
        model.save { try $0.answer(Question.trainedLegs, .bool(trainedLegs), on: known.today, about: lift) }
    }

    private func row(
        _ title: String, _ text: String, _ symbol: String, _ color: SurfaceStyle = .mainText,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 14) {
                Image(systemName: symbol).font(.title3).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.headline)
                    Text(text).font(.subheadline)
                }
                .multilineTextAlignment(.leading)
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").imageScale(.small).accessibilityHidden(true)
            }
            .foregroundStyle(color)
            .padding(14)
            .background(.quietFill, in: .rect(cornerRadius: 16))
        }
        .buttonStyle(.plain)
    }
}

/// Fine, Tired or Ill. Ill stays on until the user says that it has passed.
struct FeelButtons: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dynamicTypeSize) private var size

    private var illness: [OpenReport] { model.known.reports.filter { $0.what == .ill } }

    var body: some View {
        if model.known.wellbeing.isIll {
            VStack(spacing: 8) {
                Text("You said you're ill. No training until it has passed.").font(.headline)
                    .multilineTextAlignment(.center)
                Button("It has passed") {
                    model.save { writer in
                        try writer.takeBack(
                            illness, because: .passed, undoMinutes: 0, today: Day(model.known.today))
                        try writer.saveFeel(.fine, on: Day(model.known.today))
                    }
                }
                .buttonStyle(.main)
            }
        } else {
            VStack(spacing: 8) {
                Text("How do you feel?").font(.headline).multilineTextAlignment(.center)
                let layout =
                    size.isAccessibilitySize
                    ? AnyLayout(VStackLayout(spacing: 8)) : AnyLayout(HStackLayout(spacing: 8))
                layout {
                    button("Fine", .fine)
                    button("Tired", .tired)
                    button("Ill", .ill)
                }
            }
        }
    }

    private func button(_ name: String, _ feel: DayFeel.Feel) -> some View {
        let isChosen = model.known.wellbeing.feel?.rawValue == feel.rawValue
        return Button {
            model.save { try $0.saveFeel(feel, on: Day(model.known.today)) }
        } label: {
            Text(name)
                .font(.headline)
                .frame(maxWidth: .infinity, minHeight: 48)
                .foregroundStyle(isChosen ? SurfaceStyle.paper : .mainText)
                .background(isChosen ? SurfaceStyle.mainText : .quietFill, in: .rect(cornerRadius: 12))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isChosen ? .isSelected : [])
    }
}

/// The same with very large text, on a page of its own.
private struct FeelSheet: View {
    let onWrong: () -> Void

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                FeelButtons()
                Button("Something feels wrong", action: onWrong).buttonStyle(.main)
            }
            .padding(22)
        }
    }
}
