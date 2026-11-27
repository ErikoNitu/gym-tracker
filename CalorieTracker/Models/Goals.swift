import Foundation
import Observation

enum CalorieGoalMode: String, CaseIterable, Identifiable {
    case target, under, atLeast

    var id: String { rawValue }

    var title: String {
        switch self {
        case .target: "Hit target"
        case .under: "Stay under"
        case .atLeast: "Reach at least"
        }
    }

    var explanation: String {
        switch self {
        case .target: "A day counts when you're within the tolerance of your goal (maintenance)."
        case .under: "A day counts when you stay at or below your goal (cutting)."
        case .atLeast: "A day counts when you eat at least your goal (bulking)."
        }
    }
}

nonisolated enum CoachModel: String, CaseIterable, Identifiable {
    case opus = "claude-opus-5-5"
    case sonnet = "claude-sonnet-5-5"
    case haiku = "claude-haiku-5-5"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .opus: "Claude Opus 5.5"
        case .sonnet: "Claude Sonnet 5.5"
        case .haiku: "Claude Haiku 5.5"
        }
    }

    var subtitle: String {
        switch self {
        case .opus: "Most accurate estimates"
        case .sonnet: "Great balance of speed and cost"
        case .haiku: "Fastest and cheapest"
        }
    }

    /// Server-side refusal fallbacks are available on Opus and Sonnet only.
    var supportsFallback: Bool { self != .haiku }
}

nonisolated enum ResponseEffort: String, CaseIterable, Identifiable {
    case low, medium, high

    var id: String { rawValue }

    var title: String {
        switch self {
        case .low: "Fast"
        case .medium: "Balanced"
        case .high: "Thorough"
        }
    }
}

/// User goals and coach preferences, persisted in UserDefaults.
@Observable
final class GoalStore {
    static let shared = GoalStore()

    private enum Key {
        static let calories = "goal.calories"
        static let protein = "goal.protein"
        static let carbs = "goal.carbs"
        static let fat = "goal.fat"
        static let calorieMode = "goal.calorieMode"
        static let tolerance = "goal.tolerance"
        static let gymSessions = "goal.gymSessions"
        static let calorieDays = "goal.calorieDays"
        static let sleepHours = "goal.sleepHours"
        static let sleepNights = "goal.sleepNights"
        static let model = "coach.model"
        static let effort = "coach.effort"
    }

    private let defaults = UserDefaults.standard

    var calories: Double { didSet { defaults.set(calories, forKey: Key.calories) } }
    var protein: Double { didSet { defaults.set(protein, forKey: Key.protein) } }
    var carbs: Double { didSet { defaults.set(carbs, forKey: Key.carbs) } }
    var fat: Double { didSet { defaults.set(fat, forKey: Key.fat) } }
    var calorieMode: CalorieGoalMode { didSet { defaults.set(calorieMode.rawValue, forKey: Key.calorieMode) } }
    /// Allowed deviation for "Hit target" mode, as a percentage (e.g. 10 = ±10%).
    var tolerancePercent: Double { didSet { defaults.set(tolerancePercent, forKey: Key.tolerance) } }
    var gymSessionsPerWeek: Int { didSet { defaults.set(gymSessionsPerWeek, forKey: Key.gymSessions) } }
    var calorieDaysPerWeek: Int { didSet { defaults.set(calorieDaysPerWeek, forKey: Key.calorieDays) } }
    /// Nightly sleep goal in hours, compared against Apple Health sleep data.
    var sleepHours: Double { didSet { defaults.set(sleepHours, forKey: Key.sleepHours) } }
    var sleepNightsPerWeek: Int { didSet { defaults.set(sleepNightsPerWeek, forKey: Key.sleepNights) } }
    var model: CoachModel { didSet { defaults.set(model.rawValue, forKey: Key.model) } }
    var effort: ResponseEffort { didSet { defaults.set(effort.rawValue, forKey: Key.effort) } }

    private init() {
        let d = UserDefaults.standard
        calories = d.object(forKey: Key.calories) as? Double ?? 2200
        protein = d.object(forKey: Key.protein) as? Double ?? 150
        carbs = d.object(forKey: Key.carbs) as? Double ?? 230
        fat = d.object(forKey: Key.fat) as? Double ?? 70
        calorieMode = CalorieGoalMode(rawValue: d.string(forKey: Key.calorieMode) ?? "") ?? .target
        tolerancePercent = d.object(forKey: Key.tolerance) as? Double ?? 10
        gymSessionsPerWeek = d.object(forKey: Key.gymSessions) as? Int ?? 3
        calorieDaysPerWeek = d.object(forKey: Key.calorieDays) as? Int ?? 5
        sleepHours = d.object(forKey: Key.sleepHours) as? Double ?? 8
        sleepNightsPerWeek = d.object(forKey: Key.sleepNights) as? Int ?? 5
        model = CoachModel(rawValue: d.string(forKey: Key.model) ?? "") ?? .opus
        effort = ResponseEffort(rawValue: d.string(forKey: Key.effort) ?? "") ?? .low
    }

    /// Calories implied by the macro goals (4/4/9 kcal per gram).
    var caloriesFromMacros: Double { protein * 4 + carbs * 4 + fat * 9 }

    func isCaloriesOnTarget(_ kcal: Double) -> Bool {
        guard kcal > 0 else { return false }
        switch calorieMode {
        case .under: return kcal <= calories
        case .atLeast: return kcal >= calories
        case .target: return abs(kcal - calories) <= calories * tolerancePercent / 100
        }
    }

    var sleepGoalText: String { "\(sleepHours.formatted(.number.precision(.fractionLength(0...1)))) h" }

    var calorieGoalDescription: String {
        let kcal = Int(calories)
        switch calorieMode {
        case .target: return "\(kcal) kcal (±\(Int(tolerancePercent))%)"
        case .under: return "at most \(kcal) kcal"
        case .atLeast: return "at least \(kcal) kcal"
        }
    }
}
