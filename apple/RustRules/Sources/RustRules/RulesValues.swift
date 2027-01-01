import BarVideo
import Core
import Foundation

// What the phone knows, as the Rust core takes it.
//
// **Every value is given by its name, and none has a default.** One that the core adds doesn't compile here until somebody
// says where it comes from. One that Swift adds fails `FieldsTests`, until somebody says what the core does without it.

extension RulesInput {
    /// - Parameter daysToRace: Also of a race whose plan is on hold.
    init(_ it: DailyInput, daysToRace: Int?) {
        self.init(
            day: it.day.text, log: .init(it.log), wellbeing: it.wellbeing.days.map(RulesWellbeingDay.init),
            pain: it.pain.map(RulesPainRecord.init), hasNewSoreSpot: it.hasNewSoreSpot,
            plannedKm: it.plannedKm, plannedLoad: it.plannedLoad,
            recovery: it.recovery.map(RulesRecovery.init),
            isRaceDay: it.isRaceDay, isDone: it.isDone, riskAccepted: it.riskAccepted,
            daysToRace: daysToRace.map(Int64.init), minutesAvailable: it.minutesAvailable.map(Int64.init),
            minutesNeeded: it.minutesNeeded.map(Int64.init), daysSinceDerived: Int64(it.daysSinceDerived))
    }
}

// MARK: Training

extension RulesDayLog {
    init(_ it: DayLog) {
        self.init(
            days: it.days.map(RulesTrainingDay.init), from: it.from?.text, through: it.through.text,
            statedLongestKm: it.statedLongestKm, usualLiftSets: it.usualLiftSets.map(Int64.init),
            hasEmptyStart: it.hasEmptyStart == true,
            // Only while a week is laid out, which the core does for itself.
            gap: nil)
    }
}

extension RulesTrainingDay {
    init(_ it: TrainingDay) {
        self.init(
            day: it.day.text, runKm: it.runKm, longestRunKm: it.longestRunKm, raceKm: it.raceKm,
            possibleRaceKm: it.possibleRaceKm, runs: Int64(it.runs), hasUnknownKm: it.hasUnknownKm == true,
            lifts: Int64(it.lifts), isTraining: it.isTraining, isOnlyOther: it.isOnlyOther == true,
            isOnlyWalk: it.isOnlyWalk == true, hasHardRun: it.hasHardRun, isHardGuess: it.isHardGuess == true,
            hasHeavyLegs: it.hasHeavyLegs, qualityRuns: Int64(it.kinds[.quality] ?? 0),
            unnamed: it.unnamed.map { RulesUnnamedRun(km: $0.km, isHard: $0.isHard) }, steadyKm: it.steadyKm,
            steadyMinutes: it.steadyMinutes, load: it.load, leastLoad: it.leastLoad,
            sessions: it.sessions.sorted())
    }
}

extension RulesPaces {
    init(_ it: DayLog) {
        self.init(
            best: it.best.map { RulesBestResult(day: $0.day.text, km: $0.km, seconds: $0.seconds) },
            hardRuns: (it.hardRuns ?? []).map {
                RulesHardRun(day: $0.day.text, result: $0.result.map(RulesHardResult.init))
            })
    }
}

extension RulesHardResult {
    init(_ it: HardRun.Result) {
        self =
            switch it {
            case .onTarget: .onTarget
            case .tooHard: .tooHard
            case .between: .between
            }
    }
}

// MARK: How they are

extension RulesReport {
    init(_ it: Report) {
        self.init(
            at: it.at.moment, deviceId: it.deviceID, cleared: it.cleared.map(RulesClearing.init),
            easyOnlySince: it.easyOnlySince?.text)
    }
}

extension RulesClearing {
    init(_ it: Report.Clearing) {
        let reason: RulesCleared =
            switch it.reason {
            case .mistake: .mistake
            case .passed: .passed
            case .doctor: .doctor
            }
        self.init(reason: reason, day: it.day.text, at: it.at.moment)
    }
}

extension RulesWellbeingDay {
    init(_ it: WellbeingDay) {
        self.init(
            day: it.day.text,
            feel: it.feel.map { RulesFeltAt(at: $0.at.moment, feel: RulesFeel($0.feel)) },
            ill: it.ill.map(RulesReport.init),
            emergencies: it.emergencies.map {
                RulesEmergencyReports(sign: .init($0.key), reports: $0.value.map(RulesReport.init))
            })
    }
}

extension RulesFeel {
    init(_ it: Feel) {
        self =
            switch it {
            case .fine: .fine
            case .tired: .tired
            case .ill: .ill
            }
    }
}

