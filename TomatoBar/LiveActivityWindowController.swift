import AppKit
import SwiftUI

enum LiveActivityDisplayMode: String, CaseIterable, Identifiable {
    case activeOnly
    case always
    case off

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .activeOnly:
            return "While Active"
        case .always:
            return "Always"
        case .off:
            return "Off"
        }
    }
}

enum LiveActivityPlacement: String, CaseIterable, Identifiable {
    case topCenter
    case topRight
    case topLeft
    case bottomCenter

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .topCenter:
            return "Top Center"
        case .topRight:
            return "Top Right"
        case .topLeft:
            return "Top Left"
        case .bottomCenter:
            return "Bottom Center"
        }
    }
}

private final class LiveActivityFirstMouseHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for _: NSEvent?) -> Bool {
        true
    }
}

private final class LiveActivityPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

@MainActor
final class LiveActivityViewModel: ObservableObject {
    @Published var isExpanded: Bool = false
    @Published var placement: LiveActivityPlacement = .topCenter
}

@MainActor
final class LiveActivityWindowController {
    private static let compactWindowSize = NSSize(width: 230, height: 50)
    private static let expandedWindowSize = NSSize(width: 344, height: 168)

    private var panel: LiveActivityPanel?
    private weak var coordinator: SessionCoordinator?
    private let viewModel = LiveActivityViewModel()
    private var screenObserver: NSObjectProtocol?
    private var collapseDebounceWorkItem: DispatchWorkItem?
    private var shrinkFrameWorkItem: DispatchWorkItem?
    private var isTemporarilyDismissedForPhase: SessionPhase?

    deinit {
        if let screenObserver {
            NotificationCenter.default.removeObserver(screenObserver)
        }
    }

    func update(coordinator: SessionCoordinator) {
        self.coordinator = coordinator
        viewModel.placement = coordinator.liveActivityPlacement

        if isTemporarilyDismissedForPhase != coordinator.phase {
            isTemporarilyDismissedForPhase = nil
        }

        let shouldShow = computeShouldShow(coordinator: coordinator)
        if shouldShow {
            ensurePanel(coordinator: coordinator)
            updatePanelFrame(expanded: viewModel.isExpanded, animated: false)
            if let panel, !panel.isVisible {
                panel.alphaValue = 0
                panel.orderFrontRegardless()
                NSAnimationContext.runAnimationGroup { context in
                    context.duration = 0.22
                    context.timingFunction = CAMediaTimingFunction(name: .easeOut)
                    panel.animator().alphaValue = 1
                }
            }
        } else {
            hide(animated: true)
        }
    }

