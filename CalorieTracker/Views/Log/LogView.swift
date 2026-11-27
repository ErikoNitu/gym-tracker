import SwiftData
import SwiftUI

struct DayRoute: Hashable { let day: Date }
struct WeekRoute: Hashable { let start: Date }

struct LogView: View {
    @Environment(GoalStore.self) private var goals
    @Query private var foods: [FoodEntry]
    @Query private var workouts: [WorkoutEntry]

    @State private var month = Date.now.startOfMonth
    @State private var expandedDays: Set<Date> = [Date.now.startOfDay]
    @State private var path = NavigationPath()
    @State private var showSettings = false
    @State private var sleepByDay: [Date: SleepSummary] = [:]

    var body: some View {
        let index = LogIndex(foods: foods, workouts: workouts)

        NavigationStack(path: $path) {
            List {
                Section {
                    monthHeader
                    CalendarGrid(month: month, index: index) { day in
                        path.append(DayRoute(day: day))
                    }
                    legend
                }

                ForEach(weekStarts, id: \.self) { start in
                    let summary = WeekSummary(start: start, index: index, goals: goals, sleep: sleepByDay)
                    Section {
                        NavigationLink(value: WeekRoute(start: start)) {
                            WeekSummaryCard(summary: summary)
                        }
                        ForEach(daysToShow(in: start), id: \.self) { day in
                            DayDisclosureRow(summary: index.summary(for: day), isExpanded: expansionBinding(for: day))
                        }
                    } header: {
                        Text(summary.rangeText)
                    }
                }
            }
            .listStyle(.insetGrouped)
            .navigationTitle("Log")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Settings", systemImage: "gearshape") { showSettings = true }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Today") {
                        withAnimation { month = Date.now.startOfMonth }
                    }
                    .disabled(month == Date.now.startOfMonth)
                }
            }
            .navigationDestination(for: DayRoute.self) { route in
                DayDetailView(day: route.day)
            }
            .navigationDestination(for: WeekRoute.self) { route in
                WeekSummaryView(start: route.start)
            }
            .sheet(isPresented: $showSettings) { SettingsView() }
            .task(id: month) { await loadSleep() }
            .refreshable { await loadSleep() }
        }
    }

    /// Loads Apple Health sleep for every week shown for the current month.
    private func loadSleep() async {
        guard let first = weekStarts.last, let last = weekStarts.first else { return }
        let days = Calendar.app.dateComponents([.day], from: first, to: last.adding(days: 7)).day ?? 0
        try? await SleepService.requestAuthorization()
        if let sleep = try? await SleepService.sleepByDay(from: first, days: days) {
            sleepByDay = sleep
        }
    }

    // MARK: - Month header

    private var monthHeader: some View {
        HStack {
            Button {
                withAnimation { month = month.adding(months: -1) }
            } label: {
                Image(systemName: "chevron.left")
            }
            .accessibilityLabel("Previous month")
            Spacer()
            Text(month.formatted(.dateTime.month(.wide).year()))
                .font(.headline)
            Spacer()
            Button {
                withAnimation { month = month.adding(months: 1) }
            } label: {
                Image(systemName: "chevron.right")
            }
            .disabled(month >= Date.now.startOfMonth)
            .accessibilityLabel("Next month")
        }
        .buttonStyle(.borderless)
    }

    private var legend: some View {
        HStack(spacing: 14) {
            legendItem(.green, "On target")
            legendItem(.orange, "Under")
            legendItem(.red, "Over")
            Label("Gym", systemImage: "dumbbell.fill")
                .foregroundStyle(.secondary)
        }
        .font(.caption2)
        .frame(maxWidth: .infinity)
    }

    private func legendItem(_ color: Color, _ title: String) -> some View {
        HStack(spacing: 4) {
            Circle().fill(color).frame(width: 7, height: 7)
            Text(title).foregroundStyle(.secondary)
        }
    }

    // MARK: - Weeks

    /// Weeks overlapping the displayed month that have started, newest first.
    private var weekStarts: [Date] {
        let today = Date.now.startOfDay
        let monthEnd = month.adding(months: 1)
        var starts: [Date] = []
        var start = month.startOfWeek
        while start < monthEnd && start <= today {
            starts.append(start)
            start = start.adding(days: 7)
        }
        return starts.reversed()
    }

    private func daysToShow(in weekStart: Date) -> [Date] {
        let today = Date.now.startOfDay
        return (0..<7).map { weekStart.adding(days: $0) }.filter { $0 <= today }.reversed()
    }

    private func expansionBinding(for day: Date) -> Binding<Bool> {
        Binding(
            get: { expandedDays.contains(day) },
            set: { isExpanded in
                if isExpanded { expandedDays.insert(day) } else { expandedDays.remove(day) }
            }
        )
    }
}

// MARK: - Calendar grid

struct CalendarGrid: View {
    let month: Date
    let index: LogIndex
    let onSelect: (Date) -> Void

    @Environment(GoalStore.self) private var goals
    private let columns = Array(repeating: GridItem(.flexible(), spacing: 4), count: 7)

    var body: some View {
        LazyVGrid(columns: columns, spacing: 6) {
            ForEach(Array(weekdaySymbols.enumerated()), id: \.offset) { _, symbol in
                Text(symbol)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
            }
            ForEach(Array(cells.enumerated()), id: \.offset) { _, day in
                if let day {
                    dayCell(day)
                } else {
                    Color.clear.frame(height: 40)
                }
            }
        }
        .padding(.vertical, 4)
    }

