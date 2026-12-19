import AppKit
import Combine
import KeyboardShortcuts
import SwiftUI
import WidgetKit

@MainActor
final class SessionCoordinator: ObservableObject {
    // MARK: - Pomodoro Settings (Single Source of Truth)

    @AppStorage("stopAfterBreak") var stopAfterBreak: Bool = false
    @AppStorage("showTimerInMenuBar") var showTimerInMenuBar: Bool = true
    @AppStorage("workIntervalLength") var workIntervalLength: Int = 25
    @AppStorage("shortRestIntervalLength") var shortRestIntervalLength: Int = 5
    @AppStorage("longRestIntervalLength") var longRestIntervalLength: Int = 15
    @AppStorage("workIntervalsInSet") var workIntervalsInSet: Int = 4
    // Hidden preference retained from upstream TomatoBar: overrun past deadline during sleep aborts session
    @AppStorage("overrunTimeLimit") var overrunTimeLimit: Double = -60.0
    @AppStorage("liveActivityDisplayMode") var liveActivityDisplayModeRaw: String = LiveActivityDisplayMode.activeOnly.rawValue
    @AppStorage("liveActivityPlacement") var liveActivityPlacementRaw: String = LiveActivityPlacement.topCenter.rawValue

    var liveActivityDisplayMode: LiveActivityDisplayMode {
        get { LiveActivityDisplayMode(rawValue: liveActivityDisplayModeRaw) ?? .activeOnly }
        set {
            liveActivityDisplayModeRaw = newValue.rawValue
            objectWillChange.send()
            liveActivityController.resetTemporaryDismissal()
            refreshLiveActivity()
        }
    }

    var liveActivityPlacement: LiveActivityPlacement {
        get { LiveActivityPlacement(rawValue: liveActivityPlacementRaw) ?? .topCenter }
        set {
            liveActivityPlacementRaw = newValue.rawValue
            objectWillChange.send()
            refreshLiveActivity()
        }
    }

    // MARK: - Published Pomodoro State

    @Published private(set) var phase: SessionPhase = .idle
    @Published private(set) var deadline: Date?
    @Published private(set) var sessionStartedAt: Date?
    @Published private(set) var plannedDurationSeconds: Int = 0
    @Published private(set) var timeLeftString: String = ""
    @Published private(set) var consecutiveWorkIntervals: Int = 0
    @Published private(set) var isPopoverVisible: Bool = false

    private(set) var remainingSeconds: TimeInterval = 0

    var isRunning: Bool {
        phase.isActive
    }

    // MARK: - Owned Subsystems

    let player = TBPlayer()
    let notificationCenter = TBNotificationCenter()
    let habitScheduler = HabitReminderScheduler()
    let fullScreenWhitelist = FullScreenWhitelistManager()
    let overlayController = OverlayWindowController()
    let liveActivityController = LiveActivityWindowController()
    let focusShortcutBridge = FocusShortcutBridge()
    let emacsClockBridge = EmacsClockBridge()
    let statsStore = SessionStatsStore()
    let statsWindowController = StatsWindowController()

    // Status bar update hook (kept minimal: primary Pomodoro icon + optional countdown only)
    var onStatusBarUpdate: ((NSImage.Name, String?) -> Void)?

    private var heartbeatTimer: Timer?
    private var isReconciling: Bool = false
    private var wakeObserver: NSObjectProtocol?
    private var clockChangeObserver: NSObjectProtocol?
    private var widgetCommandObserver: DarwinNotificationObserver?
    private var lastHandledWidgetCommandId: UUID?
    private var cancellables = Set<AnyCancellable>()

    init() {
        wireSubsystems()
        wireKeyboardShortcuts()
        wireURLSchemeHandler()
        wireWidgetCommandObserver()
        wireWakeAndClockObservers()
        scheduleNextTick(now: Date())
        publishStatusBar()
        syncWidgets(reloadTimelines: true)
        refreshLiveActivity()
        handlePendingWidgetCommand()
    }