extension RulesEmergencySign {
    init(_ it: EmergencySign) {
        self =
            switch it {
            case .chestPain: .chestPain
            case .fainted: .fainted
            case .shortOfBreath: .shortOfBreath
            case .chestFaintOrBreath: .chestFaintOrBreath
            case .backNerves: .backNerves
            case .painWithEffort: .painWithEffort
            case .almostFainted: .almostFainted
            case .racingHeart: .racingHeart
            }
    }
}

extension RulesRecovery {
    init(_ it: RecoveryReport) {
        let status: RulesRecoveryStatus =
            switch it.status {
            case .scored(let score): .scored(RulesRecoveryScore(score))
            case .waiting: .waiting
            case .calibrating, .noNight, .noReadings: .unknown
            }
        self.init(
            day: it.day.text, status: status, knowsSleep: it.hoursAsleep != nil,
            cautions: it.cautions.map(RulesRecoveryCaution.init))
    }
}

extension RulesRecoveryScore {
    init(_ it: RecoveryScore) {
        let band: RulesRecoveryBand =
            switch it.band {
            case .ready: .ready
            case .low: .low
            case .veryLow: .veryLow
            }
        self.init(band: band, hasHeart: it.heartBand != nil, isFull: !it.isPartial && !it.isProvisional)
    }
}

extension RulesRecoveryCaution {
    init(_ it: RecoveryCaution) {
        self =
            switch it {
            case .recoveryLow: .low
            case .recoveryVeryLow: .veryLow
            case .veryLowTwoMornings: .veryLowTwoMornings
            case .sleptShort: .sleptShort
            case .hrvTrendLow: .hrvTrendLow
            }
    }
}

// MARK: Sore spots

extension RulesPainRecord {
    init(_ it: PainRecord) {
        self.init(
            issue: RulesPainIssue(it.issue), checkIns: it.checkIns.map(RulesPainCheckIn.init),
            visits: it.visits.map(RulesVisit.init))
    }
}

extension RulesPainIssue {
    init(_ it: PainIssue) {
        let answer: RulesTissueAnswer =
            switch it.tissueAnswer {
            case .yes: .yes
            case .no: .no
            case .fleshy: .fleshy
            case .notSure: .notSure
            }
        self.init(
            id: it.id, area: RulesBodyArea(it.area), side: it.side.map { $0 == .left ? .left : .right },
            openedOn: it.openedOn.text, signs: [RulesSignReports](it.signs), tissueAnswer: answer,
            strainedOn: it.strainedOn?.text, alreadyHad: it.alreadyHad.map(RulesAlreadyHad.init),
            before: RulesRunningBefore(it.before), isShortStrip: it.isShortStrip,
            waitsUntilPainFree: it.waitsUntilPainFree)
    }
}

extension RulesAlreadyHad {
    init(_ it: PainIssue.AlreadyHad) {
        let trend: RulesTrend =
            switch it.trend {
            case .better: .better
            case .steady: .steady
            case .worse: .worse
            }
        self.init(
            since: it.since.text, trend: trend, usualDuring: Int64(it.usualDuring),
            usualMorning: Int64(it.usualMorning))
    }
}

extension RulesRunningBefore {
    init(_ it: RunningBefore) {
        self.init(
            usualWeekKm: it.usualWeekKm, knownDaysWeekKm: it.knownDaysWeekKm,
            hasRunIn90Days: it.hasRunIn90Days,
            twoWeekAverageKm: it.twoWeekAverageKm, longestKm: it.longestKm,
            runDaysLastWeek: it.runDaysLastWeek.map(Int64.init),
            runDaysWeekBefore: it.runDaysWeekBefore.map(Int64.init),
            liftDaysLastWeek: it.liftDaysLastWeek.map(Int64.init),
            liftDaysWeekBefore: it.liftDaysWeekBefore.map(Int64.init))
    }
}

extension RulesPainCheckIn {
    init(_ it: PainCheckIn) {
        let moment: RulesCheckInMoment =
            switch it.moment {
            case .morning: .morning
            case .afterSession(let id): .afterSession(id: id)
            }
        self.init(
            issueId: it.issueID, day: it.day.text, moment: moment,
            session: it.session.map(RulesPainSession.init),
            during: it.during.map(RulesPainLevel.init), thisMorning: it.thisMorning.map(RulesPainLevel.init),
            signsAnswered: it.signsAnswered, signs: [RulesSignReports](it.signs))
    }
}

extension RulesPainSession {
    init(_ it: PainSession) {
        let kind: RulesSessionKind =
            switch it.kind {
            case .run: .run
            case .ride: .ride
            case .lift: .lift
            }
        self.init(id: it.id, day: it.day.text, kind: kind)
    }
}

