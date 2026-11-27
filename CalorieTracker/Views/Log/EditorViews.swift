import SwiftData
import SwiftUI

// MARK: - Food editor

struct FoodEditorView: View {
    let food: FoodEntry?

    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss

    @State private var name: String
    @State private var quantity: String
    @State private var meal: MealType
    @State private var calories: Double
    @State private var protein: Double
    @State private var carbs: Double
    @State private var fat: Double
    @State private var day: Date

    init(food: FoodEntry?, day: Date) {
        self.food = food
        _name = State(initialValue: food?.name ?? "")
        _quantity = State(initialValue: food?.quantity ?? "")
        _meal = State(initialValue: food?.meal ?? MealType.inferred())
        _calories = State(initialValue: food?.calories ?? 0)
        _protein = State(initialValue: food?.protein ?? 0)
        _carbs = State(initialValue: food?.carbs ?? 0)
        _fat = State(initialValue: food?.fat ?? 0)
        _day = State(initialValue: food?.day ?? day)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Name", text: $name)
                    TextField("Quantity (e.g. 150 g)", text: $quantity)
                    Picker("Meal", selection: $meal) {
                        ForEach(MealType.allCases) { Text($0.title).tag($0) }
                    }
                    DatePicker("Date", selection: $day, in: ...Date.now, displayedComponents: .date)
                }
                Section {
                    numberField("Calories", value: $calories, unit: "kcal")
                    numberField("Protein", value: $protein, unit: "g")
                    numberField("Carbs", value: $carbs, unit: "g")
                    numberField("Fat", value: $fat, unit: "g")
                } footer: {
                    let fromMacros = protein * 4 + carbs * 4 + fat * 9
                    if fromMacros > 0 {
                        Text("Macros add up to about \(fromMacros.kcalText) kcal.")
                    }
                }
            }
            .navigationTitle(food == nil ? "Add Food" : "Edit Food")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", action: save)
                        .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
        }
    }

    private func save() {
        let trimmedName = name.trimmingCharacters(in: .whitespaces)
        if let food {
            food.name = trimmedName
            food.quantity = quantity
            food.meal = meal
            food.calories = calories
            food.protein = protein
            food.carbs = carbs
            food.fat = fat
            food.day = day.startOfDay
        } else {
            context.insert(FoodEntry(day: day, name: trimmedName, quantity: quantity, calories: calories,
                                     protein: protein, carbs: carbs, fat: fat, meal: meal))
        }
        try? context.save()
        dismiss()
    }
}

func numberField(_ title: String, value: Binding<Double>, unit: String) -> some View {
    HStack {
        Text(title)
        Spacer()
        TextField("0", value: value, format: .number.precision(.fractionLength(0...1)))
            .keyboardType(.decimalPad)
            .multilineTextAlignment(.trailing)
            .frame(maxWidth: 100)
        Text(unit)
            .foregroundStyle(.secondary)
            .frame(width: 34, alignment: .leading)
    }
}

// MARK: - Workout editor

struct WorkoutEditorView: View {
    let workout: WorkoutEntry?

    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss

    /// Text-based editing model for an exercise row.
    nonisolated struct ExerciseDraft: Identifiable {
        let id = UUID()
        var name = ""
        var sets = ""
        var reps = ""
        var weight = ""
        var notes = ""
        var durationMinutes: Double?
        var distanceKm: Double?

        init() {}

        init(_ exercise: Exercise) {
            name = exercise.name
            sets = exercise.sets.map(String.init) ?? ""
            reps = exercise.reps ?? ""
            weight = exercise.weightKg.map { $0.formatted(.number.precision(.fractionLength(0...1))) } ?? ""
            notes = exercise.notes ?? ""
            durationMinutes = exercise.durationMinutes
            distanceKm = exercise.distanceKm
        }

        var exercise: Exercise? {
            let trimmed = name.trimmingCharacters(in: .whitespaces)
            guard !trimmed.isEmpty else { return nil }
            return Exercise(
                name: trimmed,
                sets: Int(sets),
                reps: reps.isEmpty ? nil : reps,
                weightKg: Double(weight.replacingOccurrences(of: ",", with: ".")),
                durationMinutes: durationMinutes,
                distanceKm: distanceKm,
                notes: notes.isEmpty ? nil : notes
            )
        }
    }

    @State private var title: String
    @State private var kind: WorkoutKind
    @State private var duration: Double
    @State private var caloriesBurned: Double
    @State private var notes: String
    @State private var day: Date
    @State private var exercises: [ExerciseDraft]

    init(workout: WorkoutEntry?, day: Date) {
        self.workout = workout
        _title = State(initialValue: workout?.title ?? "")
        _kind = State(initialValue: workout?.kind ?? .strength)
        _duration = State(initialValue: workout?.durationMinutes ?? 60)
        _caloriesBurned = State(initialValue: workout?.caloriesBurned ?? 0)
        _notes = State(initialValue: workout?.notes ?? "")
        _day = State(initialValue: workout?.day ?? day)
        _exercises = State(initialValue: workout?.exercises.map(ExerciseDraft.init) ?? [])
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Title (e.g. Push day)", text: $title)
                    Picker("Type", selection: $kind) {
                        ForEach(WorkoutKind.allCases) { Label($0.title, systemImage: $0.icon).tag($0) }
                    }
                    DatePicker("Date", selection: $day, in: ...Date.now, displayedComponents: .date)
                    numberField("Duration", value: $duration, unit: "min")
                    numberField("Burned", value: $caloriesBurned, unit: "kcal")
                }

                Section("Exercises") {
                    ForEach($exercises) { $exercise in
                        VStack(alignment: .leading, spacing: 8) {
                            TextField("Exercise", text: $exercise.name)
                                .font(.headline)
                            HStack {
                                TextField("Sets", text: $exercise.sets)
                                    .keyboardType(.numberPad)
                                Divider()
                                TextField("Reps", text: $exercise.reps)
                                Divider()
                                TextField("kg", text: $exercise.weight)
                                    .keyboardType(.decimalPad)
                            }
                            .font(.subheadline)
                            TextField("Notes", text: $exercise.notes)
                                .font(.caption)
                        }
                        .padding(.vertical, 4)
                    }
                    .onDelete { exercises.remove(atOffsets: $0) }
                    .onMove { exercises.move(fromOffsets: $0, toOffset: $1) }

                    Button("Add exercise", systemImage: "plus.circle.fill") {
                        exercises.append(ExerciseDraft())
                    }
                }

                Section("Notes") {
                    TextField("How did it go?", text: $notes, axis: .vertical)
                        .lineLimit(2...5)
                }
            }
            .navigationTitle(workout == nil ? "Add Workout" : "Edit Workout")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", action: save)
                        .disabled(title.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
        }
    }

    private func save() {
        let trimmedTitle = title.trimmingCharacters(in: .whitespaces)
        let finalExercises = exercises.compactMap(\.exercise)
        if let workout {
            workout.title = trimmedTitle
            workout.kind = kind
            workout.durationMinutes = duration
            workout.caloriesBurned = caloriesBurned
            workout.notes = notes
            workout.day = day.startOfDay
            workout.exercises = finalExercises
        } else {
            context.insert(WorkoutEntry(day: day, title: trimmedTitle, kind: kind, durationMinutes: duration,
                                        caloriesBurned: caloriesBurned, notes: notes, exercises: finalExercises))
        }
        try? context.save()
        dismiss()
    }
}
