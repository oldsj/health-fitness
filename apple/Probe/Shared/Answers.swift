import Foundation
import Observation

/// One finished test, in words. Holds yes, no, taps, delays and sizes, never a health reading.
struct Answer: Codable, Identifiable, Hashable, Sendable {
    var id = UUID()
    var test: String
    var text: String
    var device: String
    var at = Date()

    var line: String {
        let day = at.formatted(.dateTime.month(.abbreviated).day().hour().minute())
        return "\(test), \(device), \(day): \(text)"
    }
}

/// The answers so far, kept on the device. The watch also sends its own to the phone.
@MainActor @Observable
final class Answers {
    private(set) var all: [Answer]
    private static let key = "answers"

    init() {
        let data = UserDefaults.standard.data(forKey: Self.key) ?? Data()
        all = (try? JSONDecoder().decode([Answer].self, from: data)) ?? []
    }

    func add(_ answer: Answer) {
        guard !all.contains(where: { $0.id == answer.id }) else { return }
        all.append(answer)
        all.sort { $0.at < $1.at }
        save()
    }

    func clear() {
        all = []
        save()
    }

    private func save() {
        UserDefaults.standard.set(try? JSONEncoder().encode(all), forKey: Self.key)
    }
}
