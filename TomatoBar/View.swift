import KeyboardShortcuts
import LaunchAtLogin
import SwiftUI

extension KeyboardShortcuts.Name {
    static let startStopTimer = Self("startStopTimer")
}

// MARK: - Popover Tabs

private enum PopoverTab: String, CaseIterable, Identifiable {
    case timer = "Timer"
    case habits = "Habits"
    case hooks = "Hooks"
    case stats = "Stats"
    case settings = "More"

    var id: String { rawValue }
}

// MARK: - Root Popover View

struct TBPopoverView: View {
    @ObservedObject var coordinator: SessionCoordinator
    @ObservedObject var habitScheduler: HabitReminderScheduler
    @ObservedObject var fullScreenWhitelist: FullScreenWhitelistManager
    @ObservedObject var focusBridge: FocusShortcutBridge
    @ObservedObject var emacsBridge: EmacsClockBridge
    @ObservedObject var statsStore: SessionStatsStore
    @ObservedObject var player: TBPlayer

    @State private var buttonHovered = false
    @State private var activeTab: PopoverTab = .timer

    private let startLabel = NSLocalizedString("TBPopoverView.start.label", comment: "Start label")
    private let stopLabel = NSLocalizedString("TBPopoverView.stop.label", comment: "Stop label")

    init(coordinator: SessionCoordinator) {
        self.coordinator = coordinator
        _habitScheduler = ObservedObject(wrappedValue: coordinator.habitScheduler)
        _fullScreenWhitelist = ObservedObject(wrappedValue: coordinator.fullScreenWhitelist)
        _focusBridge = ObservedObject(wrappedValue: coordinator.focusShortcutBridge)
        _emacsBridge = ObservedObject(wrappedValue: coordinator.emacsClockBridge)
        _statsStore = ObservedObject(wrappedValue: coordinator.statsStore)
        _player = ObservedObject(wrappedValue: coordinator.player)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            // Primary Pomodoro Action Row
            HStack(spacing: 6) {
                Button {
                    coordinator.startStop()
                    if coordinator.isRunning {
                        TBStatusItem.shared.closePopover(nil)
                    }
                } label: {
                    HStack(spacing: 6) {
                        Text(primaryButtonTitle)
                            .foregroundColor(.white)
                            .font(.system(.body, design: .rounded).weight(.medium).monospacedDigit())
                    }
                    .frame(maxWidth: .infinity)
                }
                .onHover { over in
                    buttonHovered = over
                }
                .controlSize(.large)
                .keyboardShortcut(.defaultAction)

                if coordinator.phase.isBreak {
                    Button {
                        coordinator.skipBreak()
                        TBStatusItem.shared.closePopover(nil)
                    } label: {
                        Image(systemName: "forward.end.fill")
                    }
                    .controlSize(.large)
                    .help("Skip break and start focus")
                }
            }

            // Secondary Habit Status Strip (kept out of the status bar)
            SecondaryHabitStatusBar(
                coordinator: coordinator,
                habitScheduler: habitScheduler,
                fullScreenWhitelist: fullScreenWhitelist
            )

            // Tab Switcher
            Picker("", selection: $activeTab) {
                ForEach(PopoverTab.allCases) { tab in
                    Text(tab.rawValue).tag(tab)
                }
            }
            .labelsHidden()
            .pickerStyle(.segmented)
            .frame(maxWidth: .infinity)

            // Tab Content
            GroupBox {
                ScrollView(.vertical, showsIndicators: false) {
                    switch activeTab {
                    case .timer:
                        TimerAndSoundsTab(coordinator: coordinator, player: player)
                    case .habits:
                        HabitsTab(
                            habitScheduler: habitScheduler,
                            fullScreenWhitelist: fullScreenWhitelist
                        )
                    case .hooks:
                        IntegrationsTab(focusBridge: focusBridge, emacsBridge: emacsBridge)
                    case .stats:
                        CompactStatsTab(store: statsStore) {
                            TBStatusItem.shared.closePopover(nil)
                            coordinator.openStatsWindow()
                        }
                    case .settings:
                        GeneralSettingsTab(coordinator: coordinator)
                    }
                }
                .frame(maxWidth: .infinity, minHeight: 235, maxHeight: 260)
            }

            // Footer Actions
            VStack(spacing: 4) {
                Button {
                    NSApp.activate(ignoringOtherApps: true)
                    NSApp.orderFrontStandardAboutPanel()
                } label: {
                    HStack {
                        Text(NSLocalizedString("TBPopoverView.about.label", comment: "About label"))
                        Spacer()
                        Text("⌘ A").foregroundStyle(.secondary)
                    }
                }
                .buttonStyle(.plain)
                .keyboardShortcut("a")

                Button {
                    NSApplication.shared.terminate(nil)
                } label: {
                    HStack {
                        Text(NSLocalizedString("TBPopoverView.quit.label", comment: "Quit label"))
                        Spacer()
                        Text("⌘ Q").foregroundStyle(.secondary)
                    }
                }
                .buttonStyle(.plain)
                .keyboardShortcut("q")
            }
        }
        .padding(12)
        .frame(width: 330)
    }

    private var primaryButtonTitle: String {
        guard coordinator.isRunning else { return startLabel }
        if buttonHovered {
            return stopLabel
        }
        return "\(coordinator.phase.displayName) · \(coordinator.timeLeftString)"
    }
}

