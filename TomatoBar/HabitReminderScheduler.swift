import Foundation
import SwiftUI

enum EyeRestBreakKind: String, Codable, Equatable {
    case shortBreak
    case longBreak

    var displayName: String {
        switch self {
        case .shortBreak:
            return "Short Eye Break"
        case .longBreak:
            return "Long Eye Break"
        }
    }

    var shortLabel: String {
        switch self {
        case .shortBreak:
            return "Short"
        case .longBreak:
            return "Long"
        }
    }
}

@MainActor
final class HabitReminderScheduler: ObservableObject {
    static let eyeRestMinimumFocusRemainingSeconds: TimeInterval = 120
    static let eyeRestDurationPresets: [Int] = [20, 30, 60]
    static let eyeRestDurationBounds: ClosedRange<Int> = 10 ... 300
    static let eyeRestLongBreakDurationPresetsMinutes: [Int] = [3, 5, 10]
    static let eyeRestLongBreakDurationBoundsMinutes: ClosedRange<Int> = 1 ... 30
    static let eyeRestIntervalsInSetBounds: ClosedRange<Int> = 1 ... 10

    // MARK: - Persistent Settings

    @AppStorage("eyeRestEnabled") var eyeRestEnabled: Bool = true
    @AppStorage("eyeRestIntervalMinutes") var eyeRestIntervalMinutes: Int = 20
    @AppStorage("eyeRestDurationSeconds") var eyeRestDurationSeconds: Int = 20
    @AppStorage("eyeRestLongBreakDurationMinutes") var eyeRestLongBreakDurationMinutes: Int = 5
    @AppStorage("eyeRestIntervalsInSet") var eyeRestIntervalsInSet: Int = 3
    @AppStorage("eyeRestPostponeMinutes") var eyeRestPostponeMinutes: Int = 5

    @AppStorage("waterReminderEnabled") var waterReminderEnabled: Bool = true
    @AppStorage("waterIntervalMinutes") var waterIntervalMinutes: Int = 45
    @AppStorage("waterSnoozeMinutes") var waterSnoozeMinutes: Int = 10

    @AppStorage("waterCountDayKey") private var waterCountDayKey: String = ""
    @AppStorage("waterCountTodayStorage") private var waterCountTodayStorage: Int = 0

    // MARK: - Published Schedule & Overlay State

    @Published private(set) var nextEyeRestDate: Date?
    @Published private(set) var nextWaterReminderDate: Date?

    @Published private(set) var isEyeRestOverlayActive: Bool = false
    @Published private(set) var activeEyeRestBreakKind: EyeRestBreakKind = .shortBreak
    @Published private(set) var activeEyeRestDeadline: Date?
    @Published private(set) var activeEyeRestTotalDuration: TimeInterval = 20
    @Published private(set) var activeEyeRestRemaining: TimeInterval = 0
    @Published private(set) var isEyeRestDeferredByPomodoro: Bool = false
    @Published private(set) var consecutiveEyeRestIntervals: Int = 0

    @Published private(set) var isWaterDue: Bool = false
    @Published private(set) var todayWaterCount: Int = 0

    var nextEyeRestBreakKind: EyeRestBreakKind {
        (consecutiveEyeRestIntervals + 1) >= max(1, eyeRestIntervalsInSet) ? .longBreak : .shortBreak
    }

    var eyeRestCycleIndex: Int {
        min(consecutiveEyeRestIntervals + 1, max(1, eyeRestIntervalsInSet))
    }

    var activeEyeRestCycleIndex: Int {
        let setSize = max(1, eyeRestIntervalsInSet)
        return activeEyeRestBreakKind == .longBreak
            ? setSize
            : min(consecutiveEyeRestIntervals + 1, setSize)
    }

    // MARK: - Callbacks

