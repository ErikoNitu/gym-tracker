import Foundation

// MARK: - Date helpers

extension Calendar {
    /// App-wide calendar; weeks run Monday–Sunday.
    static var app: Calendar {
        var calendar = Calendar.current
        calendar.firstWeekday = 2
        return calendar
    }
}

extension Date {
    var startOfDay: Date { Calendar.app.startOfDay(for: self) }

    var startOfWeek: Date {
        Calendar.app.dateInterval(of: .weekOfYear, for: self)?.start ?? startOfDay
    }

    var startOfMonth: Date {
        Calendar.app.dateInterval(of: .month, for: self)?.start ?? startOfDay
    }

    func adding(days: Int) -> Date {
        Calendar.app.date(byAdding: .day, value: days, to: self) ?? self
    }

    func adding(months: Int) -> Date {
        Calendar.app.date(byAdding: .month, value: months, to: self) ?? self
    }

    /// "yyyy-MM-dd", the format the coach uses for dates.
    var isoDay: String { Date.isoDayFormatter.string(from: self) }

    static func fromISODay(_ string: String?) -> Date? {
        guard let string else { return nil }
        return isoDayFormatter.date(from: string)?.startOfDay
    }

    private static let isoDayFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = .current
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }()
}

extension Double {
    var kcalText: String { formatted(.number.precision(.fractionLength(0))) }
    var gramsText: String { "\(formatted(.number.precision(.fractionLength(0))))g" }
}

// MARK: - Day summaries

struct DaySummary {
    let day: Date
    var calories = 0.0
    var protein = 0.0
    var carbs = 0.0
    var fat = 0.0
    var foodCount = 0
    var workouts: [WorkoutEntry] = []

    var hasFood: Bool { foodCount > 0 }
    var wentToGym: Bool { !workouts.isEmpty }
    var hasAnyData: Bool { hasFood || wentToGym }
}

enum DayStatus {
    case empty, onTarget, over, under

    static func of(_ summary: DaySummary, goals: GoalStore) -> DayStatus {
        guard summary.hasFood else { return .empty }
        if goals.isCaloriesOnTarget(summary.calories) { return .onTarget }
        return summary.calories > goals.calories ? .over : .under
    }
}

/// Groups logged entries by day for quick lookups.
struct LogIndex {
    private var byDay: [Date: DaySummary] = [:]

    init(foods: [FoodEntry], workouts: [WorkoutEntry]) {
        for food in foods {
            let day = food.day.startOfDay
            var summary = byDay[day] ?? DaySummary(day: day)
            summary.calories += food.calories
            summary.protein += food.protein
            summary.carbs += food.carbs
            summary.fat += food.fat
            summary.foodCount += 1
            byDay[day] = summary
        }
        for workout in workouts {
            let day = workout.day.startOfDay
            var summary = byDay[day] ?? DaySummary(day: day)
            summary.workouts.append(workout)
            byDay[day] = summary
        }
    }

    func summary(for day: Date) -> DaySummary {
        byDay[day.startOfDay] ?? DaySummary(day: day.startOfDay)
    }
}

// MARK: - Weekly summary

struct GoalResult: Identifiable {
    let id: String
    let title: String
    let icon: String
    let detail: String
    let achieved: Bool
}

struct WeekSummary {
    let start: Date
    let days: [DaySummary]
    /// Sleep from Apple Health for nights in this week, keyed by start-of-day.
    let sleep: [Date: SleepSummary]
    let results: [GoalResult]

    var end: Date { start.adding(days: 6) }
    var isCurrentWeek: Bool { start == Date.now.startOfWeek }
    var loggedDays: Int { days.filter(\.hasFood).count }
    var gymSessions: Int { days.filter(\.wentToGym).count }
    var hitCount: Int { results.filter(\.achieved).count }
    var allHit: Bool { !results.isEmpty && hitCount == results.count }
    var hasData: Bool { days.contains(where: \.hasAnyData) }

