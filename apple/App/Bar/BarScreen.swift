import BarVideo
import Design
import LiftFilm
import PhotosUI
import SwiftUI

struct BarScreen: View {
    let sets: [LoggedBarSet]
    @State private var chosen: LoggedBarSet?
    @State private var request: BarRequest?
    /// The tips come by themselves once, before the first recording.
    @AppStorage("filmTips") private var knowsTips = false
    @State private var tips: FilmTips.Reason?

    init(sets: [LoggedBarSet]) {
        self.sets = sets
        _chosen = State(initialValue: sets.onlyOne)
    }

    /// The exercise is sure if the lift has only one that can be filmed.
    private var title: String {
        if let chosen { return chosen.exercise }
        return Set(sets.map(\.exercise)).count == 1 ? sets[0].exercise : "Which set?"
    }

    var body: some View {
        BarPage { size in
            BarHeading(exercise: title) { SetMenu(sets: sets, chosen: $chosen) }
            BarColumns {
                PlatePicture(blocked: false)
                    .frame(height: min(340, max(178, size.height * 0.34)))
            } second: {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Bar path and speed").font(.title.bold())
                    Text("See how the bar moved on each rep.").foregroundStyle(.quietText)
                    VideoButtons(start: start).padding(.top, 12).disabled(chosen == nil)
                    Button("How to film a set") { tips = .asked }
                        .buttonStyle(TextButton()).frame(minHeight: 44)
                    Text(
                        chosen == nil
                            ? "Choose the set first."
                            : "Training follows the plate through the video to work out its path and speed. It needs a full-size plate, 45 cm across. Training films without sound at 240 frames per second. The recording is deleted once it is measured, or when you go back."
                    )
                    .font(.footnote).foregroundStyle(.quietText)
                }
            }
            .frame(maxHeight: .infinity)
            BarFooter { request = $0 }
        }
        .navigationTitle("Bar path")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.hidden, for: .tabBar)
        .navigationDestination(item: $request) {
            BarAttempt(sets: sets, chosen: $chosen, request: $0)
        }
        .sheet(item: $tips) { reason in
            FilmTips(reason: reason) {
                (knowsTips, tips) = (true, nil)
                if reason == .first { request = .film }
            }
        }
    }

    private func start(_ next: BarRequest) {
        if next == .film, !knowsTips { tips = .first } else { request = next }
    }
}

private enum BarRequest: Hashable {
    case film
    /// The video's ID in Photos.
    case pick(String?)
    #if DEBUG
        case example(BarExample)
        case unclear
    #endif
}

private struct VideoButtons: View {
    let start: (BarRequest) -> Void
    @State private var picked: PhotosPickerItem?

    var body: some View {
        VStack(spacing: 12) {
            Button {
                start(.film)
            } label: {
                Label("Film a set", systemImage: "video")
            }
            .buttonStyle(.main)
            // Only with the shared library does a picked video say which one it is.
            PhotosPicker(selection: $picked, matching: .videos, photoLibrary: .shared()) {
                Label("Pick a video", systemImage: "photo.on.rectangle")
                    .font(.headline).padding(.horizontal)
                    .frame(maxWidth: .widestButton, minHeight: 52)
                    .background(.quietFill, in: .rect(cornerRadius: 16))
            }
            .buttonStyle(.plain)
            .onChange(of: picked) {
                guard let picked else { return }
                self.picked = nil
                start(.pick(picked.itemIdentifier))
            }
        }
    }
}

private struct BarFooter: View {
    var isResult = false
    let start: (BarRequest) -> Void

    var body: some View {
        if isResult {
            Text("Not saved yet. These numbers are gone when you leave this page.")
                .font(.footnote).foregroundStyle(.quietText)
        }
        #if DEBUG
            Examples(start: start)
        #endif
    }
}

