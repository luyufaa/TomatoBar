import AppKit
import KeyboardShortcuts
import LaunchAtLogin
import SwiftUI

extension KeyboardShortcuts.Name {
    static let startStopTimer = Self("startStopTimer")
}

// MARK: - Shared Design Tokens

enum TBDesign {
    static let focusAccent = Color(red: 0.96, green: 0.34, blue: 0.27)
    static let shortBreakAccent = Color(red: 0.14, green: 0.74, blue: 0.65)
    static let longBreakAccent = Color(red: 0.44, green: 0.50, blue: 0.98)

    static func accent(for phase: SessionPhase) -> Color {
        switch phase {
        case .focus:
            return focusAccent
        case .shortBreak:
            return shortBreakAccent
        case .longBreak:
            return longBreakAccent
        case .idle:
            return focusAccent
        }
    }

    static func icon(for phase: SessionPhase) -> String {
        switch phase {
        case .focus:
            return "flame.fill"
        case .shortBreak:
            return "cup.and.saucer.fill"
        case .longBreak:
            return "moon.stars.fill"
        case .idle:
            return "timer"
        }
    }
}

// MARK: - Popover Tabs

private enum PopoverTab: String, CaseIterable, Identifiable {
    case timer = "Timer"
    case habits = "Habits"
    case hooks = "Hooks"
    case stats = "Stats"
    case settings = "More"

    var id: String { rawValue }

    var icon: String {
        switch self {
        case .timer: return "timer"
        case .habits: return "eye"
        case .hooks: return "bolt.horizontal"
        case .stats: return "chart.bar"
        case .settings: return "gearshape"
        }
    }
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

    @State private var activeTab: PopoverTab = .timer
    @Namespace private var tabAnimationNamespace

    init(coordinator: SessionCoordinator) {
        self.coordinator = coordinator
        _habitScheduler = ObservedObject(wrappedValue: coordinator.habitScheduler)
        _fullScreenWhitelist = ObservedObject(wrappedValue: coordinator.fullScreenWhitelist)
        _focusBridge = ObservedObject(wrappedValue: coordinator.focusShortcutBridge)
        _emacsBridge = ObservedObject(wrappedValue: coordinator.emacsClockBridge)
        _statsStore = ObservedObject(wrappedValue: coordinator.statsStore)
        _player = ObservedObject(wrappedValue: coordinator.player)
    }

    private var appVersionString: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "3.8"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            // Live Activity-inspired Hero Card inside the Menu Bar Dropdown
            LiveTimerHeroCard(
                coordinator: coordinator,
                habitScheduler: habitScheduler,
                statsStore: statsStore
            )

            // Secondary Habit Status Pill
            SecondaryHabitStatusBar(
                coordinator: coordinator,
                habitScheduler: habitScheduler,
                fullScreenWhitelist: fullScreenWhitelist
            )

            // Modern Pill Tab Switcher
            ModernTabBar(
                activeTab: $activeTab,
                namespace: tabAnimationNamespace
            )

            // Tab Content Area
            ScrollView(.vertical, showsIndicators: false) {
                VStack(spacing: 10) {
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
                .padding(.vertical, 2)
            }
            .frame(maxWidth: .infinity, minHeight: 248, maxHeight: 272)

            // Modern Compact Footer
            HStack(spacing: 8) {
                Button {
                    NSApp.activate(ignoringOtherApps: true)
                    NSApp.orderFrontStandardAboutPanel()
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "info.circle")
                            .font(.system(size: 11))
                        Text(NSLocalizedString("TBPopoverView.about.label", comment: "About label"))
                            .font(.system(size: 11.5, weight: .medium))
                    }
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(Color.primary.opacity(0.045), in: Capsule())
                }
                .buttonStyle(.plain)
                .keyboardShortcut("a")

                Spacer()

                Text("v\(appVersionString)")
                    .font(.system(size: 10.5, weight: .medium).monospacedDigit())
                    .foregroundStyle(.tertiary)

                Spacer()

                Button {
                    NSApplication.shared.terminate(nil)
                } label: {
                    HStack(spacing: 4) {
                        Text(NSLocalizedString("TBPopoverView.quit.label", comment: "Quit label"))
                            .font(.system(size: 11.5, weight: .medium))
                        Text("⌘Q")
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(.tertiary)
                    }
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(Color.primary.opacity(0.045), in: Capsule())
                }
                .buttonStyle(.plain)
                .keyboardShortcut("q")
            }
            .padding(.top, 2)
        }
        .padding(14)
        .frame(width: 356)
    }
}

// MARK: - Live Activity-Style Hero Card (In Menu Bar Popover)

private struct LiveTimerHeroCard: View {
    @ObservedObject var coordinator: SessionCoordinator
    @ObservedObject var habitScheduler: HabitReminderScheduler
    @ObservedObject var statsStore: SessionStatsStore

    private var accent: Color {
        TBDesign.accent(for: coordinator.phase)
    }

    private var iconName: String {
        TBDesign.icon(for: coordinator.phase)
    }

    private var progress: Double {
        guard coordinator.phase.isActive, coordinator.plannedDurationSeconds > 0 else { return 0 }
        let elapsed = max(0, TimeInterval(coordinator.plannedDurationSeconds) - coordinator.remainingSeconds)
        return min(1, max(0, elapsed / TimeInterval(coordinator.plannedDurationSeconds)))
    }