    var onPresentEyeRestOverlay: (() -> Void)?
    var onDismissEyeRestOverlay: (() -> Void)?
    var onEyeRestCompleted: (() -> Void)?
    var onWaterReminderDue: (() -> Void)?
    var onScheduleChanged: (() -> Void)?

    // Thresholds for skipping stale reminders after a long macOS sleep
    private let eyeRestSleepStaleThreshold: TimeInterval = 300
    private let waterSleepStaleThreshold: TimeInterval = 1800

    init(now: Date = Date()) {
        syncWaterCountForDay(now: now)
        if eyeRestEnabled {
            nextEyeRestDate = now.addingTimeInterval(TimeInterval(eyeRestIntervalMinutes * 60))
        }
        if waterReminderEnabled {
            nextWaterReminderDate = now.addingTimeInterval(TimeInterval(waterIntervalMinutes * 60))
        }
    }

    func syncDayRollover(now: Date = Date()) {
        syncWaterCountForDay(now: now)
    }

    func nextWakeDate(now: Date, pomodoroPhase: SessionPhase) -> Date? {
        var earliest: Date?

        if eyeRestEnabled && !isEyeRestOverlayActive && !pomodoroPhase.isBreak && !isEyeRestDeferredByPomodoro,
           let due = nextEyeRestDate {
            earliest = due
        }

        if waterReminderEnabled && !isWaterDue,
           let due = nextWaterReminderDate {
            if let current = earliest {
                earliest = min(current, due)
            } else {
                earliest = due
            }
        }

        return earliest
    }

    // MARK: - Periodic Wall-Clock Reconciliation

    func tick(
        now: Date = Date(),
        pomodoroPhase: SessionPhase,
        pomodoroRemainingSeconds: TimeInterval
    ) {
        syncWaterCountForDay(now: now)
        reconcileEyeRest(
            now: now,
            pomodoroPhase: pomodoroPhase,
            pomodoroRemainingSeconds: pomodoroRemainingSeconds
        )
        reconcileWaterReminder(now: now)
    }

    func handleSystemWake(
        now: Date = Date(),
        pomodoroPhase: SessionPhase,
        pomodoroRemainingSeconds: TimeInterval
    ) {
        syncWaterCountForDay(now: now)

        if isEyeRestOverlayActive, let deadline = activeEyeRestDeadline, deadline <= now {
            finishEyeRest(now: now)
        } else if eyeRestEnabled, let due = nextEyeRestDate, now.timeIntervalSince(due) > eyeRestSleepStaleThreshold {
            nextEyeRestDate = now.addingTimeInterval(TimeInterval(eyeRestIntervalMinutes * 60))
            isEyeRestDeferredByPomodoro = false
            consecutiveEyeRestIntervals = 0
        }

        if waterReminderEnabled, let due = nextWaterReminderDate, now.timeIntervalSince(due) > waterSleepStaleThreshold {
            nextWaterReminderDate = now.addingTimeInterval(TimeInterval(waterIntervalMinutes * 60))
        }

        tick(
            now: now,
            pomodoroPhase: pomodoroPhase,
            pomodoroRemainingSeconds: pomodoroRemainingSeconds
        )
    }

    // MARK: - Pomodoro Override Hooks

    /// Determines whether Pomodoro currently overrides and suppresses eye rest.
    func shouldSuppressEyeRest(
        pomodoroPhase: SessionPhase,
        pomodoroRemainingSeconds: TimeInterval
    ) -> Bool {
        if isEyeRestOverlayActive {
            return true
        }
        if pomodoroPhase.isBreak {
            return true
        }
        if pomodoroPhase == .focus && pomodoroRemainingSeconds < Self.eyeRestMinimumFocusRemainingSeconds {
            return true
        }
        return false
    }

    func handlePomodoroBreakStarted(now: Date = Date()) {
        if isEyeRestOverlayActive {
            dismissActiveEyeRest(rescheduleTo: nil)
        }
        isEyeRestDeferredByPomodoro = false
        if eyeRestEnabled {
            // Eye rest will reset fresh when the Pomodoro break ends.
            nextEyeRestDate = nil
        }
    }

