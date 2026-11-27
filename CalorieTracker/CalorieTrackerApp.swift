import SwiftData
import SwiftUI

@main
struct CalorieTrackerApp: App {
    private let container: ModelContainer
    private let coach: CoachService

    init() {
        do {
            container = try ModelContainer(for: FoodEntry.self, WorkoutEntry.self, ChatMessage.self)
        } catch {
            fatalError("Could not create the data store: \(error)")
        }
        coach = CoachService(context: container.mainContext)
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(coach)
                .environment(GoalStore.shared)
        }
        .modelContainer(container)
    }
}

struct RootView: View {
    enum AppTab: Hashable { case log }

    @State private var selectedTab: AppTab = .log

    var body: some View {
        TabView(selection: $selectedTab) {
            Tab("Log", systemImage: "calendar", value: AppTab.log) {
                LogView()
            }
        }
    }
}