    func setHovering(_ hovering: Bool) {
        collapseDebounceWorkItem?.cancel()
        collapseDebounceWorkItem = nil

        if hovering {
            shrinkFrameWorkItem?.cancel()
            shrinkFrameWorkItem = nil
            updatePanelFrame(expanded: true, animated: false)
            withAnimation(.spring(response: 0.30, dampingFraction: 0.80)) {
                viewModel.isExpanded = true
            }
        } else {
            let work = DispatchWorkItem { [weak self] in
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    withAnimation(.spring(response: 0.28, dampingFraction: 0.84)) {
                        self.viewModel.isExpanded = false
                    }
                    let shrink = DispatchWorkItem { [weak self] in
                        Task { @MainActor [weak self] in
                            guard let self, !self.viewModel.isExpanded else { return }
                            self.updatePanelFrame(expanded: false, animated: false)
                        }
                    }
                    self.shrinkFrameWorkItem = shrink
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.28, execute: shrink)
                }
            }
            collapseDebounceWorkItem = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.16, execute: work)
        }
    }

    func dismissForCurrentPhase() {
        guard let coordinator else { return }
        isTemporarilyDismissedForPhase = coordinator.phase
        hide(animated: true)
    }

    func resetTemporaryDismissal() {
        isTemporarilyDismissedForPhase = nil
        if let coordinator {
            update(coordinator: coordinator)
        }
    }

    func hide(animated: Bool = false) {
        collapseDebounceWorkItem?.cancel()
        collapseDebounceWorkItem = nil
        shrinkFrameWorkItem?.cancel()
        shrinkFrameWorkItem = nil
        viewModel.isExpanded = false

        guard let panel, panel.isVisible else { return }
        if animated {
            NSAnimationContext.runAnimationGroup({ context in
                context.duration = 0.16
                context.timingFunction = CAMediaTimingFunction(name: .easeIn)
                panel.animator().alphaValue = 0
            }, completionHandler: { [weak panel] in
                Task { @MainActor in
                    panel?.orderOut(nil)
                }
            })
        } else {
            panel.orderOut(nil)
        }
    }

    func tearDown() {
        hide(animated: false)
        if let screenObserver {
            NotificationCenter.default.removeObserver(screenObserver)
            self.screenObserver = nil
        }
        panel?.contentView = nil
        panel?.close()
        panel = nil
    }

    // MARK: - Private Helpers

    private func computeShouldShow(coordinator: SessionCoordinator) -> Bool {
        if coordinator.habitScheduler.isEyeRestOverlayActive {
            return false
        }
        if coordinator.fullScreenWhitelist.suppressedFullScreenApp() != nil {
            return false
        }
        if isTemporarilyDismissedForPhase == coordinator.phase {
            return false
        }
        switch coordinator.liveActivityDisplayMode {
        case .off:
            return false
        case .activeOnly:
            return coordinator.phase.isActive
        case .always:
            return true
        }
    }

    private func ensurePanel(coordinator: SessionCoordinator) {
        if panel != nil {
            return
        }

        let initialFrame = targetFrame(expanded: false)
        let newPanel = LiveActivityPanel(
            contentRect: initialFrame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        newPanel.isOpaque = false
        newPanel.backgroundColor = .clear
        newPanel.hasShadow = false
        newPanel.level = .statusBar
        newPanel.hidesOnDeactivate = false
        newPanel.isReleasedWhenClosed = false
        newPanel.ignoresMouseEvents = false
        newPanel.collectionBehavior = [
            .canJoinAllSpaces,
            .fullScreenAuxiliary,
            .stationary,
            .ignoresCycle,
        ]

        let rootView = LiveActivityHUDView(
            coordinator: coordinator,
            habitScheduler: coordinator.habitScheduler,
            statsStore: coordinator.statsStore,
            viewModel: viewModel,
            onHoverChange: { [weak self] hovering in
                self?.setHovering(hovering)
            },
            onDismiss: { [weak self] in
                self?.dismissForCurrentPhase()
            }
        )
        let hostingView = LiveActivityFirstMouseHostingView(rootView: rootView)
        hostingView.frame = NSRect(origin: .zero, size: initialFrame.size)
        hostingView.autoresizingMask = [.width, .height]
        newPanel.contentView = hostingView

        panel = newPanel

        if screenObserver == nil {
            screenObserver = NotificationCenter.default.addObserver(
                forName: NSApplication.didChangeScreenParametersNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    self.updatePanelFrame(expanded: self.viewModel.isExpanded, animated: false)
                }
            }
        }
    }

    private func updatePanelFrame(expanded: Bool, animated: Bool) {
        guard let panel else { return }
        let frame = targetFrame(expanded: expanded)
        guard panel.frame != frame else { return }
        panel.setFrame(frame, display: true, animate: animated)
    }

    private func targetFrame(expanded: Bool) -> NSRect {
        let size = expanded ? Self.expandedWindowSize : Self.compactWindowSize
        let screen = NSScreen.screens.first(where: { $0.frame.origin == .zero })
            ?? NSScreen.main
            ?? NSScreen.screens.first

        guard let screen else {
            return NSRect(origin: NSPoint(x: 400, y: 700), size: size)
        }

        let visible = screen.visibleFrame
        let margin: CGFloat = 12
        let topOffset: CGFloat = 6

        let x: CGFloat
        let y: CGFloat

        switch viewModel.placement {
        case .topCenter:
            x = visible.midX - size.width / 2
            y = visible.maxY - size.height - topOffset
        case .topRight:
            x = visible.maxX - size.width - margin
            y = visible.maxY - size.height - topOffset
        case .topLeft:
            x = visible.minX + margin
            y = visible.maxY - size.height - topOffset
        case .bottomCenter:
            x = visible.midX - size.width / 2
            y = visible.minY + margin
        }

        return NSRect(x: round(x), y: round(y), width: size.width, height: size.height)
    }
}

