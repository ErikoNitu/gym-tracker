import SwiftData
import SwiftUI

struct DayDetailView: View {
    let day: Date

    @Environment(\.modelContext) private var context
    @Environment(GoalStore.self) private var goals
    @Query private var foods: [FoodEntry]
    @Query private var workouts: [WorkoutEntry]

    @State private var editor: EditorSheet?
    @State private var sleep: SleepLoadState = .loading

    enum SleepLoadState: Equatable {
        case loading
        case unavailable
        case noData
        case loaded(SleepSummary)
    }

    enum EditorSheet: Identifiable {
        case newFood
        case editFood(FoodEntry)
        case newWorkout
        case editWorkout(WorkoutEntry)

        var id: String {
            switch self {
            case .newFood: "newFood"
            case .editFood(let food): "food-\(food.id)"
            case .newWorkout: "newWorkout"
            case .editWorkout(let workout): "workout-\(workout.id)"
            }
        }
    }

    init(day: Date) {
        let start = day.startOfDay
        self.day = start
        _foods = Query(filter: #Predicate<FoodEntry> { $0.day == start }, sort: \.createdAt)
        _workouts = Query(filter: #Predicate<WorkoutEntry> { $0.day == start }, sort: \.createdAt)
    }

    var body: some View {
        let summary = LogIndex(foods: foods, workouts: workouts).summary(for: day)

        List {
            Section {
                DayProgressCard(summary: summary)
                    .padding(.vertical, 6)
                HStack {
                    statusText(for: summary)
                    Spacer()
                    let remaining = goals.calories - summary.calories
                    Text(remaining >= 0 ? "\(remaining.kcalText) kcal left" : "\((-remaining).kcalText) kcal over")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }

            sleepSection

            Section {
                if workouts.isEmpty {
                    Label("Rest day: no workout logged", systemImage: "bed.double.fill")
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(workouts) { workout in
                        Button { editor = .editWorkout(workout) } label: {
                            WorkoutRow(workout: workout)
                        }
                        .buttonStyle(.plain)
                    }
                    .onDelete { offsets in
                        offsets.map { workouts[$0] }.forEach(context.delete)
                    }
                }
            } header: {
                HStack {
                    Text("Gym")
                    Spacer()
                    if !workouts.isEmpty {
                        Label("Went to the gym", systemImage: "checkmark.circle.fill")
                            .foregroundStyle(.green)
                            .textCase(nil)
                    }
                }
            }

            ForEach(MealType.allCases) { meal in
                let mealFoods = foods.filter { $0.meal == meal }
                if !mealFoods.isEmpty {
                    Section {
                        ForEach(mealFoods) { food in
                            Button { editor = .editFood(food) } label: {
                                FoodRow(food: food)
                            }
                            .buttonStyle(.plain)
                        }
                        .onDelete { offsets in
                            offsets.map { mealFoods[$0] }.forEach(context.delete)
                        }
                    } header: {
                        HStack {
                            Label(meal.title, systemImage: meal.icon)
                            Spacer()
                            Text("\(mealFoods.reduce(0) { $0 + $1.calories }.kcalText) kcal")
                                .textCase(nil)
                        }
                    }
                }
            }

            if foods.isEmpty {
                Section {
                    Text("No food logged. Tell the coach what you ate, or tap + to add it by hand.")
                        .foregroundStyle(.secondary)
                }
            }
        }
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button("Add food", systemImage: "fork.knife") { editor = .newFood }
                    Button("Add workout", systemImage: "dumbbell") { editor = .newWorkout }
                } label: {
                    Label("Add", systemImage: "plus")
                }
            }
        }
        .task(id: day) { await loadSleep() }
        .refreshable { await loadSleep() }
        .sheet(item: $editor) { sheet in
            switch sheet {
            case .newFood: FoodEditorView(food: nil, day: day)
            case .editFood(let food): FoodEditorView(food: food, day: day)
            case .newWorkout: WorkoutEditorView(workout: nil, day: day)
            case .editWorkout(let workout): WorkoutEditorView(workout: workout, day: day)
            }
        }
    }

    // MARK: - Sleep