    func handlePomodoroBreakEnded(now: Date = Date()) {
        isEyeRestDeferredByPomodoro = false
        if eyeRestEnabled {
            nextEyeRestDate = now.addingTimeInterval(TimeInterval(eyeRestIntervalMinutes * 60))
        }
    }

    // MARK: - Settings Mutations

    func setEyeRestEnabled(_ enabled: Bool, now: Date = Date()) {
        eyeRestEnabled = enabled
        if enabled {
            nextEyeRestDate = now.addingTimeInterval(TimeInterval(eyeRestIntervalMinutes * 60))
        } else {
            isEyeRestDeferredByPomodoro = false
            nextEyeRestDate = nil
            consecutiveEyeRestIntervals = 0
            if isEyeRestOverlayActive {
                dismissActiveEyeRest(rescheduleTo: nil)
            }
        }
        onScheduleChanged?()
    }

    func updateEyeRestInterval(minutes: Int, now: Date = Date()) {
        let clamped = max(1, min(180, minutes))
        eyeRestIntervalMinutes = clamped
        if eyeRestEnabled && !isEyeRestOverlayActive {
            nextEyeRestDate = now.addingTimeInterval(TimeInterval(clamped * 60))
            isEyeRestDeferredByPomodoro = false
        }
        onScheduleChanged?()
    }

    func adjustDefaultEyeRestDuration(by deltaSeconds: Int) {
        let updated = max(
            Self.eyeRestDurationBounds.lowerBound,
            min(Self.eyeRestDurationBounds.upperBound, eyeRestDurationSeconds + deltaSeconds)
        )
        eyeRestDurationSeconds = updated
    }

    func setDefaultEyeRestDuration(_ seconds: Int) {
        let updated = max(
            Self.eyeRestDurationBounds.lowerBound,
            min(Self.eyeRestDurationBounds.upperBound, seconds)
        )
        eyeRestDurationSeconds = updated
    }

    func setDefaultEyeRestLongBreakDuration(minutes: Int) {
        let updated = max(
            Self.eyeRestLongBreakDurationBoundsMinutes.lowerBound,
            min(Self.eyeRestLongBreakDurationBoundsMinutes.upperBound, minutes)
        )
        eyeRestLongBreakDurationMinutes = updated
    }

    func updateEyeRestIntervalsInSet(_ count: Int) {
        let clamped = max(
            Self.eyeRestIntervalsInSetBounds.lowerBound,
            min(Self.eyeRestIntervalsInSetBounds.upperBound, count)
        )
        eyeRestIntervalsInSet = clamped
        consecutiveEyeRestIntervals = min(consecutiveEyeRestIntervals, max(0, clamped - 1))
    }

    func resetEyeRestCycle() {
        consecutiveEyeRestIntervals = 0
    }

    func setWaterReminderEnabled(_ enabled: Bool, now: Date = Date()) {
        waterReminderEnabled = enabled
        if enabled {
            isWaterDue = false
            nextWaterReminderDate = now.addingTimeInterval(TimeInterval(waterIntervalMinutes * 60))
        } else {
            isWaterDue = false
            nextWaterReminderDate = nil
        }
        onScheduleChanged?()
    }

    func updateWaterInterval(minutes: Int, now: Date = Date()) {
        let clamped = max(5, min(240, minutes))
        waterIntervalMinutes = clamped
        if waterReminderEnabled {
            isWaterDue = false
            nextWaterReminderDate = now.addingTimeInterval(TimeInterval(clamped * 60))
        }
        onScheduleChanged?()
    }

    // MARK: - Eye Rest Overlay Controls

    func triggerEyeRestNow(kind: EyeRestBreakKind? = nil, now: Date = Date()) {
        guard !isEyeRestOverlayActive else { return }
        startEyeRestOverlay(kind: kind ?? nextEyeRestBreakKind, now: now)
    }