    deinit {
        heartbeatTimer?.invalidate()
        widgetCommandObserver?.unregister()
        if let wakeObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(wakeObserver)
        }
        if let clockChangeObserver {
            NotificationCenter.default.removeObserver(clockChangeObserver)
        }
    }

    // MARK: - Public Pomodoro Actions

    func startStop() {
        let now = Date()
        if phase == .idle {
            transitionToFocus(event: .start, now: now)
        } else {
            transitionToIdle(event: .stop, now: now)
        }
    }

    func startFocusIfIdle() {
        guard phase == .idle else {
            syncWidgets(reloadTimelines: true)
            return
        }
        transitionToFocus(event: .start, now: Date())
    }

    func stopIfRunning() {
        guard phase.isActive else {
            syncWidgets(reloadTimelines: true)
            return
        }
        transitionToIdle(event: .stop, now: Date())
    }

    func refreshLiveActivity() {
        liveActivityController.update(coordinator: self)
    }

    func showLiveActivityNow() {
        if liveActivityDisplayMode == .off {
            liveActivityDisplayMode = .activeOnly
        }
        liveActivityController.resetTemporaryDismissal()
        refreshLiveActivity()
    }

    func skipBreak() {
        guard phase.isBreak else { return }
        let now = Date()
        habitScheduler.handlePomodoroBreakEnded(now: now)
        transitionToFocus(event: .skipBreak, now: now)
    }

    func refreshStatusBar() {
        updateCountdownDisplay(now: Date())
        publishStatusBar()
    }

    func setPopoverVisible(_ visible: Bool) {
        if isPopoverVisible != visible {
            isPopoverVisible = visible
        }
        if visible {
            fullScreenWhitelist.refreshRunningCandidateApps()
            fullScreenWhitelist.refreshSuppressionState()
        }
    }

    func openStatsWindow() {
        statsWindowController.show(store: statsStore)
    }

    func handleApplicationWillTerminate() {
        overlayController.dismissImmediately()
        liveActivityController.tearDown()
        if phase == .focus {
            let now = Date()
            recordCurrentFocusSession(completed: false, endedAt: now)
            player.stopTicking()
            focusShortcutBridge.exitFocus()
            emacsClockBridge.clockOut()
        }
        phase = .idle
        deadline = nil
        sessionStartedAt = nil
        plannedDurationSeconds = 0
        remainingSeconds = 0
        timeLeftString = ""
        syncWidgets(reloadTimelines: true)
    }

    // MARK: - State Transitions

    private func transitionToFocus(event: SessionTransitionEvent, now: Date) {
        let previousPhase = phase
        phase = .focus
        sessionStartedAt = now
        plannedDurationSeconds = max(1, workIntervalLength) * 60
        deadline = now.addingTimeInterval(TimeInterval(plannedDurationSeconds))
        remainingSeconds = TimeInterval(plannedDurationSeconds)

        logger.append(event: TBLogEventTransition(event: event, from: previousPhase, to: .focus))

        player.playWindup()
        player.startTicking()

        focusShortcutBridge.enterFocus()
        emacsClockBridge.clockIn()

        updateCountdownDisplay(now: now)
        publishStatusBar()
        syncWidgets(reloadTimelines: true)
        refreshLiveActivity()
        scheduleNextTick(now: now)
    }

    private func transitionToBreak(now: Date) {
        let previousPhase = phase
        if previousPhase == .focus {
            recordCurrentFocusSession(completed: true, endedAt: now)
            player.stopTicking()
            player.playDing()
            focusShortcutBridge.exitFocus()
            emacsClockBridge.clockOut()
            consecutiveWorkIntervals += 1
        }

        let isLongBreak = consecutiveWorkIntervals >= max(1, workIntervalsInSet)
        let targetPhase: SessionPhase = isLongBreak ? .longBreak : .shortBreak
        let lengthMinutes = isLongBreak ? max(1, longRestIntervalLength) : max(1, shortRestIntervalLength)
        if isLongBreak {
            consecutiveWorkIntervals = 0
        }

        phase = targetPhase
        sessionStartedAt = now
        plannedDurationSeconds = lengthMinutes * 60
        deadline = now.addingTimeInterval(TimeInterval(plannedDurationSeconds))
        remainingSeconds = TimeInterval(plannedDurationSeconds)

        logger.append(event: TBLogEventTransition(event: .timerFinished, from: previousPhase, to: targetPhase))

        // Pomodoro break overrides any active eye-rest overlay and pauses eye-rest reminders.
        habitScheduler.handlePomodoroBreakStarted(now: now)

        if fullScreenWhitelist.suppressedFullScreenApp() == nil {
            let body = isLongBreak
                ? NSLocalizedString("TBTimer.onRestStart.long.body", comment: "Long break body")
                : NSLocalizedString("TBTimer.onRestStart.short.body", comment: "Short break body")

            notificationCenter.send(
                title: NSLocalizedString("TBTimer.onRestStart.title", comment: "Time's up title"),
                body: body,
                category: .restStarted
            )
        }

        updateCountdownDisplay(now: now)
        publishStatusBar()
        syncWidgets(reloadTimelines: true)
        refreshLiveActivity()
        scheduleNextTick(now: now)
    }

    private func transitionToIdle(event: SessionTransitionEvent, now: Date) {
        let previousPhase = phase
        if previousPhase == .focus {
            recordCurrentFocusSession(completed: false, endedAt: now)
            player.stopTicking()
            focusShortcutBridge.exitFocus()
            emacsClockBridge.clockOut()
        } else if previousPhase.isBreak {
            habitScheduler.handlePomodoroBreakEnded(now: now)
        }

        phase = .idle
        deadline = nil
        sessionStartedAt = nil
        plannedDurationSeconds = 0
        remainingSeconds = 0
        timeLeftString = ""
        consecutiveWorkIntervals = 0

        logger.append(event: TBLogEventTransition(event: event, from: previousPhase, to: .idle))

        publishStatusBar()
        syncWidgets(reloadTimelines: true)
        refreshLiveActivity()
        if !isReconciling {
            habitScheduler.tick(now: now, pomodoroPhase: phase, pomodoroRemainingSeconds: remainingSeconds)
            scheduleNextTick(now: now)
        }
    }

    private func finishBreak(now: Date) {
        habitScheduler.handlePomodoroBreakEnded(now: now)

        let allowNotification = fullScreenWhitelist.suppressedFullScreenApp() == nil
        if stopAfterBreak {
            transitionToIdle(event: .timerFinished, now: now)
            if allowNotification {
                notificationCenter.send(
                    title: NSLocalizedString("TBTimer.onRestFinish.title", comment: "Break is over title"),
                    body: NSLocalizedString("TBTimer.onRestFinish.body", comment: "Break is over body"),
                    category: .restFinished
                )
            }
        } else {
            if allowNotification {
                notificationCenter.send(
                    title: NSLocalizedString("TBTimer.onRestFinish.title", comment: "Break is over title"),
                    body: NSLocalizedString("TBTimer.onRestFinish.body", comment: "Break is over body"),
                    category: .restFinished
                )
            }
            transitionToFocus(event: .timerFinished, now: now)
        }
    }

    // MARK: - Adaptive Wall-Clock Timer & Sleep/Wake Reconciliation

    private func scheduleNextTick(now: Date = Date()) {
        heartbeatTimer?.invalidate()
        heartbeatTimer = nil

        let interval: TimeInterval
        let tolerance: TimeInterval

        if habitScheduler.isEyeRestOverlayActive {
            // Smooth countdown updates while the full-screen eye-rest overlay is visible.
            let remaining = habitScheduler.activeEyeRestDeadline?.timeIntervalSince(now) ?? 0.5
            interval = min(0.5, max(0.05, remaining))
            tolerance = 0.05
        } else if phase.isActive, let deadline {
            // Align to countdown second boundaries (<= 1 Hz) while Pomodoro is running.
            let remaining = max(0, deadline.timeIntervalSince(now))
            if remaining <= 0 {
                interval = 0.05
                tolerance = 0.01
            } else {
                let frac = remaining.truncatingRemainder(dividingBy: 1.0)
                let toNextSecond = frac > 0.05 ? frac : min(remaining, frac + 1.0)
                if let habitWake = habitScheduler.nextWakeDate(now: now, pomodoroPhase: phase) {
                    let toHabit = max(0.05, habitWake.timeIntervalSince(now))
                    interval = min(toNextSecond, toHabit)
                } else {
                    interval = max(0.05, toNextSecond)
                }
                tolerance = min(0.1, interval * 0.1)
            }
        } else {
            // Idle: sleep until the next scheduled eye-rest reminder (0 wakeups/sec).
            guard let nextWake = habitScheduler.nextWakeDate(now: now, pomodoroPhase: phase) else {
                return
            }
            let rawDelay = nextWake.timeIntervalSince(now)
            interval = min(3600, max(0.1, rawDelay))
            tolerance = interval > 10 ? min(5.0, interval * 0.05) : min(0.25, interval * 0.1)
        }

        let timer = Timer(timeInterval: interval, repeats: false) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.reconcileAll(now: Date())
            }
        }
        timer.tolerance = tolerance
        RunLoop.main.add(timer, forMode: .common)
        heartbeatTimer = timer
    }

    private func reconcileAll(now: Date) {
        isReconciling = true
        reconcilePomodoro(now: now)
        habitScheduler.tick(
            now: now,
            pomodoroPhase: phase,
            pomodoroRemainingSeconds: remainingSeconds
        )
        isReconciling = false
        scheduleNextTick(now: now)
    }

    private func reconcilePomodoro(now: Date) {
        guard phase.isActive, let deadline else {
            remainingSeconds = 0
            if !timeLeftString.isEmpty {
                timeLeftString = ""
                publishStatusBar()
            }
            return
        }

        let timeLeft = deadline.timeIntervalSince(now)
        if timeLeft <= 0 {
            if timeLeft < overrunTimeLimit {
                // System slept well past the deadline; stop cleanly without chaining transitions.
                transitionToIdle(event: .sleepOverrun, now: now)
            } else if phase == .focus {
                transitionToBreak(now: now)
            } else if phase.isBreak {
                finishBreak(now: now)
            }
            return
        }

        remainingSeconds = timeLeft
        let formatted = HabitReminderScheduler.formatCountdown(timeLeft)
        if formatted != timeLeftString {
            timeLeftString = formatted
            publishStatusBar()
        }
    }

    private func handleSystemWakeOrClockChange() {
        let now = Date()
        isReconciling = true
        reconcilePomodoro(now: now)
        habitScheduler.handleSystemWake(
            now: now,
            pomodoroPhase: phase,
            pomodoroRemainingSeconds: remainingSeconds
        )
        isReconciling = false
        syncWidgets(reloadTimelines: true)
        refreshLiveActivity()
        scheduleNextTick(now: now)
    }

    // MARK: - Helpers & Wiring

    private func recordCurrentFocusSession(completed: Bool, endedAt: Date) {
        guard let startedAt = sessionStartedAt else { return }
        let rawElapsed = Int(endedAt.timeIntervalSince(startedAt).rounded())
        let clampedDuration = completed
            ? max(1, plannedDurationSeconds)
            : max(0, min(rawElapsed, plannedDurationSeconds))

        guard completed || clampedDuration >= 5 else { return }

        let taskId = emacsClockBridge.orgTaskId.trimmingCharacters(in: .whitespacesAndNewlines)
        statsStore.recordSession(
            startedAt: startedAt,
            endedAt: endedAt,
            durationSeconds: clampedDuration,
            plannedSeconds: plannedDurationSeconds,
            completed: completed,
            orgTaskId: taskId.isEmpty ? nil : taskId
        )
    }

    private func updateCountdownDisplay(now: Date) {
        guard phase.isActive, let deadline else {
            remainingSeconds = 0
            timeLeftString = ""
            return
        }
        let timeLeft = max(0, deadline.timeIntervalSince(now))
        remainingSeconds = timeLeft
        timeLeftString = HabitReminderScheduler.formatCountdown(timeLeft)
    }

    private func publishStatusBar() {
        let icon: NSImage.Name
        switch phase {
        case .idle:
            icon = .idle
        case .focus:
            icon = .work
        case .shortBreak:
            icon = .shortRest
        case .longBreak:
            icon = .longRest
        }
        let title: String? = (phase.isActive && showTimerInMenuBar && !timeLeftString.isEmpty)
            ? timeLeftString
            : nil
        onStatusBarUpdate?(icon, title)
    }

    private func wireSubsystems() {
        habitScheduler.onPresentEyeRestOverlay = { [weak self] in
            guard let self else { return }
            self.overlayController.show(coordinator: self)
            self.refreshLiveActivity()
            self.syncWidgets(reloadTimelines: true)
        }

        habitScheduler.onDismissEyeRestOverlay = { [weak self] in
            guard let self else { return }
            self.overlayController.dismiss()
            self.refreshLiveActivity()
            self.syncWidgets(reloadTimelines: true)
        }

        habitScheduler.onEyeRestCompleted = { [weak self] in
            self?.player.playDing()
        }

        habitScheduler.suppressedFullScreenAppName = { [weak self] in
            self?.fullScreenWhitelist.suppressedFullScreenApp()?.displayName
        }

        habitScheduler.onScheduleChanged = { [weak self] in
            guard let self else { return }
            self.syncWidgets(reloadTimelines: true)
            if !self.isReconciling {
                self.scheduleNextTick(now: Date())
            }
        }

        fullScreenWhitelist.onWhitelistChanged = { [weak self] in
            guard let self else { return }
            self.refreshLiveActivity()
            self.syncWidgets(reloadTimelines: true)
        }

        fullScreenWhitelist.$activeSuppressedAppName
            .dropFirst()
            .removeDuplicates()
            .sink { [weak self] _ in
                guard let self else { return }
                self.refreshLiveActivity()
                self.syncWidgets(reloadTimelines: true)
            }
            .store(in: &cancellables)

        notificationCenter.setActionHandler { [weak self] action in
            guard let self else { return }
            switch action {
            case .skipRest:
                if self.phase.isBreak {
                    self.skipBreak()
                }
            }
        }
    }

    // MARK: - WidgetKit & Control Center Synchronization

    func syncWidgets(reloadTimelines: Bool = true) {
        let now = Date()
        let snapshot = makeWidgetSnapshot(now: now)
        TomatoBarSharedStore.saveSnapshot(snapshot)

        if reloadTimelines {
            WidgetCenter.shared.reloadTimelines(ofKind: TomatoBarSharedConfig.timerWidgetKind)
            if #available(macOS 26.0, *) {
                ControlCenter.shared.reloadAllControls()
            }
        }
    }

    private func makeWidgetSnapshot(now: Date) -> TomatoBarWidgetSnapshot {
        let weeks = 16
        let columns = statsStore.heatmapColumns(weeks: weeks, endingOn: now)
        var flattenedDays: [TomatoBarHeatmapDaySnapshot] = []
        flattenedDays.reserveCapacity(weeks * 7)

        for column in columns {
            for day in column {
                if let day {
                    flattenedDays.append(
                        TomatoBarHeatmapDaySnapshot(
                            id: day.id,
                            date: day.date,
                            intensityLevel: day.intensityLevel,
                            totalSeconds: day.totalSeconds,
                            isFuture: false
                        )
                    )
                } else {
                    flattenedDays.append(
                        TomatoBarHeatmapDaySnapshot(
                            id: "future-\(flattenedDays.count)",
                            date: now,
                            intensityLevel: 0,
                            totalSeconds: 0,
                            isFuture: true
                        )
                    )
                }
            }
        }

        let today = statsStore.todaySummary
        return TomatoBarWidgetSnapshot(
            updatedAt: now,
            phase: phase,
            sessionStartedAt: sessionStartedAt,
            deadline: deadline,
            plannedDurationSeconds: plannedDurationSeconds,
            consecutiveWorkIntervals: consecutiveWorkIntervals,
            workIntervalsInSet: workIntervalsInSet,
            workIntervalLengthMinutes: workIntervalLength,
            shortRestIntervalLengthMinutes: shortRestIntervalLength,
            longRestIntervalLengthMinutes: longRestIntervalLength,
            eyeRestEnabled: habitScheduler.eyeRestEnabled,
            isEyeRestOverlayActive: habitScheduler.isEyeRestOverlayActive,
            activeEyeRestIsLong: habitScheduler.activeEyeRestBreakKind == .longBreak,
            activeEyeRestDeadline: habitScheduler.activeEyeRestDeadline,
            nextEyeRestDate: habitScheduler.nextEyeRestDate,
            nextEyeRestIsLong: habitScheduler.nextEyeRestBreakKind == .longBreak,
            eyeRestCycleIndex: habitScheduler.eyeRestCycleIndex,
            eyeRestIntervalsInSet: habitScheduler.eyeRestIntervalsInSet,
            eyeRestDeferredByPomodoro: habitScheduler.isEyeRestDeferredByPomodoro,
            suppressedAppName: fullScreenWhitelist.activeSuppressedAppName,
            todayFocusSeconds: today.totalSeconds,
            todayCompletedCount: today.completedCount,
            last7DaysFocusSeconds: statsStore.last7DaysFocusSeconds,
            currentStreakDays: statsStore.currentStreakDays,
            totalCompletedSessions: statsStore.totalCompletedSessions,
            heatmapWeeks: weeks,
            heatmapDays: flattenedDays
        )
    }

    private func wireWidgetCommandObserver() {
        widgetCommandObserver = DarwinNotificationObserver(
            name: TomatoBarSharedConfig.commandDarwinNotification
        ) { [weak self] in
            Task { @MainActor [weak self] in
                self?.handlePendingWidgetCommand()
            }
        }
    }

    private func handlePendingWidgetCommand() {
        guard let pending = TomatoBarSharedStore.consumePendingCommand() else { return }
        guard pending.id != lastHandledWidgetCommandId else { return }
        lastHandledWidgetCommandId = pending.id

        switch pending.command {
        case .startStop:
            startStop()
        case .startFocus:
            startFocusIfIdle()
        case .stopSession:
            stopIfRunning()
        case .skipBreak:
            skipBreak()
        case .triggerEyeRest:
            habitScheduler.triggerEyeRestNow()
        case .openStats:
            openStatsWindow()
        }
    }

    private func wireKeyboardShortcuts() {
        KeyboardShortcuts.onKeyUp(for: .startStopTimer) { [weak self] in
            Task { @MainActor [weak self] in
                self?.startStop()
            }
        }
    }

    private func wireURLSchemeHandler() {
        let aem = NSAppleEventManager.shared()
        aem.setEventHandler(
            self,
            andSelector: #selector(handleGetURLEvent(_:withReplyEvent:)),
            forEventClass: AEEventClass(kInternetEventClass),
            andEventID: AEEventID(kAEGetURL)
        )
    }

    @objc private func handleGetURLEvent(
        _ event: NSAppleEventDescriptor,
        withReplyEvent _: NSAppleEventDescriptor
    ) {
        guard let urlString = event.forKeyword(AEKeyword(keyDirectObject))?.stringValue,
              let url = URL(string: urlString),
              let scheme = url.scheme,
              let host = url.host,
              scheme.caseInsensitiveCompare("tomatobar") == .orderedSame
        else {
            return
        }

        switch host.lowercased() {
        case "startstop":
            startStop()
        case "start":
            startFocusIfIdle()
        case "stop":
            stopIfRunning()
        case "skipbreak":
            skipBreak()
        case "eyerest":
            let subcommand = url.pathComponents.dropFirst().first?.lowercased()
            switch subcommand {
            case "short":
                habitScheduler.triggerEyeRestNow(kind: .shortBreak)
            case "long":
                habitScheduler.triggerEyeRestNow(kind: .longBreak)
            default:
                habitScheduler.triggerEyeRestNow()
            }
        case "stats":
            openStatsWindow()
        case "liveactivity":
            showLiveActivityNow()
        default:
            print("url handling error: unknown command \(host)")
        }
    }

    private func wireWakeAndClockObservers() {
        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.handleSystemWakeOrClockChange()
            }
        }

        clockChangeObserver = NotificationCenter.default.addObserver(
            forName: .NSSystemClockDidChange,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.handleSystemWakeOrClockChange()
            }
        }
    }
}
