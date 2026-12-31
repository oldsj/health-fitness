import Foundation
import HealthKit

/// One kind of data in Apple Health that the app keeps a value a day of, only on the phone.
///
/// `HealthKind.all` is the one list of them. A new one is one line there and one in `docs/health.md`, and
/// `askVersion` goes up by one. The rules use none of them: what the pick is made from comes through
/// `HealthImport` and `NightImport`.
public struct HealthKind: Hashable, Sendable {
    /// How the samples of a day become its value.
    public enum Sum: Hashable, Sendable {
        /// Everything together. Health leaves out what two devices counted at the same time.
        case total
        /// The average, with the lowest and the highest.
        case average
        /// The newest, with the lowest and the highest.
        case last
        /// How many there are.
        case count
        /// How long they took, in minutes.
        case minutes
        /// How bad the worst was: 0 not there, 1 there, 2 mild, 3 moderate, 4 severe.
        case worst
        /// In how many hours the user stood.
        case stoodHours
        /// Minutes of each stage in the night that ended on that day.
        case sleep
        /// The goals of the three rings.
        case goals
    }

    public enum Group: String, CaseIterable, Sendable {
        case activity = "Activity"
        case sport = "Sports"
        case walking = "Running and walking form"
        case heart = "Heart"
        case sleep = "Sleep and breathing"
        case body = "Body"
        case food = "Food and drink"
        case symptoms = "Symptoms"
        case around = "Hearing, daylight and other"
    }

    enum Source: Hashable, Sendable {
        case quantity(HKQuantityTypeIdentifier)
        case category(HKCategoryTypeIdentifier)
        case routes, ecgs, hearingTests, rings
    }

    let source: Source
    public let title: String
    public let group: Group
    /// As Health writes it. A percentage is saved as 97, not as 0.97.
    public let unit: String
    public let sum: Sum
    /// There can be thousands of samples a day.
    let isDense: Bool

    /// What it is saved under, so it never changes: Apple's own name for it.
    public var name: String {
        switch source {
        case .quantity(let id): id.rawValue.replacing("HKQuantityTypeIdentifier", with: "")
        case .category(let id): id.rawValue.replacing("HKCategoryTypeIdentifier", with: "")
        case .routes: "WorkoutRoute"
        case .ecgs: "Electrocardiogram"
        case .hearingTests: "Audiogram"
        case .rings: "ActivityGoal"
        }
    }

    /// The names of the values that it makes. For most of them that is only its own.
    public var names: [String] {
        switch sum {
        case .sleep: [name] + SleepPart.allCases.map(\.rawValue)
        case .goals: Goal.allCases.map(\.rawValue)
        default: [name]
        }
    }

    enum SleepPart: String, CaseIterable {
        case core = "SleepCore"
        case deep = "SleepDeep"
        case rem = "SleepREM"
        case awake = "SleepAwake"
        case inBed = "SleepInBed"
        case nap = "SleepNap"
    }
    enum Goal: String, CaseIterable {
        case move = "MoveGoal"
        case exercise = "ExerciseGoal"
        case stand = "StandGoal"
    }

    /// The Body screen shows its values, so they are read whenever the user opens the app. All others are read once
    /// a day. A kind that gets a screen belongs here.
    var isShown: Bool { Self.shown.contains(name) }
    static let shown: Set = [
        "RespiratoryRate", "VO2Max", "OxygenSaturation", "AppleSleepingWristTemperature",
    ]

    /// `nil` if this version of iOS doesn't have it.
    var type: HKObjectType? {
        switch source {
        case .quantity(let id): HKObjectType.quantityType(forIdentifier: id)
        case .category(let id): HKObjectType.categoryType(forIdentifier: id)
        case .routes: HKSeriesType.workoutRoute()
        case .ecgs: HKObjectType.electrocardiogramType()
        case .hearingTests: HKObjectType.audiogramSampleType()
        case .rings: HKObjectType.activitySummaryType()
        }
    }

