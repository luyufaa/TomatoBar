import AppKit
import SwiftUI

struct HeatmapView: View {
    @ObservedObject var store: SessionStatsStore
    var weeks: Int = 26
    var cellSize: CGFloat = 11
    var cellSpacing: CGFloat = 3
    var showWeekdayLabels: Bool = true

    @Environment(\.colorScheme) private var colorScheme
    @State private var hoveredPosition: GridPosition?

    private struct GridPosition: Equatable {
        let col: Int
        let row: Int
    }

    private var step: CGFloat {
        cellSize + cellSpacing
    }

    private var leftGutter: CGFloat {
        showWeekdayLabels ? 28 : 0
    }

    private var topHeaderHeight: CGFloat {
        16
    }

    var body: some View {
        let columns = store.heatmapColumns(weeks: weeks)
        let gridWidth = max(0, CGFloat(columns.count) * step - cellSpacing)
        let gridHeight = CGFloat(7) * step - cellSpacing
        let hoveredSummary = hoveredSummary(in: columns)

        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                if let hovered = hoveredSummary {
                    Text(Self.tooltipDateFormatter.string(from: hovered.date))
                        .font(.caption.weight(.semibold))
                    Text("·")
                        .foregroundStyle(.secondary)
                    if hovered.totalSeconds > 0 {
                        Text(SessionStatsStore.formatFocusDuration(hovered.totalSeconds))
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.primary)
                        Text("(\(hovered.completedCount) done\(hovered.abortedCount > 0 ? ", \(hovered.abortedCount) stopped" : ""))")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    } else {
                        Text("No focus logged")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                } else {
                    Text("Hover a day for details")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
            }
            .frame(height: 16)

            ScrollView(.horizontal, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 4) {
                    // Month header labels
                    ZStack(alignment: .topLeading) {
                        ForEach(monthHeaders(for: columns), id: \.col) { item in
                            Text(item.label)
                                .font(.system(size: 9, weight: .medium))
                                .foregroundStyle(.secondary)
                                .offset(x: leftGutter + CGFloat(item.col) * step, y: 0)
                        }
                    }
                    .frame(width: leftGutter + gridWidth, height: topHeaderHeight, alignment: .topLeading)

                    HStack(alignment: .top, spacing: 0) {
                        if showWeekdayLabels {
                            VStack(alignment: .trailing, spacing: 0) {
                                ForEach(0 ..< 7, id: \.self) { row in
                                    Text(weekdayLabel(for: row))
                                        .font(.system(size: 9))
                                        .foregroundStyle(.secondary)
                                        .frame(width: leftGutter - 5, height: cellSize, alignment: .trailing)
                                        .padding(.bottom, row < 6 ? cellSpacing : 0)
                                }
                            }
                            .padding(.trailing, 5)
                        }

                        Canvas { context, _ in
                            let cornerRadius = min(3, cellSize * 0.24)
                            for col in 0 ..< columns.count {
                                for row in 0 ..< 7 {
                                    guard let day = columns[col][row] else { continue }
                                    let rect = CGRect(
                                        x: CGFloat(col) * step,
                                        y: CGFloat(row) * step,
                                        width: cellSize,
                                        height: cellSize
                                    )
                                    let path = Path(roundedRect: rect, cornerRadius: cornerRadius)
                                    context.fill(path, with: .color(color(for: day.intensityLevel)))

                                    if hoveredPosition == GridPosition(col: col, row: row) {
                                        context.stroke(
                                            path,
                                            with: .color(colorScheme == .dark ? .white.opacity(0.9) : .primary.opacity(0.8)),
                                            lineWidth: 1.25
                                        )
                                    }
                                }
                            }
                        }
                        .frame(width: gridWidth, height: gridHeight)
                        .onContinuousHover { phase in
                            switch phase {
                            case .active(let location):
                                let col = Int(floor(location.x / step))
                                let row = Int(floor(location.y / step))
                                let withinCol = col >= 0 && col < columns.count
                                let withinRow = row >= 0 && row < 7
                                let inCellX = location.x - CGFloat(col) * step <= cellSize
                                let inCellY = location.y - CGFloat(row) * step <= cellSize
                                let nextPosition: GridPosition?
                                if withinCol, withinRow, inCellX, inCellY, columns[col][row] != nil {
                                    nextPosition = GridPosition(col: col, row: row)
                                } else {
                                    nextPosition = nil
                                }
                                if hoveredPosition != nextPosition {
                                    hoveredPosition = nextPosition
                                }
                            case .ended:
                                if hoveredPosition != nil {
                                    hoveredPosition = nil
                                }
                            }
                        }
                    }
                }
                .padding(.vertical, 2)
            }

