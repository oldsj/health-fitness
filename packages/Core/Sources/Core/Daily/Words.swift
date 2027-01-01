// The words that the reasons are made of. US English only for now.

extension WorkoutKind {
    /// "long run"
    var name: String {
        switch self {
        case .quality: "quality run"
        case .long: "long run"
        case .race: "race"
        case .lift: "lift"
        case .easy: "easy run"
        case .ride: "ride"
        case .walk: "walk"
        case .rest: "rest"
        }
    }

    /// "Quality", "The long run", at the start of a sentence.
    var subject: String { self == .quality ? "Quality" : "The \(name)" }

    /// "First of two lifts". Every run counts as one of the week's runs.
    var plural: String { isRun ? "runs" : "\(name)s" }
}

extension BodyArea {
    /// "your knee"
    var yours: String {
        switch self {
        case .foot, .ankle, .shin, .calf, .knee, .hip, .groin, .shoulder, .elbow, .wrist: "your \(rawValue)"
        case .buttock: "your buttock"
        case .backOfHeel: "the back of your heel"
        case .frontOfThigh: "the front of your thigh"
        case .backOfThigh: "the back of your thigh"
        case .lowerBack: "your lower back"
        case .upperBack: "your upper back"
        }
    }
}

extension LocalDate {
    public var weekdayName: String {
        ["Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday", "Sunday"][weekday - 1]
    }
}

extension DistanceUnit {
    /// "8.5 km", "5.25 miles"
    func text(km: Double) -> String {
        switch self {
        case .km: "\(Self.short(km)) km"
        case .miles: "\(Self.short(km / 1.609344)) miles"
        }
    }

    /// Two decimals at most, and none that are 0.
    private static func short(_ value: Double) -> String {
        let hundredths = Int((value * 100).rounded())
        let (whole, rest) = (hundredths / 100, hundredths % 100)
        if rest == 0 { return "\(whole)" }
        return rest % 10 == 0 ? "\(whole).\(rest / 10)" : "\(whole).\(rest < 10 ? "0" : "")\(rest)"
    }
}

extension String {
    var sentence: String { prefix(1).uppercased() + dropFirst() }
}

enum Words {
    static let ordinals = ["First", "Second", "Third", "Fourth", "Fifth", "Sixth", "Seventh"]
    static let numbers = ["zero", "one", "two", "three", "four", "five", "six", "seven"]

    /// "days", or "day" for one.
    static func days(_ count: Int) -> String { count == 1 ? "1 day" : "\(count) days" }

    static func number(_ hours: Double) -> String {
        hours == hours.rounded() ? "\(Int(hours))" : "\((hours * 10).rounded() / 10)"
    }
}
