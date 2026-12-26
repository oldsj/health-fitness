import Core
import Design
import RunFollowing
import RunRecorder
import SwiftUI
import WatchKit

/// The controls, the run and Apple's Now Playing side by side. The Crown turns from the run to its steps.
struct RunPages: View {
    let now: RunNow
    let recorder: Recorder
    @Binding var isWrong: Bool
    @State private var page = Page.run
    @State private var isEnding = false
    /// "Keep recording"
    @State private var walks = false
    @State private var notice: String?

    private enum Page: Hashable { case controls, run, music }

    var body: some View {
        if now.stage == .walkingBack, !walks {
            StopRunning(end: recorder.end) {
                // Someone who stopped to say so on the phone may have paused first. Then nothing of the way back
                // would be recorded.
                if now.isPaused { recorder.resume() }
                walks = true
                page = .run
            }
        } else {
            TabView(selection: $page) {
                RunControls(now: now, recorder: recorder, isWrong: $isWrong) {
                    if now.stage == .following { isEnding = true } else { recorder.end() }
                } back: {
                    page = .run
                }
                .tag(Page.controls)
                TabView {
                    RunPage(now: now, notice: notice, next: recorder.next)
                    if !now.parts.isEmpty { RunSteps(now: now) }
                }
                .tabViewStyle(.verticalPage)
                .tag(Page.run)
                NowPlayingView().tag(Page.music)
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
            .fullScreenCover(isPresented: $isEnding) { EndEarly(now: now, end: recorder.end) }
            .task(id: recorder.carriedOnAfter) {
                guard recorder.carriedOnAfter != nil else { return }
                notice = "Carried on"
                try? await Task.sleep(for: .seconds(6))
                notice = nil
            }
        }
    }
}

/// Big enough to hit while running.
private struct RunControls: View {
    let now: RunNow
    let recorder: Recorder
    @Binding var isWrong: Bool
    let end: () -> Void
    let back: () -> Void

    var body: some View {
        VStack(spacing: 6) {
            Grid(horizontalSpacing: 6, verticalSpacing: 6) {
                GridRow {
                    big(now.isPaused ? "Go on" : "Pause") {
                        if now.isPaused { recorder.resume() } else { recorder.pause() }
                        back()
                    }
                    big("End", action: end)
                }
                if now.canSkip || now.canAddOneMore {
                    GridRow {
                        if now.canSkip {
                            big("Skip this", now.part?.name(now.kind)) {
                                recorder.skip()
                                back()
                            }
                            .gridCellColumns(now.canAddOneMore ? 1 : 2)
                        }
                        if now.canAddOneMore {
                            big("One more", "It still fits") {
                                recorder.oneMore()
                                back()
                            }
                            .gridCellColumns(now.canSkip ? 1 : 2)
                        }
                    }
                }
            }
            // Also on the way back: it is the only way to report an emergency.
            Button("Something feels wrong") { isWrong = true }
                .buttonStyle(QuietButton(minHeight: 48))
        }
        .scenePadding(.horizontal)
    }

    private func big(_ title: String, _ more: String? = nil, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 0) {
                Text(title).font(.headline).minimumScaleFactor(0.8)
                if let more { Text(more).font(.caption2).foregroundStyle(.secondary) }
            }
            .lineLimit(1)
            .frame(maxHeight: .infinity)
        }
        .buttonStyle(QuietButton(minHeight: 44, sides: 4))
    }
}

/// The plan isn't done, so it asks once.
private struct EndEarly: View {
    let now: RunNow
    let end: () -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        Message(
            title: "End here?",
            text:
                "\(now.unit.text(km: now.km)) in \(runClock(now.seconds)). It counts as what you ran."
        ) {
            Button("End the run") {
                dismiss()
                end()
            }
            .buttonStyle(.main)
            Button("Keep going") { dismiss() }.buttonStyle(.quiet)
        }
    }
}

/// After a sore spot. The steps are over, and nothing asks for running anymore. Walking can be too much as well,
/// so it doesn't send anyone off on foot.
private struct StopRunning: View {
    let end: () -> Void
    let goOn: () -> Void

