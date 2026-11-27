import SwiftData
import SwiftUI

struct SettingsView: View {
    @Environment(GoalStore.self) private var goals
    @Environment(CoachService.self) private var coach
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss

    @State private var apiKey = Keychain.apiKey ?? ""
    @State private var isKeyVisible = false
    @State private var connectionStatus: ConnectionStatus = .idle
    @State private var showDeleteAll = false

    enum ConnectionStatus: Equatable {
        case idle, testing, success
        case failure(String)
    }

    var body: some View {
        @Bindable var goals = goals

        NavigationStack {
            Form {
                Section {
                    HStack {
                        Group {
                            if isKeyVisible {
                                TextField("sk-ant-…", text: $apiKey)
                            } else {
                                SecureField("sk-ant-…", text: $apiKey)
                            }
                        }
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .font(.body.monospaced())
                        Button(isKeyVisible ? "Hide" : "Show", systemImage: isKeyVisible ? "eye.slash" : "eye") {
                            isKeyVisible.toggle()
                        }
                        .labelStyle(.iconOnly)
                        .buttonStyle(.borderless)
                    }
                    .onChange(of: apiKey) { _, newValue in
                        Keychain.setAPIKey(newValue.trimmingCharacters(in: .whitespacesAndNewlines))
                        connectionStatus = .idle
                    }

                    Button {
                        Task { await testConnection() }
                    } label: {
                        HStack {
                            Text("Test connection")
                            Spacer()
                            switch connectionStatus {
                            case .idle: EmptyView()
                            case .testing: ProgressView()
                            case .success: Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                            case .failure: Image(systemName: "xmark.circle.fill").foregroundStyle(.red)
                            }
                        }
                    }
                    .disabled(apiKey.isEmpty || connectionStatus == .testing)

                    if case .failure(let message) = connectionStatus {
                        Text(message).font(.footnote).foregroundStyle(.red)
                    }
                } header: {
                    Text("Anthropic API key")
                } footer: {
                    Text("Stored securely in your iPhone's Keychain. Create a key at console.anthropic.com.")
                }

                Section {
                    Picker("Model", selection: $goals.model) {
                        ForEach(CoachModel.allCases) { model in
                            VStack(alignment: .leading) {
                                Text(model.title)
                                Text(model.subtitle).font(.caption).foregroundStyle(.secondary)
                            }
                            .tag(model)
                        }
                    }
                    .pickerStyle(.navigationLink)
                    Picker("Response style", selection: $goals.effort) {
                        ForEach(ResponseEffort.allCases) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.segmented)
                } header: {
                    Text("Coach")
                } footer: {
                    Text("“Thorough” thinks longer for better estimates but replies more slowly and costs more.")
                }

                Section {
                    Picker("Calorie goal", selection: $goals.calorieMode) {
                        ForEach(CalorieGoalMode.allCases) { Text($0.title).tag($0) }
                    }
                    numberField("Calories", value: $goals.calories, unit: "kcal")
                    if goals.calorieMode == .target {
                        Stepper("Tolerance: ±\(Int(goals.tolerancePercent))%", value: $goals.tolerancePercent, in: 5...25, step: 1)
                    }
                    numberField("Protein", value: $goals.protein, unit: "g")
                    numberField("Carbs", value: $goals.carbs, unit: "g")
                    numberField("Fat", value: $goals.fat, unit: "g")
                    Stepper("Sleep: \(goals.sleepHours.formatted(.number.precision(.fractionLength(0...1)))) h",
                            value: $goals.sleepHours, in: 4...12, step: 0.5)
                } header: {
                    Text("Daily goals")
                } footer: {
                    let diff = goals.caloriesFromMacros - goals.calories
                    Text("\(goals.calorieMode.explanation) Your macros add up to \(goals.caloriesFromMacros.kcalText) kcal" +
                         (abs(diff) > 100 ? " (\(diff > 0 ? "+" : "")\(diff.kcalText) vs. your calorie goal)." : ".") +
                         " Sleep is read from Apple Health.")
                }

                Section {
                    Stepper("Gym sessions: \(goals.gymSessionsPerWeek)", value: $goals.gymSessionsPerWeek, in: 0...14)
                    Stepper("Days on calorie target: \(goals.calorieDaysPerWeek)", value: $goals.calorieDaysPerWeek, in: 1...7)
                    Stepper("Nights meeting sleep goal: \(goals.sleepNightsPerWeek)", value: $goals.sleepNightsPerWeek, in: 1...7)
                } header: {
                    Text("Weekly goals")
                } footer: {
                    Text("Protein counts as hit when your weekly average is at least 90% of the goal; carbs and fat when the average is within ±15%. The sleep goal only counts in weeks with sleep data in Apple Health.")
                }

                Section("Data") {
                    Button("Clear chat history") { coach.resetConversation() }
                    Button("Delete all data", role: .destructive) { showDeleteAll = true }
                }
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .confirmationDialog("Delete all logged food, workouts, and chats?", isPresented: $showDeleteAll, titleVisibility: .visible) {
                Button("Delete everything", role: .destructive, action: deleteAll)
            } message: {
                Text("This can't be undone.")
            }
        }
    }

    private func testConnection() async {
        connectionStatus = .testing
        do {
            try await coach.testConnection()
            connectionStatus = .success
        } catch {
            connectionStatus = .failure(error.localizedDescription)
        }
    }

    private func deleteAll() {
        try? context.delete(model: FoodEntry.self)
        try? context.delete(model: WorkoutEntry.self)
        coach.resetConversation()
        try? context.save()
    }
}