    private var setTotal: Int {
        max(1, coordinator.workIntervalsInSet)
    }

    private var currentSetIndex: Int {
        if coordinator.phase == .focus {
            return min(coordinator.consecutiveWorkIntervals + 1, setTotal)
        }
        return min(coordinator.consecutiveWorkIntervals, setTotal)
    }

    private var displayCountdown: String {
        if coordinator.phase.isActive {
            return coordinator.timeLeftString.isEmpty ? "00:00" : coordinator.timeLeftString
        }
        return TomatoBarWidgetSnapshot.formatCountdown(TimeInterval(max(1, coordinator.workIntervalLength) * 60))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            // Top Row: Progress Ring + Phase/Stats + Large Countdown
            HStack(spacing: 12) {
                ZStack {
                    Circle()
                        .stroke(Color.white.opacity(0.13), lineWidth: 4.5)
                        .frame(width: 48, height: 48)

                    if coordinator.phase.isActive {
                        Circle()
                            .trim(from: 0, to: CGFloat(max(0.02, 1.0 - progress)))
                            .stroke(
                                accent,
                                style: StrokeStyle(lineWidth: 4.5, lineCap: .round)
                            )
                            .rotationEffect(.degrees(-90))
                            .frame(width: 48, height: 48)
                            .animation(.easeInOut(duration: 0.35), value: progress)
                    }

                    Image(systemName: iconName)
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(coordinator.phase.isActive ? accent : Color.white.opacity(0.85))
                }

                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Text(coordinator.phase.isActive ? coordinator.phase.displayName : "Ready to Focus")
                            .font(.system(size: 14, weight: .semibold, design: .rounded))
                            .foregroundStyle(.white)
                            .lineLimit(1)

                        if coordinator.phase.isActive {
                            Text("\(currentSetIndex)/\(setTotal)")
                                .font(.system(size: 10, weight: .bold, design: .rounded).monospacedDigit())
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(accent.opacity(0.24), in: Capsule())
                                .foregroundStyle(accent)
                        }
                    }

                    HStack(spacing: 6) {
                        // Set progress dots
                        HStack(spacing: 3.5) {
                            ForEach(0 ..< min(setTotal, 6), id: \.self) { index in
                                Circle()
                                    .fill(dotColor(for: index))
                                    .frame(width: 5, height: 5)
                            }
                        }

                        Text("·")
                            .foregroundStyle(.white.opacity(0.32))

                        Text("Today \(SessionStatsStore.formatFocusDuration(statsStore.todaySummary.totalSeconds))")
                            .font(.system(size: 10.5, weight: .medium).monospacedDigit())
                            .foregroundStyle(.white.opacity(0.68))

                        if statsStore.currentStreakDays > 0 {
                            HStack(spacing: 2) {
                                Image(systemName: "flame.fill")
                                    .font(.system(size: 9))
                                    .foregroundStyle(.orange)
                                Text("\(statsStore.currentStreakDays)d")
                                    .font(.system(size: 10.5, weight: .semibold).monospacedDigit())
                                    .foregroundStyle(.orange.opacity(0.95))
                            }
                        }
                    }
                }

                Spacer(minLength: 4)

                Text(displayCountdown)
                    .font(.system(size: 27, weight: .semibold, design: .rounded).monospacedDigit())
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }

            // Smooth Linear Progress Bar
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(Color.white.opacity(0.11))

                    Capsule()
                        .fill(
                            LinearGradient(
                                colors: [accent, accent.opacity(0.68)],
                                startPoint: .leading,
                                endPoint: .trailing
                            )
                        )
                        .frame(
                            width: coordinator.phase.isActive
                                ? max(6, geo.size.width * CGFloat(1.0 - progress))
                                : 0
                        )
                        .animation(.easeInOut(duration: 0.35), value: progress)
                }
            }
            .frame(height: 5)

            // Action Controls Row
            HStack(spacing: 8) {
                Button {
                    coordinator.startStop()
                    if coordinator.isRunning {
                        TBStatusItem.shared.closePopover(nil)
                    }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: coordinator.isRunning ? "stop.fill" : "play.fill")
                            .font(.system(size: 11, weight: .bold))
                        Text(
                            coordinator.isRunning
                                ? NSLocalizedString("TBPopoverView.stop.label", comment: "Stop label")
                                : NSLocalizedString("TBPopoverView.start.label", comment: "Start label")
                        )
                        .font(.system(size: 12.5, weight: .semibold, design: .rounded))
                    }
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 8)
                    .background(
                        coordinator.isRunning
                            ? Color.red.opacity(0.32)
                            : accent,
                        in: Capsule()
                    )
                    .overlay(
                        Capsule()
                            .strokeBorder(
                                coordinator.isRunning ? Color.red.opacity(0.55) : Color.white.opacity(0.18),
                                lineWidth: 1
                            )
                    )
                }
                .buttonStyle(.plain)
                .keyboardShortcut(.defaultAction)

                if coordinator.phase.isBreak {
                    Button {
                        coordinator.skipBreak()
                        TBStatusItem.shared.closePopover(nil)
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "forward.end.fill")
                                .font(.system(size: 10.5, weight: .semibold))
                            Text("Skip")
                                .font(.system(size: 12, weight: .semibold, design: .rounded))
                        }
                        .foregroundStyle(.white)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background(Color.white.opacity(0.14), in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .help("Skip break and start focus")
                } else if habitScheduler.eyeRestEnabled {
                    Button {
                        TBStatusItem.shared.closePopover(nil)
                        habitScheduler.triggerEyeRestNow()
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "eye")
                                .font(.system(size: 11, weight: .semibold))
                            Text("Eye")
                                .font(.system(size: 12, weight: .semibold, design: .rounded))
                        }
                        .foregroundStyle(.white.opacity(0.92))
                        .padding(.horizontal, 11)
                        .padding(.vertical, 8)
                        .background(Color.white.opacity(0.12), in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .disabled(habitScheduler.isEyeRestOverlayActive)
                    .help("Start \(habitScheduler.nextEyeRestBreakKind.displayName.lowercased()) now")
                }

                Button {
                    TBStatusItem.shared.closePopover(nil)
                    coordinator.openStatsWindow()
                } label: {
                    Image(systemName: "chart.bar.fill")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.white.opacity(0.86))
                        .frame(width: 32, height: 32)
                        .background(Color.white.opacity(0.11), in: Circle())
                }
                .buttonStyle(.plain)
                .help("Open Focus Statistics")
            }
        }
        .padding(14)
        .background(
            ZStack {
                LinearGradient(
                    colors: [
                        Color(red: 0.11, green: 0.11, blue: 0.14),
                        Color(red: 0.07, green: 0.07, blue: 0.09),
                    ],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )

                RadialGradient(
                    colors: [
                        accent.opacity(coordinator.phase.isActive ? 0.28 : 0.14),
                        .clear,
                    ],
                    center: .topLeading,
                    startRadius: 6,
                    endRadius: 210
                )
            }
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(
                    LinearGradient(
                        colors: [
                            accent.opacity(coordinator.phase.isActive ? 0.55 : 0.22),
                            Color.white.opacity(0.12),
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: 1
                )
        )
        .shadow(color: .black.opacity(0.16), radius: 8, x: 0, y: 3)
    }

    private func dotColor(for index: Int) -> Color {
        if index < coordinator.consecutiveWorkIntervals {
            return accent
        }
        if coordinator.phase == .focus && index == coordinator.consecutiveWorkIntervals {
            return accent.opacity(0.55)
        }
        return Color.white.opacity(0.22)
    }
}

