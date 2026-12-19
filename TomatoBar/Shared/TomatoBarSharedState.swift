import CoreFoundation
import Darwin
import Foundation

enum TomatoBarSharedConfig {
    static let appGroupIdentifier = "group.com.github.ivoronin.TomatoBar"
    static let hostBundleIdentifier = "com.github.ivoronin.TomatoBar"
    static let timerWidgetKind = "com.github.ivoronin.TomatoBar.TimerWidget"
    static let timerControlKind = "com.github.ivoronin.TomatoBar.TimerControl"
    static let eyeRestControlKind = "com.github.ivoronin.TomatoBar.EyeRestControl"
    static let commandDarwinNotification = "com.github.ivoronin.TomatoBar.widgetCommand"
    static let snapshotDarwinNotification = "com.github.ivoronin.TomatoBar.snapshotUpdated"
}

struct TomatoBarHeatmapDaySnapshot: Codable, Equatable, Hashable, Sendable, Identifiable {
    let id: String
    let date: Date
    let intensityLevel: Int
    let totalSeconds: Int
    let isFuture: Bool
}

struct TomatoBarWidgetSnapshot: Codable, Equatable, Sendable {
    let updatedAt: Date
    let phase: SessionPhase
    let sessionStartedAt: Date?
    let deadline: Date?
    let plannedDurationSeconds: Int
    let consecutiveWorkIntervals: Int
    let workIntervalsInSet: Int
    let workIntervalLengthMinutes: Int
    let shortRestIntervalLengthMinutes: Int
    let longRestIntervalLengthMinutes: Int
    let eyeRestEnabled: Bool
    let isEyeRestOverlayActive: Bool
    let activeEyeRestIsLong: Bool
    let activeEyeRestDeadline: Date?
    let nextEyeRestDate: Date?
    let nextEyeRestIsLong: Bool
    let eyeRestCycleIndex: Int
    let eyeRestIntervalsInSet: Int
    let eyeRestDeferredByPomodoro: Bool
    let suppressedAppName: String?
    let todayFocusSeconds: Int
    let todayCompletedCount: Int
    let last7DaysFocusSeconds: Int
    let currentStreakDays: Int
    let totalCompletedSessions: Int
    let heatmapWeeks: Int
    let heatmapDays: [TomatoBarHeatmapDaySnapshot]

    func effectivePhase(at date: Date) -> SessionPhase {
        guard phase.isActive else { return .idle }
        if let deadline, deadline <= date {
            return .idle
        }
        return phase
    }

    func activeTimerInterval(at date: Date) -> ClosedRange<Date>? {
        guard effectivePhase(at: date).isActive, let deadline, deadline > date else {
            return nil
        }
        let fallbackStart = deadline.addingTimeInterval(-TimeInterval(max(60, plannedDurationSeconds)))
        let start = min(sessionStartedAt ?? fallbackStart, deadline.addingTimeInterval(-1))
        return start ... deadline
    }

    func remainingSeconds(at date: Date) -> TimeInterval {
        guard effectivePhase(at: date).isActive, let deadline else { return 0 }
        return max(0, deadline.timeIntervalSince(date))
    }

    func progress(at date: Date) -> Double {
        guard effectivePhase(at: date).isActive, plannedDurationSeconds > 0 else { return 0 }
        let remaining = remainingSeconds(at: date)
        let elapsed = max(0, TimeInterval(plannedDurationSeconds) - remaining)
        return min(1, max(0, elapsed / TimeInterval(plannedDurationSeconds)))
    }

    func formattedRemaining(at date: Date) -> String {
        let active = effectivePhase(at: date)
        if active.isActive {
            return Self.formatCountdown(remainingSeconds(at: date))
        }
        return Self.formatCountdown(TimeInterval(max(1, workIntervalLengthMinutes) * 60))
    }

    func eyeRestStatusText(at date: Date) -> String {
        guard eyeRestEnabled else { return "Eye Rest Off" }
        if isEyeRestOverlayActive, let activeDeadline = activeEyeRestDeadline, activeDeadline > date {
            let label = activeEyeRestIsLong ? "Long Eye Break" : "Eye Rest"
            return "\(label) · \(Self.formatCountdown(activeDeadline.timeIntervalSince(date)))"
        }
        if let suppressedAppName, !suppressedAppName.isEmpty {
            return "Paused (\(suppressedAppName))"
        }
        if effectivePhase(at: date).isBreak {
            return "Paused (Break)"
        }
        if eyeRestDeferredByPomodoro {
            return "After Focus"
        }
        guard let nextEyeRestDate else { return "Scheduled" }
        let remaining = max(0, nextEyeRestDate.timeIntervalSince(date))
        let compact = Self.formatCompactDuration(remaining)
        if nextEyeRestIsLong {
            return "Long Eye · in \(compact)"
        }
        return "Eye Rest · in \(compact)"
    }