            // Tiered Legend
            HStack(spacing: 4) {
                Spacer()
                Text("Less")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                ForEach(0 ..< 5, id: \.self) { level in
                    RoundedRectangle(cornerRadius: 2, style: .continuous)
                        .fill(color(for: level))
                        .frame(width: 10, height: 10)
                }
                Text("More")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func hoveredSummary(in columns: [[DailyFocusSummary?]]) -> DailyFocusSummary? {
        guard let pos = hoveredPosition,
              pos.col >= 0, pos.col < columns.count,
              pos.row >= 0, pos.row < 7
        else {
            return nil
        }
        return columns[pos.col][pos.row]
    }

    private func weekdayLabel(for row: Int) -> String {
        switch row {
        case 1: return "Mon"
        case 3: return "Wed"
        case 5: return "Fri"
        default: return ""
        }
    }

    private struct MonthHeader {
        let col: Int
        let label: String
    }

    private func monthHeaders(for columns: [[DailyFocusSummary?]]) -> [MonthHeader] {
        let calendar = Calendar.current
        var headers: [MonthHeader] = []
        var lastMonth: Int?
        var lastLabeledCol = -3

        for (col, week) in columns.enumerated() {
            guard let firstDay = week.compactMap({ $0?.date }).first else { continue }
            let month = calendar.component(.month, from: firstDay)
            if month != lastMonth && col - lastLabeledCol >= 2 {
                headers.append(
                    MonthHeader(col: col, label: Self.monthFormatter.string(from: firstDay))
                )
                lastMonth = month
                lastLabeledCol = col
            }
        }
        return headers
    }

    private func color(for level: Int) -> Color {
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

    private static let monthFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "MMM"
        return formatter
    }()

    private static let tooltipDateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .none
        return formatter
    }()
}

// MARK: - Standalone Statistics Window & Dashboard

@MainActor
final class StatsWindowController: NSObject, NSWindowDelegate {
    private var window: NSWindow?

    func show(store: SessionStatsStore) {
        if let existing = window {
            existing.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }

        let dashboard = StatsDashboardView(store: store)
        let hostingController = NSHostingController(rootView: dashboard)

        let newWindow = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 760, height: 500),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        newWindow.title = "TomatoBar Focus Statistics"
        newWindow.minSize = NSSize(width: 620, height: 420)
        newWindow.isReleasedWhenClosed = false
        newWindow.delegate = self
        newWindow.center()
        newWindow.contentViewController = hostingController
        newWindow.makeKeyAndOrderFront(nil)

        NSApp.activate(ignoringOtherApps: true)
        window = newWindow
    }

    func windowWillClose(_ notification: Notification) {
        guard let closedWindow = notification.object as? NSWindow, closedWindow == window else { return }
        closedWindow.delegate = nil
        closedWindow.contentViewController = nil
        window = nil
    }
}

struct StatsDashboardView: View {
    @ObservedObject var store: SessionStatsStore
    @State private var selectedWeeks: Int = 26

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Focus Activity")
                        .font(.title2.weight(.semibold))
                    Text("Completed and aborted Pomodoro sessions stored locally")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Picker("Range", selection: $selectedWeeks) {
                    Text("26 Weeks").tag(26)
                    Text("52 Weeks").tag(52)
                }
                .pickerStyle(.segmented)
                .frame(width: 180)
            }

            HStack(spacing: 12) {
                StatMetricCard(
                    title: "Today",
                    value: SessionStatsStore.formatFocusDuration(store.todaySummary.totalSeconds),
                    subtitle: "\(store.todaySummary.completedCount) completed"
                )
                StatMetricCard(
                    title: "Last 7 Days",
                    value: SessionStatsStore.formatFocusDuration(store.last7DaysFocusSeconds),
                    subtitle: "Rolling week"
                )
                StatMetricCard(
                    title: "Current Streak",
                    value: "\(store.currentStreakDays)d",
                    subtitle: "Active focus days"
                )
                StatMetricCard(
                    title: "All-Time",
                    value: SessionStatsStore.formatFocusDuration(store.totalFocusSeconds),
                    subtitle: "\(store.totalCompletedSessions) pomodoros"
                )
            }

            GroupBox {
                HeatmapView(
                    store: store,
                    weeks: selectedWeeks,
                    cellSize: selectedWeeks == 52 ? 10 : 12,
                    cellSpacing: 3,
                    showWeekdayLabels: true
                )
                .padding(8)
            }

            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("Recent Sessions")
                        .font(.headline)
                    Spacer()
                    Button {
                        NSWorkspace.shared.activateFileViewerSelecting([store.storageURL])
                    } label: {
                        Label("Reveal JSON", systemImage: "folder")
                            .font(.caption)
                    }
                    .buttonStyle(.link)
                }

                if store.recentSessions.isEmpty {
                    Text("No focus sessions recorded yet. Start a Pomodoro to populate your heatmap.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .padding(.vertical, 8)
                } else {
                    List(store.recentSessions) { record in
                        HStack {
                            Image(systemName: record.completed ? "checkmark.circle.fill" : "stop.circle")
                                .foregroundStyle(record.completed ? .green : .orange)
                            Text(Self.sessionDateFormatter.string(from: record.startedAt))
                                .font(.callout.monospacedDigit())
                            if let orgTaskId = record.orgTaskId, !orgTaskId.isEmpty {
                                Text(orgTaskId)
                                    .font(.caption.monospaced())
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                            Spacer()
                            Text(SessionStatsStore.formatFocusDuration(record.durationSeconds))
                                .font(.callout.weight(.medium).monospacedDigit())
                            Text(record.completed ? "Completed" : "Stopped")
                                .font(.caption2)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(
                                    (record.completed ? Color.green : Color.orange).opacity(0.15),
                                    in: Capsule()
                                )
                                .foregroundStyle(record.completed ? .green : .orange)
                        }
                    }
                    .listStyle(.bordered(alternatesRowBackgrounds: true))
                }
            }
        }
        .padding(20)
    }

    private static let sessionDateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        return formatter
    }()
}

private struct StatMetricCard: View {
    let title: String
    let value: String
    let subtitle: String

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.title3.weight(.semibold).monospacedDigit())
            Text(subtitle)
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }
}