extension RulesPainLevel {
    init(_ it: PainLevel) { self.init(at: it.at.moment, value: Int64(it.value)) }
}

extension RulesVisit {
    init(_ it: Visit) {
        let seenBy: RulesSeenBy =
            switch it.seenBy {
            case .doctor: .doctor
            case .physio: .physio
            case .other: .other
            }
        let result: RulesVisitResult =
            switch it.result {
            case .ok: .ok
            case .noRunning(let until): .noRunning(until: until?.text)
            case .withdrawn: .withdrawn
            }
        self.init(
            id: it.id, issueId: it.issueID, date: it.date.text, at: it.at.moment, seenBy: seenBy,
            painThatDay: Int64(it.painThatDay), result: result, ridingOk: it.ridingOK,
            tissue: it.tissue.map(RulesTissue.init), limits: it.limits.map(RulesVisitLimits.init),
            signs: it.signs.map(RulesPainSign.init), replaces: it.replaces)
    }
}

extension RulesVisitLimits {
    init(_ it: Visit.Limits) {
        self.init(
            maxPain: it.maxPain.map(Int64.init), longestRunKm: it.longestRunKm,
            runsPerWeek: it.runsPerWeek.map(Int64.init), noSpeed: it.noSpeed, noHills: it.noHills,
            avoidExercises: it.avoidExercises.sorted(), until: it.until?.text)
    }
}

extension RulesTissue {
    init(_ it: Tissue) {
        self =
            switch it {
            case .tendon: .tendon
            case .joint: .joint
            case .muscle: .muscle
            case .boneEdge: .boneEdge
            case .boneStress: .boneStress
            }
    }
}

extension RulesBodyArea {
    init(_ it: BodyArea) {
        self =
            switch it {
            case .foot: .foot
            case .backOfHeel: .backOfHeel
            case .ankle: .ankle
            case .shin: .shin
            case .calf: .calf
            case .knee: .knee
            case .frontOfThigh: .frontOfThigh
            case .backOfThigh: .backOfThigh
            case .hip: .hip
            case .groin: .groin
            case .buttock: .buttock
            case .lowerBack: .lowerBack
            case .upperBack: .upperBack
            case .shoulder: .shoulder
            case .elbow: .elbow
            case .wrist: .wrist
            }
    }
}

extension RulesPainSign {
    init(_ it: PainSign) {
        self =
            switch it {
            case .cantBearWeight: .cantBearWeight
            case .limpWalking: .limpWalking
            case .gaveWay: .gaveWay
            case .numbness: .numbness
            case .pop: .pop
            case .bigSwelling: .bigSwelling
            case .clotSigns: .clotSigns
            case .severePain: .severePain
            case .oneSpotOnBone: .oneSpotOnBone
            case .painAtRest: .painAtRest
            case .walkingHurts: .walkingHurts
            case .sharpHop: .sharpHop
            case .limpRunning: .limpRunning
            case .swelling: .swelling
            case .dullHop: .dullHop
            }
    }
}

extension [RulesSignReports] {
    init(_ signs: [PainSign: [Report]]) {
        self = signs.map {
            RulesSignReports(sign: .init($0.key), reports: $0.value.map(RulesReport.init))
        }
    }
}

// MARK: The config

extension RulesConfig {
    /// - Parameter isMixGuessed: Nobody said that they want only one run a week.
    init(_ it: Core::Config, isMixGuessed: Bool) {
        self.init(
            pain: RulesPainConfig(it.pain), training: RulesTrainingConfig(it.training),
            caution: RulesCautionConfig(easy: Int64(it.caution.easy), rest: Int64(it.caution.rest)),
            plan: RulesPlanConfig(it.plan, isMixGuessed: isMixGuessed))
    }
}

extension RulesPlanConfig {
    init(_ it: PlanConfig, isMixGuessed: Bool) {
        let level: RulesTrainingLevel =
            switch it.level {
            case .relaxed: .relaxed
            case .normal: .normal
            case .aggressive: .aggressive
            }
        self.init(
            level: level,
            runs: RulesRunMix(
                long: Int64(it.mix.long), quality: Int64(it.mix.quality), easy: Int64(it.mix.easy)),
            isMixGuessed: isMixGuessed, longShareMax: it.longShareMax,
            runWalkWeeks: Int64(it.runWalkWeeks.count), paceMinutes: it.paceMinutes,
            derivedMaxDays: Int64(it.derivedMaxDays), weekStep: it.weekStep, weekStepKm: it.weekStepKm,
            qualityDueWeeks: Int64(it.qualityDueWeeks), liftsBeforeNormal: Int64(it.liftsBeforeNormal))
    }
}

