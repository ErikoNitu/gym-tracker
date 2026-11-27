import Foundation
import HealthKit

/// Sleep for one night, read from Apple Health.
struct SleepSummary: Equatable {
    /// Total time asleep (or in bed, when the source only records that).
    var duration: TimeInterval
    var start: Date
    var end: Date
    /// True when no asleep samples exist and the total comes from "in bed" samples
    /// (e.g. iPhone Sleep Schedule without an Apple Watch).
    var isInBedOnly: Bool

    var hours: Double { duration / 3600 }
}

/// Reads sleep analysis samples from HealthKit. Read-only; the app never writes to Health.
enum SleepService {
    private static let store = HKHealthStore()
    private static let sleepType = HKCategoryType(.sleepAnalysis)

    static var isAvailable: Bool { HKHealthStore.isHealthDataAvailable() }

    /// Shows the Health permission sheet the first time; later calls return immediately.
    static func requestAuthorization() async throws {
        guard isAvailable else { return }
        try await store.requestAuthorization(toShare: [], read: [sleepType])
    }

    /// Sleep belonging to `day`: the night that ends on that morning.
    /// Returns nil when Health has no sleep data for the day (or read access was denied;
    /// HealthKit doesn't reveal which).
    static func sleep(for day: Date) async throws -> SleepSummary? {
        try await sleepByDay(from: day, days: 1)[day.startOfDay]
    }

    /// Sleep for `days` consecutive days starting at `start`, keyed by start-of-day.
    /// Days without data are missing from the dictionary. Uses a single HealthKit query.
    static func sleepByDay(from start: Date, days: Int) async throws -> [Date: SleepSummary] {
        guard isAvailable, days > 0 else { return [:] }
        let firstDay = start.startOfDay
        guard let rangeStart = window(for: firstDay)?.start,
              let rangeEnd = window(for: firstDay.adding(days: days - 1))?.end else { return [:] }

        let descriptor = HKSampleQueryDescriptor(
            predicates: [.categorySample(
                type: sleepType,
                predicate: HKQuery.predicateForSamples(withStart: rangeStart, end: rangeEnd)
            )],
            sortDescriptors: [SortDescriptor(\.startDate)]
        )
        let samples = try await descriptor.result(for: store)

        var result: [Date: SleepSummary] = [:]
        for offset in 0..<days {
            let day = firstDay.adding(days: offset)
            if let window = window(for: day), let summary = summarize(samples, in: window) {
                result[day] = summary
            }
        }
        return result
    }

    /// The window runs from 6 PM the previous evening to 6 PM on the day, so an afternoon
    /// nap counts too, and a late bedtime still lands on the next day. Consecutive windows
    /// don't overlap, so each sample's time is counted for one day only.
    private static func window(for day: Date) -> DateInterval? {
        let calendar = Calendar.app
        guard let start = calendar.date(byAdding: .hour, value: -6, to: day),
              let end = calendar.date(byAdding: .hour, value: 18, to: day) else { return nil }
        return DateInterval(start: start, end: end)
    }

    private static func summarize(_ samples: [HKCategorySample], in window: DateInterval) -> SleepSummary? {
        let windowStart = window.start
        let windowEnd = window.end
        let samples = samples.filter { $0.endDate > windowStart && $0.startDate < windowEnd }
        let asleepValues = HKCategoryValueSleepAnalysis.allAsleepValues.map(\.rawValue)
        let asleep = samples.filter { asleepValues.contains($0.value) }
        let inBed = samples.filter { $0.value == HKCategoryValueSleepAnalysis.inBed.rawValue }
        let chosen = asleep.isEmpty ? inBed : asleep

        let intervals = chosen.map {
            DateInterval(start: max($0.startDate, windowStart), end: min($0.endDate, windowEnd))
        }
        let merged = mergeOverlapping(intervals)
        guard let first = merged.first, let last = merged.last else { return nil }

        return SleepSummary(
            duration: merged.reduce(0) { $0 + $1.duration },
            start: first.start,
            end: last.end,
            isInBedOnly: asleep.isEmpty
        )
    }

    /// Several sources (Apple Watch, iPhone, third-party apps) often record the same night,
    /// so overlapping samples are merged before summing to avoid counting sleep twice.
    private static func mergeOverlapping(_ intervals: [DateInterval]) -> [DateInterval] {
        var merged: [DateInterval] = []
        for interval in intervals.sorted(by: { $0.start < $1.start }) where interval.duration > 0 {
            if let last = merged.last, interval.start <= last.end {
                merged[merged.count - 1] = DateInterval(start: last.start, end: max(last.end, interval.end))
            } else {
                merged.append(interval)
            }
        }
        return merged
    }
}

extension TimeInterval {
    /// "7h 25m" style text for sleep durations.
    var hoursMinutesText: String {
        let totalMinutes = Int((self / 60).rounded())
        return "\(totalMinutes / 60)h \(String(format: "%02d", totalMinutes % 60))m"
    }
}