// MARK: - Secondary Habit Status Strip

private struct SecondaryHabitStatusBar: View {
    @ObservedObject var coordinator: SessionCoordinator
    @ObservedObject var habitScheduler: HabitReminderScheduler
    @ObservedObject var fullScreenWhitelist: FullScreenWhitelistManager

    var body: some View {
        if coordinator.isPopoverVisible {
            TimelineView(.periodic(from: .now, by: 1.0)) { context in
                content(now: context.date)
            }
        } else {
            content(now: Date())
        }
    }

    private func content(now: Date) -> some View {
        let isLongEyeRest = habitScheduler.eyeRestEnabled && (
            habitScheduler.isEyeRestOverlayActive
                ? habitScheduler.activeEyeRestBreakKind == .longBreak
                : habitScheduler.nextEyeRestBreakKind == .longBreak
        )

        return HStack(spacing: 6) {
            Image(systemName: isLongEyeRest ? "eye.circle" : "eye")
                .font(.caption)
                .foregroundStyle(isLongEyeRest ? .indigo : .teal)
            Text(
                habitScheduler.eyeRestStatusText(
                    now: now,
                    pomodoroPhase: coordinator.phase,
                    suppressedAppName: fullScreenWhitelist.activeSuppressedAppName
                )
            )
            .font(.caption.monospacedDigit())
            .lineLimit(1)
            .truncationMode(.tail)
            Spacer(minLength: 4)
            Button {
                TBStatusItem.shared.closePopover(nil)
                habitScheduler.triggerEyeRestNow()
            } label: {
                Image(systemName: "play.fill")
                    .font(.system(size: 9))
            }
            .buttonStyle(.borderless)
            .help("Start \(habitScheduler.nextEyeRestBreakKind.displayName.lowercased()) now")
            .disabled(habitScheduler.isEyeRestOverlayActive)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
    }
}

// MARK: - Timer & Sounds Tab

private struct TimerAndSoundsTab: View {
    @ObservedObject var coordinator: SessionCoordinator
    @ObservedObject var player: TBPlayer
    private let minStr = NSLocalizedString("IntervalsView.min", comment: "min")

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Stepper(value: $coordinator.workIntervalLength, in: 1 ... 90) {
                HStack {
                    Text(NSLocalizedString("IntervalsView.workIntervalLength.label", comment: "Work interval"))
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Text(String.localizedStringWithFormat(minStr, coordinator.workIntervalLength))
                        .monospacedDigit()
                }
            }
            .onChange(of: coordinator.workIntervalLength) { _ in
                coordinator.syncWidgets(reloadTimelines: true)
            }
            Stepper(value: $coordinator.shortRestIntervalLength, in: 1 ... 60) {
                HStack {
                    Text(NSLocalizedString("IntervalsView.shortRestIntervalLength.label", comment: "Short rest"))
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Text(String.localizedStringWithFormat(minStr, coordinator.shortRestIntervalLength))
                        .monospacedDigit()
                }
            }
            Stepper(value: $coordinator.longRestIntervalLength, in: 1 ... 60) {
                HStack {
                    Text(NSLocalizedString("IntervalsView.longRestIntervalLength.label", comment: "Long rest"))
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Text(String.localizedStringWithFormat(minStr, coordinator.longRestIntervalLength))
                        .monospacedDigit()
                }
            }
            Stepper(value: $coordinator.workIntervalsInSet, in: 1 ... 10) {
                HStack {
                    Text(NSLocalizedString("IntervalsView.workIntervalsInSet.label", comment: "Intervals in set"))
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Text("\(coordinator.workIntervalsInSet)")
                        .monospacedDigit()
                }
            }
            .onChange(of: coordinator.workIntervalsInSet) { _ in
                coordinator.syncWidgets(reloadTimelines: true)
            }