// MARK: - Secondary Habit Status Pill

private struct SecondaryHabitStatusBar: View {
    @ObservedObject var coordinator: SessionCoordinator
    @ObservedObject var habitScheduler: HabitReminderScheduler
    @ObservedObject var fullScreenWhitelist: FullScreenWhitelistManager

    @Environment(\.colorScheme) private var colorScheme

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
        let tint: Color = isLongEyeRest ? .indigo : .teal

        return HStack(spacing: 8) {
            Image(systemName: isLongEyeRest ? "eye.circle.fill" : "eye.fill")
                .font(.system(size: 11.5))
                .foregroundStyle(habitScheduler.eyeRestEnabled ? tint : .secondary)

            Text(
                habitScheduler.eyeRestStatusText(
                    now: now,
                    pomodoroPhase: coordinator.phase,
                    suppressedAppName: fullScreenWhitelist.activeSuppressedAppName
                )
            )
            .font(.system(size: 11.5, weight: .medium).monospacedDigit())
            .foregroundStyle(.primary.opacity(0.86))
            .lineLimit(1)
            .truncationMode(.tail)

            Spacer(minLength: 4)

            Button {
                TBStatusItem.shared.closePopover(nil)
                habitScheduler.triggerEyeRestNow()
            } label: {
                Image(systemName: "play.fill")
                    .font(.system(size: 8.5, weight: .bold))
                    .foregroundStyle(tint)
                    .frame(width: 20, height: 20)
                    .background(tint.opacity(0.14), in: Circle())
            }
            .buttonStyle(.plain)
            .help("Start \(habitScheduler.nextEyeRestBreakKind.displayName.lowercased()) now")
            .disabled(habitScheduler.isEyeRestOverlayActive || !habitScheduler.eyeRestEnabled)
            .opacity(habitScheduler.eyeRestEnabled ? 1 : 0.4)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(
            Color.primary.opacity(colorScheme == .dark ? 0.055 : 0.045),
            in: RoundedRectangle(cornerRadius: 10, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(Color.primary.opacity(colorScheme == .dark ? 0.10 : 0.07), lineWidth: 0.5)
        )
    }
}

// MARK: - Modern Pill Tab Bar

private struct ModernTabBar: View {
    @Binding var activeTab: PopoverTab
    let namespace: Namespace.ID

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        HStack(spacing: 3) {
            ForEach(PopoverTab.allCases) { tab in
                let isSelected = activeTab == tab
                Button {
                    withAnimation(.spring(response: 0.28, dampingFraction: 0.82)) {
                        activeTab = tab
                    }
                } label: {
                    VStack(spacing: 2.5) {
                        Image(systemName: tab.icon)
                            .font(.system(size: 11.5, weight: isSelected ? .semibold : .medium))
                        Text(tab.rawValue)
                            .font(.system(size: 9.5, weight: isSelected ? .semibold : .medium))
                    }
                    .foregroundStyle(isSelected ? Color.primary : Color.secondary)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 5.5)
                    .background {
                        if isSelected {
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(colorScheme == .dark ? Color.white.opacity(0.13) : Color.white)
                                .shadow(color: .black.opacity(colorScheme == .dark ? 0.25 : 0.08), radius: 2, x: 0, y: 1)
                                .matchedGeometryEffect(id: "ActiveTabHighlight", in: namespace)
                        }
                    }
                }
                .buttonStyle(.plain)
            }
        }
        .padding(3)
        .background(
            Color.primary.opacity(colorScheme == .dark ? 0.06 : 0.05),
            in: RoundedRectangle(cornerRadius: 10, style: .continuous)
        )
    }
}

