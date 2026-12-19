import AppIntents
import SwiftUI
import WidgetKit

struct TomatoBarWidgetEntry: TimelineEntry {
    let date: Date
    let snapshot: TomatoBarWidgetSnapshot
    let isPlaceholder: Bool
}

struct TomatoBarTimelineProvider: TimelineProvider {
    func placeholder(in _: Context) -> TomatoBarWidgetEntry {
        let now = Date()
        return TomatoBarWidgetEntry(
            date: now,
            snapshot: .placeholder(now: now),
            isPlaceholder: true
        )
    }

    func getSnapshot(in context: Context, completion: @escaping (TomatoBarWidgetEntry) -> Void) {
        let now = Date()
        if context.isPreview {
            completion(
                TomatoBarWidgetEntry(
                    date: now,
                    snapshot: .placeholder(now: now),
                    isPlaceholder: true
                )
            )
            return
        }
        let snapshot = TomatoBarSharedStore.loadSnapshot()
        completion(TomatoBarWidgetEntry(date: now, snapshot: snapshot, isPlaceholder: false))
    }

    func getTimeline(in _: Context, completion: @escaping (Timeline<TomatoBarWidgetEntry>) -> Void) {
        let now = Date()
        let snapshot = TomatoBarSharedStore.loadSnapshot()
        var entries: [TomatoBarWidgetEntry] = [
            TomatoBarWidgetEntry(date: now, snapshot: snapshot, isPlaceholder: false),
        ]

        if snapshot.effectivePhase(at: now).isActive, let deadline = snapshot.deadline, deadline > now {
            let totalRemaining = deadline.timeIntervalSince(now)
            let stepSeconds = max(60.0, ceil(totalRemaining / 24.0))
            var cursor = now.addingTimeInterval(stepSeconds)
            var count = 0
            while cursor < deadline && count < 24 {
                entries.append(
                    TomatoBarWidgetEntry(date: cursor, snapshot: snapshot, isPlaceholder: false)
                )
                cursor = cursor.addingTimeInterval(stepSeconds)
                count += 1
            }
            entries.append(
                TomatoBarWidgetEntry(
                    date: deadline.addingTimeInterval(1),
                    snapshot: snapshot,
                    isPlaceholder: false
                )
            )
        }

        if snapshot.eyeRestEnabled,
           let nextEyeRest = snapshot.nextEyeRestDate,
           nextEyeRest > now,
           nextEyeRest.timeIntervalSince(now) <= 3600 {
            entries.append(
                TomatoBarWidgetEntry(
                    date: nextEyeRest,
                    snapshot: snapshot,
                    isPlaceholder: false
                )
            )
        }

        let sortedEntries = entries.sorted { $0.date < $1.date }
        let calendar = Calendar.current
        let nextMidnight = calendar.nextDate(
            after: now,
            matching: DateComponents(hour: 0, minute: 0, second: 5),
            matchingPolicy: .nextTime
        ) ?? now.addingTimeInterval(3600)

        let refreshDate: Date
        if let deadline = snapshot.deadline, deadline > now {
            refreshDate = min(deadline.addingTimeInterval(2), nextMidnight)
        } else {
            refreshDate = min(now.addingTimeInterval(15 * 60), nextMidnight)
        }

        completion(Timeline(entries: sortedEntries, policy: .after(refreshDate)))
    }
}

struct TomatoBarTimerWidget: Widget {
    let kind: String = TomatoBarSharedConfig.timerWidgetKind

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: TomatoBarTimelineProvider()) { entry in
            TomatoBarWidgetRootView(entry: entry)
        }
        .configurationDisplayName("TomatoBar Pomodoro")
        .description("Live Pomodoro countdown, interactive controls, eye-rest status, and focus heatmap.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    }
}

// MARK: - Root Widget View

private struct TomatoBarWidgetRootView: View {
    let entry: TomatoBarWidgetEntry

    @Environment(\.widgetFamily) private var family
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        Group {
            switch family {
            case .systemSmall:
                SmallPomodoroWidgetView(entry: entry)
            case .systemMedium:
                MediumPomodoroWidgetView(entry: entry)
            case .systemLarge:
                LargePomodoroWidgetView(entry: entry)
            default:
                MediumPomodoroWidgetView(entry: entry)
            }
        }
        .modifier(WidgetContainerBackgroundModifier(phase: entry.snapshot.effectivePhase(at: entry.date), colorScheme: colorScheme))
    }
}