    /// Goes up with the list, so that the app asks about what is new, once.
    public static let askVersion = 1
}

extension HealthKind {
    /// Pretty much everything that Health lets an app read. Not here, because each gets a switch of its own later:
    /// doctor's records, medications, the cycle, pregnancy and sexual health, and mood. `docs/health.md` names them.
    public static let all: [HealthKind] = groups.flatMap { group, lines in
        lines.map {
            HealthKind(
                source: $0.source, title: $0.title, group: group, unit: $0.unit, sum: $0.sum,
                isDense: $0.isDense)
        }
    }

    private struct Line {
        let source: Source
        let title: String
        let unit: String
        let sum: Sum
        var isDense = false
    }

    private static func of(
        _ id: HKQuantityTypeIdentifier, _ title: String, _ unit: String, _ sum: Sum, dense: Bool = false
    ) -> Line { Line(source: .quantity(id), title: title, unit: unit, sum: sum, isDense: dense) }

    private static func of(
        _ id: HKCategoryTypeIdentifier, _ title: String, _ unit: String = "count", _ sum: Sum = .count
    ) -> Line { Line(source: .category(id), title: title, unit: unit, sum: sum) }

    private static func food(_ id: HKQuantityTypeIdentifier, _ title: String, _ unit: String = "mg") -> Line {
        of(id, title, unit, .total)
    }
    private static func symptom(_ id: HKCategoryTypeIdentifier, _ title: String) -> Line {
        of(id, title, "grade", .worst)
    }