    @ViewBuilder
    private var sleepSection: some View {
        Section {
            switch sleep {
            case .loading:
                HStack {
                    Text("Reading Apple Health…").foregroundStyle(.secondary)
                    Spacer()
                    ProgressView()
                }
            case .unavailable:
                Label("Apple Health isn't available on this device.", systemImage: "heart.slash")
                    .foregroundStyle(.secondary)
            case .noData:
                VStack(alignment: .leading, spacing: 4) {
                    Label("No sleep recorded", systemImage: "moon.zzz")
                        .foregroundStyle(.secondary)
                    Text("Sleep comes from Apple Health. If you track sleep, check that Calorie Coach can read it in Settings › Health › Data Access & Devices.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            case .loaded(let summary):
                SleepRow(summary: summary, goalHours: goals.sleepHours)
            }
        } header: {
            HStack {
                Text("Sleep")
                Spacer()
                if case .loaded(let summary) = sleep, summary.hours >= goals.sleepHours {
                    Label("Sleep goal hit", systemImage: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                        .textCase(nil)
                }
            }
        }
    }

    private func loadSleep() async {
        guard SleepService.isAvailable else {
            sleep = .unavailable
            return
        }
        do {
            try await SleepService.requestAuthorization()
            if let summary = try await SleepService.sleep(for: day) {
                sleep = .loaded(summary)
            } else {
                sleep = .noData
            }
        } catch {
            sleep = .noData
        }
    }

    private var title: String {
        if Calendar.app.isDateInToday(day) { return "Today" }
        if Calendar.app.isDateInYesterday(day) { return "Yesterday" }
        return day.formatted(.dateTime.weekday(.wide).day().month(.wide))
    }

    @ViewBuilder
    private func statusText(for summary: DaySummary) -> some View {
        switch DayStatus.of(summary, goals: goals) {
        case .empty: Label("Nothing logged", systemImage: "circle.dashed").foregroundStyle(.secondary)
        case .onTarget: Label("Calorie goal hit", systemImage: "checkmark.seal.fill").foregroundStyle(.green)
        case .over: Label("Over calorie goal", systemImage: "arrow.up.circle.fill").foregroundStyle(.red)
        case .under: Label("Under calorie goal", systemImage: "arrow.down.circle.fill").foregroundStyle(.orange)
        }
    }
}

// MARK: - Rows

struct FoodRow: View {
    let food: FoodEntry

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 3) {
                Text(food.name)
                HStack(spacing: 8) {
                    if !food.quantity.isEmpty {
                        Text(food.quantity)
                    }
                    Text("P \(food.protein.gramsText)").foregroundStyle(Color.proteinColor)
                    Text("C \(food.carbs.gramsText)").foregroundStyle(Color.carbsColor)
                    Text("F \(food.fat.gramsText)").foregroundStyle(Color.fatColor)
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
            Spacer()
            Text("\(food.calories.kcalText) kcal")
                .font(.subheadline.monospacedDigit())
                .foregroundStyle(.secondary)
        }
        .contentShape(.rect)
    }
}

struct SleepRow: View {
    let summary: SleepSummary
    let goalHours: Double

    private var progress: Double { goalHours > 0 ? min(summary.hours / goalHours, 1) : 0 }
    private var isGoalHit: Bool { summary.hours >= goalHours }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Label(summary.duration.hoursMinutesText, systemImage: "bed.double.fill")
                    .font(.headline)
                if summary.isInBedOnly {
                    Text("in bed")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Text("goal \(goalHours.formatted(.number.precision(.fractionLength(0...1)))) h")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            ProgressView(value: progress)
                .tint(isGoalHit ? .green : .indigo)
            Text("\(summary.start.formatted(date: .omitted, time: .shortened)) – \(summary.end.formatted(date: .omitted, time: .shortened))")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(.vertical, 4)
    }
}

struct WorkoutRow: View {
    let workout: WorkoutEntry

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Label(workout.title, systemImage: workout.kind.icon)
                    .font(.headline)
                Spacer()
                if workout.durationMinutes > 0 {
                    Text("\(Int(workout.durationMinutes)) min")
                }
                if workout.caloriesBurned > 0 {
                    Text("· \(workout.caloriesBurned.kcalText) kcal")
                }
            }
            .font(.subheadline)
            .foregroundStyle(.secondary)

            ForEach(workout.exercises) { exercise in
                HStack(alignment: .firstTextBaseline) {
                    Text(exercise.name)
                    Spacer()
                    Text(exercise.detail)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.trailing)
                }
                .font(.subheadline)
            }
            if !workout.notes.isEmpty {
                Text(workout.notes)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 4)
        .contentShape(.rect)
    }
}