private struct WidgetContainerBackgroundModifier: ViewModifier {
    let phase: SessionPhase
    let colorScheme: ColorScheme

    func body(content: Content) -> some View {
        if #available(macOS 14.0, *) {
            content
                .containerBackground(for: .widget) {
                    backgroundGradient
                }
        } else {
            content
                .padding(14)
                .background(backgroundGradient)
        }
    }

    private var backgroundGradient: some View {
        let accent = WidgetTheme.accent(for: phase)
        return ZStack {
            if colorScheme == .dark {
                LinearGradient(
                    colors: [
                        Color(red: 0.11, green: 0.11, blue: 0.13),
                        Color(red: 0.08, green: 0.08, blue: 0.10),
                    ],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
                RadialGradient(
                    colors: [accent.opacity(phase.isActive ? 0.20 : 0.10), .clear],
                    center: .topLeading,
                    startRadius: 8,
                    endRadius: 220
                )
            } else {
                LinearGradient(
                    colors: [
                        Color(red: 0.99, green: 0.99, blue: 1.0),
                        Color(red: 0.95, green: 0.95, blue: 0.97),
                    ],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
                RadialGradient(
                    colors: [accent.opacity(phase.isActive ? 0.14 : 0.07), .clear],
                    center: .topLeading,
                    startRadius: 8,
                    endRadius: 220
                )
            }
        }
    }
}

// MARK: - Small Widget

private struct SmallPomodoroWidgetView: View {
    let entry: TomatoBarWidgetEntry

    private var phase: SessionPhase {
        entry.snapshot.effectivePhase(at: entry.date)
    }

    private var accent: Color {
        WidgetTheme.accent(for: phase)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            // Top Phase Header
            HStack(spacing: 5) {
                Image(systemName: WidgetTheme.icon(for: phase))
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(accent)
                    .widgetAccentable()

                Text(phase.isActive ? phase.displayName : "TomatoBar")
                    .font(.system(size: 11.5, weight: .semibold, design: .rounded))
                    .foregroundStyle(.primary)
                    .lineLimit(1)

                Spacer(minLength: 2)

                if entry.snapshot.currentStreakDays > 0 {
                    HStack(spacing: 2) {
                        Image(systemName: "flame.fill")
                            .font(.system(size: 9))
                            .foregroundStyle(.orange)
                        Text("\(entry.snapshot.currentStreakDays)d")
                            .font(.system(size: 10, weight: .semibold).monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }
            }

            Spacer(minLength: 0)

            // Center Countdown & Progress
            VStack(alignment: .leading, spacing: 5) {
                LiveCountdownText(entry: entry, fontSize: 30)

                LiveProgressBar(entry: entry, height: 5)

                HStack(spacing: 6) {
                    SetDotsView(snapshot: entry.snapshot, date: entry.date, dotSize: 5)
                    Spacer()
                    Text(TomatoBarWidgetSnapshot.formatFocusDuration(entry.snapshot.todayFocusSeconds))
                        .font(.system(size: 10.5, weight: .medium).monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }

            Spacer(minLength: 0)

            // Bottom Interactive Action
            HStack(spacing: 6) {
                WidgetActionButton(
                    command: .startStop,
                    title: phase.isActive ? "Stop" : "Start",
                    systemImage: phase.isActive ? "stop.fill" : "play.fill",
                    tint: phase.isActive ? .red : WidgetTheme.focusColor,
                    isProminent: true,
                    fullWidth: true
                )

                if phase.isBreak {
                    WidgetIconButton(
                        command: .skipBreak,
                        systemImage: "forward.end.fill",
                        tint: accent
                    )
                }
            }
        }
    }
}

// MARK: - Medium Widget

private struct MediumPomodoroWidgetView: View {
    let entry: TomatoBarWidgetEntry

    private var phase: SessionPhase {
        entry.snapshot.effectivePhase(at: entry.date)
    }

    private var accent: Color {
        WidgetTheme.accent(for: phase)
    }

    var body: some View {
        HStack(spacing: 14) {
            // Left Live Timer Ring & Phase
            VStack(spacing: 8) {
                LiveCircularTimerView(entry: entry, diameter: 86, lineWidth: 7, fontSize: 20)

                HStack(spacing: 5) {
                    Image(systemName: WidgetTheme.icon(for: phase))
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(accent)
                        .widgetAccentable()
                    Text(phase.isActive ? phase.displayName : "Ready")
                        .font(.system(size: 11, weight: .semibold, design: .rounded))
                        .lineLimit(1)
                }

                SetDotsView(snapshot: entry.snapshot, date: entry.date, dotSize: 5)
            }
            .frame(width: 112)

            Divider()
                .opacity(0.35)

            // Right Stats, Eye Rest, and Controls
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    WidgetStatPill(
                        label: "Today",
                        value: TomatoBarWidgetSnapshot.formatFocusDuration(entry.snapshot.todayFocusSeconds),
                        footnote: "\(entry.snapshot.todayCompletedCount) done"
                    )
                    WidgetStatPill(
                        label: "Streak",
                        value: "\(entry.snapshot.currentStreakDays)d",
                        footnote: "7d: \(TomatoBarWidgetSnapshot.formatFocusDuration(entry.snapshot.last7DaysFocusSeconds))"
                    )
                }

                // Eye Rest Status Row
                HStack(spacing: 5) {
                    Image(systemName: entry.snapshot.nextEyeRestIsLong ? "eye.circle" : "eye")
                        .font(.system(size: 10.5))
                        .foregroundStyle(entry.snapshot.nextEyeRestIsLong ? .indigo : .teal)
                    Text(entry.snapshot.eyeRestStatusText(at: entry.date))
                        .font(.system(size: 10.5, weight: .medium).monospacedDigit())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 7, style: .continuous))

                Spacer(minLength: 0)

                // Interactive Buttons
                HStack(spacing: 6) {
                    WidgetActionButton(
                        command: .startStop,
                        title: phase.isActive ? "Stop" : "Start Focus",
                        systemImage: phase.isActive ? "stop.fill" : "play.fill",
                        tint: phase.isActive ? .red : WidgetTheme.focusColor,
                        isProminent: true,
                        fullWidth: true
                    )

                    if phase.isBreak {
                        WidgetActionButton(
                            command: .skipBreak,
                            title: "Skip",
                            systemImage: "forward.end.fill",
                            tint: accent,
                            isProminent: false,
                            fullWidth: false
                        )
                    } else if entry.snapshot.eyeRestEnabled {
                        WidgetIconButton(
                            command: .triggerEyeRest,
                            systemImage: "eye",
                            tint: .teal
                        )
                    }
                }
            }
        }
    }
}

// MARK: - Large Widget (Pomodoro + Stats + 16-Week Heatmap)

private struct LargePomodoroWidgetView: View {
    let entry: TomatoBarWidgetEntry

    private var phase: SessionPhase {
        entry.snapshot.effectivePhase(at: entry.date)
    }

    private var accent: Color {
        WidgetTheme.accent(for: phase)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            // Top Hero Row: Ring + Countdown + Controls
            HStack(spacing: 14) {
                LiveCircularTimerView(entry: entry, diameter: 78, lineWidth: 6.5, fontSize: 18)

                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 6) {
                        Image(systemName: WidgetTheme.icon(for: phase))
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(accent)
                            .widgetAccentable()

                        Text(phase.isActive ? phase.displayName : "TomatoBar")
                            .font(.system(size: 15, weight: .semibold, design: .rounded))

                        if phase.isActive {
                            Text("\(entry.snapshot.currentSetPosition)/\(max(1, entry.snapshot.workIntervalsInSet))")
                                .font(.system(size: 10.5, weight: .semibold).monospacedDigit())
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(accent.opacity(0.18), in: Capsule())
                                .foregroundStyle(accent)
                        }

                        Spacer()
                    }

                    HStack(spacing: 5) {
                        Image(systemName: entry.snapshot.nextEyeRestIsLong ? "eye.circle" : "eye")
                            .font(.system(size: 10.5))
                            .foregroundStyle(entry.snapshot.nextEyeRestIsLong ? .indigo : .teal)
                        Text(entry.snapshot.eyeRestStatusText(at: entry.date))
                            .font(.system(size: 11, weight: .medium).monospacedDigit())
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }

                    HStack(spacing: 6) {
                        WidgetActionButton(
                            command: .startStop,
                            title: phase.isActive ? "Stop" : "Start Focus",
                            systemImage: phase.isActive ? "stop.fill" : "play.fill",
                            tint: phase.isActive ? .red : WidgetTheme.focusColor,
                            isProminent: true,
                            fullWidth: false
                        )

                        if phase.isBreak {
                            WidgetActionButton(
                                command: .skipBreak,
                                title: "Skip",
                                systemImage: "forward.end.fill",
                                tint: accent,
                                isProminent: false,
                                fullWidth: false
                            )
                        } else if entry.snapshot.eyeRestEnabled {
                            WidgetActionButton(
                                command: .triggerEyeRest,
                                title: "Eye Rest",
                                systemImage: "eye",
                                tint: .teal,
                                isProminent: false,
                                fullWidth: false
                            )
                        }

                        Spacer(minLength: 0)

                        WidgetIconButton(
                            command: .openStats,
                            systemImage: "chart.bar.fill",
                            tint: .secondary
                        )
                    }
                }
            }

            // Middle Stats Row
            HStack(spacing: 8) {
                WidgetStatPill(
                    label: "Today",
                    value: TomatoBarWidgetSnapshot.formatFocusDuration(entry.snapshot.todayFocusSeconds),
                    footnote: "\(entry.snapshot.todayCompletedCount) completed"
                )
                WidgetStatPill(
                    label: "7 Days",
                    value: TomatoBarWidgetSnapshot.formatFocusDuration(entry.snapshot.last7DaysFocusSeconds),
                    footnote: "Rolling week"
                )
                WidgetStatPill(
                    label: "Streak",
                    value: "\(entry.snapshot.currentStreakDays)d",
                    footnote: "\(entry.snapshot.totalCompletedSessions) total"
                )
            }

            // Bottom Contribution Heatmap
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("Focus Activity")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.secondary)
                    Spacer()
                    HeatmapLegendView()
                }

                WidgetHeatmapGridView(
                    weeks: entry.snapshot.heatmapWeeks,
                    days: entry.snapshot.heatmapDays
                )
            }
            .padding(10)
            .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
        }
    }
}