// MARK: - Reusable Modern Settings Card & Controls

private struct ModernSettingsCard<Content: View>: View {
    let title: String?
    let systemImage: String?
    let iconColor: Color
    @ViewBuilder let content: () -> Content

    @Environment(\.colorScheme) private var colorScheme

    init(
        _ title: String? = nil,
        systemImage: String? = nil,
        iconColor: Color = .secondary,
        @ViewBuilder content: @escaping () -> Content
    ) {
        self.title = title
        self.systemImage = systemImage
        self.iconColor = iconColor
        self.content = content
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let title {
                HStack(spacing: 5) {
                    if let systemImage {
                        Image(systemName: systemImage)
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(iconColor)
                    }
                    Text(title)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .textCase(.uppercase)
                }
            }

            content()
        }
        .padding(11)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            Color.primary.opacity(colorScheme == .dark ? 0.055 : 0.038),
            in: RoundedRectangle(cornerRadius: 12, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Color.primary.opacity(colorScheme == .dark ? 0.10 : 0.075), lineWidth: 0.5)
        )
    }
}

private struct ModernStepperRow: View {
    let title: String
    let valueText: String
    let accent: Color
    let canDecrement: Bool
    let canIncrement: Bool
    let onDecrement: () -> Void
    let onIncrement: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            Text(title)
                .font(.system(size: 12, weight: .regular))
                .foregroundStyle(.primary.opacity(0.9))
                .lineLimit(1)

            Spacer(minLength: 4)

            HStack(spacing: 4) {
                Button(action: onDecrement) {
                    Image(systemName: "minus")
                        .font(.system(size: 9.5, weight: .bold))
                        .frame(width: 22, height: 22)
                        .background(Color.primary.opacity(0.06), in: Circle())
                        .foregroundStyle(canDecrement ? .primary : .tertiary)
                }
                .buttonStyle(.plain)
                .disabled(!canDecrement)

                Text(valueText)
                    .font(.system(size: 11.5, weight: .semibold, design: .rounded).monospacedDigit())
                    .foregroundStyle(accent)
                    .frame(minWidth: 44)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 3)
                    .background(accent.opacity(0.11), in: Capsule())

                Button(action: onIncrement) {
                    Image(systemName: "plus")
                        .font(.system(size: 9.5, weight: .bold))
                        .frame(width: 22, height: 22)
                        .background(Color.primary.opacity(0.06), in: Circle())
                        .foregroundStyle(canIncrement ? .primary : .tertiary)
                }
                .buttonStyle(.plain)
                .disabled(!canIncrement)
            }
        }
    }
}

private struct PresetChipButton: View {
    let title: String
    let isSelected: Bool
    let tint: Color
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 10.5, weight: .semibold, design: .rounded).monospacedDigit())
                .padding(.horizontal, 8)
                .padding(.vertical, 3.5)
                .background(
                    isSelected ? tint.opacity(0.22) : Color.primary.opacity(0.055),
                    in: Capsule()
                )
                .overlay(
                    Capsule()
                        .strokeBorder(isSelected ? tint.opacity(0.65) : Color.clear, lineWidth: 1)
                )
                .foregroundStyle(isSelected ? tint : .secondary)
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Timer & Sounds Tab

private struct TimerAndSoundsTab: View {
    @ObservedObject var coordinator: SessionCoordinator
    @ObservedObject var player: TBPlayer
    private let minStr = NSLocalizedString("IntervalsView.min", comment: "min")