    var currentSetPosition: Int {
        let setSize = max(1, workIntervalsInSet)
        if phase == .focus {
            return min(consecutiveWorkIntervals + 1, setSize)
        }
        return min(consecutiveWorkIntervals, setSize)
    }

    static func formatCountdown(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(ceil(seconds)))
        let mins = total / 60
        let secs = total % 60
        return String(format: "%02d:%02d", mins, secs)
    }

    static func formatCompactDuration(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(ceil(seconds)))
        if total < 60 {
            return "\(total)s"
        }
        let mins = total / 60
        if mins < 60 {
            return "\(mins)m"
        }
        let hours = mins / 60
        let remMins = mins % 60
        return remMins == 0 ? "\(hours)h" : "\(hours)h \(remMins)m"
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

    static var emptyIdle: TomatoBarWidgetSnapshot {
        TomatoBarWidgetSnapshot(
            updatedAt: Date(),
            phase: .idle,
            sessionStartedAt: nil,
            deadline: nil,
            plannedDurationSeconds: 25 * 60,
            consecutiveWorkIntervals: 0,
            workIntervalsInSet: 4,
            workIntervalLengthMinutes: 25,
            shortRestIntervalLengthMinutes: 5,
            longRestIntervalLengthMinutes: 15,
            eyeRestEnabled: true,
            isEyeRestOverlayActive: false,
            activeEyeRestIsLong: false,
            activeEyeRestDeadline: nil,
            nextEyeRestDate: nil,
            nextEyeRestIsLong: false,
            eyeRestCycleIndex: 1,
            eyeRestIntervalsInSet: 3,
            eyeRestDeferredByPomodoro: false,
            suppressedAppName: nil,
            todayFocusSeconds: 0,
            todayCompletedCount: 0,
            last7DaysFocusSeconds: 0,
            currentStreakDays: 0,
            totalCompletedSessions: 0,
            heatmapWeeks: 16,
            heatmapDays: []
        )
    }

    static func placeholder(now: Date = Date()) -> TomatoBarWidgetSnapshot {
        let calendar = Calendar.current
        let todayStart = calendar.startOfDay(for: now)
        let weeks = 16
        let weekdayIndex = calendar.component(.weekday, from: todayStart) - 1
        let currentWeekStart = calendar.date(byAdding: .day, value: -weekdayIndex, to: todayStart) ?? todayStart
        let firstWeekStart = calendar.date(byAdding: .day, value: -((weeks - 1) * 7), to: currentWeekStart) ?? todayStart

        let samplePattern = [0, 1, 2, 3, 2, 4, 1, 0, 2, 3, 1, 2, 4, 3, 2, 1, 0, 1, 3, 2, 4]
        var days: [TomatoBarHeatmapDaySnapshot] = []
        days.reserveCapacity(weeks * 7)

        let keyFormatter = DateFormatter()
        keyFormatter.calendar = calendar
        keyFormatter.locale = Locale(identifier: "en_US_POSIX")
        keyFormatter.dateFormat = "yyyy-MM-dd"

        for offset in 0 ..< (weeks * 7) {
            let dayDate = calendar.date(byAdding: .day, value: offset, to: firstWeekStart) ?? todayStart
            let isFuture = dayDate > todayStart
            let level = isFuture ? 0 : samplePattern[offset % samplePattern.count]
            days.append(
                TomatoBarHeatmapDaySnapshot(
                    id: keyFormatter.string(from: dayDate),
                    date: dayDate,
                    intensityLevel: level,
                    totalSeconds: level * 25 * 60,
                    isFuture: isFuture
                )
            )
        }

        return TomatoBarWidgetSnapshot(
            updatedAt: now,
            phase: .focus,
            sessionStartedAt: now.addingTimeInterval(-9 * 60),
            deadline: now.addingTimeInterval(16 * 60),
            plannedDurationSeconds: 25 * 60,
            consecutiveWorkIntervals: 1,
            workIntervalsInSet: 4,
            workIntervalLengthMinutes: 25,
            shortRestIntervalLengthMinutes: 5,
            longRestIntervalLengthMinutes: 15,
            eyeRestEnabled: true,
            isEyeRestOverlayActive: false,
            activeEyeRestIsLong: false,
            activeEyeRestDeadline: nil,
            nextEyeRestDate: now.addingTimeInterval(11 * 60),
            nextEyeRestIsLong: false,
            eyeRestCycleIndex: 2,
            eyeRestIntervalsInSet: 3,
            eyeRestDeferredByPomodoro: false,
            suppressedAppName: nil,
            todayFocusSeconds: 100 * 60,
            todayCompletedCount: 4,
            last7DaysFocusSeconds: 11 * 3600 + 25 * 60,
            currentStreakDays: 6,
            totalCompletedSessions: 42,
            heatmapWeeks: weeks,
            heatmapDays: days
        )
    }
}