    private func average(_ value: (DaySummary) -> Double) -> Double {
        let logged = days.filter(\.hasFood)
        guard !logged.isEmpty else { return 0 }
        return logged.map(value).reduce(0, +) / Double(logged.count)
    }

    var averageCalories: Double { average(\.calories) }
    var averageProtein: Double { average(\.protein) }
    var averageCarbs: Double { average(\.carbs) }
    var averageFat: Double { average(\.fat) }
    /// Average over nights that have sleep data; nil when there are none.
    var averageSleep: TimeInterval? {
        sleep.isEmpty ? nil : sleep.values.reduce(0) { $0 + $1.duration } / Double(sleep.count)
    }

    var title: String {
        if isCurrentWeek { return "This week" }
        if start == Date.now.startOfWeek.adding(days: -7) { return "Last week" }
        return "Week of \(start.formatted(.dateTime.month(.abbreviated).day()))"
    }

    var rangeText: String {
        "\(start.formatted(.dateTime.month(.abbreviated).day())) – \(end.formatted(.dateTime.month(.abbreviated).day()))"
    }

    init(start: Date, index: LogIndex, goals: GoalStore, sleep allSleep: [Date: SleepSummary] = [:]) {
        self.start = start.startOfWeek
        let days = (0..<7).map { index.summary(for: start.startOfWeek.adding(days: $0)) }
        self.days = days
        let sleep = allSleep.filter { day, _ in days.contains { $0.day == day } }
        self.sleep = sleep

        let logged = days.filter(\.hasFood)
        func avg(_ value: (DaySummary) -> Double) -> Double {
            logged.isEmpty ? 0 : logged.map(value).reduce(0, +) / Double(logged.count)
        }
        func within(_ value: Double, _ goal: Double, _ tolerance: Double) -> Bool {
            !logged.isEmpty && abs(value - goal) <= goal * tolerance
        }

        let daysOnTarget = days.filter { goals.isCaloriesOnTarget($0.calories) }.count
        let protein = avg(\.protein)
        let carbs = avg(\.carbs)
        let fat = avg(\.fat)
        let gym = days.filter(\.wentToGym).count

        var results = [
            GoalResult(id: "calories", title: "Calories", icon: "flame.fill",
                       detail: "\(daysOnTarget)/\(goals.calorieDaysPerWeek) days on target",
                       achieved: daysOnTarget >= goals.calorieDaysPerWeek),
            GoalResult(id: "protein", title: "Protein", icon: "p.circle.fill",
                       detail: "avg \(protein.gramsText) / \(goals.protein.gramsText)",
                       achieved: !logged.isEmpty && protein >= goals.protein * 0.9),
            GoalResult(id: "carbs", title: "Carbs", icon: "c.circle.fill",
                       detail: "avg \(carbs.gramsText) / \(goals.carbs.gramsText)",
                       achieved: within(carbs, goals.carbs, 0.15)),
            GoalResult(id: "fat", title: "Fat", icon: "f.circle.fill",
                       detail: "avg \(fat.gramsText) / \(goals.fat.gramsText)",
                       achieved: within(fat, goals.fat, 0.15)),
            GoalResult(id: "gym", title: "Gym sessions", icon: "dumbbell.fill",
                       detail: "\(gym)/\(goals.gymSessionsPerWeek) sessions",
                       achieved: gym >= goals.gymSessionsPerWeek),
        ]
        // Only judge sleep when Health has data for the week, so people who don't
        // track sleep aren't marked as missing a goal.
        if !sleep.isEmpty {
            let goodNights = sleep.values.filter { $0.hours >= goals.sleepHours }.count
            results.append(GoalResult(id: "sleep", title: "Sleep", icon: "bed.double.fill",
                                      detail: "\(goodNights)/\(goals.sleepNightsPerWeek) nights ≥ \(goals.sleepGoalText)",
                                      achieved: goodNights >= goals.sleepNightsPerWeek))
        }
        self.results = results
    }
}
