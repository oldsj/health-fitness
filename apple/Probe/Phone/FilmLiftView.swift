import Photos
import ProbeLogic
import SwiftUI

struct FilmLiftView: View {
    @State private var film = LiftFilming()

    var body: some View {
        LiftRecorder(film: film) { result }
            .navigationTitle("Film a lift")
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
                    filmAction("Film again", icon: "arrow.counterclockwise", run: film.again)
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

extension LiftFilming {
    func save() async {
        guard let movie, !saving else { return }
        saving = true
        defer {
            saving = false
            if !visible { deleteMovie() }
        }
        let permission = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard permission == .authorized || permission == .limited else {
            message = "Allow adding to Photos in Settings to save this video."
            return
        }
        do {
            try await PHPhotoLibrary.shared().performChanges {
                PHAssetCreationRequest.forAsset().addResource(with: .video, fileURL: movie, options: nil)
            }
            deleteMovie()
            if self.movie == nil { message = "Saved to Photos." }
        } catch {
            message = "Couldn’t save to Photos. Try again or delete the video."
        }
    }
}