#if DEBUG
    private struct Examples: View {
        let start: (BarRequest) -> Void

        var body: some View {
            VStack(spacing: 0) {
                Divider()
                HStack(spacing: 16) {
                    Menu("Try an example") {
                        ForEach(BarExample.allCases, id: \.self) { example in
                            Button(example.rawValue) { start(.example(example)) }
                        }
                    }
                    .frame(minHeight: 44)
                    Divider().frame(height: 16)
                    Button("Unclear video") { start(.unclear) }
                        .buttonStyle(TextButton())
                }
                .font(.subheadline.weight(.semibold))
                Text("Demo · The examples are made up.").font(.footnote)
            }
            .foregroundStyle(.quietText)
        }
    }

#endif

private struct BarAttempt: View {
    let sets: [LoggedBarSet]
    @Binding var chosen: LoggedBarSet?
    @State var request: BarRequest
    @State private var result: Outcome?
    @State private var tips: FilmTips.Reason?
    @Environment(\.openURL) private var openURL

    private enum Outcome {
        /// Saving will be one call, with this and the chosen set. See docs/measuring.md.
        case reading(BarReading)
        #if DEBUG
            case example(BarExample)
        #endif
        case problem(NoBarReading)
    }

    var body: some View {
        Group {
            switch result {
            case .reading(let reading):
                if let chosen {
                    BarResult(set: BarSet(chosen, reading), earlier: []) {
                        BarHeading(exercise: chosen.exercise) {
                            // Another kind of lift would have to be measured again.
                            SetMenu(sets: sets.filter { $0.shape == reading.shape }, chosen: $chosen)
                        }
                    } footer: {
                        BarFooter(isResult: true, start: restart)
                    }
                }
            #if DEBUG
                case .example(let example):
                    let set = example.sets[0]
                    BarResult(set: set, earlier: Array(example.sets.dropFirst())) {
                        BarHeading(exercise: set.exercise) {
                            Text(
                                [set.weight, repWords(set.reps.count)].compactMap(\.self).joined(
                                    separator: " · "))
                        }
                    } footer: {
                        BarFooter(start: restart)
                    }
            #endif
            case .problem(let problem): unclear(problem)
            case nil: attempt
            }
        }
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.hidden, for: .tabBar)
    }

    @ViewBuilder private var attempt: some View {
        switch request {
        case .film:
            Filming { film in
                measuring { .recorded(film.takeMovie(), film.movement, gap: film.motionGap) }
            }
        case .pick(let id): measuring { .photo(id) }
        #if DEBUG
            case .example(let example):
                Measuring {
                    try await pretend($0)
                } finished: {
                    result = .example(example)
                } failed: {
                    result = .problem($0)
                }
            case .unclear:
                Measuring { progress in
                    try await pretend(progress)
                    throw NoBarReading(
                        reason:
                            "The rack hid the plate. Move the phone so the whole plate stays in view throughout the lift."
                    )
                } finished: {
                } failed: {
                    result = .problem($0)
                }
        #endif
        }
    }

    private func measuring(_ source: @escaping () -> BarSource) -> some View {
        Measuring { progress in
            guard let chosen else { throw NoBarReading(reason: "Choose the set first.") }
            return try await BarReading.read(source(), as: chosen.shape, progress: progress)
        } finished: {
            result = .reading($0)
        } failed: {
            result = .problem($0)
        }
    }

    private func unclear(_ problem: NoBarReading) -> some View {
        BarPage { size in
            BarColumns {
                PlatePicture(blocked: isUnclearExample)
                    .frame(height: min(292, max(160, size.height * 0.32)))
            } second: {
                VStack(alignment: .leading, spacing: 14) {
                    Text("No numbers from this video").font(.title.bold())
                    Text(problem.reason).foregroundStyle(.quietText)
                    if problem.opensSettings {
                        Button("Open Settings") {
                            if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                        }
                        .buttonStyle(TextButton())
                    }
                    if chosen != nil { VideoButtons { restart($0) } }
                    Button("How to film a set") { tips = .asked }
                        .buttonStyle(TextButton()).frame(minHeight: 44)
                }
            }
            .frame(maxHeight: .infinity)
            BarFooter(start: restart)
        }
        .navigationTitle("Bar path")
        .sheet(item: $tips) { FilmTips(reason: $0) { tips = nil } }
    }

    private var isUnclearExample: Bool {
        #if DEBUG
            request == .unclear
        #else
            false
        #endif
    }

    private func restart(_ source: BarRequest) {
        result = nil
        request = source
    }
}

