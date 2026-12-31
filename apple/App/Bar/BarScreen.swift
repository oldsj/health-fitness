#if DEBUG
    import Design
    import PhotosUI
    import ProbeLogic
    import SwiftUI

    struct BarScreen: View {
        @State private var request: BarRequest?
        private let set = BarExample.clean.sets[0]

        var body: some View {
            BarPage { size in
                BarHeading(set: set)
                BarColumns {
                    PlatePicture(blocked: false)
                        .frame(height: min(340, max(178, size.height * 0.34)))
                } second: {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Bar path and speed").font(.title.bold())
                        Text("See how the bar moved on each rep.").foregroundStyle(.quietText)
                        VideoButtons { request = $0 }.padding(.top, 12)
                        Text(
                            "Film without sound at 240 frames per second. The recording is deleted when you finish or go back."
                        )
                        .font(.footnote).foregroundStyle(.quietText)
                    }
                }
                .frame(maxHeight: .infinity)
                Examples { request = $0 }
            }
            .navigationTitle("Set complete")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar(.hidden, for: .tabBar)
            .navigationDestination(item: $request) { BarAttempt(request: $0) }
        }
    }

    private enum BarRequest: Hashable {
        case film
        case pick(PhotosPickerItem)
        case example(BarExample)
        case unclear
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
                PhotosPicker(selection: $picked, matching: .videos, preferredItemEncoding: .current) {
                    Label("Pick a video", systemImage: "photo.on.rectangle")
                        .font(.headline).padding(.horizontal)
                        .frame(maxWidth: .widestButton, minHeight: 52)
                        .background(.quietFill, in: .rect(cornerRadius: 16))
                }
                .buttonStyle(.plain)
                .onChange(of: picked) {
                    guard let picked else { return }
                    self.picked = nil
                    start(.pick(picked))
                }
            }
        }
    }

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
                Text("Demo · All results are made up.").font(.footnote)
            }
            .foregroundStyle(.quietText)
        }
    }

    private struct BarAttempt: View {
        @State var request: BarRequest
        @State private var result: BarSet?
        @State private var problem: String?
        @State private var earlier: [BarSet] = []

        var body: some View {
            Group {
                if let result {
                    BarResult(set: result, earlier: earlier) {
                        Examples { restart($0) }
                    }
                } else if let problem {
                    BarPage { size in
                        BarColumns {
                            PlatePicture(blocked: true)
                                .frame(height: min(292, max(160, size.height * 0.32)))
                        } second: {
                            VStack(alignment: .leading, spacing: 14) {
                                Text("The plate went out of view").font(.title.bold())
                                Text(problem).foregroundStyle(.quietText)
                                VideoButtons { restart($0) }
                            }
                        }
                        .frame(maxHeight: .infinity)
                        Examples { restart($0) }
                    }
                    .navigationTitle("Bar path")
                } else if request == .film {
                    Filming { film in
                        working { .recorded(film.takeMovie(), film.movement, gap: film.motionGap) }
                    }
                } else {
                    working { .request(request) }
                }
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar(.hidden, for: .tabBar)
        }

        private func restart(_ source: BarRequest) {
            result = nil
            problem = nil
            earlier = []
            request = source
        }

        private func working(_ video: @escaping () -> BarVideoInput) -> some View {
            Measuring(video: video) { measured in
                if let example = BarExample(rawValue: measured.exercise) {
                    earlier = Array(example.sets.dropFirst())
                }
                result = measured
            } unclear: {
                problem = $0
            }
        }
    }

    private struct Filming<Result: View>: View {
        @State private var film = LiftFilming(require240: true)
        @ViewBuilder let result: (LiftFilming) -> Result

        var body: some View {
            LiftRecorder(film: film) { result(film) }
                .navigationTitle(film.phase == .result ? "Bar path" : "Film a set")
        }
    }

    private enum BarVideoInput {
        case recorded(URL?, LiftMovement?, gap: Bool)
        case request(BarRequest)
    }

    private struct UnclearVideo: Error {
        let reason: String
    }

    private struct Measuring: View {
        let video: () -> BarVideoInput
        let finished: (BarSet) -> Void
        let unclear: (String) -> Void
        @Environment(\.dismiss) private var dismiss
        @State private var progress = 0.0

        var body: some View {
            ScrollView {
                VStack(spacing: 16) {
                    Text("Finding the bar…").font(.title.bold())
                    Text("Training looks for the plate in each frame.").foregroundStyle(.quietText)
                    ProgressView(value: progress)
                        .accessibilityLabel("Finding the bar")
                        .accessibilityValue(progress.formatted(.percent))
                    Button("Cancel") { dismiss() }.buttonStyle(TextButton())
                }
                .multilineTextAlignment(.center)
                .frame(maxWidth: 350)
                .padding(28)
            }
            .defaultScrollAnchor(.center, for: .alignment)
            .navigationTitle("Bar path")
            .task {
                do {
                    let set = try await measure(video()) { progress = $0 }
                    try Task.checkCancellation()
                    finished(set)
                } catch is CancellationError {
                    return
                } catch {
                    guard !Task.isCancelled else { return }
                    unclear((error as? UnclearVideo)?.reason ?? "Couldn’t read this video. Try the original.")
                }
            }
        }

        /// Join BarVideo here. A picked item stays in Photos until there is a reader.
        /// Only recordings belong to us. Release them before showing a result or reason.
        private func measure(_ video: BarVideoInput, progress: (Double) -> Void) async throws -> BarSet {
            defer {
                if case .recorded(let url?, _, _) = video { try? FileManager.default.removeItem(at: url) }
            }
            progress(0)
            for step in 1...40 {
                try await Task.sleep(for: .milliseconds(40))
                progress(Double(step) / 40)
            }
            switch video {
            case .request(.unclear):
                throw UnclearVideo(
                    reason:
                        "The rack hid the plate. Move the phone so the whole plate stays in view throughout the lift."
                )
            case .request(.example(let example)):
                return example.sets[0]
            default:
                return BarExample.clean.sets[0]
            }
        }
    }
#endif
