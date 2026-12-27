/// The limits on the settings themselves. A saved setting may make a rule stricter than its
/// default, never looser. Loosening one takes a change of the code, with a review.
extension Config {
    /// The settings that go past their bound. A saved config with one of them isn't used.
    var looseSettings: [String] {
        var loose: [String] = []
        // Written so that NaN is refused too.
        func atMost(_ name: String, _ value: Double, _ bound: Double) {
            if !(value <= bound) { loose.append(name) }
        }
        func atLeast(_ name: String, _ value: Double, _ bound: Double) {
            if !(value >= bound) { loose.append(name) }
        }
        func atMost(_ name: String, _ value: Int, _ bound: Int) { atMost(name, Double(value), Double(bound)) }
        func atLeast(_ name: String, _ value: Int, _ bound: Int) {
            atLeast(name, Double(value), Double(bound))
        }

        let (mine, usual) = (pain, PainConfig())
        // The studied tendon rule allows 5.
        atMost("tendonMax", mine.tendonMax, 5)
        atMost("jointMax", mine.jointMax, usual.jointMax)
        atMost("muscleMax", mine.muscleMax, usual.muscleMax)
        atMost("boneEdgeMax", mine.boneEdgeMax, usual.boneEdgeMax)
        atMost("ceiling", mine.ceiling, usual.ceiling)
        atMost("severe", mine.severe, usual.severe)
        atMost("settledMax", mine.settledMax, usual.settledMax)
        atMost("worseDaysToStop", mine.worseDaysToStop, usual.worseDaysToStop)
        atMost("watchDaysToStop", mine.watchDaysToStop, usual.watchDaysToStop)
        atLeast("betterBy", mine.betterBy, usual.betterBy)
        atMost("averageUpToWorse", mine.averageUpToWorse, usual.averageUpToWorse)
        atMost("averageUpToWatch", mine.averageUpToWatch, usual.averageUpToWatch)
        atLeast("settledMornings", mine.settledMornings, usual.settledMornings)
        atLeast("muscleStrainDays", mine.muscleStrainDays, usual.muscleStrainDays)
        atLeast("managedAfterDays", mine.managedAfterDays, usual.managedAfterDays)
        // Fewer would trust too little. More would put off the time limits, which need as many.
        atLeast("minCheckIns", mine.minCheckIns, usual.minCheckIns)
        atMost("minCheckIns", mine.minCheckIns, usual.minCheckIns)
        atLeast("resolvedAfterDays", mine.resolvedAfterDays, usual.resolvedAfterDays)
        atMost("resolvedMax", mine.resolvedMax, usual.resolvedMax)
        atLeast("knownMinDays", mine.knownMinDays, usual.knownMinDays)
        atLeast("knownMinRuns", mine.knownMinRuns, usual.knownMinRuns)
        atLeast("knownMinLifts", mine.knownMinLifts, usual.knownMinLifts)
        atLeast("knownHoldDays", mine.knownHoldDays, usual.knownHoldDays)
        atMost("reviewQuietDays", mine.reviewQuietDays, usual.reviewQuietDays)
        atMost("reviewExtraPain", mine.reviewExtraPain, usual.reviewExtraPain)
        atMost("step", mine.step, usual.step)
        atMost("returnStep", mine.returnStep, usual.returnStep)
        atLeast("timeOffDays", mine.timeOffDays, usual.timeOffDays)
        atMost("watchShare", mine.watchShare, usual.watchShare)
        atMost("afterWorseShare", mine.afterWorseShare, usual.afterWorseShare)
        atLeast("runsBeforeQuality", mine.runsBeforeQuality, usual.runsBeforeQuality)
        atMost("tendonQuietMax", mine.tendonQuietMax, usual.tendonQuietMax)
        atMost("jointMaxShareOfWeek", mine.jointMaxShareOfWeek, usual.jointMaxShareOfWeek)
        atMost("boneEdgeWeekShare", mine.boneEdgeWeekShare, usual.boneEdgeWeekShare)
        atMost("boneReturnStep", mine.boneReturnStep, usual.boneReturnStep)
        atLeast("boneEdgeQualityAfterDays", mine.boneEdgeQualityAfterDays, usual.boneEdgeQualityAfterDays)
        atMost("boneEdgeAfterOverShare", mine.boneEdgeAfterOverShare, usual.boneEdgeAfterOverShare)
        atLeast("boneEdgeRunsAfterOver", mine.boneEdgeRunsAfterOver, usual.boneEdgeRunsAfterOver)
        atMost("boneStressWeekShare", mine.boneStressWeekShare, usual.boneStressWeekShare)
        atLeast("boneStressQualityShare", mine.boneStressQualityShare, usual.boneStressQualityShare)
        atMost("emergencyUndoMinutes", mine.emergencyUndoMinutes, usual.emergencyUndoMinutes)

        atMost("caution.easy", caution.easy, CautionConfig().easy)
        atMost("caution.rest", caution.rest, CautionConfig().rest)

        atMost("derivedOKDays", plan.derivedOKDays, PlanConfig().derivedOKDays)
        atMost("derivedMaxDays", plan.derivedMaxDays, PlanConfig().derivedMaxDays)

        let (running, normal) = (training, TrainingConfig())
        atMost("runStep", running.runStep, normal.runStep)
        atMost("runStepRiskAccepted", running.runStepRiskAccepted, normal.runStepRiskAccepted)
        atMost("runCapFloorKm", running.runCapFloorKm, normal.runCapFloorKm)
        atMost("longestRunAsksAgainKm", running.longestRunAsksAgainKm, normal.longestRunAsksAgainKm)
        atMost("raceAsksAbove", running.raceAsksAbove, normal.raceAsksAbove)
        atMost("raceAsksFromKm", running.raceAsksFromKm, normal.raceAsksFromKm)
        atMost("joinRunsWithinMinutes", running.joinRunsWithinMinutes, normal.joinRunsWithinMinutes)
        atMost("acwrHigh", running.acwrHigh, normal.acwrHigh)
        atMost("acwrMinUsualKm", running.acwrMinUsualKm, normal.acwrMinUsualKm)
        atMost("loadMinUsual", running.loadMinUsual, normal.loadMinUsual)
        atMost("maxDaysInRow", running.maxDaysInRow, normal.maxDaysInRow)
        atMost("hardEffort", running.hardEffort, normal.hardEffort)
        atMost("heavyLegSets", running.heavyLegSets, normal.heavyLegSets)
        atMost("startRunsPerWeek", running.startRunsPerWeek, normal.startRunsPerWeek)
        // Lists can be cut up differently, so compare what they come to.
        let isEveryBreakCovered = (0...365).allSatisfy { days in
            guard let normal = normal.breakRule(daysOff: days) else { return true }
            guard let mine = running.breakRule(daysOff: days) else { return false }
            return mine.share <= normal.share && (mine.isRunWalk || !normal.isRunWalk)
        }
        if !isEveryBreakCovered { loose.append("breaks") }
        let isEveryRaceCovered = (1...240).allSatisfy { quarters in
            let km = Double(quarters) / 4
            guard let mine = running.raceRecovery(km: km), let normal = normal.raceRecovery(km: km) else {
                return false
            }
            return mine.restDays >= normal.restDays && mine.easyUntilDay >= normal.easyUntilDay
        }
        if !isEveryRaceCovered { loose.append("races") }

        let (week, usualWeek) = (plan, PlanConfig())
        atMost("weekStep", week.weekStep, usualWeek.weekStep)
        atMost("weekStepKm", week.weekStepKm, usualWeek.weekStepKm)
        atMost("longShareMax", week.longShareMax, usualWeek.longShareMax)
        atMost("startRunMinutes", week.startRunMinutes, usualWeek.startRunMinutes)
        atLeast("qualityDueWeeks", week.qualityDueWeeks, usualWeek.qualityDueWeeks)
        // As many weeks at least, and none with a bigger share of running.
        let isEveryStartCovered =
            week.runWalkWeeks.count >= usualWeek.runWalkWeeks.count
            && zip(week.runWalkWeeks, usualWeek.runWalkWeeks).allSatisfy {
                $0.run > 0 && $0.walk > 0 && $0.run * $1.walk <= $1.run * $0.walk
            }
        if !isEveryStartCovered { loose.append("runWalkWeeks") }
        loose += race.looseSettings.map { "race.\($0)" }
        return loose
    }
}
