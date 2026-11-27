import SwiftData
import SwiftUI

// MARK: - Colors

extension Color {
    static let calorieColor = Color.orange
    static let proteinColor = Color.red
    static let carbsColor = Color.blue
    static let fatColor = Color.yellow
}

extension DayStatus {
    var color: Color {
        switch self {
        case .empty: .gray.opacity(0.3)
        case .onTarget: .green
        case .over: .red
        case .under: .orange
        }
    }
}

// MARK: - Rings & bars

struct ProgressRing: View {
    let progress: Double
    var color: Color = .calorieColor
    var lineWidth: CGFloat = 8

    var body: some View {
        ZStack {
            Circle().stroke(color.opacity(0.2), lineWidth: lineWidth)
            Circle()
                .trim(from: 0, to: min(progress, 1))
                .stroke(progress > 1.05 ? Color.red : color, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .animation(.easeOut, value: progress)
        }
    }
}

struct MacroBar: View {
    let title: String
    let value: Double
    let goal: Double
    let color: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack {
                Text(title).font(.caption2.weight(.semibold))
                Spacer()
                Text("\(value.gramsText) / \(goal.gramsText)")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    Capsule().fill(color.opacity(0.2))
                    Capsule()
                        .fill(color)
                        .frame(width: proxy.size.width * min(goal > 0 ? value / goal : 0, 1))
                }
            }
            .frame(height: 6)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(title): \(value.gramsText) of \(goal.gramsText)")
    }
}

/// Calorie ring + macro bars for a single day.
struct DayProgressCard: View {
    let summary: DaySummary
    @Environment(GoalStore.self) private var goals

    var body: some View {
        HStack(spacing: 16) {
            ZStack {
                ProgressRing(progress: goals.calories > 0 ? summary.calories / goals.calories : 0, lineWidth: 9)
                VStack(spacing: 0) {
                    Text(summary.calories.kcalText)
                        .font(.headline.monospacedDigit())
                    Text("kcal")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
            .frame(width: 76, height: 76)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(summary.calories.kcalText) of \(goals.calories.kcalText) calories")

            VStack(spacing: 7) {
                MacroBar(title: "Protein", value: summary.protein, goal: goals.protein, color: .proteinColor)
                MacroBar(title: "Carbs", value: summary.carbs, goal: goals.carbs, color: .carbsColor)
                MacroBar(title: "Fat", value: summary.fat, goal: goals.fat, color: .fatColor)
            }
        }
    }
}

// MARK: - Today dashboard

struct TodayDashboard: View {
    @Environment(GoalStore.self) private var goals
    @Query private var foods: [FoodEntry]
    @Query private var workouts: [WorkoutEntry]

    init() {
        let today = Date.now.startOfDay
        _foods = Query(filter: #Predicate<FoodEntry> { $0.day == today })
        _workouts = Query(filter: #Predicate<WorkoutEntry> { $0.day == today })
    }

    var body: some View {
        let summary = LogIndex(foods: foods, workouts: workouts).summary(for: .now)
        let remaining = goals.calories - summary.calories

        NavigationLink {
            DayDetailView(day: .now)
        } label: {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("Today").font(.subheadline.weight(.semibold))
                    Spacer()
                    if summary.wentToGym {
                        Label("Gym", systemImage: "dumbbell.fill")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.green)
                    }
                    Text(remaining >= 0 ? "\(remaining.kcalText) kcal left" : "\((-remaining).kcalText) kcal over")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(remaining >= 0 ? Color.secondary : Color.red)
                    Image(systemName: "chevron.right")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                }
                DayProgressCard(summary: summary)
            }
            .padding(12)
            .background(Color(.secondarySystemBackground), in: .rect(cornerRadius: 16))
        }
        .buttonStyle(.plain)
    }
}