extension RulesTrainingConfig {
    init(_ it: TrainingConfig) {
        self.init(
            runStep: it.runStep, runStepRiskAccepted: it.runStepRiskAccepted, runCapFloorKm: it.runCapFloorKm,
            raceAsksAbove: it.raceAsksAbove, raceAsksFromKm: it.raceAsksFromKm,
            minUsualWeekKm: it.minUsualWeekKm, joinRunsWithinMinutes: it.joinRunsWithinMinutes,
            acwrHigh: it.acwrHigh, acwrMinUsualKm: it.acwrMinUsualKm, loadMinUsual: it.loadMinUsual,
            maxDaysInRow: Int64(it.maxDaysInRow), restRideMaxMinutes: it.restRideMaxMinutes,
            longWalkMinutes: it.longWalkMinutes, easyEffort: it.easyEffort, longEffort: it.longEffort,
            qualityEffort: it.qualityEffort, liftEffort: it.liftEffort, otherEffort: it.otherEffort,
            hardEffort: it.hardEffort, heavyLegSets: Int64(it.heavyLegSets), minutesPerSet: it.minutesPerSet,
            unknownLiftSets: Int64(it.unknownLiftSets), liftMaxMinutes: it.liftMaxMinutes,
            otherAppLiftMinutes: it.otherAppLiftMinutes, countsFromMinutes: it.countsFromMinutes,
            startRunsPerWeek: Int64(it.startRunsPerWeek),
            breaks: it.breaks.map {
                RulesBreak(daysOff: Int64($0.daysOff), share: $0.share, isRunWalk: $0.isRunWalk)
            },
            races: it.races.map {
                RulesRaceRecovery(
                    km: $0.km, restDays: Int64($0.restDays), easyUntilDay: Int64($0.easyUntilDay))
            })
    }
}

extension RulesPainConfig {
    init(_ it: PainConfig) {
        self.init(
            tendonMax: Int64(it.tendonMax), jointMax: Int64(it.jointMax), muscleMax: Int64(it.muscleMax),
            boneEdgeMax: Int64(it.boneEdgeMax), ceiling: Int64(it.ceiling), severe: Int64(it.severe),
            settledMax: Int64(it.settledMax), worseDaysToStop: Int64(it.worseDaysToStop),
            watchDaysToStop: Int64(it.watchDaysToStop), betterBy: it.betterBy,
            averageUpToWorse: it.averageUpToWorse, averageUpToWatch: it.averageUpToWatch,
            settledMornings: Int64(it.settledMornings), muscleStrainDays: Int64(it.muscleStrainDays),
            managedAfterDays: Int64(it.managedAfterDays), minCheckIns: Int64(it.minCheckIns),
            resolvedAfterDays: Int64(it.resolvedAfterDays), resolvedMax: Int64(it.resolvedMax),
            knownMinDays: Int64(it.knownMinDays), knownMinRuns: Int64(it.knownMinRuns),
            knownMinLifts: Int64(it.knownMinLifts), knownHoldDays: Int64(it.knownHoldDays),
            reviewQuietDays: Int64(it.reviewQuietDays), reviewExtraPain: Int64(it.reviewExtraPain),
            suggestVisitDays: Int64(it.suggestVisitDays), deepHipSuggestDays: Int64(it.deepHipSuggestDays),
            step: it.step, returnStep: it.returnStep, timeOffDays: Int64(it.timeOffDays),
            watchShare: it.watchShare, afterWorseShare: it.afterWorseShare,
            runsBeforeQuality: Int64(it.runsBeforeQuality), tendonQuietMax: Int64(it.tendonQuietMax),
            jointMaxShareOfWeek: it.jointMaxShareOfWeek, boneEdgeWeekShare: it.boneEdgeWeekShare,
            boneReturnStep: it.boneReturnStep, boneEdgeQualityAfterDays: Int64(it.boneEdgeQualityAfterDays),
            boneEdgeAfterOverShare: it.boneEdgeAfterOverShare,
            boneEdgeRunsAfterOver: Int64(it.boneEdgeRunsAfterOver),
            boneStressWeekShare: it.boneStressWeekShare, boneStressQualityShare: it.boneStressQualityShare,
            emergencyUndoMinutes: it.emergencyUndoMinutes)
    }
}

extension Date {
    /// In seconds, from the same moment for all of them.
    fileprivate var moment: Double { timeIntervalSinceReferenceDate }
}