            Divider().padding(.vertical, 2)

            Text("Sounds")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)

            VolumeRow(title: NSLocalizedString("SoundsView.isWindupEnabled.label", comment: "Windup"), volume: $player.windupVolume)
            VolumeRow(title: NSLocalizedString("SoundsView.isDingEnabled.label", comment: "Ding"), volume: $player.dingVolume)
            VolumeRow(title: NSLocalizedString("SoundsView.isTickingEnabled.label", comment: "Ticking"), volume: $player.tickingVolume)
        }
        .padding(6)
    }
}

private struct VolumeRow: View {
    let title: String
    @Binding var volume: Double

    var body: some View {
        HStack {
            Text(title)
                .font(.caption)
                .frame(width: 62, alignment: .leading)
            Slider(value: $volume, in: 0 ... 2)
                .gesture(TapGesture(count: 2).onEnded {
                    volume = 1.0
                })
        }
    }
}

// MARK: - Habits Tab (Eye Rest & Full-Screen Whitelist)

private struct HabitsTab: View {
    @ObservedObject var habitScheduler: HabitReminderScheduler
    @ObservedObject var fullScreenWhitelist: FullScreenWhitelistManager

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            // Eye Rest Section
            VStack(alignment: .leading, spacing: 6) {
                Toggle(isOn: Binding(
                    get: { habitScheduler.eyeRestEnabled },
                    set: { habitScheduler.setEyeRestEnabled($0) }
                )) {
                    Label("Eye Rest (20-20-20)", systemImage: "eye")
                        .font(.callout.weight(.medium))
                }
                .toggleStyle(.switch)

                if habitScheduler.eyeRestEnabled {
                    Stepper(
                        value: Binding(
                            get: { habitScheduler.eyeRestIntervalMinutes },
                            set: { habitScheduler.updateEyeRestInterval(minutes: $0) }
                        ),
                        in: 5 ... 120,
                        step: 5
                    ) {
                        HStack {
                            Text("Interval")
                                .font(.caption)
                            Spacer()
                            Text("\(habitScheduler.eyeRestIntervalMinutes) min")
                                .font(.caption.monospacedDigit())
                        }
                    }

                    HStack(spacing: 4) {
                        Text("Short break:")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Text("\(habitScheduler.eyeRestDurationSeconds)s")
                            .font(.caption.weight(.semibold).monospacedDigit())
                        Spacer()
                        Button("-10s") {
                            habitScheduler.adjustDefaultEyeRestDuration(by: -10)
                        }
                        .controlSize(.mini)
                        Button("+10s") {
                            habitScheduler.adjustDefaultEyeRestDuration(by: 10)
                        }
                        .controlSize(.mini)
                    }

                    HStack(spacing: 4) {
                        Text("Presets:")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                        ForEach(HabitReminderScheduler.eyeRestDurationPresets, id: \.self) { preset in
                            Button("\(preset)s") {
                                habitScheduler.setDefaultEyeRestDuration(preset)
                            }
                            .controlSize(.mini)
                            .buttonStyle(.bordered)
                            .tint(habitScheduler.eyeRestDurationSeconds == preset ? .teal : .secondary)
                        }
                        Spacer()
                        Button("Preview") {
                            TBStatusItem.shared.closePopover(nil)
                            habitScheduler.triggerEyeRestNow(kind: .shortBreak)
                        }
                        .controlSize(.mini)
                    }

                    Stepper(
                        value: Binding(
                            get: { habitScheduler.eyeRestLongBreakDurationMinutes },
                            set: { habitScheduler.setDefaultEyeRestLongBreakDuration(minutes: $0) }
                        ),
                        in: HabitReminderScheduler.eyeRestLongBreakDurationBoundsMinutes
                    ) {
                        HStack {
                            Text("Long break")
                                .font(.caption)
                            Spacer()
                            Text("\(habitScheduler.eyeRestLongBreakDurationMinutes) min")
                                .font(.caption.monospacedDigit())
                        }
                    }

                    HStack(spacing: 4) {
                        Text("Presets:")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                        ForEach(HabitReminderScheduler.eyeRestLongBreakDurationPresetsMinutes, id: \.self) { preset in
                            Button("\(preset)m") {
                                habitScheduler.setDefaultEyeRestLongBreakDuration(minutes: preset)
                            }
                            .controlSize(.mini)
                            .buttonStyle(.bordered)
                            .tint(habitScheduler.eyeRestLongBreakDurationMinutes == preset ? .indigo : .secondary)
                        }
                        Spacer()
                        Button("Preview") {
                            TBStatusItem.shared.closePopover(nil)
                            habitScheduler.triggerEyeRestNow(kind: .longBreak)
                        }
                        .controlSize(.mini)
                    }

                    Stepper(
                        value: Binding(
                            get: { habitScheduler.eyeRestIntervalsInSet },
                            set: { habitScheduler.updateEyeRestIntervalsInSet($0) }
                        ),
                        in: HabitReminderScheduler.eyeRestIntervalsInSetBounds
                    ) {
                        HStack {
                            Text("Intervals in set")
                                .font(.caption)
                            Spacer()
                            Text("\(habitScheduler.eyeRestIntervalsInSet)")
                                .font(.caption.monospacedDigit())
                        }
                    }

                    HStack {
                        Text(
                            "Next: \(habitScheduler.nextEyeRestBreakKind.shortLabel) (\(habitScheduler.eyeRestCycleIndex)/\(max(1, habitScheduler.eyeRestIntervalsInSet)))"
                        )
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                        Spacer()
                        Button("Reset Set") {
                            habitScheduler.resetEyeRestCycle()
                        }
                        .controlSize(.mini)
                        .disabled(habitScheduler.consecutiveEyeRestIntervals == 0)
                    }

                    Text("Suppressed during Pomodoro breaks & final 2 min of focus.")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }

            Divider()

            // Full-Screen App Whitelist Section
            VStack(alignment: .leading, spacing: 6) {
                Toggle(isOn: $fullScreenWhitelist.isEnabled) {
                    Label("Full-Screen Whitelist", systemImage: "macwindow.on.rectangle")
                        .font(.callout.weight(.medium))
                }
                .toggleStyle(.switch)

                Text("Skip eye rest & reminder notifications when these apps are in full screen.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)

                if fullScreenWhitelist.isEnabled {
                    HStack(spacing: 6) {
                        Button {
                            fullScreenWhitelist.presentAddAppPanel()
                        } label: {
                            Label("Add App…", systemImage: "plus")
                        }
                        .controlSize(.small)

                        Menu {
                            if fullScreenWhitelist.runningCandidateApps.isEmpty {
                                Text("No other running apps")
                            } else {
                                ForEach(fullScreenWhitelist.runningCandidateApps, id: \.processIdentifier) { app in
                                    Button(app.localizedName ?? app.bundleIdentifier ?? "Unknown") {
                                        fullScreenWhitelist.add(runningApp: app)
                                    }
                                }
                            }
                        } label: {
                            Label("Add Running", systemImage: "app.badge.checkmark")
                        }
                        .controlSize(.small)

                        Spacer()
                    }

                    if fullScreenWhitelist.apps.isEmpty {
                        Text("No apps whitelisted yet.")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .padding(.vertical, 2)
                    } else {
                        VStack(spacing: 4) {
                            ForEach(fullScreenWhitelist.apps) { app in
                                HStack(spacing: 6) {
                                    if let icon = fullScreenWhitelist.icon(for: app) {
                                        Image(nsImage: icon)
                                            .resizable()
                                            .frame(width: 16, height: 16)
                                    } else {
                                        Image(systemName: "app")
                                            .font(.caption)
                                            .frame(width: 16, height: 16)
                                    }

                                    Text(app.displayName)
                                        .font(.caption)
                                        .lineLimit(1)
                                        .truncationMode(.tail)

                                    Spacer()

                                    Button {
                                        fullScreenWhitelist.remove(app)
                                    } label: {
                                        Image(systemName: "xmark.circle.fill")
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    }
                                    .buttonStyle(.plain)
                                    .help("Remove \(app.displayName) from whitelist")
                                }
                                .padding(.horizontal, 6)
                                .padding(.vertical, 4)
                                .background(
                                    Color.primary.opacity(0.04),
                                    in: RoundedRectangle(cornerRadius: 6, style: .continuous)
                                )
                            }
                        }
                    }
                }
            }
        }
        .padding(6)
    }
}

