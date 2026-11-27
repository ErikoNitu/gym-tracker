import Foundation
import SwiftData

// MARK: - Enums

enum MealType: String, CaseIterable, Identifiable, Codable {
    case breakfast, lunch, dinner, snack

    var id: String { rawValue }
    var title: String { rawValue.capitalized }

    var icon: String {
        switch self {
        case .breakfast: "sunrise.fill"
        case .lunch: "sun.max.fill"
        case .dinner: "moon.stars.fill"
        case .snack: "carrot.fill"
        }
    }

    /// Guesses the meal from the time of day, used when the user doesn't say.
    static func inferred(for date: Date = .now) -> MealType {
        let hour = Calendar.current.component(.hour, from: date)
        switch hour {
        case 4..<11: return .breakfast
        case 11..<16: return .lunch
        case 17..<22: return .dinner
        default: return .snack
        }
    }
}

enum WorkoutKind: String, CaseIterable, Identifiable, Codable {
    case strength, cardio, sports, mobility, other

    var id: String { rawValue }
    var title: String { rawValue.capitalized }

    var icon: String {
        switch self {
        case .strength: "dumbbell.fill"
        case .cardio: "figure.run"
        case .sports: "sportscourt.fill"
        case .mobility: "figure.flexibility"
        case .other: "figure.mixed.cardio"
        }
    }
}

enum ChatRole: String, Codable {
    case user, assistant, error, note
}

// MARK: - Exercise

nonisolated struct Exercise: Codable, Hashable, Identifiable, Sendable {
    var id = UUID()
    var name: String
    var sets: Int?
    var reps: String?
    var weightKg: Double?
    var durationMinutes: Double?
    var distanceKm: Double?
    var notes: String?

    enum CodingKeys: String, CodingKey {
        case name, sets, reps, weightKg, durationMinutes, distanceKm, notes
    }

    /// Compact human description, e.g. "3 × 8 @ 80 kg".
    var detail: String {
        var parts: [String] = []
        switch (sets, reps) {
        case let (s?, r?) where !r.isEmpty: parts.append("\(s) × \(r)")
        case let (s?, _): parts.append("\(s) sets")
        case let (nil, r?) where !r.isEmpty: parts.append("\(r) reps")
        default: break
        }
        if let weightKg, weightKg > 0 { parts.append("@ \(weightKg.formatted(.number.precision(.fractionLength(0...1)))) kg") }
        if let durationMinutes, durationMinutes > 0 { parts.append("\(Int(durationMinutes)) min") }
        if let distanceKm, distanceKm > 0 { parts.append("\(distanceKm.formatted(.number.precision(.fractionLength(0...2)))) km") }
        if let notes, !notes.isEmpty { parts.append("· \(notes)") }
        return parts.joined(separator: " ")
    }
}

// MARK: - SwiftData models

@Model
final class FoodEntry {
    var id: UUID = UUID()
    /// Start of the day this entry belongs to.
    var day: Date = Date()
    var createdAt: Date = Date()
    var name: String = ""
    var quantity: String = ""
    var calories: Double = 0
    var protein: Double = 0
    var carbs: Double = 0
    var fat: Double = 0
    var mealRaw: String = MealType.snack.rawValue

    var meal: MealType {
        get { MealType(rawValue: mealRaw) ?? .snack }
        set { mealRaw = newValue.rawValue }
    }

    init(day: Date, name: String, quantity: String = "", calories: Double, protein: Double, carbs: Double, fat: Double, meal: MealType) {
        self.id = UUID()
        self.day = day.startOfDay
        self.createdAt = .now
        self.name = name
        self.quantity = quantity
        self.calories = calories
        self.protein = protein
        self.carbs = carbs
        self.fat = fat
        self.mealRaw = meal.rawValue
    }
}

@Model
final class WorkoutEntry {
    var id: UUID = UUID()
    var day: Date = Date()
    var createdAt: Date = Date()
    var title: String = ""
    var kindRaw: String = WorkoutKind.strength.rawValue
    var durationMinutes: Double = 0
    var caloriesBurned: Double = 0
    var notes: String = ""
    var exercisesData: Data = Data()

    var kind: WorkoutKind {
        get { WorkoutKind(rawValue: kindRaw) ?? .other }
        set { kindRaw = newValue.rawValue }
    }

    var exercises: [Exercise] {
        get { (try? JSONDecoder().decode([Exercise].self, from: exercisesData)) ?? [] }
        set { exercisesData = (try? JSONEncoder().encode(newValue)) ?? Data() }
    }

    init(day: Date, title: String, kind: WorkoutKind, durationMinutes: Double = 0, caloriesBurned: Double = 0, notes: String = "", exercises: [Exercise] = []) {
        self.id = UUID()
        self.day = day.startOfDay
        self.createdAt = .now
        self.title = title
        self.kindRaw = kind.rawValue
        self.durationMinutes = durationMinutes
        self.caloriesBurned = caloriesBurned
        self.notes = notes
        self.exercisesData = (try? JSONEncoder().encode(exercises)) ?? Data()
    }
}

@Model
final class ChatMessage {
    var id: UUID = UUID()
    var createdAt: Date = Date()
    var roleRaw: String = ChatRole.user.rawValue
    var text: String = ""
    @Attribute(.externalStorage) var imageData: Data?
    /// One line per item the coach logged while answering this message.
    var logSummary: String?

    var role: ChatRole { ChatRole(rawValue: roleRaw) ?? .assistant }

    init(role: ChatRole, text: String, imageData: Data? = nil, logSummary: String? = nil) {
        self.id = UUID()
        self.createdAt = .now
        self.roleRaw = role.rawValue
        self.text = text
        self.imageData = imageData
        self.logSummary = logSummary
    }
}
