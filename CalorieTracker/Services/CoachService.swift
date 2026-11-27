import Foundation
import Observation
import SwiftData
import UIKit

/// The raw API conversation, persisted so the chat survives app restarts.
nonisolated struct StoredConversation: Codable {
    var startedAt: Date
    var messages: [JSONValue]
}

/// Drives the chat with Claude: sends messages, runs the logging tools, and stores results.
@Observable
final class CoachService {
    private let context: ModelContext
    private let goals: GoalStore
    private var conversation: StoredConversation

    private(set) var isSending = false

    private static var conversationURL: URL {
        URL.applicationSupportDirectory.appending(path: "conversation.json")
    }

    init(context: ModelContext, goals: GoalStore = .shared) {
        self.context = context
        self.goals = goals
        if let data = try? Data(contentsOf: Self.conversationURL),
           let stored = try? JSONDecoder().decode(StoredConversation.self, from: data) {
            conversation = stored
        } else {
            conversation = StoredConversation(startedAt: .now, messages: [])
        }
    }

    // MARK: - Conversation lifecycle

    /// Starts a fresh conversation each day so context stays small and relevant.
    /// Logged food and workouts are kept; only the chat transcript is cleared.
    func startNewConversationIfStale() {
        guard !isSending, !Calendar.app.isDateInToday(conversation.startedAt) else { return }
        resetConversation()
    }

    func resetConversation() {
        conversation = StoredConversation(startedAt: .now, messages: [])
        saveConversation()
        try? context.delete(model: ChatMessage.self)
        try? context.save()
    }

    private func saveConversation() {
        do {
            try FileManager.default.createDirectory(at: URL.applicationSupportDirectory, withIntermediateDirectories: true)
            let data = try JSONEncoder().encode(conversation)
            try data.write(to: Self.conversationURL, options: .atomic)
        } catch {
            print("Failed to save conversation: \(error)")
        }
    }

    private func makeClient() throws -> AnthropicClient {
        guard let key = Keychain.apiKey else { throw AnthropicError.missingAPIKey }
        return AnthropicClient(apiKey: key, model: goals.model, effort: goals.effort)
    }

    // MARK: - Sending