    func adjustActiveEyeRest(by deltaSeconds: Int, now: Date = Date()) {
        guard isEyeRestOverlayActive, let currentDeadline = activeEyeRestDeadline else { return }
        let updatedDeadline = currentDeadline.addingTimeInterval(TimeInterval(deltaSeconds))
        let remaining = updatedDeadline.timeIntervalSince(now)
        if remaining <= 0 {
            finishEyeRest(now: now)
            return
        }
        let maxRemaining: TimeInterval
        switch activeEyeRestBreakKind {
        case .shortBreak:
            maxRemaining = TimeInterval(Self.eyeRestDurationBounds.upperBound)
        case .longBreak:
            maxRemaining = TimeInterval(Self.eyeRestLongBreakDurationBoundsMinutes.upperBound * 60)
        }
        let clampedRemaining = min(remaining, maxRemaining)
        activeEyeRestDeadline = now.addingTimeInterval(clampedRemaining)
        activeEyeRestRemaining = clampedRemaining
        activeEyeRestTotalDuration = max(activeEyeRestTotalDuration + TimeInterval(deltaSeconds), clampedRemaining)
        onScheduleChanged?()
    }

    func setActiveEyeRestPreset(seconds: Int, now: Date = Date()) {
        let clamped = max(
            Self.eyeRestDurationBounds.lowerBound,
            min(Self.eyeRestDurationBounds.upperBound, seconds)
        )
        eyeRestDurationSeconds = clamped
        guard isEyeRestOverlayActive else { return }
        let duration = TimeInterval(clamped)
        activeEyeRestDeadline = now.addingTimeInterval(duration)
        activeEyeRestTotalDuration = duration
        activeEyeRestRemaining = duration
        onScheduleChanged?()
    }

    func setActiveEyeRestLongPreset(minutes: Int, now: Date = Date()) {
        let clamped = max(
            Self.eyeRestLongBreakDurationBoundsMinutes.lowerBound,
            min(Self.eyeRestLongBreakDurationBoundsMinutes.upperBound, minutes)
        )
        eyeRestLongBreakDurationMinutes = clamped
        guard isEyeRestOverlayActive else { return }
        let duration = TimeInterval(clamped * 60)
        activeEyeRestDeadline = now.addingTimeInterval(duration)
        activeEyeRestTotalDuration = duration
        activeEyeRestRemaining = duration
        onScheduleChanged?()
    }

    func skipEyeRest(now: Date = Date()) {
        guard isEyeRestOverlayActive else { return }
        let skippedKind = activeEyeRestBreakKind
        advanceEyeRestCycle(completedKind: skippedKind)
        let next = eyeRestEnabled
            ? now.addingTimeInterval(TimeInterval(eyeRestIntervalMinutes * 60))
            : nil
        dismissActiveEyeRest(rescheduleTo: next)
    }

    func postponeEyeRest(minutes: Int? = nil, now: Date = Date()) {
        let delayMinutes = max(1, minutes ?? eyeRestPostponeMinutes)
        let next = eyeRestEnabled
            ? now.addingTimeInterval(TimeInterval(delayMinutes * 60))
            : nil
        if isEyeRestOverlayActive {
            dismissActiveEyeRest(rescheduleTo: next)
        } else {
            nextEyeRestDate = next
            isEyeRestDeferredByPomodoro = false
            onScheduleChanged?()
        }
    }

    // MARK: - Water Reminder Controls

    func logWaterDrink(now: Date = Date()) {
        syncWaterCountForDay(now: now)
        todayWaterCount += 1
        waterCountTodayStorage = todayWaterCount
        isWaterDue = false
        if waterReminderEnabled {
            nextWaterReminderDate = now.addingTimeInterval(TimeInterval(waterIntervalMinutes * 60))
        }
        onScheduleChanged?()
    }

