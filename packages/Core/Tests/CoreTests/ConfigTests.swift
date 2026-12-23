import Foundation
import Testing

@testable import Core

/// A config that was saved by an older or a newer version of the app.
@Suite struct SavedConfig {
    private typealias Group = [String: Any]

    private func saved(_ change: (inout Group) -> Void) throws -> Data {
        var config = Config()
        config.version = 7
        config.training.runStep = 0.05
        config.training.breaks = [.init(daysOff: 10, share: 0.4, isRunWalk: true)]
        config.pain.jointMax = 1
        config.lifting.barbellStep = .init(kg: 1000, lb: 2500)
        var all = try #require(
            JSONSerialization.jsonObject(with: JSONEncoder().encode(config)) as? Group)
        change(&all)
        return try JSONSerialization.data(withJSONObject: all)
    }

    private func edit(_ all: inout Group, _ name: String, _ change: (inout Group) -> Void) {
        var group = all[name] as! Group
        change(&group)
        all[name] = group
    }

    @Test func everySettingSurvives() throws {
        let config = try JSONDecoder().decode(Config.self, from: saved { _ in })
        #expect(config.version == 7 && config.training.runStep == 0.05 && config.pain.jointMax == 1)
        #expect(try JSONDecoder().decode(Config.self, from: JSONEncoder().encode(config)) == config)
        #expect(try JSONDecoder().decode(Config.self, from: Data("{}".utf8)) == Config())
    }

    /// Without any one setting, the rest is read as it was saved.
    @Test func aMissingSettingGetsItsDefault() throws {
        let full = try JSONDecoder().decode(Config.self, from: saved { _ in })
        let plain = try #require(
            JSONSerialization.jsonObject(with: JSONEncoder().encode(Config())) as? Group)
        for (name, value) in plain {
            let without = try JSONDecoder().decode(Config.self, from: saved { $0[name] = nil })
            var expected = full
            switch name {
            case "version": expected.version = 1
            case "training": expected.training = TrainingConfig()
            case "caution": expected.caution = CautionConfig()
            case "pain": expected.pain = PainConfig()
            case "recovery": expected.recovery = RecoveryConfig()
            case "lifting": expected.lifting = LiftConfig()
            default: Issue.record("\(name) isn't covered here")
            }
            #expect(without == expected, "\(name)")
            for (key, standard) in value as? Group ?? [:] {
                let one = try JSONDecoder().decode(
                    Config.self, from: saved { edit(&$0, name) { $0[key] = nil } })
                let same = try JSONDecoder().decode(
                    Config.self, from: saved { edit(&$0, name) { $0[key] = standard } })
                #expect(one == same, "\(name).\(key)")
            }
        }
        let older = try JSONDecoder().decode(
            Config.self, from: saved { edit(&$0, "training") { $0["startRunsPerWeek"] = nil } })
        #expect(older.training.startRunsPerWeek == 3 && older.training.runStep == 0.05)
    }

    @Test func anUnknownSettingIsIgnored() throws {
        let full = try JSONDecoder().decode(Config.self, from: saved { _ in })
        let newer = try JSONDecoder().decode(
            Config.self,
            from: saved {
                $0["weather"] = ["hot": 30]
                edit(&$0, "pain") { $0["moonPhase"] = [1, "x", ["a": true]] }
            })
        #expect(newer == full)
    }

    /// Going on with the default could allow more than the user or their doctor chose.
    @Test func aBrokenSettingIsAnError() throws {
        let broken = try saved { edit(&$0, "pain") { $0["jointMax"] = "one" } }
        #expect(throws: DecodingError.self) { try JSONDecoder().decode(Config.self, from: broken) }
    }
}