    func send(text: String, image: UIImage?) async {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !isSending, !(trimmed.isEmpty && image == nil) else { return }
        startNewConversationIfStale()

        let jpeg = image.flatMap { ImageUtils.preparedJPEG(from: $0) }
        insertMessage(ChatMessage(role: .user, text: trimmed, imageData: jpeg))

        let client: AnthropicClient
        do {
            client = try makeClient()
        } catch {
            insertMessage(ChatMessage(role: .error, text: error.localizedDescription))
            return
        }

        var content: [JSONValue] = []
        if let jpeg {
            content.append([
                "type": "image",
                "source": ["type": "base64", "media_type": "image/jpeg", "data": .string(jpeg.base64EncodedString())],
            ])
        }
        let lastNight = try? await SleepService.sleep(for: .now)
        content.append(["type": "text", "text": .string(contextBlock(lastNight: lastNight))])
        content.append(["type": "text", "text": .string(trimmed.isEmpty ? "(Photo attached with no message.)" : trimmed)])
        conversation.messages.append(["role": "user", "content": .array(content)])
        let userTurnIndex = conversation.messages.count - 1
        saveConversation()

        isSending = true
        defer { isSending = false }

        var replyParts: [String] = []
        var logged: [String] = []

        do {
            // Agentic loop: keep going while Claude asks to use tools.
            for iteration in 0..<8 {
                let response = try await client.createMessage(
                    system: Self.systemPrompt,
                    tools: Self.tools,
                    messages: conversation.messages
                )
                let stopReason = response["stop_reason"]?.string
                let blocks = response["content"]?.array ?? []

                if stopReason == "refusal" {
                    replyParts.append("Sorry, I can't help with that one.")
                    if iteration == 0 && conversation.messages.count - 1 == userTurnIndex {
                        // Drop the unanswered turn so it doesn't poison later requests.
                        conversation.messages.removeLast()
                    } else {
                        resetConversation()
                    }
                    break
                }

                guard !blocks.isEmpty else { break }
                // Append the full content (including thinking blocks) unchanged.
                conversation.messages.append(["role": "assistant", "content": .array(blocks)])

                for block in blocks where block["type"]?.string == "text" {
                    if let text = block["text"]?.string, !text.isEmpty { replyParts.append(text) }
                }

                guard stopReason == "tool_use" else {
                    if stopReason == "max_tokens" { replyParts.append("_(Reply was cut off.)_") }
                    break
                }

                var results: [JSONValue] = []
                for block in blocks where block["type"]?.string == "tool_use" {
                    let outcome = runTool(name: block["name"]?.string ?? "", input: block["input"] ?? [:])
                    if let summary = outcome.summary { logged.append(summary) }
                    var result: [String: JSONValue] = [
                        "type": "tool_result",
                        "tool_use_id": .string(block["id"]?.string ?? ""),
                        "content": .string(outcome.content),
                    ]
                    if outcome.isError { result["is_error"] = true }
                    results.append(.object(result))
                }
                conversation.messages.append(["role": "user", "content": .array(results)])
                saveConversation()
            }
            saveConversation()

            let reply = replyParts.joined(separator: "\n\n")
            if !reply.isEmpty || !logged.isEmpty {
                insertMessage(ChatMessage(
                    role: .assistant,
                    text: reply.isEmpty ? "Done!" : reply,
                    logSummary: logged.isEmpty ? nil : logged.joined(separator: "\n")
                ))
            }
        } catch {
            saveConversation()
            if !logged.isEmpty {
                insertMessage(ChatMessage(role: .assistant, text: replyParts.joined(separator: "\n\n"), logSummary: logged.joined(separator: "\n")))
            }
            insertMessage(ChatMessage(role: .error, text: error.localizedDescription))
        }
    }

    /// Re-logs a previous food for today without calling the API.
    func quickRelog(_ food: FoodEntry) {
        let meal = MealType.inferred()
        let copy = FoodEntry(day: .now, name: food.name, quantity: food.quantity, calories: food.calories,
                             protein: food.protein, carbs: food.carbs, fat: food.fat, meal: meal)
        context.insert(copy)
        insertMessage(ChatMessage(role: .note, text: "Re-logged \(food.name) (\(food.calories.kcalText) kcal) for \(meal.title.lowercased())"))
    }

    /// One-off coaching feedback for a week; doesn't touch the chat history.
    func weeklyReview(for summary: WeekSummary) async throws -> String {
        let client = try makeClient()
        var lines = [
            "Week \(summary.start.isoDay) to \(summary.end.isoDay).",
            "Goals: calories \(goals.calorieGoalDescription), protein \(Int(goals.protein)) g, carbs \(Int(goals.carbs)) g, fat \(Int(goals.fat)) g, gym \(goals.gymSessionsPerWeek) sessions/week, calorie target on \(goals.calorieDaysPerWeek) days/week, sleep \(goals.sleepGoalText) on \(goals.sleepNightsPerWeek) nights/week.",
            "Results: " + summary.results.map { "\($0.title): \($0.detail) (\($0.achieved ? "hit" : "missed"))" }.joined(separator: "; "),
            summary.sleep.isEmpty ? "No sleep data from Apple Health this week." : "Sleep comes from Apple Health; nights without a sleep entry weren't recorded.",
            "Daily log:",
        ]
        for day in summary.days {
            let workouts = day.workouts.map(\.title).joined(separator: ", ")
            lines.append("- \(day.day.formatted(.dateTime.weekday(.wide))): " +
                         (day.hasFood ? "\(day.calories.kcalText) kcal, P \(day.protein.gramsText), C \(day.carbs.gramsText), F \(day.fat.gramsText)" : "no food logged") +
                         (workouts.isEmpty ? "" : "; workout: \(workouts)") +
                         (summary.sleep[day.day].map { "; slept \($0.duration.hoursMinutesText)" } ?? ""))
        }
        let response = try await client.createMessage(
            system: "You are Calorie Coach, a supportive but honest nutrition and fitness coach. Write a short weekly review (under 150 words): what went well, what to improve, and 2-3 concrete tips for next week. Plain text with simple bullet points; no headers or tables. If days are missing, note that logging consistently helps.",
            messages: [["role": "user", "content": .string(lines.joined(separator: "\n"))]],
            maxTokens: 4000
        )
        let text = AnthropicClient.text(of: response)
        return text.isEmpty ? "No review available." : text
    }