enum TomatoBarWidgetCommand: String, Codable, Sendable {
    case startStop
    case startFocus
    case stopSession
    case skipBreak
    case triggerEyeRest
    case openStats

    var deepLinkURL: URL {
        switch self {
        case .startStop:
            return URL(string: "tomatobar://startstop")!
        case .startFocus:
            return URL(string: "tomatobar://start")!
        case .stopSession:
            return URL(string: "tomatobar://stop")!
        case .skipBreak:
            return URL(string: "tomatobar://skipbreak")!
        case .triggerEyeRest:
            return URL(string: "tomatobar://eyerest")!
        case .openStats:
            return URL(string: "tomatobar://stats")!
        }
    }
}

struct TomatoBarPendingCommand: Codable, Equatable, Sendable {
    let id: UUID
    let command: TomatoBarWidgetCommand
    let createdAt: Date

    init(id: UUID = UUID(), command: TomatoBarWidgetCommand, createdAt: Date = Date()) {
        self.id = id
        self.command = command
        self.createdAt = createdAt
    }
}

enum TomatoBarSharedStore {
    private static let snapshotFileName = "widget-snapshot.json"
    private static let commandFileName = "pending-command.json"
    private static let snapshotDefaultsKey = "TomatoBar.widgetSnapshotData"
    private static let commandDefaultsKey = "TomatoBar.pendingCommandData"

    private static func sharedDirectoryURL() -> URL {
        // Prefer the real user home's Application Support/TomatoBar directory, which works
        // both for ad-hoc signed builds (via temporary home-relative sandbox exception on
        // the widget extension) and standard non-sandboxed host builds.
        if let pw = getpwuid(getuid()), let homeDir = pw.pointee.pw_dir {
            let realHome = URL(fileURLWithPath: String(cString: homeDir), isDirectory: true)
            return realHome
                .appendingPathComponent("Library", isDirectory: true)
                .appendingPathComponent("Application Support", isDirectory: true)
                .appendingPathComponent("TomatoBar", isDirectory: true)
        }

        let appSupport = FileManager.default.urls(
            for: .applicationSupportDirectory,
            in: .userDomainMask
        ).first ?? URL(fileURLWithPath: NSTemporaryDirectory())
        return appSupport.appendingPathComponent("TomatoBar", isDirectory: true)
    }

    private static func groupContainerURL() -> URL? {
        FileManager.default.containerURL(
            forSecurityApplicationGroupIdentifier: TomatoBarSharedConfig.appGroupIdentifier
        )
    }