    var body: some View {
        ModernSettingsCard("Intervals", systemImage: "clock.fill", iconColor: TBDesign.focusAccent) {
            VStack(spacing: 8) {
                ModernStepperRow(
                    title: NSLocalizedString("IntervalsView.workIntervalLength.label", comment: "Work interval"),
                    valueText: String.localizedStringWithFormat(minStr, coordinator.workIntervalLength),
                    accent: TBDesign.focusAccent,
                    canDecrement: coordinator.workIntervalLength > 1,
                    canIncrement: coordinator.workIntervalLength < 90,
                    onDecrement: {
                        coordinator.workIntervalLength = max(1, coordinator.workIntervalLength - 1)
                        coordinator.syncWidgets(reloadTimelines: true)
                    },
                    onIncrement: {
                        coordinator.workIntervalLength = min(90, coordinator.workIntervalLength + 1)
                        coordinator.syncWidgets(reloadTimelines: true)
                    }
                )

                Divider().opacity(0.4)

                ModernStepperRow(
                    title: NSLocalizedString("IntervalsView.shortRestIntervalLength.label", comment: "Short rest"),
                    valueText: String.localizedStringWithFormat(minStr, coordinator.shortRestIntervalLength),
                    accent: TBDesign.shortBreakAccent,
                    canDecrement: coordinator.shortRestIntervalLength > 1,
                    canIncrement: coordinator.shortRestIntervalLength < 60,
                    onDecrement: {
                        coordinator.shortRestIntervalLength = max(1, coordinator.shortRestIntervalLength - 1)
                        coordinator.syncWidgets(reloadTimelines: true)
                    },
                    onIncrement: {
                        coordinator.shortRestIntervalLength = min(60, coordinator.shortRestIntervalLength + 1)
                        coordinator.syncWidgets(reloadTimelines: true)
                    }
                )

                Divider().opacity(0.4)

                ModernStepperRow(
                    title: NSLocalizedString("IntervalsView.longRestIntervalLength.label", comment: "Long rest"),
                    valueText: String.localizedStringWithFormat(minStr, coordinator.longRestIntervalLength),
                    accent: TBDesign.longBreakAccent,
                    canDecrement: coordinator.longRestIntervalLength > 1,
                    canIncrement: coordinator.longRestIntervalLength < 60,
                    onDecrement: {
                        coordinator.longRestIntervalLength = max(1, coordinator.longRestIntervalLength - 1)
                        coordinator.syncWidgets(reloadTimelines: true)
                    },
                    onIncrement: {
                        coordinator.longRestIntervalLength = min(60, coordinator.longRestIntervalLength + 1)
                        coordinator.syncWidgets(reloadTimelines: true)
                    }
                )

                Divider().opacity(0.4)

                ModernStepperRow(
                    title: NSLocalizedString("IntervalsView.workIntervalsInSet.label", comment: "Intervals in set"),
                    valueText: "\(coordinator.workIntervalsInSet)",
                    accent: .orange,
                    canDecrement: coordinator.workIntervalsInSet > 1,
                    canIncrement: coordinator.workIntervalsInSet < 10,
                    onDecrement: {
                        coordinator.workIntervalsInSet = max(1, coordinator.workIntervalsInSet - 1)
                        coordinator.syncWidgets(reloadTimelines: true)
                    },
                    onIncrement: {
                        coordinator.workIntervalsInSet = min(10, coordinator.workIntervalsInSet + 1)
                        coordinator.syncWidgets(reloadTimelines: true)
                    }
                )
            }
        }

        ModernSettingsCard("Sounds", systemImage: "speaker.wave.2.fill", iconColor: .accentColor) {
            VStack(spacing: 8) {
                VolumeRow(
                    title: NSLocalizedString("SoundsView.isWindupEnabled.label", comment: "Windup"),
                    volume: $player.windupVolume
                )
                VolumeRow(
                    title: NSLocalizedString("SoundsView.isDingEnabled.label", comment: "Ding"),
                    volume: $player.dingVolume
                )
                VolumeRow(
                    title: NSLocalizedString("SoundsView.isTickingEnabled.label", comment: "Ticking"),
                    volume: $player.tickingVolume
                )
            }
        }
    }
}

private struct VolumeRow: View {
    let title: String
    @Binding var volume: Double

    private var isMuted: Bool {
        volume < 0.02
    }