// MARK: - Reusable Widget Components

private enum WidgetTheme {
    static let focusColor = Color(red: 0.96, green: 0.34, blue: 0.27)
    static let shortBreakColor = Color(red: 0.14, green: 0.72, blue: 0.64)
    static let longBreakColor = Color(red: 0.42, green: 0.48, blue: 0.96)

    static func accent(for phase: SessionPhase) -> Color {
        switch phase {
        case .focus:
            return focusColor
        case .shortBreak:
            return shortBreakColor
        case .longBreak:
            return longBreakColor
        case .idle:
            return focusColor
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

private struct LiveCountdownText: View {
    let entry: TomatoBarWidgetEntry
    let fontSize: CGFloat

    var body: some View {
        if let interval = entry.snapshot.activeTimerInterval(at: entry.date) {
            Text(timerInterval: interval, countsDown: true)
                .font(.system(size: fontSize, weight: .semibold, design: .rounded).monospacedDigit())
                .foregroundStyle(.primary)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
        } else {
            Text(entry.snapshot.formattedRemaining(at: entry.date))
                .font(.system(size: fontSize, weight: .semibold, design: .rounded).monospacedDigit())
                .foregroundStyle(.primary.opacity(0.85))
                .lineLimit(1)
                .minimumScaleFactor(0.75)
        }
    }
}

private struct LiveProgressBar: View {
    let entry: TomatoBarWidgetEntry
    let height: CGFloat

    private var phase: SessionPhase {
        entry.snapshot.effectivePhase(at: entry.date)
    }

    private var accent: Color {
        WidgetTheme.accent(for: phase)
    }

    var body: some View {
        if let interval = entry.snapshot.activeTimerInterval(at: entry.date) {
            ProgressView(timerInterval: interval, countsDown: true) {
                EmptyView()
            } currentValueLabel: {
                EmptyView()
            }
            .progressViewStyle(.linear)
            .tint(accent)
            .scaleEffect(x: 1, y: max(1, height / 4), anchor: .center)
            .frame(height: height)
        } else {
            Capsule()
                .fill(Color.primary.opacity(0.10))
                .frame(height: height)
        }
    }
}

private struct LiveCircularTimerView: View {
    let entry: TomatoBarWidgetEntry
    let diameter: CGFloat
    let lineWidth: CGFloat
    let fontSize: CGFloat

    private var phase: SessionPhase {
        entry.snapshot.effectivePhase(at: entry.date)
    }

    private var accent: Color {
        WidgetTheme.accent(for: phase)
    }

    var body: some View {
        ZStack {
            if let interval = entry.snapshot.activeTimerInterval(at: entry.date) {
                // Crisp custom ring paired with native live-ticking timer label
                Circle()
                    .stroke(Color.primary.opacity(0.10), lineWidth: lineWidth)
                    .frame(width: diameter, height: diameter)

                Circle()
                    .trim(from: 0, to: CGFloat(max(0.03, 1.0 - entry.snapshot.progress(at: entry.date))))
                    .stroke(
                        accent,
                        style: StrokeStyle(lineWidth: lineWidth, lineCap: .round)
                    )
                    .rotationEffect(.degrees(-90))
                    .frame(width: diameter, height: diameter)
                    .widgetAccentable()

                Text(timerInterval: interval, countsDown: true)
                    .font(.system(size: fontSize, weight: .semibold, design: .rounded).monospacedDigit())
                    .foregroundStyle(.primary)
                    .multilineTextAlignment(.center)
                    .frame(width: diameter - lineWidth * 2 - 4)
                    .minimumScaleFactor(0.65)
                    .lineLimit(1)
            } else {
                Circle()
                    .stroke(Color.primary.opacity(0.11), lineWidth: lineWidth)
                    .frame(width: diameter, height: diameter)

                VStack(spacing: 1) {
                    Text(entry.snapshot.formattedRemaining(at: entry.date))
                        .font(.system(size: fontSize, weight: .semibold, design: .rounded).monospacedDigit())
                        .foregroundStyle(.primary.opacity(0.88))
                        .minimumScaleFactor(0.7)
                        .lineLimit(1)
                    Text("IDLE")
                        .font(.system(size: 8.5, weight: .bold, design: .rounded))
                        .foregroundStyle(.secondary)
                }
            }
        }
        .frame(width: diameter, height: diameter)
    }
}

private struct SetDotsView: View {
    let snapshot: TomatoBarWidgetSnapshot
    let date: Date
    let dotSize: CGFloat

    private var phase: SessionPhase {
        snapshot.effectivePhase(at: date)
    }

    private var accent: Color {
        WidgetTheme.accent(for: phase)
    }

    private var totalDots: Int {
        min(max(1, snapshot.workIntervalsInSet), 6)
    }

    var body: some View {
        HStack(spacing: 3.5) {
            ForEach(0 ..< totalDots, id: \.self) { idx in
                Circle()
                    .fill(dotColor(for: idx))
                    .frame(width: dotSize, height: dotSize)
            }
        }
    }

    private func dotColor(for index: Int) -> Color {
        if index < snapshot.consecutiveWorkIntervals {
            return accent
        }
        if phase == .focus && index == snapshot.consecutiveWorkIntervals {
            return accent.opacity(0.5)
        }
        return Color.primary.opacity(0.16)
    }
}

private struct WidgetStatPill: View {
    let label: String
    let value: String
    let footnote: String

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label)
                .font(.system(size: 9.5, weight: .medium))
                .foregroundStyle(.secondary)
            Text(value)
                .font(.system(size: 14, weight: .semibold, design: .rounded).monospacedDigit())
                .foregroundStyle(.primary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            Text(footnote)
                .font(.system(size: 9, weight: .regular).monospacedDigit())
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(Color.primary.opacity(0.055), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }
}

private struct WidgetActionButton: View {
    let command: TomatoBarWidgetCommand
    let title: String
    let systemImage: String
    let tint: Color
    let isProminent: Bool
    let fullWidth: Bool

    var body: some View {
        if #available(macOS 14.0, *) {
            switch command {
            case .startStop, .startFocus, .stopSession:
                Button(intent: StartStopPomodoroIntent()) { label }
                    .buttonStyle(.plain)
            case .skipBreak:
                Button(intent: SkipBreakIntent()) { label }
                    .buttonStyle(.plain)
            case .triggerEyeRest:
                Button(intent: TriggerEyeRestIntent()) { label }
                    .buttonStyle(.plain)
            case .openStats:
                Button(intent: OpenStatsIntent()) { label }
                    .buttonStyle(.plain)
            }
        } else {
            Link(destination: command.deepLinkURL) {
                label
            }
        }
    }

    private var label: some View {
        HStack(spacing: 4) {
            Image(systemName: systemImage)
                .font(.system(size: 10, weight: .semibold))
            Text(title)
                .font(.system(size: 11, weight: .semibold, design: .rounded))
                .lineLimit(1)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .frame(maxWidth: fullWidth ? .infinity : nil)
        .background(
            isProminent ? tint : tint.opacity(0.16),
            in: Capsule()
        )
        .foregroundStyle(isProminent ? .white : tint)
    }
}

private struct WidgetIconButton: View {
    let command: TomatoBarWidgetCommand
    let systemImage: String
    let tint: Color

    var body: some View {
        if #available(macOS 14.0, *) {
            switch command {
            case .startStop, .startFocus, .stopSession:
                Button(intent: StartStopPomodoroIntent()) { iconLabel }
                    .buttonStyle(.plain)
            case .skipBreak:
                Button(intent: SkipBreakIntent()) { iconLabel }
                    .buttonStyle(.plain)
            case .triggerEyeRest:
                Button(intent: TriggerEyeRestIntent()) { iconLabel }
                    .buttonStyle(.plain)
            case .openStats:
                Button(intent: OpenStatsIntent()) { iconLabel }
                    .buttonStyle(.plain)
            }
        } else {
            Link(destination: command.deepLinkURL) {
                iconLabel
            }
        }
    }

    private var iconLabel: some View {
        Image(systemName: systemImage)
            .font(.system(size: 11, weight: .semibold))
            .frame(width: 26, height: 26)
            .background(tint.opacity(0.15), in: Circle())
            .foregroundStyle(tint)
    }
}

private struct WidgetHeatmapGridView: View {
    let weeks: Int
    let days: [TomatoBarHeatmapDaySnapshot]

    @Environment(\.colorScheme) private var colorScheme

    private var effectiveWeeks: Int {
        max(1, min(weeks, 16))
    }

    var body: some View {
        let totalExpected = effectiveWeeks * 7
        HStack(spacing: 3) {
            ForEach(0 ..< effectiveWeeks, id: \.self) { weekIndex in
                VStack(spacing: 3) {
                    ForEach(0 ..< 7, id: \.self) { dayIndex in
                        let flatIndex = weekIndex * 7 + dayIndex
                        if flatIndex < days.count && flatIndex < totalExpected {
                            let cell = days[flatIndex]
                            if cell.isFuture {
                                RoundedRectangle(cornerRadius: 2.5, style: .continuous)
                                    .fill(Color.clear)
                                    .aspectRatio(1, contentMode: .fit)
                            } else {
                                RoundedRectangle(cornerRadius: 2.5, style: .continuous)
                                    .fill(Self.cellColor(for: cell.intensityLevel, colorScheme: colorScheme))
                                    .aspectRatio(1, contentMode: .fit)
                            }
                        } else {
                            RoundedRectangle(cornerRadius: 2.5, style: .continuous)
                                .fill(Self.cellColor(for: 0, colorScheme: colorScheme))
                                .aspectRatio(1, contentMode: .fit)
                        }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity)
    }

    static func cellColor(for level: Int, colorScheme: ColorScheme) -> Color {
        if colorScheme == .dark {
            switch level {
            case 0: return Color.white.opacity(0.08)
            case 1: return Color(red: 0.09, green: 0.31, blue: 0.19)
            case 2: return Color(red: 0.12, green: 0.48, blue: 0.26)
            case 3: return Color(red: 0.18, green: 0.67, blue: 0.34)
            default: return Color(red: 0.30, green: 0.84, blue: 0.45)
            }
        } else {
            switch level {
            case 0: return Color.black.opacity(0.07)
            case 1: return Color(red: 0.62, green: 0.89, blue: 0.66)
            case 2: return Color(red: 0.25, green: 0.75, blue: 0.39)
            case 3: return Color(red: 0.17, green: 0.60, blue: 0.30)
            default: return Color(red: 0.11, green: 0.43, blue: 0.21)
            }
        }
    }
}

private struct HeatmapLegendView: View {
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        HStack(spacing: 3) {
            Text("Less")
                .font(.system(size: 9))
                .foregroundStyle(.secondary)
            ForEach(0 ..< 5, id: \.self) { level in
                RoundedRectangle(cornerRadius: 2, style: .continuous)
                    .fill(WidgetHeatmapGridView.cellColor(for: level, colorScheme: colorScheme))
                    .frame(width: 8, height: 8)
            }
            Text("More")
                .font(.system(size: 9))
                .foregroundStyle(.secondary)
        }
    }
}