    private static func makeEncoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }

    private static func makeDecoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }

    // MARK: - Snapshot Read / Write

    static func saveSnapshot(_ snapshot: TomatoBarWidgetSnapshot) {
        guard let data = try? makeEncoder().encode(snapshot) else { return }

        let primaryDir = sharedDirectoryURL()
        try? FileManager.default.createDirectory(at: primaryDir, withIntermediateDirectories: true)
        let primaryFile = primaryDir.appendingPathComponent(snapshotFileName, isDirectory: false)
        try? data.write(to: primaryFile, options: [.atomic])

        if let container = groupContainerURL() {
            let fileURL = container.appendingPathComponent(snapshotFileName, isDirectory: false)
            try? FileManager.default.createDirectory(at: container, withIntermediateDirectories: true)
            try? data.write(to: fileURL, options: [.atomic])
        }

        postDarwinNotification(TomatoBarSharedConfig.snapshotDarwinNotification)
    }

    static func loadSnapshot() -> TomatoBarWidgetSnapshot {
        let decoder = makeDecoder()

        let primaryFile = sharedDirectoryURL().appendingPathComponent(snapshotFileName, isDirectory: false)
        if let data = try? Data(contentsOf: primaryFile),
           let snapshot = try? decoder.decode(TomatoBarWidgetSnapshot.self, from: data) {
            return snapshot
        }

        if let container = groupContainerURL() {
            let fileURL = container.appendingPathComponent(snapshotFileName, isDirectory: false)
            if let data = try? Data(contentsOf: fileURL),
               let snapshot = try? decoder.decode(TomatoBarWidgetSnapshot.self, from: data) {
                return snapshot
            }
        }

        return .emptyIdle
    }

    // MARK: - Command Queue (Widget / Control Center -> Host App)

    @discardableResult
    static func enqueueCommand(_ command: TomatoBarWidgetCommand) -> TomatoBarPendingCommand {
        let pending = TomatoBarPendingCommand(command: command)
        if let data = try? makeEncoder().encode(pending) {
            let primaryDir = sharedDirectoryURL()
            try? FileManager.default.createDirectory(at: primaryDir, withIntermediateDirectories: true)
            let primaryFile = primaryDir.appendingPathComponent(commandFileName, isDirectory: false)
            try? data.write(to: primaryFile, options: [.atomic])

            if let container = groupContainerURL() {
                let fileURL = container.appendingPathComponent(commandFileName, isDirectory: false)
                try? FileManager.default.createDirectory(at: container, withIntermediateDirectories: true)
                try? data.write(to: fileURL, options: [.atomic])
            }
        }

        postDarwinNotification(TomatoBarSharedConfig.commandDarwinNotification)
        return pending
    }

    static func consumePendingCommand(maxAgeSeconds: TimeInterval = 20) -> TomatoBarPendingCommand? {
        let decoder = makeDecoder()
        var found: TomatoBarPendingCommand?

        let primaryFile = sharedDirectoryURL().appendingPathComponent(commandFileName, isDirectory: false)
        if let data = try? Data(contentsOf: primaryFile),
           let decoded = try? decoder.decode(TomatoBarPendingCommand.self, from: data) {
            found = decoded
            try? FileManager.default.removeItem(at: primaryFile)
        }

        if let container = groupContainerURL() {
            let fileURL = container.appendingPathComponent(commandFileName, isDirectory: false)
            if let data = try? Data(contentsOf: fileURL),
               let decoded = try? decoder.decode(TomatoBarPendingCommand.self, from: data) {
                if found == nil {
                    found = decoded
                }
                try? FileManager.default.removeItem(at: fileURL)
            }
        }

        guard let pending = found else { return nil }
        guard abs(Date().timeIntervalSince(pending.createdAt)) <= maxAgeSeconds else {
            return nil
        }
        return pending
    }

    // MARK: - Darwin Notifications

    static func postDarwinNotification(_ name: String) {
        let center = CFNotificationCenterGetDarwinNotifyCenter()
        CFNotificationCenterPostNotification(
            center,
            CFNotificationName(name as CFString),
            nil,
            nil,
            true
        )
    }
}

final class DarwinNotificationObserver {
    private let name: String
    private let callback: @Sendable () -> Void
    private var isRegistered = false

    init(name: String, callback: @escaping @Sendable () -> Void) {
        self.name = name
        self.callback = callback
        register()
    }

    deinit {
        unregister()
    }

    private func register() {
        guard !isRegistered else { return }
        let center = CFNotificationCenterGetDarwinNotifyCenter()
        let observer = Unmanaged.passUnretained(self).toOpaque()
        CFNotificationCenterAddObserver(
            center,
            observer,
            { _, observer, _, _, _ in
                guard let observer else { return }
                let instance = Unmanaged<DarwinNotificationObserver>.fromOpaque(observer).takeUnretainedValue()
                instance.callback()
            },
            name as CFString,
            nil,
            .deliverImmediately
        )
        isRegistered = true
    }

    func unregister() {
        guard isRegistered else { return }
        let center = CFNotificationCenterGetDarwinNotifyCenter()
        let observer = Unmanaged.passUnretained(self).toOpaque()
        CFNotificationCenterRemoveObserver(
            center,
            observer,
            CFNotificationName(name as CFString),
            nil
        )
        isRegistered = false
    }
}