    func snoozeWater(minutes: Int? = nil, now: Date = Date()) {
        let delayMinutes = max(1, minutes ?? waterSnoozeMinutes)
        isWaterDue = false
        if waterReminderEnabled {
            nextWaterReminderDate = now.addingTimeInterval(TimeInterval(delayMinutes * 60))
        }
        onScheduleChanged?()
    }

    // MARK: - Formatted Secondary Status Helpers

    var activeEyeRestRemainingString: String {
        Self.formatCountdown(activeEyeRestRemaining)
    }

    var activeEyeRestProgress: Double {
        guard activeEyeRestTotalDuration > 0 else { return 0 }
        let elapsed = max(0, activeEyeRestTotalDuration - activeEyeRestRemaining)
        return min(1, max(0, elapsed / activeEyeRestTotalDuration))
    }

    func eyeRestStatusText(now: Date = Date(), pomodoroPhase: SessionPhase) -> String {
        guard eyeRestEnabled else { return "Off" }
        if isEyeRestOverlayActive {
            return "\(activeEyeRestBreakKind.shortLabel) \(activeEyeRestRemainingString)"
        }
        if pomodoroPhase.isBreak {
            return "Paused (Break)"
        }
        if isEyeRestDeferredByPomodoro {
            return "After Focus"
        }
        guard let nextEyeRestDate else { return "Scheduled" }
        let remaining = max(0, nextEyeRestDate.timeIntervalSince(now))
        let compact = Self.formatCompactDuration(remaining)
        if nextEyeRestBreakKind == .longBreak {
            return "Long · \(compact)"
        }
        return "in \(compact) · \(eyeRestCycleIndex)/\(max(1, eyeRestIntervalsInSet))"
    }

    func waterStatusText(now: Date = Date()) -> String {
        guard waterReminderEnabled else { return "Off" }
        if isWaterDue {
            return "Drink now"
        }
        guard let nextWaterReminderDate else { return "Scheduled" }
        let remaining = max(0, nextWaterReminderDate.timeIntervalSince(now))
        return "in \(Self.formatCompactDuration(remaining))"
    }

    // MARK: - Private Reconciliation

    private func reconcileEyeRest(
        now: Date,
        pomodoroPhase: SessionPhase,
        pomodoroRemainingSeconds: TimeInterval
    ) {
        if isEyeRestOverlayActive {
            if pomodoroPhase.isBreak {
                dismissActiveEyeRest(rescheduleTo: nil)
                return
            }
            guard let deadline = activeEyeRestDeadline else {
                dismissActiveEyeRest(rescheduleTo: eyeRestEnabled ? now.addingTimeInterval(TimeInterval(eyeRestIntervalMinutes * 60)) : nil)
                return
            }
            let remaining = deadline.timeIntervalSince(now)
            if remaining <= 0 {
                finishEyeRest(now: now)
            } else {
                activeEyeRestRemaining = remaining
            }
            return
        }

        guard eyeRestEnabled else {
            isEyeRestDeferredByPomodoro = false
            nextEyeRestDate = nil
            return
        }

        if pomodoroPhase.isBreak {
            isEyeRestDeferredByPomodoro = false
            return
        }

        if nextEyeRestDate == nil {
            nextEyeRestDate = now.addingTimeInterval(TimeInterval(eyeRestIntervalMinutes * 60))
        }

        guard let dueDate = nextEyeRestDate else { return }
        if dueDate > now {
            isEyeRestDeferredByPomodoro = false
            return
        }

        // Eye rest is due now. Check Pomodoro override rule before presenting.
        if shouldSuppressEyeRest(
            pomodoroPhase: pomodoroPhase,
            pomodoroRemainingSeconds: pomodoroRemainingSeconds
        ) {
            isEyeRestDeferredByPomodoro = true
            return
        }

        // Avoid ambushing immediately after a long system sleep.
        if now.timeIntervalSince(dueDate) > eyeRestSleepStaleThreshold {
            nextEyeRestDate = now.addingTimeInterval(TimeInterval(eyeRestIntervalMinutes * 60))
            isEyeRestDeferredByPomodoro = false
            consecutiveEyeRestIntervals = 0
            return
        }

        isEyeRestDeferredByPomodoro = false
        startEyeRestOverlay(kind: nextEyeRestBreakKind, now: now)
    }