    var body: some View {
        ViewThatFits(in: .vertical) {
            content(.body)
            // On the smallest watch, so that both buttons are there without a scroll.
            ScrollView { content(.footnote) }
        }
        .scenePadding(.horizontal)
    }

    private func content(_ font: Font) -> some View {
        VStack(spacing: 3) {
            Text("Stop running")
                .font(.system(.title3, weight: .heavy).width(.expanded))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .accessibilityAddTraits(.isHeader)
            Text("Walk back only if that doesn't make it worse. If it does, get a ride.")
                .font(font)
                .fixedSize(horizontal: false, vertical: true)
            Button("End the run", action: end).buttonStyle(.main)
            Button("Keep recording", action: goOn).buttonStyle(.quiet)
        }
        .multilineTextAlignment(.center)
    }
}

/// The run's shape with where you are, then this part and what follows. Wide is long, high is hard.
private struct RunSteps: View {
    let now: RunNow

    private struct Row: Hashable {
        let when: String
        let what: String
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            GeometryReader { space in shape(space.size) }.frame(maxHeight: 62).accessibilityHidden(true)
            ForEach(rows, id: \.self) { row in
                HStack(spacing: 8) {
                    Text(row.when).foregroundStyle(.secondary).frame(width: 40, alignment: .leading)
                    Text(row.what).fontWeight(.semibold)
                }
                .lineLimit(1).minimumScaleFactor(0.7)
                .accessibilityElement(children: .combine)
            }
            Text("\(now.unit.text(km: now.km)), \(runClock(now.seconds))")
                .monospacedDigit().foregroundStyle(.secondary).frame(maxWidth: .infinity)
        }
        .scenePadding(.horizontal)
    }

    private var rows: [Row] {
        let rest = now.parts.dropFirst(now.partIndex).prefix(3).map { $0.step(now.kind, now.unit) }
        guard now.stage == .following, !rest.isEmpty else { return [Row(when: "Now", what: "Past the plan")] }
        return zip(["Now", "Next", "Then"], (rest + ["That's the run"]).prefix(3)).map(Row.init)
    }

    private func shape(_ size: CGSize) -> some View {
        let lengths = now.parts.map(\.shownSeconds)
        let all = max(1, lengths.reduce(0, +))
        let gap = min(2, size.width / Double(max(1, lengths.count)) / 4)
        let done = lengths.prefix(now.partIndex).reduce(0, +)
        let current = lengths.dropFirst(now.partIndex).first ?? 0
        let at = now.stage == .following ? (done + current * (1 - now.shareLeft)) / all : 1
        return ZStack(alignment: .bottomLeading) {
            HStack(alignment: .bottom, spacing: gap) {
                ForEach(Array(now.parts.enumerated()), id: \.offset) { index, part in
                    let color = part.role.isCalm ? PieceKind.easyRun.color : now.kind.piece.color
                    RoundedRectangle(cornerRadius: 2.4)
                        .fill(color.opacity(index < now.partIndex ? 1 : 0.5))
                        .frame(
                            width: max(
                                1, (size.width - gap * Double(lengths.count - 1)) * lengths[index] / all),
                            height: size.height * part.height(now.effort))
                }
            }
            Rectangle().fill(.white).frame(width: 2.4, height: size.height)
                .offset(x: min(size.width - 2.4, size.width * at))
        }
    }
}

extension RunScript.Part {
    /// How wide it is drawn. A part by distance as if at 7 minutes a km, which is close enough for a picture.
    fileprivate var shownSeconds: Double {
        switch length {
        case .seconds(let seconds): Double(seconds)
        case .km(let km): km * 420
        case .tap: 120
        }
    }

    fileprivate func height(_ effort: Int?) -> Double {
        switch role {
        case .hard: Double(max(5, effort ?? 8)) / 10
        case .quick: 0.7
        case .run, .warmUp, .coolDown: 0.35
        case .recovery: 0.24
        case .walk: 0.16
        }
    }
}