    private static let groups: [(Group, [Line])] = [
        (
            .activity,
            [
                of(.stepCount, "Steps", "count", .total, dense: true),
                of(.distanceWalkingRunning, "Walking and running distance", "km", .total, dense: true),
                of(.flightsClimbed, "Flights climbed", "count", .total),
                of(.activeEnergyBurned, "Active energy", "kcal", .total, dense: true),
                of(.basalEnergyBurned, "Resting energy", "kcal", .total, dense: true),
                of(.appleExerciseTime, "Exercise minutes", "min", .total, dense: true),
                of(.appleMoveTime, "Move minutes", "min", .total, dense: true),
                of(.appleStandTime, "Stand minutes", "min", .total, dense: true),
                of(.appleStandHour, "Stand hours", "hr", .stoodHours),
                .init(source: .rings, title: "Goals of the rings", unit: "", sum: .goals),
                of(.physicalEffort, "Physical effort", "kcal/(kg*hr)", .average, dense: true),
                of(.pushCount, "Wheelchair pushes", "count", .total, dense: true),
                of(.distanceWheelchair, "Wheelchair distance", "km", .total, dense: true),
                of(.nikeFuel, "NikeFuel", "count", .total),
                .init(source: .routes, title: "Workout routes", unit: "count", sum: .count),
            ]
        ),
        (
            .sport,
            [
                of(.distanceCycling, "Cycling distance", "km", .total, dense: true),
                of(.cyclingSpeed, "Cycling speed", "km/hr", .average, dense: true),
                of(.cyclingPower, "Cycling power", "W", .average, dense: true),
                of(.cyclingCadence, "Cycling cadence", "count/min", .average, dense: true),
                of(.cyclingFunctionalThresholdPower, "Cycling threshold power", "W", .last),
                of(.distanceSwimming, "Swimming distance", "m", .total, dense: true),
                of(.swimmingStrokeCount, "Swimming strokes", "count", .total, dense: true),
                of(.underwaterDepth, "Depth under water", "m", .average, dense: true),
                of(.distanceRowing, "Rowing distance", "km", .total, dense: true),
                of(.rowingSpeed, "Rowing speed", "km/hr", .average, dense: true),
                of(.distancePaddleSports, "Paddling distance", "km", .total, dense: true),
                of(.paddleSportsSpeed, "Paddling speed", "km/hr", .average, dense: true),
                of(.distanceCrossCountrySkiing, "Cross-country skiing distance", "km", .total, dense: true),
                of(.crossCountrySkiingSpeed, "Cross-country skiing speed", "km/hr", .average, dense: true),
                of(.distanceDownhillSnowSports, "Downhill snow distance", "km", .total, dense: true),
                of(.distanceSkatingSports, "Skating distance", "km", .total, dense: true),
            ]
        ),
        (
            .walking,
            [
                of(.runningSpeed, "Running speed", "km/hr", .average, dense: true),
                of(.runningPower, "Running power", "W", .average, dense: true),
                of(.runningStrideLength, "Running stride length", "m", .average, dense: true),
                of(.runningVerticalOscillation, "Running up and down", "cm", .average, dense: true),
                of(.runningGroundContactTime, "Running ground contact", "ms", .average, dense: true),
                of(.walkingSpeed, "Walking speed", "km/hr", .average),
                of(.walkingStepLength, "Walking step length", "cm", .average),
                of(.walkingAsymmetryPercentage, "Walking asymmetry", "%", .average),
                of(.walkingDoubleSupportPercentage, "Both feet on the ground", "%", .average),
                of(.stairAscentSpeed, "Stairs up", "m/s", .average),
                of(.stairDescentSpeed, "Stairs down", "m/s", .average),
                of(.sixMinuteWalkTestDistance, "Six-minute walk", "m", .last),
                of(.appleWalkingSteadiness, "Walking steadiness", "%", .last),
                of(.appleWalkingSteadinessEvent, "Steadiness notices"),
                of(.numberOfTimesFallen, "Falls", "count", .total),
            ]
        ),
        (
            .heart,
            [
                of(.heartRate, "Heart rate", "count/min", .average, dense: true),
                of(.restingHeartRate, "Resting heart rate", "count/min", .last),
                of(.walkingHeartRateAverage, "Walking heart rate", "count/min", .last),
                of(.heartRateVariabilitySDNN, "Heart rate variability", "ms", .average),
                of(.heartRateVariabilityRMSSD, "Heart rate variability (RMSSD)", "ms", .average),
                of(.heartRateRecoveryOneMinute, "Cardio recovery", "count/min", .last),
                of(.vo2Max, "VO2 max", "ml/(kg*min)", .last),
                of(.atrialFibrillationBurden, "Time in atrial fibrillation", "%", .last),
                of(.peripheralPerfusionIndex, "Perfusion index", "%", .average),
                of(.highHeartRateEvent, "High heart rate notices"),
                of(.lowHeartRateEvent, "Low heart rate notices"),
                of(.irregularHeartRhythmEvent, "Irregular rhythm notices"),
                of(.lowCardioFitnessEvent, "Low cardio fitness notices"),
                of(.hypertensionEvent, "Hypertension notices"),
                .init(source: .ecgs, title: "ECGs", unit: "count", sum: .count),
                of(.bloodPressureSystolic, "Blood pressure, upper", "mmHg", .average),
                of(.bloodPressureDiastolic, "Blood pressure, lower", "mmHg", .average),
            ]
        ),
        (
            .sleep,
            [
                of(.sleepAnalysis, "Sleep and its stages", "min", .sleep),
                of(.appleSleepingWristTemperature, "Wrist temperature", "degC", .last),
                of(.appleSleepingBreathingDisturbances, "Breathing disturbances", "count", .last),
                of(.sleepApneaEvent, "Sleep apnea notices"),
                of(.respiratoryRate, "Breathing rate", "count/min", .average, dense: true),
                of(.oxygenSaturation, "Blood oxygen", "%", .average),
                of(.forcedVitalCapacity, "Forced vital capacity", "L", .last),
                of(.forcedExpiratoryVolume1, "Air out in one second", "L", .last),
                of(.peakExpiratoryFlowRate, "Peak flow", "L/min", .last),
            ]
        ),
        (
            .body,
            [
                of(.bodyMass, "Weight", "kg", .last),
                of(.bodyFatPercentage, "Body fat", "%", .last),
                of(.leanBodyMass, "Lean body mass", "kg", .last),
                of(.bodyMassIndex, "Body mass index", "count", .last),
                of(.height, "Height", "cm", .last),
                of(.waistCircumference, "Waist", "cm", .last),
                // From iOS 27.3, so without a constant in the version that the app is built for.
                of(
                    HKQuantityTypeIdentifier(rawValue: "HKQuantityTypeIdentifierHipCircumference"), "Hips",
                    "cm", .last),
                of(.bodyTemperature, "Body temperature", "degC", .average),
                of(.bloodGlucose, "Blood glucose", "mg/dL", .average, dense: true),
                of(.electrodermalActivity, "Skin conductance", "mcS", .average, dense: true),
            ]
        ),
        (
            .food,
            [
                food(.dietaryEnergyConsumed, "Energy eaten", "kcal"),
                food(.dietaryProtein, "Protein", "g"),
                food(.dietaryCarbohydrates, "Carbohydrates", "g"),
                food(.dietaryFiber, "Fiber", "g"),
                food(.dietarySugar, "Sugar", "g"),
                food(.dietaryFatTotal, "Fat", "g"),
                food(.dietaryFatSaturated, "Saturated fat", "g"),
                food(.dietaryFatMonounsaturated, "Monounsaturated fat", "g"),
                food(.dietaryFatPolyunsaturated, "Polyunsaturated fat", "g"),
                food(.dietaryCholesterol, "Cholesterol"),
                food(.dietaryWater, "Water", "mL"),
                food(.dietaryCaffeine, "Caffeine"),
                food(.numberOfAlcoholicBeverages, "Alcoholic drinks", "count"),
                of(.bloodAlcoholContent, "Blood alcohol", "%", .average),
                food(.dietarySodium, "Sodium"),
                food(.dietaryPotassium, "Potassium"),
                food(.dietaryCalcium, "Calcium"),
                food(.dietaryMagnesium, "Magnesium"),
                food(.dietaryPhosphorus, "Phosphorus"),
                food(.dietaryChloride, "Chloride"),
                food(.dietaryIron, "Iron"),
                food(.dietaryZinc, "Zinc"),
                food(.dietaryCopper, "Copper"),
                food(.dietaryManganese, "Manganese"),
                food(.dietaryIodine, "Iodine", "mcg"),
                food(.dietarySelenium, "Selenium", "mcg"),
                food(.dietaryChromium, "Chromium", "mcg"),
                food(.dietaryMolybdenum, "Molybdenum", "mcg"),
                food(.dietaryVitaminA, "Vitamin A", "mcg"),
                food(.dietaryThiamin, "Thiamin"),
                food(.dietaryRiboflavin, "Riboflavin"),
                food(.dietaryNiacin, "Niacin"),
                food(.dietaryPantothenicAcid, "Pantothenic acid"),
                food(.dietaryVitaminB6, "Vitamin B6"),
                food(.dietaryBiotin, "Biotin", "mcg"),
                food(.dietaryFolate, "Folate", "mcg"),
                food(.dietaryVitaminB12, "Vitamin B12", "mcg"),
                food(.dietaryVitaminC, "Vitamin C"),
                food(.dietaryVitaminD, "Vitamin D", "mcg"),
                food(.dietaryVitaminE, "Vitamin E"),
                food(.dietaryVitaminK, "Vitamin K", "mcg"),
            ]
        ),
        (
            .symptoms,
            [
                symptom(.abdominalCramps, "Abdominal cramps"),
                symptom(.acne, "Acne"),
                symptom(.appetiteChanges, "Appetite changes"),
                symptom(.bladderIncontinence, "Bladder incontinence"),
                symptom(.bloating, "Bloating"),
                symptom(.chestTightnessOrPain, "Chest tightness or pain"),
                symptom(.chills, "Chills"),
                symptom(.constipation, "Constipation"),
                symptom(.coughing, "Coughing"),
                symptom(.diarrhea, "Diarrhea"),
                symptom(.dizziness, "Dizziness"),
                symptom(.drySkin, "Dry skin"),
                symptom(.fainting, "Fainting"),
                symptom(.fatigue, "Fatigue"),
                symptom(.fever, "Fever"),
                symptom(.generalizedBodyAche, "Body and muscle ache"),
                symptom(.hairLoss, "Hair loss"),
                symptom(.headache, "Headache"),
                symptom(.heartburn, "Heartburn"),
                symptom(.lossOfSmell, "Loss of smell"),
                symptom(.lossOfTaste, "Loss of taste"),
                symptom(.lowerBackPain, "Lower back pain"),
                symptom(.memoryLapse, "Memory lapse"),
                symptom(.nausea, "Nausea"),
                symptom(.nightSweats, "Night sweats"),
                symptom(.rapidPoundingOrFlutteringHeartbeat, "Pounding or fluttering heartbeat"),
                symptom(.runnyNose, "Runny nose"),
                symptom(.shortnessOfBreath, "Shortness of breath"),
                symptom(.sinusCongestion, "Sinus congestion"),
                symptom(.skippedHeartbeat, "Skipped heartbeat"),
                symptom(.sleepChanges, "Sleep changes"),
                symptom(.soreThroat, "Sore throat"),
                symptom(.vomiting, "Vomiting"),
                symptom(.wheezing, "Wheezing"),
            ]
        ),
        (
            .around,
            [
                of(.environmentalAudioExposure, "Noise around you", "dBASPL", .average, dense: true),
                of(.headphoneAudioExposure, "Headphone volume", "dBASPL", .average, dense: true),
                of(.environmentalSoundReduction, "Noise blocked", "dBASPL", .average, dense: true),
                of(.environmentalAudioExposureEvent, "Loud noise notices"),
                of(.headphoneAudioExposureEvent, "Headphone notices"),
                .init(source: .hearingTests, title: "Hearing tests", unit: "count", sum: .count),
                of(.timeInDaylight, "Time in daylight", "min", .total),
                of(.uvExposure, "UV index", "count", .average),
                of(.waterTemperature, "Water temperature", "degC", .average),
                of(.mindfulSession, "Mindful minutes", "min", .minutes),
                of(.toothbrushingEvent, "Tooth brushing", "min", .minutes),
                of(.handwashingEvent, "Hand washing"),
            ]
        ),
    ]