// MARK: - Integrations Tab (Focus Shortcuts & Doom Emacs Org-Mode)

private struct IntegrationsTab: View {
    @ObservedObject var focusBridge: FocusShortcutBridge
    @ObservedObject var emacsBridge: EmacsClockBridge

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            // macOS Focus Mode Shortcuts
            VStack(alignment: .leading, spacing: 6) {
                Toggle(isOn: $focusBridge.isEnabled) {
                    Label("Focus Mode (Shortcuts)", systemImage: "moon.fill")
                        .font(.callout.weight(.medium))
                }
                .toggleStyle(.switch)

                HStack {
                    Text("Start:")
                        .font(.caption)
                        .frame(width: 42, alignment: .leading)
                    TextField("Start Focus", text: $focusBridge.startShortcutName)
                        .textFieldStyle(.roundedBorder)
                        .font(.caption)
                }

                HStack {
                    Text("Stop:")
                        .font(.caption)
                        .frame(width: 42, alignment: .leading)
                    TextField("Stop Focus", text: $focusBridge.stopShortcutName)
                        .textFieldStyle(.roundedBorder)
                        .font(.caption)
                }

                HStack(spacing: 6) {
                    Button("Test Start") {
                        focusBridge.testStartShortcut()
                    }
                    .controlSize(.mini)
                    Button("Test Stop") {
                        focusBridge.testStopShortcut()
                    }
                    .controlSize(.mini)
                    Spacer()
                    StatusLabel(text: focusBridge.lastStatus, succeeded: focusBridge.lastRunSucceeded)
                }
            }