// MARK: - Dynamic Island-Style SwiftUI Live Activity View

private struct LiveActivityHUDView: View {
    @ObservedObject var coordinator: SessionCoordinator
    @ObservedObject var habitScheduler: HabitReminderScheduler
    @ObservedObject var statsStore: SessionStatsStore
    @ObservedObject var viewModel: LiveActivityViewModel

    let onHoverChange: (Bool) -> Void
    let onDismiss: () -> Void

    private var phaseAccent: Color {
        switch coordinator.phase {
        case .focus:
            return Color(red: 1.0, green: 0.38, blue: 0.30)
        case .shortBreak:
            return Color(red: 0.18, green: 0.82, blue: 0.72)
        case .longBreak:
            return Color(red: 0.50, green: 0.56, blue: 1.0)
        case .idle:
            return Color.white.opacity(0.75)
        }
    }

    private var phaseIcon: String {
        switch coordinator.phase {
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

    private var verticalAlignment: Alignment {
        viewModel.placement == .bottomCenter ? .bottom : .top
    }

    var body: some View {
        ZStack(alignment: verticalAlignment) {
            Color.clear

            Group {
                if viewModel.isExpanded {
                    expandedCard
                        .transition(.asymmetric(
                            insertion: .scale(scale: 0.90, anchor: verticalAlignment == .bottom ? .bottom : .top).combined(with: .opacity),
                            removal: .scale(scale: 0.94, anchor: verticalAlignment == .bottom ? .bottom : .top).combined(with: .opacity)
                        ))
                } else {
                    compactPill
                        .transition(.asymmetric(
                            insertion: .scale(scale: 0.92).combined(with: .opacity),
                            removal: .scale(scale: 0.92).combined(with: .opacity)
                        ))
                }
            }
            .onHover { hovering in
                onHoverChange(hovering)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: verticalAlignment)
    }

    // MARK: - Compact Dynamic Island Pill

    private var compactPill: some View {
        HStack(spacing: 9) {
            ZStack {
                Circle()
                    .stroke(Color.white.opacity(0.16), lineWidth: 2.5)
                    .frame(width: 22, height: 22)

                if coordinator.phase.isActive {
                    Circle()
                        .trim(from: 0, to: CGFloat(max(0.03, 1.0 - progress)))
                        .stroke(phaseAccent, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                        .frame(width: 22, height: 22)
                        .animation(.linear(duration: 0.5), value: progress)
                }

                Image(systemName: phaseIcon)
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(phaseAccent)
            }

            if coordinator.phase.isActive {
                Text(coordinator.timeLeftString.isEmpty ? "00:00" : coordinator.timeLeftString)
                    .font(.system(size: 13.5, weight: .semibold, design: .rounded).monospacedDigit())
                    .foregroundStyle(.white)

                Divider()
                    .frame(height: 12)
                    .overlay(Color.white.opacity(0.18))

                HStack(spacing: 3.5) {
                    ForEach(0 ..< min(setTotal, 6), id: \.self) { index in
                        Circle()
                            .fill(dotColor(for: index))
                            .frame(width: 5, height: 5)
                    }
                }
            } else {
                Text("TomatoBar")
                    .font(.system(size: 12, weight: .medium, design: .rounded))
                    .foregroundStyle(.white.opacity(0.92))

                Text("·")
                    .foregroundStyle(.white.opacity(0.35))

                Text(SessionStatsStore.formatFocusDuration(statsStore.todaySummary.totalSeconds))
                    .font(.system(size: 11.5, weight: .semibold, design: .rounded).monospacedDigit())
                    .foregroundStyle(.white.opacity(0.75))
            }
        }
        .padding(.horizontal, 13)
        .padding(.vertical, 7)
        .background(islandBackground(cornerRadius: 20))
        .shadow(color: .black.opacity(0.36), radius: 10, x: 0, y: 4)
        .padding(.vertical, 6)
    }

    // MARK: - Expanded Live Activity Card

    private var expandedCard: some View {
        VStack(alignment: .leading, spacing: 11) {
            // Header Row
            HStack(spacing: 12) {
                ZStack {
                    Circle()
                        .stroke(Color.white.opacity(0.14), lineWidth: 4)
                        .frame(width: 44, height: 44)

                    if coordinator.phase.isActive {
                        Circle()
                            .trim(from: 0, to: CGFloat(max(0.02, 1.0 - progress)))
                            .stroke(
                                phaseAccent,
                                style: StrokeStyle(lineWidth: 4, lineCap: .round)
                            )
                            .rotationEffect(.degrees(-90))
                            .frame(width: 44, height: 44)
                            .animation(.easeInOut(duration: 0.35), value: progress)
                    }

                    Image(systemName: phaseIcon)
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(phaseAccent)
                }

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(coordinator.phase.isActive ? coordinator.phase.displayName : "Ready to Focus")
                            .font(.system(size: 14, weight: .semibold, design: .rounded))
                            .foregroundStyle(.white)

                        if coordinator.phase.isActive {
                            Text("\(currentSetIndex)/\(setTotal)")
                                .font(.system(size: 10.5, weight: .semibold, design: .rounded).monospacedDigit())
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(phaseAccent.opacity(0.24), in: Capsule())
                                .foregroundStyle(phaseAccent)
                        }
                    }

                    HStack(spacing: 6) {
                        Text("Today \(SessionStatsStore.formatFocusDuration(statsStore.todaySummary.totalSeconds))")
                            .font(.system(size: 11, weight: .medium).monospacedDigit())
                            .foregroundStyle(.white.opacity(0.68))

                        if statsStore.currentStreakDays > 0 {
                            Text("·")
                                .foregroundStyle(.white.opacity(0.35))
                            Label("\(statsStore.currentStreakDays)d", systemImage: "flame.fill")
                                .font(.system(size: 11, weight: .medium).monospacedDigit())
                                .foregroundStyle(.orange.opacity(0.92))
                        }
                    }
                }

                Spacer(minLength: 6)

                Text(
                    coordinator.phase.isActive
                        ? (coordinator.timeLeftString.isEmpty ? "00:00" : coordinator.timeLeftString)
                        : TomatoBarWidgetSnapshot.formatCountdown(TimeInterval(max(1, coordinator.workIntervalLength) * 60))
                )
                .font(.system(size: 26, weight: .semibold, design: .rounded).monospacedDigit())
                .foregroundStyle(.white)
            }

            // Live Progress & Eye Rest Strip
            VStack(alignment: .leading, spacing: 5) {
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule()
                            .fill(Color.white.opacity(0.12))
                        Capsule()
                            .fill(
                                LinearGradient(
                                    colors: [phaseAccent, phaseAccent.opacity(0.70)],
                                    startPoint: .leading,
                                    endPoint: .trailing
                                )
                            )
                            .frame(
                                width: coordinator.phase.isActive
                                    ? max(6, geo.size.width * CGFloat(1.0 - progress))
                                    : 0
                            )
                            .animation(.linear(duration: 0.4), value: progress)
                    }
                }
                .frame(height: 5)

                HStack(spacing: 5) {
                    Image(systemName: "eye")
                        .font(.system(size: 10))
                        .foregroundStyle(.teal.opacity(0.9))

                    TimelineView(.periodic(from: .now, by: 15.0)) { context in
                        Text(
                            habitScheduler.eyeRestStatusText(
                                now: context.date,
                                pomodoroPhase: coordinator.phase,
                                suppressedAppName: coordinator.fullScreenWhitelist.activeSuppressedAppName
                            )
                        )
                        .font(.system(size: 10.5, weight: .medium).monospacedDigit())
                        .foregroundStyle(.white.opacity(0.68))
                        .lineLimit(1)
                    }

                    Spacer()

                    Text("\(statsStore.todaySummary.completedCount) done")
                        .font(.system(size: 10.5, weight: .medium).monospacedDigit())
                        .foregroundStyle(.white.opacity(0.55))
                }
            }

            // Interactive Control Row
            HStack(spacing: 7) {
                Button {
                    coordinator.startStop()
                } label: {
                    Label(
                        coordinator.phase.isActive ? "Stop" : "Start Focus",
                        systemImage: coordinator.phase.isActive ? "stop.fill" : "play.fill"
                    )
                    .font(.system(size: 11.5, weight: .semibold))
                    .padding(.horizontal, 11)
                    .padding(.vertical, 6)
                    .background(
                        coordinator.phase.isActive
                            ? Color.red.opacity(0.28)
                            : Color(red: 1.0, green: 0.38, blue: 0.30).opacity(0.85),
                        in: Capsule()
                    )
                    .foregroundStyle(.white)
                }
                .buttonStyle(.plain)

                if coordinator.phase.isBreak {
                    Button {
                        coordinator.skipBreak()
                    } label: {
                        Label("Skip", systemImage: "forward.end.fill")
                            .font(.system(size: 11.5, weight: .medium))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(Color.white.opacity(0.14), in: Capsule())
                            .foregroundStyle(.white.opacity(0.92))
                    }
                    .buttonStyle(.plain)
                } else if habitScheduler.eyeRestEnabled {
                    Button {
                        habitScheduler.triggerEyeRestNow()
                    } label: {
                        Label("Eye Rest", systemImage: "eye")
                            .font(.system(size: 11.5, weight: .medium))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(Color.white.opacity(0.12), in: Capsule())
                            .foregroundStyle(.white.opacity(0.9))
                    }
                    .buttonStyle(.plain)
                }

                Spacer()

                Button {
                    coordinator.openStatsWindow()
                } label: {
                    Image(systemName: "chart.bar.fill")
                        .font(.system(size: 11))
                        .frame(width: 26, height: 26)
                        .background(Color.white.opacity(0.11), in: Circle())
                        .foregroundStyle(.white.opacity(0.85))
                }
                .buttonStyle(.plain)
                .help("Open Focus Statistics")

                Button {
                    onDismiss()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 10, weight: .bold))
                        .frame(width: 26, height: 26)
                        .background(Color.white.opacity(0.11), in: Circle())
                        .foregroundStyle(.white.opacity(0.7))
                }
                .buttonStyle(.plain)
                .help("Hide Live Activity until next phase")
            }
        }
        .padding(.horizontal, 15)
        .padding(.vertical, 13)
        .frame(width: 326)
        .background(islandBackground(cornerRadius: 24))
        .shadow(color: .black.opacity(0.44), radius: 18, x: 0, y: 8)
        .padding(.vertical, 6)
    }

    private func dotColor(for index: Int) -> Color {
        if index < coordinator.consecutiveWorkIntervals {
            return phaseAccent
        }
        if coordinator.phase == .focus && index == coordinator.consecutiveWorkIntervals {
            return phaseAccent.opacity(0.55)
        }
        return Color.white.opacity(0.20)
    }

    private func islandBackground(cornerRadius: CGFloat) -> some View {
        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
            .fill(Color(red: 0.08, green: 0.08, blue: 0.10).opacity(0.94))
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(
                        LinearGradient(
                            colors: [
                                phaseAccent.opacity(coordinator.phase.isActive ? 0.55 : 0.22),
                                Color.white.opacity(0.14),
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ),
                        lineWidth: 1
                    )
            )
    }
}