    private func dayCell(_ day: Date) -> some View {
        let summary = index.summary(for: day)
        let status = DayStatus.of(summary, goals: goals)
        let isToday = Calendar.app.isDateInToday(day)
        let isFuture = day > Date.now

        return Button { onSelect(day) } label: {
            VStack(spacing: 2) {
                Text(day.formatted(.dateTime.day()))
                    .font(.callout.weight(isToday ? .bold : .regular))
                    .foregroundStyle(isFuture ? Color.secondary.opacity(0.5) : (isToday ? Color.accentColor : Color.primary))
                HStack(spacing: 2) {
                    Circle()
                        .fill(status.color)
                        .frame(width: 6, height: 6)
                        .opacity(summary.hasFood ? 1 : 0)
                    if summary.wentToGym {
                        Image(systemName: "dumbbell.fill")
                            .font(.system(size: 7))
                            .foregroundStyle(.green)
                    }
                }
                .frame(height: 8)
            }
            .frame(maxWidth: .infinity, minHeight: 40)
            .background(isToday ? Color.accentColor.opacity(0.12) : .clear, in: .rect(cornerRadius: 8))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .disabled(isFuture)
        .accessibilityLabel(accessibilityText(for: day, summary: summary))
    }

    private func accessibilityText(for day: Date, summary: DaySummary) -> String {
        var text = day.formatted(.dateTime.weekday(.wide).day().month(.wide))
        if summary.hasFood { text += ", \(summary.calories.kcalText) calories" }
        if summary.wentToGym { text += ", gym" }
        return text
    }

    private var weekdaySymbols: [String] {
        let calendar = Calendar.app
        let symbols = calendar.veryShortStandaloneWeekdaySymbols
        let first = calendar.firstWeekday - 1
        return Array(symbols[first...] + symbols[..<first])
    }

    /// Leading blanks followed by every day of the month.
    private var cells: [Date?] {
        let calendar = Calendar.app
        guard let range = calendar.range(of: .day, in: .month, for: month) else { return [] }
        let weekday = calendar.component(.weekday, from: month)
        let leading = (weekday - calendar.firstWeekday + 7) % 7
        return Array(repeating: nil, count: leading) + range.map { month.adding(days: $0 - 1) }
    }
}

// MARK: - Day dropdown

struct DayDisclosureRow: View {
    let summary: DaySummary
    @Binding var isExpanded: Bool
    @Environment(GoalStore.self) private var goals

    var body: some View {
        DisclosureGroup(isExpanded: $isExpanded) {
            VStack(alignment: .leading, spacing: 10) {
                if summary.hasFood {
                    HStack {
                        macro("Protein", summary.protein, goals.protein, .proteinColor)
                        macro("Carbs", summary.carbs, goals.carbs, .carbsColor)
                        macro("Fat", summary.fat, goals.fat, .fatColor)
                    }
                } else {
                    Text("No food logged").font(.subheadline).foregroundStyle(.secondary)
                }

                if summary.wentToGym {
                    ForEach(summary.workouts) { workout in
                        Label(workout.title, systemImage: workout.kind.icon)
                            .font(.subheadline)
                            .foregroundStyle(.green)
                    }
                } else {
                    Label("Rest day", systemImage: "bed.double.fill")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }

                NavigationLink(value: DayRoute(day: summary.day)) {
                    Text("Open day").font(.subheadline.weight(.semibold))
                }
            }
            .padding(.vertical, 4)
        } label: {
            HStack {
                Circle()
                    .fill(DayStatus.of(summary, goals: goals).color)
                    .frame(width: 8, height: 8)
                Text(dayTitle)
                    .font(.body.weight(Calendar.app.isDateInToday(summary.day) ? .semibold : .regular))
                Spacer()
                if summary.wentToGym {
                    Image(systemName: "dumbbell.fill")
                        .font(.caption)
                        .foregroundStyle(.green)
                        .accessibilityLabel("Went to the gym")
                }
                Text(summary.hasFood ? "\(summary.calories.kcalText) kcal" : "—")
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var dayTitle: String {
        if Calendar.app.isDateInToday(summary.day) { return "Today" }
        if Calendar.app.isDateInYesterday(summary.day) { return "Yesterday" }
        return summary.day.formatted(.dateTime.weekday(.wide).day().month(.abbreviated))
    }

    private func macro(_ title: String, _ value: Double, _ goal: Double, _ color: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.caption2).foregroundStyle(.secondary)
            Text("\(value.gramsText)")
                .font(.subheadline.weight(.semibold).monospacedDigit())
                .foregroundStyle(color)
            Text("of \(goal.gramsText)").font(.caption2).foregroundStyle(.tertiary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: - Week card

struct WeekSummaryCard: View {
    let summary: WeekSummary

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(summary.title).font(.headline)
                if summary.isCurrentWeek {
                    Text("In progress")
                        .font(.caption2.weight(.semibold))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(.blue.opacity(0.15), in: .capsule)
                        .foregroundStyle(.blue)
                }
                Spacer()
                if summary.allHit {
                    Image(systemName: "trophy.fill").foregroundStyle(.yellow)
                }
                Text(summary.hasData ? "\(summary.hitCount)/\(summary.results.count) goals" : "No data")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(summary.allHit ? .green : .secondary)
            }
            HStack(spacing: 12) {
                ForEach(summary.results) { result in
                    Image(systemName: result.icon)
                        .foregroundStyle(result.achieved ? Color.green : Color.gray.opacity(0.4))
                        .accessibilityLabel("\(result.title) \(result.achieved ? "hit" : "missed")")
                }
                Spacer()
                if summary.loggedDays > 0 {
                    Text("avg \(summary.averageCalories.kcalText) kcal")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }
        }
        .padding(.vertical, 4)
    }
}