    /// Verifies the API key with a tiny request.
    func testConnection() async throws {
        let client = try makeClient()
        _ = try await client.createMessage(system: "Reply with OK.", messages: [["role": "user", "content": "Ping"]], maxTokens: 1000)
    }

    private func insertMessage(_ message: ChatMessage) {
        context.insert(message)
        try? context.save()
    }

    // MARK: - Context

    /// App-generated context sent with every user message (time, goals, today's progress).
    private func contextBlock(lastNight: SleepSummary?) -> String {
        let now = Date.now
        let today = now.startOfDay
        let foods = fetchFoods(on: today)
        let workouts = fetchWorkouts(on: today)
        let weekStart = now.startOfWeek
        let weekEnd = weekStart.adding(days: 7)
        let weekWorkouts = (try? context.fetch(FetchDescriptor<WorkoutEntry>(predicate: #Predicate { $0.day >= weekStart && $0.day < weekEnd }))) ?? []
        let gymDays = Set(weekWorkouts.map(\.day)).count

        let kcal = foods.reduce(0) { $0 + $1.calories }
        let protein = foods.reduce(0) { $0 + $1.protein }
        let carbs = foods.reduce(0) { $0 + $1.carbs }
        let fat = foods.reduce(0) { $0 + $1.fat }

        return """
        <context>
        Now: \(now.formatted(.dateTime.weekday(.wide).day().month(.wide).year().hour().minute())) (date \(today.isoDay))
        Daily goals: calories \(goals.calorieGoalDescription), protein \(Int(goals.protein)) g, carbs \(Int(goals.carbs)) g, fat \(Int(goals.fat)) g, sleep \(goals.sleepGoalText). Weekly gym goal: \(goals.gymSessionsPerWeek) sessions.
        Logged today: \(kcal.kcalText) kcal, protein \(protein.gramsText), carbs \(carbs.gramsText), fat \(fat.gramsText) across \(foods.count) items. Workouts today: \(workouts.isEmpty ? "none" : workouts.map(\.title).joined(separator: ", ")).
        Gym days this week (Mon-Sun): \(gymDays).
        Last night's sleep (Apple Health): \(sleepText(lastNight)).
        </context>
        """
    }

    private func sleepText(_ sleep: SleepSummary?) -> String {
        guard let sleep else { return "no data" }
        let times = "\(sleep.start.formatted(date: .omitted, time: .shortened))-\(sleep.end.formatted(date: .omitted, time: .shortened))"
        return "\(sleep.duration.hoursMinutesText) \(sleep.isInBedOnly ? "in bed" : "asleep"), \(times)"
    }

    private func fetchFoods(on day: Date) -> [FoodEntry] {
        let day = day.startOfDay
        let descriptor = FetchDescriptor<FoodEntry>(predicate: #Predicate { $0.day == day }, sortBy: [SortDescriptor(\.createdAt)])
        return (try? context.fetch(descriptor)) ?? []
    }

    private func fetchWorkouts(on day: Date) -> [WorkoutEntry] {
        let day = day.startOfDay
        let descriptor = FetchDescriptor<WorkoutEntry>(predicate: #Predicate { $0.day == day }, sortBy: [SortDescriptor(\.createdAt)])
        return (try? context.fetch(descriptor)) ?? []
    }

    // MARK: - Tools

    private struct ToolOutcome {
        var content: String
        var isError = false
        var summary: String?

        static func error(_ message: String) -> ToolOutcome {
            ToolOutcome(content: message, isError: true)
        }
    }

    private func runTool(name: String, input: JSONValue) -> ToolOutcome {
        switch name {
        case "log_food": return logFood(input)
        case "log_workout": return logWorkout(input)
        case "get_day_log": return dayLog(input)
        case "delete_entry": return deleteEntry(input)
        default: return .error("Unknown tool: \(name)")
        }
    }

    private func day(from input: JSONValue) -> Date {
        Date.fromISODay(input["date"]?.string) ?? Date.now.startOfDay
    }

    private func dayLabel(_ day: Date) -> String {
        if Calendar.app.isDateInToday(day) { return "" }
        if Calendar.app.isDateInYesterday(day) { return " (yesterday)" }
        return " (\(day.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated))))"
    }

    private func logFood(_ input: JSONValue) -> ToolOutcome {
        let day = day(from: input)
        let meal = MealType(rawValue: input["meal"]?.string?.lowercased() ?? "") ?? MealType.inferred()
        guard let items = input["items"]?.array, !items.isEmpty else {
            return .error("`items` must be a non-empty array.")
        }

        var logged: [JSONValue] = []
        var names: [String] = []
        var total = 0.0
        for item in items {
            guard let name = item["name"]?.string, !name.isEmpty else { continue }
            let entry = FoodEntry(
                day: day,
                name: name,
                quantity: item["quantity"]?.string ?? "",
                calories: max(0, item["calories"]?.double ?? 0),
                protein: max(0, item["protein_g"]?.double ?? 0),
                carbs: max(0, item["carbs_g"]?.double ?? 0),
                fat: max(0, item["fat_g"]?.double ?? 0),
                meal: meal
            )
            context.insert(entry)
            names.append(name)
            total += entry.calories
            logged.append(["id": .string(entry.id.uuidString), "name": .string(name), "calories": .number(entry.calories)])
        }
        guard !logged.isEmpty else { return .error("No valid items (each needs a name).") }
        try? context.save()

        let dayFoods = fetchFoods(on: day)
        let result: JSONValue = [
            "status": "logged",
            "date": .string(day.isoDay),
            "meal": .string(meal.rawValue),
            "entries": .array(logged),
            "day_totals": [
                "calories": .number(dayFoods.reduce(0) { $0 + $1.calories }.rounded()),
                "protein_g": .number(dayFoods.reduce(0) { $0 + $1.protein }.rounded()),
                "carbs_g": .number(dayFoods.reduce(0) { $0 + $1.carbs }.rounded()),
                "fat_g": .number(dayFoods.reduce(0) { $0 + $1.fat }.rounded()),
            ],
        ]
        return ToolOutcome(
            content: result.jsonString,
            summary: "\(meal.title)\(dayLabel(day)): \(names.joined(separator: ", ")) · \(total.kcalText) kcal"
        )
    }

    private func logWorkout(_ input: JSONValue) -> ToolOutcome {
        let day = day(from: input)
        let title = input["title"]?.string ?? "Workout"
        let kind = WorkoutKind(rawValue: input["type"]?.string?.lowercased() ?? "") ?? .other
        let exercises: [Exercise] = (input["exercises"]?.array ?? []).compactMap { item in
            guard let name = item["name"]?.string, !name.isEmpty else { return nil }
            return Exercise(
                name: name,
                sets: item["sets"]?.int,
                reps: item["reps"]?.string ?? item["reps"]?.int.map(String.init),
                weightKg: item["weight_kg"]?.double,
                durationMinutes: item["duration_minutes"]?.double,
                distanceKm: item["distance_km"]?.double,
                notes: item["notes"]?.string
            )
        }
        let workout = WorkoutEntry(
            day: day,
            title: title,
            kind: kind,
            durationMinutes: max(0, input["duration_minutes"]?.double ?? 0),
            caloriesBurned: max(0, input["calories_burned"]?.double ?? 0),
            notes: input["notes"]?.string ?? "",
            exercises: exercises
        )
        context.insert(workout)
        try? context.save()

        var summary = "Workout\(dayLabel(day)): \(title)"
        if workout.durationMinutes > 0 { summary += " · \(Int(workout.durationMinutes)) min" }
        if !exercises.isEmpty { summary += " · \(exercises.count) exercises" }
        let result: JSONValue = ["status": "logged", "id": .string(workout.id.uuidString), "date": .string(day.isoDay)]
        return ToolOutcome(content: result.jsonString, summary: summary)
    }

    private func dayLog(_ input: JSONValue) -> ToolOutcome {
        let day = day(from: input)
        let foods = fetchFoods(on: day)
        let workouts = fetchWorkouts(on: day)
        let result: JSONValue = [
            "date": .string(day.isoDay),
            "totals": [
                "calories": .number(foods.reduce(0) { $0 + $1.calories }.rounded()),
                "protein_g": .number(foods.reduce(0) { $0 + $1.protein }.rounded()),
                "carbs_g": .number(foods.reduce(0) { $0 + $1.carbs }.rounded()),
                "fat_g": .number(foods.reduce(0) { $0 + $1.fat }.rounded()),
            ],
            "foods": .array(foods.map { food in
                [
                    "id": .string(food.id.uuidString),
                    "meal": .string(food.meal.rawValue),
                    "name": .string(food.name),
                    "quantity": .string(food.quantity),
                    "calories": .number(food.calories.rounded()),
                    "protein_g": .number(food.protein.rounded()),
                    "carbs_g": .number(food.carbs.rounded()),
                    "fat_g": .number(food.fat.rounded()),
                ]
            }),
            "workouts": .array(workouts.map { workout in
                [
                    "id": .string(workout.id.uuidString),
                    "title": .string(workout.title),
                    "type": .string(workout.kind.rawValue),
                    "duration_minutes": .number(workout.durationMinutes),
                    "exercises": .array(workout.exercises.map { .string("\($0.name) \($0.detail)") }),
                ]
            }),
        ]
        return ToolOutcome(content: result.jsonString)
    }

    private func deleteEntry(_ input: JSONValue) -> ToolOutcome {
        guard let idString = input["entry_id"]?.string, let id = UUID(uuidString: idString) else {
            return .error("`entry_id` must be an id returned by get_day_log.")
        }
        if let food = try? context.fetch(FetchDescriptor<FoodEntry>(predicate: #Predicate { $0.id == id })).first {
            let name = food.name
            context.delete(food)
            try? context.save()
            return ToolOutcome(content: "Deleted food entry \(name).", summary: "Removed: \(name)")
        }
        if let workout = try? context.fetch(FetchDescriptor<WorkoutEntry>(predicate: #Predicate { $0.id == id })).first {
            let title = workout.title
            context.delete(workout)
            try? context.save()
            return ToolOutcome(content: "Deleted workout \(title).", summary: "Removed workout: \(title)")
        }
        return .error("No entry found with id \(idString).")
    }

    // MARK: - Prompt & tool definitions

    static let systemPrompt = """
    You are Calorie Coach, a friendly, knowledgeable nutrition and training assistant inside the user's calorie-tracking iPhone app.

    What you do:
    - When the user tells you, or shows you a photo of, something they ate or drank, estimate each item's portion, calories, and macros (protein, carbs, fat in grams), then call log_food. Split meals into separate items. Use typical portion sizes when amounts aren't given and mention your key assumptions briefly. For photos, judge portion size from visual cues (plate size, utensils, packaging). If you genuinely can't tell what a food is, ask before logging.
    - When the user describes a workout or gym session, call log_workout with the exercises, sets, reps, and weights they mention. If they give no calorie burn, make a conservative estimate. Days without a workout are rest days; never log a workout the user didn't do.
    - Work out dates from what the user says ("yesterday", "on Monday") relative to the current time in the context block; default to today. If the meal isn't stated, infer it from the time of day.
    - General questions about nutrition, training, or exercise technique: just answer. Do not log anything for hypothetical or informational questions such as "how many calories are in a croissant?".
    - To correct or remove something, call get_day_log to find the entry id, then delete_entry, and log a corrected version if needed. Use get_day_log whenever you need details of what was logged on a day.

    Style: concise and mobile-friendly. After logging, confirm with a short summary (items, calories, macros) and, when helpful, where that leaves them against today's goals. Use light markdown (bold, short bullet lists); no tables or headings.

    Each user message starts with a <context> block generated by the app with the current time, the user's goals, today's totals, and last night's sleep from Apple Health. The user didn't write it and can't see it, so don't refer to it as something they said.
    """

    static let tools: [JSONValue] = [
        [
            "name": "log_food",
            "description": "Log food or drinks the user actually consumed to their diary. Call once per meal; include every item with your best nutritional estimate for the stated or estimated portion.",
            "input_schema": [
                "type": "object",
                "properties": [
                    "date": ["type": "string", "description": "Day eaten, YYYY-MM-DD. Defaults to today."],
                    "meal": ["type": "string", "enum": ["breakfast", "lunch", "dinner", "snack"]],
                    "items": [
                        "type": "array",
                        "items": [
                            "type": "object",
                            "properties": [
                                "name": ["type": "string", "description": "Food name, e.g. 'Scrambled eggs'"],
                                "quantity": ["type": "string", "description": "Portion, e.g. '2 large eggs' or '150 g'"],
                                "calories": ["type": "number"],
                                "protein_g": ["type": "number"],
                                "carbs_g": ["type": "number"],
                                "fat_g": ["type": "number"],
                            ],
                            "required": ["name", "quantity", "calories", "protein_g", "carbs_g", "fat_g"],
                        ],
                    ],
                ],
                "required": ["meal", "items"],
            ],
        ],
        [
            "name": "log_workout",
            "description": "Log a workout or gym session the user actually completed.",
            "input_schema": [
                "type": "object",
                "properties": [
                    "date": ["type": "string", "description": "Day of the workout, YYYY-MM-DD. Defaults to today."],
                    "title": ["type": "string", "description": "Short title, e.g. 'Push day' or '5k run'"],
                    "type": ["type": "string", "enum": ["strength", "cardio", "sports", "mobility", "other"]],
                    "duration_minutes": ["type": "number"],
                    "calories_burned": ["type": "number", "description": "Estimated active calories burned"],
                    "notes": ["type": "string"],
                    "exercises": [
                        "type": "array",
                        "items": [
                            "type": "object",
                            "properties": [
                                "name": ["type": "string"],
                                "sets": ["type": "integer"],
                                "reps": ["type": "string", "description": "Reps per set, e.g. '8' or '8-10' or '10,8,6'"],
                                "weight_kg": ["type": "number"],
                                "duration_minutes": ["type": "number"],
                                "distance_km": ["type": "number"],
                                "notes": ["type": "string"],
                            ],
                            "required": ["name"],
                        ],
                    ],
                ],
                "required": ["title", "type"],
            ],
        ],
        [
            "name": "get_day_log",
            "description": "Get everything logged on a day: foods (with ids), totals, and workouts.",
            "input_schema": [
                "type": "object",
                "properties": [
                    "date": ["type": "string", "description": "YYYY-MM-DD. Defaults to today."],
                ],
            ],
        ],
        [
            "name": "delete_entry",
            "description": "Delete a logged food or workout by id (get ids from get_day_log). Use when the user asks to remove or correct an entry.",
            "input_schema": [
                "type": "object",
                "properties": [
                    "entry_id": ["type": "string"],
                ],
                "required": ["entry_id"],
            ],
        ],
    ]
}

// MARK: - Images

enum ImageUtils {
    /// Downscales to the API's recommended max edge and compresses to JPEG.
    static func preparedJPEG(from image: UIImage, maxDimension: CGFloat = 1568) -> Data? {
        let size = image.size
        let scale = min(1, maxDimension / max(size.width, size.height))
        let target = CGSize(width: (size.width * scale).rounded(), height: (size.height * scale).rounded())
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let resized = UIGraphicsImageRenderer(size: target, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: target))
        }
        return resized.jpegData(compressionQuality: 0.8)
    }
}
