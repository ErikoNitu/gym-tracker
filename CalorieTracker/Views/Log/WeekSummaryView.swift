import Charts
import SwiftData
import SwiftUI

struct WeekSummaryView: View {
    let start: Date

    @Environment(CoachService.self) private var coach
    @Environment(GoalStore.self) private var goals
    @Query private var foods: [FoodEntry]
    @Query private var workouts: [WorkoutEntry]

    @State private var review: String?
    @State private var reviewError: String?
    @State private var isLoadingReview = false
    @State private var sleepByDay: [Date: SleepSummary] = [:]

    init(start: Date) {
        let weekStart = start.startOfWeek
        let weekEnd = weekStart.adding(days: 7)
        self.start = weekStart
        _foods = Query(filter: #Predicate<FoodEntry> { $0.day >= weekStart && $0.day < weekEnd })
        _workouts = Query(filter: #Predicate<WorkoutEntry> { $0.day >= weekStart && $0.day < weekEnd })
    }

    var body: some View {
        let summary = WeekSummary(start: start, index: LogIndex(foods: foods, workouts: workouts), goals: goals, sleep: sleepByDay)

        List {
            Section {
                VStack(spacing: 8) {
                    Image(systemName: summary.allHit ? "trophy.fill" : "target")
                        .font(.system(size: 44))
                        .foregroundStyle(summary.allHit ? .yellow : .accentColor)
                    Text(headline(for: summary))
                        .font(.title3.weight(.semibold))
                        .multilineTextAlignment(.center)
                    Text("\(summary.hitCount) of \(summary.results.count) goals hit · \(summary.loggedDays) days logged")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
            }

            Section("Goals") {
                ForEach(summary.results) { result in
                    HStack {
                        Label(result.title, systemImage: result.icon)
                        Spacer()
                        Text(result.detail)
                            .font(.subheadline.monospacedDigit())
                            .foregroundStyle(.secondary)
                        Image(systemName: result.achieved ? "checkmark.circle.fill" : "xmark.circle")
                            .foregroundStyle(result.achieved ? .green : .secondary)
                    }
                }
            }

            Section("Daily calories") {
                Chart {
                    ForEach(summary.days, id: \.day) { day in
                        BarMark(
                            x: .value("Day", day.day, unit: .day),
                            y: .value("Calories", day.calories)
                        )
                        .foregroundStyle(DayStatus.of(day, goals: goals).color)
                        .cornerRadius(4)
                    }
                    RuleMark(y: .value("Goal", goals.calories))
                        .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 4]))
                        .foregroundStyle(.secondary)
                        .annotation(position: .top, alignment: .leading) {
                            Text("Goal \(goals.calories.kcalText)")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                }
                .chartXAxis {
                    AxisMarks(values: .stride(by: .day)) { _ in
                        AxisValueLabel(format: .dateTime.weekday(.narrow), centered: true)
                    }
                }
                .frame(height: 180)
                .padding(.vertical, 8)
            }

            Section("Averages (logged days)") {
                averageRow("Calories", summary.averageCalories.kcalText + " kcal", goal: goals.calories.kcalText + " kcal")
                averageRow("Protein", summary.averageProtein.gramsText, goal: goals.protein.gramsText)
                averageRow("Carbs", summary.averageCarbs.gramsText, goal: goals.carbs.gramsText)
                averageRow("Fat", summary.averageFat.gramsText, goal: goals.fat.gramsText)
            }

            Section {
                if summary.sleep.isEmpty {
                    Text("No sleep data in Apple Health for this week").foregroundStyle(.secondary)
                } else {
                    ForEach(summary.days.map(\.day), id: \.self) { day in
                        if let night = summary.sleep[day] {
                            NavigationLink(value: DayRoute(day: day)) {
                                HStack {
                                    Text(day.formatted(.dateTime.weekday(.wide)))
                                    Spacer()
                                    Text(night.duration.hoursMinutesText).monospacedDigit()
                                    Image(systemName: night.hours >= goals.sleepHours ? "checkmark.circle.fill" : "circle")
                                        .foregroundStyle(night.hours >= goals.sleepHours ? .green : .secondary)
                                }
                            }
                        }
                    }
                }
            } header: {
                Text("Sleep")
            } footer: {
                if let average = summary.averageSleep {
                    Text("Average \(average.hoursMinutesText) per night · goal \(goals.sleepGoalText)")
                }
            }

            Section("Gym") {
                ForEach(summary.days.filter(\.wentToGym), id: \.day) { day in
                    ForEach(day.workouts) { workout in
                        NavigationLink(value: DayRoute(day: day.day)) {
                            HStack {
                                Label(workout.title, systemImage: workout.kind.icon)
                                Spacer()
                                Text(day.day.formatted(.dateTime.weekday(.abbreviated)))
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                if summary.gymSessions == 0 {
                    Text("No workouts logged this week").foregroundStyle(.secondary)
                }
            }

            Section("Coach feedback") {
                if let review {
                    Text(review)
                        .font(.subheadline)
                        .textSelection(.enabled)
                }
                if let reviewError {
                    Text(reviewError)
                        .font(.footnote)
                        .foregroundStyle(.red)
                }
                Button {
                    Task { await loadReview(summary) }
                } label: {
                    HStack {
                        Label(review == nil ? "Get coach feedback" : "Refresh feedback", systemImage: "sparkles")
                        if isLoadingReview {
                            Spacer()
                            ProgressView()
                        }
                    }
                }
                .disabled(isLoadingReview || !summary.hasData)
            }
        }
        .navigationTitle(summary.title)
        .navigationBarTitleDisplayMode(.inline)
        .task(id: start) { await loadSleep() }
        .refreshable { await loadSleep() }
    }

    private func headline(for summary: WeekSummary) -> String {
        if !summary.hasData { return "Nothing logged this week" }
        if summary.allHit { return summary.isCurrentWeek ? "On track for every goal!" : "You hit all your goals!" }
        if summary.isCurrentWeek { return "Week in progress" }
        return "\(summary.results.count - summary.hitCount) goal\(summary.results.count - summary.hitCount == 1 ? "" : "s") missed"
    }

    private func averageRow(_ title: String, _ value: String, goal: String) -> some View {
        HStack {
            Text(title)
            Spacer()
            Text(value).monospacedDigit()
            Text("/ \(goal)").foregroundStyle(.secondary).monospacedDigit()
        }
    }

    private func loadSleep() async {
        try? await SleepService.requestAuthorization()
        if let sleep = try? await SleepService.sleepByDay(from: start, days: 7) {
            sleepByDay = sleep
        }
    }

    private func loadReview(_ summary: WeekSummary) async {
        isLoadingReview = true
        reviewError = nil
        defer { isLoadingReview = false }
        do {
            review = try await coach.weeklyReview(for: summary)
        } catch {
            reviewError = error.localizedDescription
        }
    }
}