#if DEBUG
    /// Stands in for the reader, for the examples.
    private func pretend(_ progress: (BarProgress) -> Void) async throws {
        for step in 1...40 {
            try await Task.sleep(for: .milliseconds(40))
            progress(.measuring(Double(step) / 40))
        }
    }

#endif

private struct Filming<Result: View>: View {
    @State private var film = LiftFilming(require240: true, look: { BarVideo.sight(in: $0)?.hint })
    @ViewBuilder let result: (LiftFilming) -> Result

    var body: some View {
        LiftRecorder(film: film) { result(film) }
            .navigationTitle(film.phase == .result ? "Bar path" : "Film a set")
    }
}

extension BarSight {
    fileprivate var hint: LiftHint {
        switch self {
        case .plate: LiftHint(text: "The plate is in view", isGood: true)
        case .tooClose: LiftHint(text: "Too close. Move the phone back", isGood: false)
        case .tooFar: LiftHint(text: "Too far. Move the phone closer", isGood: false)
        case .tooDark: LiftHint(text: "Too dark. Turn on more light", isGood: false)
        case .glare:
            LiftHint(text: "Bright light hides the plate. Close the door, or turn around", isGood: false)
        case .nothing:
            LiftHint(text: "No plate yet. Turn its flat side to the phone", isGood: false)
        }
    }
}

private struct Measuring<Answer>: View {
    let read: (@escaping @Sendable (BarProgress) -> Void) async throws -> Answer
    let finished: (Answer) -> Void
    let failed: (NoBarReading) -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scene
    @State private var getting: Double?
    @State private var progress = 0.0
    @State private var wasAway = false

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                Text(getting == nil ? "Finding the bar…" : "Getting the video…").font(.title.bold())
                Text(
                    getting == nil
                        ? "Training looks for the plate in each frame."
                        : "Photos is getting the original."
                )
                .foregroundStyle(.quietText)
                ProgressView(value: getting ?? progress)
                    .accessibilityLabel(getting == nil ? "Finding the bar" : "Getting the video")
                    .accessibilityValue(
                        (getting ?? progress).formatted(.percent.precision(.fractionLength(0))))
                Button("Cancel") { dismiss() }.buttonStyle(TextButton())
            }
            .multilineTextAlignment(.center)
            .frame(maxWidth: 350)
            .padding(28)
        }
        .defaultScrollAnchor(.center, for: .alignment)
        .navigationTitle("Bar path")
        .onChange(of: scene) { if scene == .background { wasAway = true } }
        .task {
            // A locked phone stops the reader, like leaving the app.
            UIApplication.shared.isIdleTimerDisabled = true
            defer { UIApplication.shared.isIdleTimerDisabled = false }
            do {
                let answer = try await read { step in Task { @MainActor in show(step) } }
                try Task.checkCancellation()
                finished(answer)
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled else { return }
                failed(
                    wasAway
                        ? NoBarReading(reason: "Measuring stopped. Keep the app open until it is done.")
                        : error as? NoBarReading ?? NoBarReading(reason: "Could not read the video."))
            }
        }
    }

    /// The steps may arrive out of order.
    private func show(_ step: BarProgress) {
        switch step {
        case .getting(let part): if progress == 0 { getting = max(getting ?? 0, part) }
        case .measuring(let part):
            getting = nil
            progress = max(progress, part)
        }
    }
}
