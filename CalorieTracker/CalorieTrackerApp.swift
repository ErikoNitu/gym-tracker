import SwiftData
import SwiftUI

@main
struct CalorieTrackerApp: App {
    private let container: ModelContainer

    init() {
        do {
            container = try ModelContainer(for: FoodEntry.self, WorkoutEntry.self, ChatMessage.self)
        } catch {
            fatalError("Could not create the data store: \(error)")
        }
    }

    var body: some Scene {
        WindowGroup {
            Text("Calorie Coach")
                .environment(GoalStore.shared)
        }
        .modelContainer(container)
    }
}