    var body: some View {
        HStack(spacing: 8) {
            Button {
                volume = isMuted ? 1.0 : 0.0
            } label: {
                Image(systemName: isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                    .font(.system(size: 11))
                    .foregroundStyle(isMuted ? .secondary : TBDesign.focusAccent)
                    .frame(width: 16)
            }
            .buttonStyle(.plain)
            .help(isMuted ? "Unmute \(title)" : "Mute \(title)")

            Text(title)
                .font(.system(size: 11.5))
                .frame(width: 54, alignment: .leading)

            Slider(value: $volume, in: 0 ... 2)
                .controlSize(.small)
                .tint(TBDesign.focusAccent)
                .gesture(TapGesture(count: 2).onEnded {
                    volume = 1.0
                })

            Text(isMuted ? "Off" : "\(Int((volume * 100).rounded()))%")
                .font(.system(size: 10.5, weight: .medium).monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(width: 34, alignment: .trailing)
        }
    }
}

// MARK: - Habits Tab (Eye Rest & Full-Screen Whitelist)

private struct HabitsTab: View {
    @ObservedObject var habitScheduler: HabitReminderScheduler
    @ObservedObject var fullScreenWhitelist: FullScreenWhitelistManager

    var body: some View {
        // Eye Rest Card
        ModernSettingsCard {
            VStack(alignment: .leading, spacing: 9) {
                Toggle(isOn: Binding(
                    get: { habitScheduler.eyeRestEnabled },
                    set: { habitScheduler.setEyeRestEnabled($0) }
                )) {
                    Label("Eye Rest (20-20-20)", systemImage: "eye.fill")
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(.primary)
                }
                .toggleStyle(.switch)
                .controlSize(.small)

                if habitScheduler.eyeRestEnabled {
                    Divider().opacity(0.4)

                    ModernStepperRow(
                        title: "Reminder Interval",
                        valueText: "\(habitScheduler.eyeRestIntervalMinutes) min",
                        accent: .teal,
                        canDecrement: habitScheduler.eyeRestIntervalMinutes > 5,
                        canIncrement: habitScheduler.eyeRestIntervalMinutes < 120,
                        onDecrement: {
                            habitScheduler.updateEyeRestInterval(minutes: max(5, habitScheduler.eyeRestIntervalMinutes - 5))
                        },
                        onIncrement: {
                            habitScheduler.updateEyeRestInterval(minutes: min(120, habitScheduler.eyeRestIntervalMinutes + 5))
                        }
                    )

                    // Short Break Row
                    VStack(alignment: .leading, spacing: 5) {
                        HStack {
                            Text("Short Break")
                                .font(.system(size: 11.5, weight: .medium))
                            Spacer()
                            Text("\(habitScheduler.eyeRestDurationSeconds)s")
                                .font(.system(size: 11, weight: .semibold).monospacedDigit())
                                .foregroundStyle(.teal)
                            Button("-10s") { habitScheduler.adjustDefaultEyeRestDuration(by: -10) }
                                .controlSize(.mini)
                            Button("+10s") { habitScheduler.adjustDefaultEyeRestDuration(by: 10) }
                                .controlSize(.mini)
                        }

                        HStack(spacing: 5) {
                            ForEach(HabitReminderScheduler.eyeRestDurationPresets, id: \.self) { preset in
                                PresetChipButton(
                                    title: "\(preset)s",
                                    isSelected: habitScheduler.eyeRestDurationSeconds == preset,
                                    tint: .teal
                                ) {
                                    habitScheduler.setDefaultEyeRestDuration(preset)
                                }
                            }
                            Spacer()
                            Button {
                                TBStatusItem.shared.closePopover(nil)
                                habitScheduler.triggerEyeRestNow(kind: .shortBreak)
                            } label: {
                                Label("Preview", systemImage: "play.fill")
                                    .font(.system(size: 10.5, weight: .medium))
                            }
                            .controlSize(.mini)
                        }
                    }

                    Divider().opacity(0.4)

                    // Long Break Row
                    VStack(alignment: .leading, spacing: 5) {
                        ModernStepperRow(
                            title: "Long Break",
                            valueText: "\(habitScheduler.eyeRestLongBreakDurationMinutes) min",
                            accent: .indigo,
                            canDecrement: habitScheduler.eyeRestLongBreakDurationMinutes > HabitReminderScheduler.eyeRestLongBreakDurationBoundsMinutes.lowerBound,
                            canIncrement: habitScheduler.eyeRestLongBreakDurationMinutes < HabitReminderScheduler.eyeRestLongBreakDurationBoundsMinutes.upperBound,
                            onDecrement: {
                                habitScheduler.setDefaultEyeRestLongBreakDuration(minutes: habitScheduler.eyeRestLongBreakDurationMinutes - 1)
                            },
                            onIncrement: {
                                habitScheduler.setDefaultEyeRestLongBreakDuration(minutes: habitScheduler.eyeRestLongBreakDurationMinutes + 1)
                            }
                        )

                        HStack(spacing: 5) {
                            ForEach(HabitReminderScheduler.eyeRestLongBreakDurationPresetsMinutes, id: \.self) { preset in
                                PresetChipButton(
                                    title: "\(preset)m",
                                    isSelected: habitScheduler.eyeRestLongBreakDurationMinutes == preset,
                                    tint: .indigo
                                ) {
                                    habitScheduler.setDefaultEyeRestLongBreakDuration(minutes: preset)
                                }
                            }
                            Spacer()
                            Button {
                                TBStatusItem.shared.closePopover(nil)
                                habitScheduler.triggerEyeRestNow(kind: .longBreak)
                            } label: {
                                Label("Preview", systemImage: "play.fill")
                                    .font(.system(size: 10.5, weight: .medium))
                            }
                            .controlSize(.mini)
                        }
                    }

                    Divider().opacity(0.4)

                    ModernStepperRow(
                        title: "Intervals in Set",
                        valueText: "\(habitScheduler.eyeRestIntervalsInSet)",
                        accent: .indigo,
                        canDecrement: habitScheduler.eyeRestIntervalsInSet > HabitReminderScheduler.eyeRestIntervalsInSetBounds.lowerBound,
                        canIncrement: habitScheduler.eyeRestIntervalsInSet < HabitReminderScheduler.eyeRestIntervalsInSetBounds.upperBound,
                        onDecrement: {
                            habitScheduler.updateEyeRestIntervalsInSet(habitScheduler.eyeRestIntervalsInSet - 1)
                        },
                        onIncrement: {
                            habitScheduler.updateEyeRestIntervalsInSet(habitScheduler.eyeRestIntervalsInSet + 1)
                        }
                    )

                    HStack {
                        Text("Next: \(habitScheduler.nextEyeRestBreakKind.shortLabel) (\(habitScheduler.eyeRestCycleIndex)/\(max(1, habitScheduler.eyeRestIntervalsInSet)))")
                            .font(.system(size: 10.5, weight: .medium).monospacedDigit())
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button("Reset Set") {
                            habitScheduler.resetEyeRestCycle()
                        }
                        .controlSize(.mini)
                        .disabled(habitScheduler.consecutiveEyeRestIntervals == 0)
                    }

                    Text("Automatically paused during Pomodoro breaks & final 2 min of focus.")
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                }
            }
        }

        // Full-Screen App Whitelist Card
        ModernSettingsCard {
            VStack(alignment: .leading, spacing: 8) {
                Toggle(isOn: $fullScreenWhitelist.isEnabled) {
                    Label("Full-Screen Whitelist", systemImage: "macwindow.on.rectangle")
                        .font(.system(size: 12.5, weight: .semibold))
                }
                .toggleStyle(.switch)
                .controlSize(.small)

                Text("Pause eye rest & reminders while selected apps are in full screen.")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)

                if fullScreenWhitelist.isEnabled {
                    HStack(spacing: 6) {
                        Button {
                            fullScreenWhitelist.presentAddAppPanel()
                        } label: {
                            Label("Add App…", systemImage: "plus")
                                .font(.system(size: 11, weight: .medium))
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
                                .font(.system(size: 11, weight: .medium))
                        }
                        .controlSize(.small)

                        Spacer()
                    }

                    if fullScreenWhitelist.apps.isEmpty {
                        Text("No apps whitelisted yet.")
                            .font(.system(size: 10.5))
                            .foregroundStyle(.tertiary)
                            .padding(.vertical, 2)
                    } else {
                        VStack(spacing: 4) {
                            ForEach(fullScreenWhitelist.apps) { app in
                                HStack(spacing: 7) {
                                    if let icon = fullScreenWhitelist.icon(for: app) {
                                        Image(nsImage: icon)
                                            .resizable()
                                            .frame(width: 17, height: 17)
                                    } else {
                                        Image(systemName: "app")
                                            .font(.caption)
                                            .frame(width: 17, height: 17)
                                    }

                                    Text(app.displayName)
                                        .font(.system(size: 11.5, weight: .medium))
                                        .lineLimit(1)
                                        .truncationMode(.tail)

                                    if fullScreenWhitelist.activeSuppressedAppName == app.displayName {
                                        Text("Active")
                                            .font(.system(size: 9, weight: .semibold))
                                            .padding(.horizontal, 5)
                                            .padding(.vertical, 1.5)
                                            .background(Color.teal.opacity(0.18), in: Capsule())
                                            .foregroundStyle(.teal)
                                    }

                                    Spacer()

                                    Button {
                                        fullScreenWhitelist.remove(app)
                                    } label: {
                                        Image(systemName: "xmark.circle.fill")
                                            .font(.system(size: 12))
                                            .foregroundStyle(.secondary)
                                    }
                                    .buttonStyle(.plain)
                                    .help("Remove \(app.displayName) from whitelist")
                                }
                                .padding(.horizontal, 7)
                                .padding(.vertical, 5)
                                .background(
                                    Color.primary.opacity(0.045),
                                    in: RoundedRectangle(cornerRadius: 7, style: .continuous)
                                )
                            }
                        }
                    }
                }
            }
        }
    }
}

// MARK: - Integrations Tab (Focus Shortcuts & Doom Emacs Org-Mode)

private struct IntegrationsTab: View {
    @ObservedObject var focusBridge: FocusShortcutBridge
    @ObservedObject var emacsBridge: EmacsClockBridge

