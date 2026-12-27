import ProbeLogic
import SwiftUI

struct FilmLiftView: View {
    @Environment(\.scenePhase) private var scene
    @Environment(\.dynamicTypeSize) private var type
    @State private var film = LiftFilming()

    private var live: Bool { scene != .background && film.phase != .result }

    var body: some View {
        Group {
            if film.phase == .result {
                result
            } else {
                VStack(spacing: 12) {
                    if type.isAccessibilitySize {
                        ScrollView { finder.fixedSize(horizontal: false, vertical: true) }
                    } else {
                        finder
                    }
                    controls
                }
                .padding(.horizontal, 22)
                .padding(.bottom, 12)
            }
        }
        .navigationTitle("Film a lift")
        .navigationBarTitleDisplayMode(.inline)
        .overlay {
            if scene != .active { Color(uiColor: .systemBackground).ignoresSafeArea() }
        }
        .task(id: live) {
            if live { await film.watchLevel() }
        }
        .task(id: live && film.phase == .waiting) {
            if live && film.phase == .waiting { await film.open() }
        }
        .onChange(of: scene) {
            if scene == .background { film.close(leaving: false) }
        }
        .onChange(of: live, initial: true) {
            UIApplication.shared.isIdleTimerDisabled = live
        }
        .onDisappear {
            UIApplication.shared.isIdleTimerDisabled = false
            film.close(leaving: true)
        }
    }

    private var finder: some View {
        VStack(spacing: 12) {
            #if targetEnvironment(simulator)
                Text("Simulator").font(.headline)
            #endif
            if let display = film.level {
                LevelReadout(display: display)
            } else if film.motionMissing {
                Text(
                    film.cameraMissing
                        ? "The level is unavailable." : "The level is unavailable, but you can still film.")
            } else {
                Text("Checking the level…")
            }
            if film.cameraMissing {
                Text(
                    film.motionMissing
                        ? "The camera is unavailable."
                        : "The camera is unavailable, but you can still use the level.")
                Spacer()
            } else {
                LiftFinder(film: film)
                Text("Plate in the circle, bar below the line.")
                    .font(.subheadline)
                    .accessibilityHidden(true)
            }
            if let message = film.message { Text(message) }
        }
        .multilineTextAlignment(.center)
    }

    @ViewBuilder private var controls: some View {
        switch film.phase {
        case .waiting:
            if !film.cameraMissing { ProgressView("Opening camera…") }
        case .ready:
            action("Record", icon: "record.circle", run: film.record)
                .accessibilityHint("Recording starts in five seconds.")
        case .countdown(let seconds):
            action(
                type.isAccessibilitySize ? "Cancel · \(seconds)" : "Cancel", icon: "xmark",
                run: film.cancelCountdown
            )
            .accessibilityValue("Recording in \(seconds)")
        case .starting:
            ProgressView("Starting…")
        case .recording:
            action("Stop", icon: "stop.fill", run: film.stop)
                .onAppear { AccessibilityNotification.Announcement("Recording").post() }
        case .finishing:
            ProgressView("Finishing…")
        case .result:
            EmptyView()
        }
    }

    private func action(_ title: String, icon: String, run: @escaping () -> Void) -> some View {
        Button(action: run) {
            Label(title, systemImage: icon)
                .font(.title3.bold())
                .padding(.vertical, 8)
                .frame(maxWidth: .infinity, minHeight: 52)
                .foregroundStyle(Color(uiColor: .systemBackground))
                .background(.primary, in: .rect(cornerRadius: 16))
        }
        .buttonStyle(.plain)
    }

    private var result: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                #if targetEnvironment(simulator)
                    Text("Simulator · No video recorded").font(.headline)
                #endif
                if let movement = film.movement {
                    let start = movement.start
                    Text(movement.rough ? "Rough" : "Lift filmed")
                        .font(.largeTitle.weight(.heavy)).fontWidth(.expanded)
                    if movement.rough { Text("Your phone moved more than 1°.") }
                    if start.level {
                        Text("Level at the start")
                    } else {
                        if !start.leanOK { Text("Lean was over 1° at the start.") }
                        if !start.tiltOK { Text("Tilt was over 5° at the start.") }
                    }
                    measurement("Starting lean", start.lean, positive: "right", negative: "left")
                    measurement("Starting tilt", start.tilt, positive: "up", negative: "down")
                    measurement("Largest change", movement.largestChange)
                } else {
                    Text("No level reading at the start.")
                }
                if film.motionGap { Text("Couldn’t check for movement for the whole lift.") }
                if let rate = film.rate {
                    Text("\(rate, specifier: "%.1f") frames per second")
                } else {
                    Text("Frame rate unavailable")
                }
                Divider()
                if let message = film.message { Text(message) }
                if film.movie != nil {
                    Text("Leaving deletes this video. If you save it, Photos may copy it to iCloud.")
                        .font(.subheadline)
                    BigButton("Save to Photos") { await film.save() }
                    Button("Delete", role: .destructive, action: film.deleteMovie)
                        .frame(maxWidth: .infinity, minHeight: 52)
                } else {
                    action("Film again", icon: "arrow.counterclockwise", run: film.again)
                }
            }
            .disabled(film.saving)
            .font(.title3)
            .monospacedDigit()
            .padding(22)
        }
    }

    private func measurement(
        _ title: String, _ value: Double, positive: String = "", negative: String = ""
    ) -> some View {
        let direction = abs(value) < 0.005 ? "" : (value > 0 ? positive : negative)
        return VStack(alignment: .leading) {
            Text(title).font(.subheadline)
            Text("\(abs(value), specifier: "%.2f")° \(direction)").bold()
        }
        .accessibilityElement(children: .combine)
    }
}

private struct LevelReadout: View {
    @Environment(\.dynamicTypeSize) private var type
    let display: LiftLevel

    var body: some View {
        let angles = display.angles
        let layout = type.isAccessibilitySize ? AnyLayout(VStackLayout()) : AnyLayout(HStackLayout())
        VStack(spacing: 8) {
            if display.level {
                Label("Level", systemImage: "checkmark.circle.fill")
                    .font(.title2.bold())
                    .foregroundStyle(Color(red: 0.03, green: 0.28, blue: 0.20))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 4)
                    .background(Color(red: 0.38, green: 0.84, blue: 0.68), in: .rect(cornerRadius: 10))
            } else {
                Text(type.isAccessibilitySize ? "Adjust" : "Adjust the phone")
                    .font(.title2.bold())
                    .padding(.vertical, 4)
            }
            layout {
                axis("Lean", angles.lean, positive: "left", negative: "right")
                axis("Tilt", angles.tilt, positive: "down", negative: "up")
            }
        }
        .onChange(of: display.level) {
            AccessibilityNotification.Announcement(display.level ? "Level" : "Out of level").post()
        }
    }

    private func axis(_ title: String, _ angle: Double, positive: String, negative: String) -> some View {
        let direction = abs(angle) < 0.05 ? "" : (angle > 0 ? positive : negative)
        return VStack(spacing: 2) {
            HStack(spacing: 4) {
                Image(systemName: direction.isEmpty ? "checkmark" : "arrow." + direction)
                    .accessibilityHidden(true)
                Text("\(abs(angle), specifier: "%.1f")°").monospacedDigit()
            }
            .font(.largeTitle.weight(.heavy))
            .lineLimit(1)
            .minimumScaleFactor(0.52)
            Text("\(title) \(direction)").font(.headline)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }
}
