import LiftFilm
import SwiftUI

struct LiftRecorder<Result: View>: View {
    @Environment(\.scenePhase) private var scene
    @Environment(\.dynamicTypeSize) private var type
    @Environment(\.horizontalSizeClass) private var width
    let film: LiftFilming
    @ViewBuilder let result: () -> Result

    private var live: Bool { scene != .background && film.phase != .result }

    var body: some View {
        Group {
            if film.phase == .result {
                result()
            } else {
                if width == .regular {
                    HStack(spacing: 28) {
                        preview
                        ScrollView {
                            VStack(spacing: 18) {
                                level
                                controls
                            }
                            .multilineTextAlignment(.center)
                        }
                        .scrollBounceBehavior(.basedOnSize)
                        .defaultScrollAnchor(.center, for: .alignment)
                        .frame(maxWidth: .infinity)
                    }
                    .padding(.horizontal, 22)
                    .padding(.bottom, 12)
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
        }
        .navigationBarTitleDisplayMode(.inline)
        .overlay {
            if scene != .active { Color(uiColor: .systemBackground).ignoresSafeArea() }
        }
        .task(id: live) {
            if live { await film.watchLevel() }
        }
        .task { await film.watchPicture() }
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
            level
            preview
        }
        .multilineTextAlignment(.center)
    }

    @ViewBuilder private var level: some View {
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
        if let message = film.message { Text(message) }
    }

    @ViewBuilder private var preview: some View {
        if film.cameraMissing {
            Text(
                film.motionMissing
                    ? "The camera is unavailable."
                    : "The camera is unavailable, but you can still use the level."
            )
            .frame(maxWidth: .infinity)
        } else {
            VStack(spacing: 10) {
                LiftFinder(film: film)
                Text("Plate in the circle, bar below the line.")
                    .font(.subheadline)
                    .accessibilityHidden(true)
                if let hint = film.hint, film.phase != .recording {
                    let sign = hint.isGood ? "checkmark.circle.fill" : "lightbulb.max"
                    Label(hint.text, systemImage: sign)
                        .font(.headline)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    @ViewBuilder private var controls: some View {
        switch film.phase {
        case .waiting:
            if !film.cameraMissing { ProgressView("Opening camera…") }
        case .ready:
            filmAction("Record", icon: "record.circle", run: film.record)
                .accessibilityHint("Recording starts in five seconds.")
        case .countdown(let seconds):
            filmAction(
                type.isAccessibilitySize ? "Cancel · \(seconds)" : "Cancel", icon: "xmark",
                run: film.cancelCountdown
            )
            .accessibilityValue("Recording in \(seconds)")
        case .starting:
            ProgressView("Starting…")
        case .recording:
            filmAction("Stop", icon: "stop.fill", run: film.stop)
                .onAppear { AccessibilityNotification.Announcement("Recording").post() }
        case .finishing:
            ProgressView("Finishing…")
        case .result:
            EmptyView()
        }
    }

}

@MainActor
func filmAction(_ title: String, icon: String, run: @escaping () -> Void) -> some View {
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