    var body: some View {
        ModernSettingsCard {
            VStack(alignment: .leading, spacing: 8) {
                Toggle(isOn: $focusBridge.isEnabled) {
                    Label("Focus Mode (Shortcuts)", systemImage: "moon.fill")
                        .font(.system(size: 12.5, weight: .semibold))
                }
                .toggleStyle(.switch)
                .controlSize(.small)

                VStack(spacing: 6) {
                    HStack {
                        Text("Start")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(.secondary)
                            .frame(width: 38, alignment: .leading)
                        TextField("Start Focus", text: $focusBridge.startShortcutName)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 11.5))
                    }

                    HStack {
                        Text("Stop")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(.secondary)
                            .frame(width: 38, alignment: .leading)
                        TextField("Stop Focus", text: $focusBridge.stopShortcutName)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 11.5))
                    }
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
                    StatusBadge(text: focusBridge.lastStatus, succeeded: focusBridge.lastRunSucceeded)
                }
            }
        }

        ModernSettingsCard {
            VStack(alignment: .leading, spacing: 8) {
                Toggle(isOn: $emacsBridge.isEnabled) {
                    Label("Emacs Org Clock", systemImage: "terminal.fill")
                        .font(.system(size: 12.5, weight: .semibold))
                }
                .toggleStyle(.switch)
                .controlSize(.small)

                VStack(alignment: .leading, spacing: 3) {
                    Text("emacsclient path")
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(.secondary)
                    TextField("/opt/homebrew/bin/emacsclient", text: $emacsBridge.emacsClientPath)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 11).monospaced())
                }

                VStack(alignment: .leading, spacing: 3) {
                    Text("Org Task ID (blank uses org-clock-in-last)")
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(.secondary)
                    TextField("UUID or leave blank", text: $emacsBridge.orgTaskId)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 11).monospaced())
                }

                HStack(spacing: 6) {
                    Button("Ping Daemon") {
                        emacsBridge.testConnection()
                    }
                    .controlSize(.mini)
                    Spacer()
                    StatusBadge(text: emacsBridge.lastStatus, succeeded: emacsBridge.lastRunSucceeded)
                }
            }
        }
    }
}

private struct StatusBadge: View {
    let text: String
    let succeeded: Bool?

