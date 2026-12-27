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
        config.training.breaks = [.init(daysOff: 5, share: 0.3, isRunWalk: true)]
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
            case "plan": expected.plan = PlanConfig()
            case "race": expected.race = RaceConfig()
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

    /// Settings can make the pain and distance rules stricter, never looser.
    @Test func aSettingThatIsTooLooseIsRefused() throws {
        func isRead(_ change: (inout Config) -> Void) throws -> Bool {
            var config = Config()
            change(&config)
            let saved = try JSONEncoder().encode(config)
            return (try? JSONDecoder().decode(Config.self, from: saved)) == config
        }
        #expect(try isRead { $0.pain.tendonMax = 5 } && isRead { $0.pain.severe = 6 })
        #expect(try isRead { $0.training.startRunsPerWeek = 2 })
        let loose: [(String, (inout Config) -> Void)] = [
            ("severe", { $0.pain.severe = 8 }), ("tendonMax", { $0.pain.tendonMax = 6 }),
            ("jointMax", { $0.pain.jointMax = 3 }), ("ceiling", { $0.pain.ceiling = 6 }),
            ("settledMornings", { $0.pain.settledMornings = 1 }),
            ("minCheckIns", { $0.pain.minCheckIns = 0 }),
            ("reviewQuietDays", { $0.pain.reviewQuietDays = 60 }),
            ("boneStressWeekShare", { $0.pain.boneStressWeekShare = 0.5 }),
            ("emergencyUndoMinutes", { $0.pain.emergencyUndoMinutes = 60 }),
            ("runStep", { $0.training.runStep = 0.3 }), ("runCapFloorKm", { $0.training.runCapFloorKm = 50 }),
            ("raceAsksAbove", { $0.training.raceAsksAbove = 1.5 }),
            ("raceAsksFromKm", { $0.training.raceAsksFromKm = 6 }),
            ("longestRunAsksAgainKm", { $0.training.longestRunAsksAgainKm = 90 }),
            ("caution.rest", { $0.caution.rest = 9 }), ("breaks", { $0.training.breaks = [] }),
            ("breaks", { $0.training.breaks[2].isRunWalk = false }),
            ("races", { $0.training.races = [] }), ("races", { $0.training.races[3].restDays = 1 }),
            ("weekStep", { $0.plan.weekStep = 0.2 }),
            ("runWalkWeeks", { $0.plan.runWalkWeeks.removeFirst() }),
            ("race.needs", { $0.race.needs[2].finish.least.longKm = 12 }),
            ("race.tapers", { $0.race.tapers[3].shares = [0.6, 0.4] }),
            ("race.cutbackEvery", { $0.race.cutbackEvery = 5 }),
            ("race.worseShare", { $0.race.worseShare = 0.8 }),
        ]
        for (name, change) in loose {
            var config = Config()
            change(&config)
            #expect(config.looseSettings == [name])
            #expect(try !isRead(change), "\(name)")
        }
        #expect(Config().looseSettings.isEmpty)
    }

    /// Going on with the default could allow more than the user or their doctor chose.
    @Test func aBrokenSettingIsAnError() throws {
        let broken = try saved { edit(&$0, "pain") { $0["jointMax"] = "one" } }
        #expect(throws: DecodingError.self) { try JSONDecoder().decode(Config.self, from: broken) }
    }
}