            Divider()

            // Doom Emacs Org-Mode Clocking
            VStack(alignment: .leading, spacing: 6) {
                Toggle(isOn: $emacsBridge.isEnabled) {
                    Label("Emacs Org Clock", systemImage: "terminal")
                        .font(.callout.weight(.medium))
                }
                .toggleStyle(.switch)

                VStack(alignment: .leading, spacing: 3) {
                    Text("emacsclient path")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    TextField("/opt/homebrew/bin/emacsclient", text: $emacsBridge.emacsClientPath)
                        .textFieldStyle(.roundedBorder)
                        .font(.caption.monospaced())
                }

                VStack(alignment: .leading, spacing: 3) {
                    Text("Org Task ID (optional; fallback: org-clock-in-last)")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    TextField("UUID or leave blank", text: $emacsBridge.orgTaskId)
                        .textFieldStyle(.roundedBorder)
                        .font(.caption.monospaced())
                }

                HStack(spacing: 6) {
                    Button("Ping Daemon") {
                        emacsBridge.testConnection()
                    }
                    .controlSize(.mini)
                    Spacer()
                    StatusLabel(text: emacsBridge.lastStatus, succeeded: emacsBridge.lastRunSucceeded)
                }
            }
        }
        .padding(6)
    }
}

private struct StatusLabel: View {
    let text: String
    let succeeded: Bool?

    var body: some View {
        Text(text)
            .font(.caption2)
            .lineLimit(1)
            .truncationMode(.tail)
            .foregroundStyle(color)
    }

