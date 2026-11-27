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
    enum AppTab: Hashable { case coach, log }

    @State private var selectedTab: AppTab = .coach

    var body: some View {
        TabView(selection: $selectedTab) {
            Tab("Coach", systemImage: "bubble.left.and.text.bubble.right.fill", value: AppTab.coach) {
                ChatView()
            }
            Tab("Log", systemImage: "calendar", value: AppTab.log) {
                LogView()
            }
        }
    }
}
