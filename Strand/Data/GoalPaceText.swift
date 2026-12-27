import Foundation

/// What a goal's pace check (`GoalSafetyGate`) says to the wearer, in the app's language on both phones (the file is
/// linked into the Android core). The check decides, this only words it; the coach reads the same sentence.
///
/// Analysis migration required: no. Presentation only.
enum GoalPaceText {
    // MARK: The pace itself

    /// "1.13 kg/week", in the wearer's unit; `kgPerWeek` counts without its sign.
    static func weightRate(_ kgPerWeek: Double) -> String {
        let system = UnitPrefs.bodySystem
        let amount = UnitFormatter.localizedMark(String(format: "%.2f", UnitFormatter.massValue(abs(kgPerWeek), system: system)))
        return perWeek("\(amount) \(UnitFormatter.massUnit(system))")
    }

    /// The same with what it is of the wearer: "1.13 kg/week (1.4% of your body weight every week)".
    static func weightRate(_ kgPerWeek: Double, bodyWeightFraction: Double) -> String {
        let share = UnitFormatter.percentText(UnitFormatter.localizedMark(String(format: "%.1f", bodyWeightFraction * 100)))
        return String(localized: "\(weightRate(kgPerWeek)) (\(share) of your body weight every week)")
    }

    static func setRate(_ setsPerWeek: Double) -> String {
        let amount = UnitFormatter.localizedMark(String(format: "%.1f", abs(setsPerWeek)))
        return String(localized: "\(amount) sets/week")
    }

    static func distanceRate(_ kmPerWeek: Double) -> String {
        let system = UnitPrefs.resolveDistance(system: UnitPrefs.bodySystem,
                                               override: UserDefaults.standard.string(forKey: UnitPrefs.distanceSystemKey) ?? "")
        return perWeek(UnitFormatter.distanceFromKilometers(abs(kmPerWeek), system: system))
    }

    private static func perWeek(_ amount: String) -> String { String(localized: "\(amount)/week") }

    // MARK: Weight

    static var weightMissing: String {
        String(localized: "Add your body weight in your profile and I can check this pace.")
    }

    static func weightFarTooFast(rate: String, losing: Bool) -> String {
        losing
            ? String(localized: "That works out to \(rate), well beyond the pace usually considered sustainable. There are good reasons to lose weight faster than usual (a deliberate cut, a high starting weight, medical supervision), so this is your call. Tell me why and I'll note it. Either way, I plan your training, not your nutrition, and that is where most of this is decided.")
            : String(localized: "That works out to \(rate), well beyond the pace usually considered sustainable. There are good reasons to gain weight faster than usual (getting lost weight back, medical supervision), so this is your call. Tell me why and I'll note it. Either way, I plan your training, not your nutrition, and that is where most of this is decided.")
    }

    static func weightBrisk(rate: String) -> String {
        String(localized: "That's \(rate), on the brisk side. Doable, but keep an eye on your recovery and remember that I plan your training, not your nutrition.")
    }

    // MARK: Weekly sets and weekly distance

    static func setsFarTooFast(fraction: Double, rate: String) -> String {
        String(localized: "That means about \(percent(fraction)) more sets every week (\(rate)), a steep climb for tendons and ligaments, which adapt more slowly than muscle. If that is deliberate, tell me and I'll note it. Otherwise a later date helps a lot.")
    }

    static func setsBrisk(fraction: Double, rate: String) -> String {
        String(localized: "That means about \(percent(fraction)) more sets every week (\(rate)), a little above the rule of thumb of a tenth more each week. Workable while you recover well. I'll keep an eye on your weekly sets.")
    }

    static func runningFarTooFast(fraction: Double, rate: String) -> String {
        String(localized: "That needs about \(percent(fraction)) more running every week (\(rate)), a steep climb, and climbing too fast is where running injuries usually come from. If you have a reason to push it anyway, tell me and I'll note it. Otherwise a later date adds a lot of safety.")
    }

    static func runningBrisk(fraction: Double, rate: String) -> String {
        String(localized: "That means about \(percent(fraction)) more running every week (\(rate)), a touch above the rule of thumb of a tenth more each week. Workable if you feel good. I'll keep an eye on your load.")
    }

    private static func percent(_ fraction: Double) -> String { UnitFormatter.percent(fraction * 100) }
}