    /// Everything to ask the user for, in one go. What this iOS doesn't have is left out, and so is anything that
    /// Health wants asked about one by one: asking for that together with others would close the app.
    public static let toRead: Set<HKObjectType> = {
        let others: [HKObjectType?] = [
            .workoutType(), HKSeriesType.heartbeat(),
            // On each workout, not on a day.
            quantity(.workoutEffortScore), quantity(.estimatedWorkoutEffortScore),
            // Said once and not measured on a day, so nothing is saved of them. They are read when they are needed.
            trait(.dateOfBirth), trait(.biologicalSex), trait(.bloodType), trait(.fitzpatrickSkinType),
            trait(.wheelchairUse), trait(.activityMoveMode),
            trait(.init(rawValue: "HKCharacteristicTypeIdentifierReferenceSex")),
        ]
        return Set(
            (all.map(\.type) + others).compactMap(\.self).filter { !$0.requiresPerObjectAuthorization() })
    }()

    private static func quantity(_ id: HKQuantityTypeIdentifier) -> HKObjectType? {
        HKObjectType.quantityType(forIdentifier: id)
    }
    private static func trait(_ id: HKCharacteristicTypeIdentifier) -> HKObjectType? {
        HKObjectType.characteristicType(forIdentifier: id)
    }
}