    var body: some View {
        HStack(spacing: 4) {
            if let succeeded {
                Circle()
                    .fill(succeeded ? Color.green : Color.orange)
                    .frame(width: 6, height: 6)
            }
            Text(text)
                .font(.system(size: 10.5, weight: .medium))
                .lineLimit(1)
                .truncationMode(.tail)
                .foregroundStyle(color)
        }
        .padding(.horizontal, 7)
        .padding(.vertical, 2.5)
        .background(color.opacity(0.11), in: Capsule())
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
        HStack(spacing: 8) {
            MiniStatTile(
                label: "Today",
                value: SessionStatsStore.formatFocusDuration(store.todaySummary.totalSeconds),
                icon: "sun.max.fill",
                tint: TBDesign.focusAccent
            )
            MiniStatTile(
                label: "7 Days",
                value: SessionStatsStore.formatFocusDuration(store.last7DaysFocusSeconds),
                icon: "calendar",
                tint: .teal
            )
            MiniStatTile(
                label: "Streak",
                value: "\(store.currentStreakDays)d",
                icon: "flame.fill",
                tint: .orange
            )
        }

        ModernSettingsCard("Activity (16 Weeks)", systemImage: "square.grid.3x3.fill", iconColor: .green) {
            HeatmapView(
                store: store,
                weeks: 16,
                cellSize: 11,
                cellSpacing: 3,
                showWeekdayLabels: true
            )
        }

        HStack {
            Label("\(store.totalCompletedSessions) completed total", systemImage: "checkmark.circle.fill")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.secondary)
            Spacer()
            Button {
                onOpenFullWindow()
            } label: {
                Label("Full Stats", systemImage: "arrow.up.right.square")
                    .font(.system(size: 11.5, weight: .semibold))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(TBDesign.focusAccent.opacity(0.15), in: Capsule())
                    .foregroundStyle(TBDesign.focusAccent)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 2)
    }
}

private struct MiniStatTile: View {
    let label: String
    let value: String
    let icon: String
    let tint: Color

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 4) {
                Image(systemName: icon)
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(tint)
                Text(label)
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.secondary)
            }
            Text(value)
                .font(.system(size: 15, weight: .semibold, design: .rounded).monospacedDigit())
                .foregroundStyle(.primary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(
            Color.primary.opacity(colorScheme == .dark ? 0.055 : 0.038),
            in: RoundedRectangle(cornerRadius: 11, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .strokeBorder(Color.primary.opacity(colorScheme == .dark ? 0.10 : 0.075), lineWidth: 0.5)
        )
    }
}

// MARK: - General Settings Tab

private struct GeneralSettingsTab: View {
    @ObservedObject var coordinator: SessionCoordinator
    @ObservedObject private var launchAtLogin = LaunchAtLogin.observable
    @State private var copiedCommand: String?

    private let urlCommands = [
        "tomatobar://startstop",
        "tomatobar://start",
        "tomatobar://stop",
        "tomatobar://skipbreak",
        "tomatobar://eyerest",
        "tomatobar://stats",
    ]

    var body: some View {
        ModernSettingsCard("Preferences", systemImage: "slider.horizontal.3", iconColor: TBDesign.focusAccent) {
            VStack(spacing: 9) {
                KeyboardShortcuts.Recorder(for: .startStopTimer) {
                    Text(NSLocalizedString("SettingsView.shortcut.label", comment: "Shortcut label"))
                        .font(.system(size: 12))
                        .frame(maxWidth: .infinity, alignment: .leading)
                }

                Divider().opacity(0.4)

                Toggle(isOn: $coordinator.stopAfterBreak) {
                    Text(NSLocalizedString("SettingsView.stopAfterBreak.label", comment: "Stop after break"))
                        .font(.system(size: 12))
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .toggleStyle(.switch)
                .controlSize(.small)

                Toggle(isOn: $coordinator.showTimerInMenuBar) {
                    Text(NSLocalizedString("SettingsView.showTimerInMenuBar.label", comment: "Show timer in menu bar"))
                        .font(.system(size: 12))
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .toggleStyle(.switch)
                .controlSize(.small)
                .onChange(of: coordinator.showTimerInMenuBar) { _ in
                    coordinator.refreshStatusBar()
                }

                Toggle(isOn: $launchAtLogin.isEnabled) {
                    Text(NSLocalizedString("SettingsView.launchAtLogin.label", comment: "Launch at login"))
                        .font(.system(size: 12))
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .toggleStyle(.switch)
                .controlSize(.small)
            }
        }

        ModernSettingsCard("Widgets & Control Center", systemImage: "square.grid.2x2.fill", iconColor: .teal) {
            HStack(spacing: 8) {
                Text("Desktop & Control Center widgets sync automatically.")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                Spacer(minLength: 4)

                Button {
                    coordinator.syncWidgets(reloadTimelines: true)
                } label: {
                    Label("Sync", systemImage: "arrow.triangle.2.circlepath")
                        .font(.system(size: 11, weight: .semibold))
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4.5)
                        .background(Color.teal.opacity(0.15), in: Capsule())
                        .foregroundStyle(.teal)
                }
                .buttonStyle(.plain)
            }
        }

        ModernSettingsCard("URL Automation (Click to Copy)", systemImage: "link", iconColor: .secondary) {
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 5) {
                ForEach(urlCommands, id: \.self) { command in
                    let isCopied = copiedCommand == command
                    Button {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(command, forType: .string)
                        copiedCommand = command
                        DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) {
                            if copiedCommand == command {
                                copiedCommand = nil
                            }
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Text(isCopied ? "Copied!" : command.replacingOccurrences(of: "tomatobar://", with: "://"))
                                .font(.system(size: 10.5, weight: .medium).monospaced())
                                .lineLimit(1)
                            Spacer(minLength: 0)
                            Image(systemName: isCopied ? "checkmark" : "doc.on.doc")
                                .font(.system(size: 9))
                        }
                        .foregroundStyle(isCopied ? .green : .secondary)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 4.5)
                        .background(
                            (isCopied ? Color.green : Color.primary).opacity(isCopied ? 0.14 : 0.045),
                            in: RoundedRectangle(cornerRadius: 6, style: .continuous)
                        )
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }
}
