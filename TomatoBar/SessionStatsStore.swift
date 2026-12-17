import Foundation

struct FocusSessionRecord: Identifiable, Codable, Equatable {
    let id: UUID
    let startedAt: Date
    let endedAt: Date
    let durationSeconds: Int
    let plannedSeconds: Int
    let completed: Bool
    let orgTaskId: String?

    init(
        id: UUID = UUID(),
        startedAt: Date,
        endedAt: Date,
        durationSeconds: Int,
        plannedSeconds: Int,
        completed: Bool,
        orgTaskId: String? = nil
    ) {
        self.id = id
        self.startedAt = startedAt
        self.endedAt = endedAt
        self.durationSeconds = max(0, durationSeconds)
        self.plannedSeconds = max(0, plannedSeconds)
        self.completed = completed
        self.orgTaskId = orgTaskId
    }
}

struct DailyFocusSummary: Identifiable, Equatable {
    let id: String
    let date: Date
    let totalSeconds: Int
    let completedCount: Int
    let abortedCount: Int

    var totalMinutes: Int {
        totalSeconds / 60
    }

    var totalSessions: Int {
        completedCount + abortedCount
    }

    /// 0...4 tiered intensity scale for contribution heatmap rendering.
    var intensityLevel: Int {
        switch totalSeconds {
        case ..<1:
            return 0
        case 1 ..< (25 * 60):
            return 1
        case (25 * 60) ..< (60 * 60):
            return 2
        case (60 * 60) ..< (120 * 60):
            return 3
        default:
            return 4
        }
    }
}

@MainActor
final class SessionStatsStore: ObservableObject {
    @Published private(set) var sessions: [FocusSessionRecord] = []

    let storageURL: URL
    private let calendar = Calendar.current
    private let encoder: JSONEncoder
    private let decoder: JSONDecoder
    private var cachedDailySummaries: [Date: DailyFocusSummary]?

    init(storageURL: URL? = nil) {
        if let storageURL {
            self.storageURL = storageURL
        } else {
            let appSupport = FileManager.default.urls(
                for: .applicationSupportDirectory,
                in: .userDomainMask
            ).first ?? URL(fileURLWithPath: NSTemporaryDirectory())
            self.storageURL = appSupport
                .appendingPathComponent("TomatoBar", isDirectory: true)
                .appendingPathComponent("focus-sessions.json", isDirectory: false)
        }

        encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601

        decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601

        load()
    }

    // MARK: - Persistence

    func recordSession(
        startedAt: Date,
        endedAt: Date,
        durationSeconds: Int,
        plannedSeconds: Int,
        completed: Bool,
        orgTaskId: String? = nil
    ) {
        let record = FocusSessionRecord(
            startedAt: startedAt,
            endedAt: endedAt,
            durationSeconds: durationSeconds,
            plannedSeconds: plannedSeconds,
            completed: completed,
            orgTaskId: orgTaskId
        )
        sessions.append(record)
        cachedDailySummaries = nil
        save()
    }

    func load() {
        cachedDailySummaries = nil
        guard FileManager.default.fileExists(atPath: storageURL.path) else {
            sessions = []
            return
        }
        do {
            let data = try Data(contentsOf: storageURL)
            let decoded = try decoder.decode([FocusSessionRecord].self, from: data)
            sessions = decoded.sorted { $0.startedAt < $1.startedAt }
        } catch {
            print("Failed to load focus sessions from \(storageURL.path): \(error)")
            sessions = []
        }
    }

    private func save() {
        do {
            let directory = storageURL.deletingLastPathComponent()
            try FileManager.default.createDirectory(
                at: directory,
                withIntermediateDirectories: true
            )
            let data = try encoder.encode(sessions)
            try data.write(to: storageURL, options: [.atomic])
        } catch {
            print("Failed to save focus sessions to \(storageURL.path): \(error)")
        }
    }

    // MARK: - Daily Aggregation & Heatmap Grid

    func aggregatedByDay() -> [Date: DailyFocusSummary] {
        if let cachedDailySummaries {
            return cachedDailySummaries
        }

        var totals: [Date: (seconds: Int, completed: Int, aborted: Int)] = [:]
        for record in sessions {
            let day = calendar.startOfDay(for: record.startedAt)
            var current = totals[day] ?? (0, 0, 0)
            current.seconds += record.durationSeconds
            if record.completed {
                current.completed += 1
            } else {
                current.aborted += 1
            }
            totals[day] = current
        }

        var result: [Date: DailyFocusSummary] = [:]
        result.reserveCapacity(totals.count)
        for (day, values) in totals {
            result[day] = DailyFocusSummary(
                id: Self.dayKeyFormatter.string(from: day),
                date: day,
                totalSeconds: values.seconds,
                completedCount: values.completed,
                abortedCount: values.aborted
            )
        }
        cachedDailySummaries = result
        return result
    }