    private var color: Color {
        switch succeeded {
        case .some(true): return .green
        case .some(false): return .orange
        case .none: return .secondary
        }
    }
}

// MARK: - Compact Stats Tab

private struct CompactStatsTab: View {
    @ObservedObject var store: SessionStatsStore
    let onOpenFullWindow: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                MiniStatTile(
                    label: "Today",
                    value: SessionStatsStore.formatFocusDuration(store.todaySummary.totalSeconds)
                )
                MiniStatTile(
                    label: "7 Days",
                    value: SessionStatsStore.formatFocusDuration(store.last7DaysFocusSeconds)
                )
                MiniStatTile(
                    label: "Streak",
                    value: "\(store.currentStreakDays)d"
                )
            }

            HeatmapView(
                store: store,
                weeks: 16,
                cellSize: 11,
                cellSpacing: 3,
                showWeekdayLabels: true
            )

            HStack {
                Text("\(store.totalCompletedSessions) completed total")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Full Stats Window…") {
                    onOpenFullWindow()
                }
                .controlSize(.small)
            }
        }
        .padding(6)
    }
}

private struct MiniStatTile: View {
    let label: String
    let value: String

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label)
                .font(.caption2)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.callout.weight(.semibold).monospacedDigit())
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
    }
}

// MARK: - General Settings Tab

private struct GeneralSettingsTab: View {
    @ObservedObject var coordinator: SessionCoordinator
    @ObservedObject private var launchAtLogin = LaunchAtLogin.observable

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            KeyboardShortcuts.Recorder(for: .startStopTimer) {
                Text(NSLocalizedString("SettingsView.shortcut.label", comment: "Shortcut label"))
                    .frame(maxWidth: .infinity, alignment: .leading)
            }

            Toggle(isOn: $coordinator.stopAfterBreak) {
                Text(NSLocalizedString("SettingsView.stopAfterBreak.label", comment: "Stop after break"))
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .toggleStyle(.switch)

            Toggle(isOn: $coordinator.showTimerInMenuBar) {
                Text(NSLocalizedString("SettingsView.showTimerInMenuBar.label", comment: "Show timer in menu bar"))
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .toggleStyle(.switch)
            .onChange(of: coordinator.showTimerInMenuBar) { _ in
                coordinator.refreshStatusBar()
            }

            Toggle(isOn: $launchAtLogin.isEnabled) {
                Text(NSLocalizedString("SettingsView.launchAtLogin.label", comment: "Launch at login"))
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .toggleStyle(.switch)

            Divider()

            VStack(alignment: .leading, spacing: 6) {
                Label("Live Activity & Widgets", systemImage: "rectangle.topthird.inset.filled")
                    .font(.callout.weight(.medium))

                HStack {
                    Text("Live Activity Pill")
                        .font(.caption)
                    Spacer()
                    Picker("", selection: Binding(
                        get: { coordinator.liveActivityDisplayMode },
                        set: { coordinator.liveActivityDisplayMode = $0 }
                    )) {
                        ForEach(LiveActivityDisplayMode.allCases) { mode in
                            Text(mode.displayName).tag(mode)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 120)
                }

                if coordinator.liveActivityDisplayMode != .off {
                    HStack {
                        Text("Position")
                            .font(.caption)
                        Spacer()
                        Picker("", selection: Binding(
                            get: { coordinator.liveActivityPlacement },
                            set: { coordinator.liveActivityPlacement = $0 }
                        )) {
                            ForEach(LiveActivityPlacement.allCases) { placement in
                                Text(placement.displayName).tag(placement)
                            }
                        }
                        .labelsHidden()
                        .frame(width: 120)
                    }
                }

                HStack {
                    Text("Desktop & Control Center widgets sync automatically.")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("Sync") {
                        coordinator.syncWidgets(reloadTimelines: true)
                    }
                    .controlSize(.mini)
                }
            }

            Divider()

            Text("URL scheme commands: tomatobar://startstop, tomatobar://start, tomatobar://stop, tomatobar://skipbreak, tomatobar://eyerest[/short|/long], tomatobar://liveactivity, tomatobar://stats")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .padding(6)
    }
}
