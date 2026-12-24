#if DEBUG && targetEnvironment(simulator)
    import Foundation

    /// Stands in for WatchConnectivity between two simulators, where it doesn't work: since iOS 27.3 the
    /// phone's simulator lacks the service that finds the watch app. It isn't in any other build.
    ///
    /// Launch both apps with `-link <folder on the Mac>`. What waits there is delivered when the other app
    /// next runs, as with the real queue.
    @MainActor
    final class FolderLink {
        private let outbox: URL
        private let inbox: URL
        private var count = 0

        init?() {
            guard let path = UserDefaults.standard.string(forKey: "link") else { return nil }
            let folder = URL(filePath: path, directoryHint: .isDirectory)
            let (phone, watch) = (folder.appending(path: "to-phone"), folder.appending(path: "to-watch"))
            #if os(iOS)
                (outbox, inbox) = (watch, phone)
            #else
                (outbox, inbox) = (phone, watch)
            #endif
            for box in [phone, watch] {
                try? FileManager.default.createDirectory(at: box, withIntermediateDirectories: true)
            }
        }

        func send(_ messages: [Data], _ kind: String, inPlaceOfWaiting: Bool) {
            if inPlaceOfWaiting {
                for file in files(in: outbox) where file.pathExtension == kind {
                    try? FileManager.default.removeItem(at: file)
                }
            }
            for data in messages {
                count += 1
                let name = "\(Int(Date.now.timeIntervalSince1970 * 1_000))-\(1_000 + count).\(kind)"
                try? data.write(to: outbox.appending(path: name), options: .atomic)
            }
        }

        func start(_ receive: @escaping (_ kind: String, Data) -> Void) {
            Task {
                while !Task.isCancelled {
                    for file in files(in: inbox) {
                        guard let data = try? Data(contentsOf: file) else { continue }
                        try? FileManager.default.removeItem(at: file)
                        receive(file.pathExtension, data)
                    }
                    try? await Task.sleep(for: .milliseconds(300))
                }
            }
        }

        private func files(in box: URL) -> [URL] {
            let all = try? FileManager.default.contentsOfDirectory(
                at: box, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)
            return (all ?? []).sorted { $0.lastPathComponent < $1.lastPathComponent }
        }
    }
#endif