    /// Returns `weeks` columns, each containing 7 rows (Sunday = 0 ... Saturday = 6).
    /// Future days after `referenceDate` in the last week are `nil`.
    func heatmapColumns(weeks: Int, endingOn referenceDate: Date = Date()) -> [[DailyFocusSummary?]] {
        let clampedWeeks = max(1, weeks)
        let todayStart = calendar.startOfDay(for: referenceDate)
        let weekdayIndex = calendar.component(.weekday, from: todayStart) - 1 // 0 = Sunday ... 6 = Saturday
        guard let currentWeekStart = calendar.date(byAdding: .day, value: -weekdayIndex, to: todayStart),
              let firstWeekStart = calendar.date(byAdding: .day, value: -((clampedWeeks - 1) * 7), to: currentWeekStart)
        else {
            return []
        }

        let dayMap = aggregatedByDay()
        var columns: [[DailyFocusSummary?]] = []
        columns.reserveCapacity(clampedWeeks)

        for weekOffset in 0 ..< clampedWeeks {
            var column: [DailyFocusSummary?] = []
            column.reserveCapacity(7)
            for dayOffset in 0 ..< 7 {
                let offset = weekOffset * 7 + dayOffset
                guard let dayDate = calendar.date(byAdding: .day, value: offset, to: firstWeekStart) else {
                    column.append(nil)
                    continue
                }
                if dayDate > todayStart {
                    column.append(nil)
                    continue
                }
                if let existing = dayMap[dayDate] {
                    column.append(existing)
                } else {
                    column.append(
                        DailyFocusSummary(
                            id: Self.dayKeyFormatter.string(from: dayDate),
                            date: dayDate,
                            totalSeconds: 0,
                            completedCount: 0,
                            abortedCount: 0
                        )
                    )
                }
            }
            columns.append(column)
        }

        return columns
    }

    // MARK: - Summary Metrics

    var todaySummary: DailyFocusSummary {
        let today = calendar.startOfDay(for: Date())
        return aggregatedByDay()[today] ?? DailyFocusSummary(
            id: Self.dayKeyFormatter.string(from: today),
            date: today,
            totalSeconds: 0,
            completedCount: 0,
            abortedCount: 0
        )
    }

    var last7DaysFocusSeconds: Int {
        let today = calendar.startOfDay(for: Date())
        guard let cutoff = calendar.date(byAdding: .day, value: -6, to: today) else { return 0 }
        return sessions
            .filter { calendar.startOfDay(for: $0.startedAt) >= cutoff }
            .reduce(0) { $0 + $1.durationSeconds }
    }

    var totalCompletedSessions: Int {
        sessions.filter(\.completed).count
    }

    var totalFocusSeconds: Int {
        sessions.reduce(0) { $0 + $1.durationSeconds }
    }

    var currentStreakDays: Int {
        let activeDays = Set(
            aggregatedByDay().values
                .filter { $0.totalSeconds > 0 }
                .map(\.date)
        )
        guard !activeDays.isEmpty else { return 0 }

        var cursor = calendar.startOfDay(for: Date())
        if !activeDays.contains(cursor) {
            guard let yesterday = calendar.date(byAdding: .day, value: -1, to: cursor),
                  activeDays.contains(yesterday)
            else {
                return 0
            }
            cursor = yesterday
        }

        var streak = 0
        while activeDays.contains(cursor) {
            streak += 1
            guard let previous = calendar.date(byAdding: .day, value: -1, to: cursor) else { break }
            cursor = previous
        }
        return streak
    }

    var recentSessions: [FocusSessionRecord] {
        Array(sessions.sorted { $0.startedAt > $1.startedAt }.prefix(25))
    }

    static func formatFocusDuration(_ totalSeconds: Int) -> String {
        if totalSeconds <= 0 {
            return "0m"
        }
        let minutes = totalSeconds / 60
        if minutes == 0 {
            return "\(totalSeconds)s"
        }
        let hours = minutes / 60
        let remainingMinutes = minutes % 60
        if hours == 0 {
            return "\(remainingMinutes)m"
        }
        return remainingMinutes == 0 ? "\(hours)h" : "\(hours)h \(remainingMinutes)m"
    }

    private static let dayKeyFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.calendar = Calendar.current
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }()
}