    private func reconcileWaterReminder(now: Date) {
        guard waterReminderEnabled else {
            isWaterDue = false
            nextWaterReminderDate = nil
            return
        }

        if nextWaterReminderDate == nil {
            nextWaterReminderDate = now.addingTimeInterval(TimeInterval(waterIntervalMinutes * 60))
        }

        guard let dueDate = nextWaterReminderDate, !isWaterDue else { return }
        guard dueDate <= now else { return }

        if now.timeIntervalSince(dueDate) > waterSleepStaleThreshold {
            nextWaterReminderDate = now.addingTimeInterval(TimeInterval(waterIntervalMinutes * 60))
            return
        }

        isWaterDue = true
        onWaterReminderDue?()
    }

    private func startEyeRestOverlay(kind: EyeRestBreakKind, now: Date) {
        let duration: TimeInterval
        switch kind {
        case .shortBreak:
            duration = TimeInterval(
                max(
                    Self.eyeRestDurationBounds.lowerBound,
                    min(Self.eyeRestDurationBounds.upperBound, eyeRestDurationSeconds)
                )
            )
        case .longBreak:
            let clampedMinutes = max(
                Self.eyeRestLongBreakDurationBoundsMinutes.lowerBound,
                min(Self.eyeRestLongBreakDurationBoundsMinutes.upperBound, eyeRestLongBreakDurationMinutes)
            )
            duration = TimeInterval(clampedMinutes * 60)
        }
        activeEyeRestBreakKind = kind
        isEyeRestOverlayActive = true
        isEyeRestDeferredByPomodoro = false
        activeEyeRestTotalDuration = duration
        activeEyeRestDeadline = now.addingTimeInterval(duration)
        activeEyeRestRemaining = duration
        onPresentEyeRestOverlay?()
        onScheduleChanged?()
    }

    private func finishEyeRest(now: Date) {
        let completedKind = activeEyeRestBreakKind
        advanceEyeRestCycle(completedKind: completedKind)
        let next = eyeRestEnabled
            ? now.addingTimeInterval(TimeInterval(eyeRestIntervalMinutes * 60))
            : nil
        dismissActiveEyeRest(rescheduleTo: next)
        onEyeRestCompleted?()
    }

    private func advanceEyeRestCycle(completedKind: EyeRestBreakKind) {
        switch completedKind {
        case .longBreak:
            consecutiveEyeRestIntervals = 0
        case .shortBreak:
            let maxBeforeLong = max(0, eyeRestIntervalsInSet - 1)
            consecutiveEyeRestIntervals = min(consecutiveEyeRestIntervals + 1, maxBeforeLong)
        }
    }

    private func dismissActiveEyeRest(rescheduleTo nextDate: Date?) {
        isEyeRestOverlayActive = false
        activeEyeRestDeadline = nil
        activeEyeRestRemaining = 0
        isEyeRestDeferredByPomodoro = false
        nextEyeRestDate = nextDate
        onDismissEyeRestOverlay?()
        onScheduleChanged?()
    }

    private func syncWaterCountForDay(now: Date) {
        let key = Self.dayKeyFormatter.string(from: now)
        if waterCountDayKey != key {
            waterCountDayKey = key
            waterCountTodayStorage = 0
        }
        if todayWaterCount != waterCountTodayStorage {
            todayWaterCount = waterCountTodayStorage
        }
    }

    private static let dayKeyFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.calendar = Calendar.current
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }()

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
}
