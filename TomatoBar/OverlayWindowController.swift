import AppKit
import SwiftUI

private final class FirstMouseHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for _: NSEvent?) -> Bool {
        true
    }
}

private final class OverlayWindow: NSWindow {
    var onEscape: (() -> Void)?

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }

    override func cancelOperation(_ sender: Any?) {
        onEscape?()
    }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { // Escape
            onEscape?()
            return
        }
        super.keyDown(with: event)
    }
}

@MainActor
final class OverlayWindowController {
    private var windows: [OverlayWindow] = []
    private var localKeyMonitor: Any?
    private var screenObserver: NSObjectProtocol?
    private weak var activeCoordinator: SessionCoordinator?
    private var previouslyActiveApp: NSRunningApplication?
    private var presentationToken: Int = 0
    private var isVisible: Bool = false

    func show(coordinator: SessionCoordinator) {
        activeCoordinator = coordinator
        presentationToken += 1
        let token = presentationToken

        if previouslyActiveApp == nil,
           let frontmost = NSWorkspace.shared.frontmostApplication,
           frontmost.bundleIdentifier != Bundle.main.bundleIdentifier {
            previouslyActiveApp = frontmost
        }

        tearDownWindows(animated: false, expectedToken: token, restoreTarget: nil)

        let screens = NSScreen.screens
        guard !screens.isEmpty else { return }

        let primaryScreen = NSScreen.main ?? screens.first
        var createdWindows: [OverlayWindow] = []

        for screen in screens {
            let window = makeWindow(
                for: screen,
                coordinator: coordinator,
                isPrimary: screen == primaryScreen
            )
            window.alphaValue = 0
            createdWindows.append(window)
        }

        windows = createdWindows
        isVisible = true
        installMonitors()

        if NSApp.isHidden {
            NSApp.unhideWithoutActivation()
        }
        NSApp.activate(ignoringOtherApps: true)
        for window in createdWindows {
            if window.screen == primaryScreen || createdWindows.count == 1 {
                window.makeKeyAndOrderFront(nil)
            } else {
                window.orderFrontRegardless()
            }
        }

        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.25
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            for window in createdWindows {
                window.animator().alphaValue = 1
            }
        }
    }

    func dismiss() {
        guard isVisible || !windows.isEmpty else { return }
        presentationToken += 1
        let token = presentationToken
        isVisible = false
        removeMonitors()
        let restoreTarget = takePreviouslyActiveApp()
        for window in windows {
            window.ignoresMouseEvents = true
        }
        restoreFocusImmediately(to: restoreTarget)
        tearDownWindows(animated: true, expectedToken: token, restoreTarget: restoreTarget)
    }

    func dismissImmediately() {
        presentationToken += 1
        let token = presentationToken
        isVisible = false
        removeMonitors()
        let restoreTarget = takePreviouslyActiveApp()
        tearDownWindows(animated: false, expectedToken: token, restoreTarget: restoreTarget)
    }

    // MARK: - Window Construction & Teardown

    private func makeWindow(
        for screen: NSScreen,
        coordinator: SessionCoordinator,
        isPrimary: Bool
    ) -> OverlayWindow {
        let window = OverlayWindow(
            contentRect: screen.frame,
            styleMask: [.borderless, .fullSizeContentView],
            backing: .buffered,
            defer: false,
            screen: screen
        )
        window.setFrame(screen.frame, display: true)
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = false
        window.ignoresMouseEvents = false
        window.isReleasedWhenClosed = false
        window.level = .screenSaver
        window.collectionBehavior = [
            .canJoinAllSpaces,
            .fullScreenAuxiliary,
            .stationary,
            .ignoresCycle,
        ]
        window.onEscape = { [weak coordinator] in
            coordinator?.habitScheduler.skipEyeRest()
        }

        let rootView = EyeRestOverlayView(
            coordinator: coordinator,
            habitScheduler: coordinator.habitScheduler,
            isPrimaryScreen: isPrimary
        )
        let hostingView = FirstMouseHostingView(rootView: rootView)
        hostingView.frame = NSRect(origin: .zero, size: screen.frame.size)
        hostingView.autoresizingMask = [.width, .height]
        window.contentView = hostingView
        return window
    }

    private func tearDownWindows(
        animated: Bool,
        expectedToken: Int,
        restoreTarget: NSRunningApplication?
    ) {
        let windowsToClose = windows
        windows.removeAll()
        guard !windowsToClose.isEmpty else {
            if let restoreTarget {
                ensureFocusRestoredAfterClose(to: restoreTarget)
            }
            return
        }

        if animated {
            NSAnimationContext.runAnimationGroup({ context in
                context.duration = 0.18
                context.timingFunction = CAMediaTimingFunction(name: .easeIn)
                for window in windowsToClose {
                    window.animator().alphaValue = 0
                }
            }, completionHandler: { [weak self] in
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    _ = expectedToken // Closure only closes captured windowsToClose
                    self.finalizeClose(windowsToClose, restoreTarget: restoreTarget)
                }
            })
        } else {
            finalizeClose(windowsToClose, restoreTarget: restoreTarget)
        }
    }

    private func finalizeClose(
        _ windowsToClose: [OverlayWindow],
        restoreTarget: NSRunningApplication?
    ) {
        for window in windowsToClose {
            window.onEscape = nil
            window.orderOut(nil)
            window.contentView = nil
            window.contentViewController = nil
            window.close()
        }
        ensureFocusRestoredAfterClose(to: restoreTarget)
    }

    // MARK: - Focus Restoration

    private func takePreviouslyActiveApp() -> NSRunningApplication? {
        let app = previouslyActiveApp
        previouslyActiveApp = nil
        return app
    }

    private func restoreFocusImmediately(to targetApp: NSRunningApplication?) {
        guard NSApp.isActive, !hasOtherVisibleWindows() else { return }
        activateApp(targetApp)
    }

    private func ensureFocusRestoredAfterClose(to targetApp: NSRunningApplication?) {
        guard !isVisible, NSApp.isActive, !hasOtherVisibleWindows() else { return }
        activateApp(targetApp)

        DispatchQueue.main.async { [weak self] in
            guard let self, !self.isVisible, NSApp.isActive, !self.hasOtherVisibleWindows() else { return }
            self.activateApp(targetApp)
            if NSApp.isActive {
                // Force WindowServer to return key focus to the previous window on this Space,
                // then immediately unhide without activating so the menu bar popover stays responsive.
                NSApp.hide(nil)
                NSApp.unhideWithoutActivation()
            }
        }
    }

    private func activateApp(_ targetApp: NSRunningApplication?) {
        guard let targetApp, !targetApp.isTerminated else { return }
        if #available(macOS 14.0, *) {
            NSApp.yieldActivation(to: targetApp)
            targetApp.activate()
        } else {
            targetApp.activate(options: .activateIgnoringOtherApps)
        }
    }

    private func hasOtherVisibleWindows() -> Bool {
        let overlaySet = Set(windows.map { ObjectIdentifier($0) })
        return NSApp.windows.contains { window in
            guard !overlaySet.contains(ObjectIdentifier(window)) else { return false }
            guard window.isVisible else { return false }
            let className = NSStringFromClass(type(of: window))
            if className.contains("StatusBar") || className.contains("Popover") {
                return false
            }
            return true
        }
    }

    // MARK: - Event & Display Monitors

    private func installMonitors() {
        removeMonitors()

        localKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            if event.keyCode == 53 { // Escape
                self?.activeCoordinator?.habitScheduler.skipEyeRest()
                return nil
            }
            return event
        }

        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.isVisible, let coordinator = self.activeCoordinator else { return }
                self.show(coordinator: coordinator)
            }
        }
    }

    private func removeMonitors() {
        if let localKeyMonitor {
            NSEvent.removeMonitor(localKeyMonitor)
            self.localKeyMonitor = nil
        }
        if let screenObserver {
            NotificationCenter.default.removeObserver(screenObserver)
            self.screenObserver = nil
        }
    }
}

// MARK: - Calm Full-Screen SwiftUI Overlay View

private struct VisualEffectBackground: NSViewRepresentable {
    func makeNSView(context _: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = .fullScreenUI
        view.blendingMode = .behindWindow
        view.state = .active
        view.appearance = NSAppearance(named: .darkAqua)
        return view
    }

    func updateNSView(_: NSVisualEffectView, context _: Context) {}
}

struct EyeRestOverlayView: View {
    @ObservedObject var coordinator: SessionCoordinator
    @ObservedObject var habitScheduler: HabitReminderScheduler
    let isPrimaryScreen: Bool

    private var isLongBreak: Bool {
        habitScheduler.activeEyeRestBreakKind == .longBreak
    }

    private var accentColor: Color {
        isLongBreak ? .indigo : .teal
    }

    private var backgroundGradientColors: [Color] {
        if isLongBreak {
            return [
                Color(red: 0.06, green: 0.06, blue: 0.15).opacity(0.86),
                Color(red: 0.08, green: 0.10, blue: 0.20).opacity(0.90),
                Color(red: 0.04, green: 0.05, blue: 0.11).opacity(0.93),
            ]
        }
        return [
            Color(red: 0.05, green: 0.08, blue: 0.13).opacity(0.84),
            Color(red: 0.07, green: 0.13, blue: 0.16).opacity(0.88),
            Color(red: 0.04, green: 0.06, blue: 0.10).opacity(0.92),
        ]
    }

    private var ringGradientColors: [Color] {
        if isLongBreak {
            return [Color.indigo, Color.blue, Color.cyan, Color.indigo]
        }
        return [Color.teal, Color.mint, Color.cyan, Color.teal]
    }

    var body: some View {
        ZStack {
            VisualEffectBackground()
                .ignoresSafeArea()

            LinearGradient(
                colors: backgroundGradientColors,
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            .ignoresSafeArea()

            VStack(spacing: 28) {
                VStack(spacing: 8) {
                    Image(systemName: isLongBreak ? "eye.circle" : "eye")
                        .font(.system(size: 28, weight: .light))
                        .foregroundStyle(accentColor.opacity(0.92))

                    Text("\(habitScheduler.activeEyeRestBreakKind.displayName) · \(habitScheduler.activeEyeRestCycleIndex)/\(max(1, habitScheduler.eyeRestIntervalsInSet))")
                        .font(.system(size: 12, weight: .medium).monospacedDigit())
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .background(accentColor.opacity(0.24), in: Capsule())
                        .overlay(
                            Capsule()
                                .stroke(accentColor.opacity(0.55), lineWidth: 1)
                        )
                        .foregroundStyle(.white.opacity(0.88))

                    Text(isLongBreak ? "Long Eye Break" : "Rest Your Eyes")
                        .font(.system(size: 34, weight: .semibold, design: .rounded))
                        .foregroundStyle(.white)

                    Text(
                        isLongBreak
                            ? "Step away from the screen · Stretch, walk around, and let your eyes recover"
                            : "Look at something 20 feet away · Relax your shoulders and blink slowly"
                    )
                    .font(.system(size: 15, weight: .regular))
                    .foregroundStyle(.white.opacity(0.72))
                    .multilineTextAlignment(.center)
                }

                // Breathing Countdown Ring
                ZStack {
                    Circle()
                        .stroke(Color.white.opacity(0.12), lineWidth: 10)
                        .frame(width: 210, height: 210)

                    Circle()
                        .trim(from: 0, to: CGFloat(max(0.02, 1.0 - habitScheduler.activeEyeRestProgress)))
                        .stroke(
                            AngularGradient(
                                colors: ringGradientColors,
                                center: .center
                            ),
                            style: StrokeStyle(lineWidth: 10, lineCap: .round)
                        )
                        .rotationEffect(.degrees(-90))
                        .frame(width: 210, height: 210)
                        .animation(.easeInOut(duration: 0.35), value: habitScheduler.activeEyeRestProgress)

                    VStack(spacing: 4) {
                        Text(habitScheduler.activeEyeRestRemainingString)
                            .font(.system(size: 48, weight: .medium, design: .rounded).monospacedDigit())
                            .foregroundStyle(.white)

                        if coordinator.phase == .focus && !coordinator.timeLeftString.isEmpty {
                            Text("Focus · \(coordinator.timeLeftString) left")
                                .font(.system(size: 12, weight: .medium).monospacedDigit())
                                .foregroundStyle(.white.opacity(0.55))
                        }
                    }
                }

                // Glass Control Dock
                VStack(spacing: 14) {
                    if isLongBreak {
                        HStack(spacing: 8) {
                            OverlayPillButton(title: "-1m", systemImage: "minus", highlightColor: accentColor) {
                                habitScheduler.adjustActiveEyeRest(by: -60)
                            }

                            ForEach(HabitReminderScheduler.eyeRestLongBreakDurationPresetsMinutes, id: \.self) { preset in
                                OverlayPillButton(
                                    title: "\(preset)m",
                                    isHighlighted: habitScheduler.eyeRestLongBreakDurationMinutes == preset,
                                    highlightColor: accentColor
                                ) {
                                    habitScheduler.setActiveEyeRestLongPreset(minutes: preset)
                                }
                            }

                            OverlayPillButton(title: "+1m", systemImage: "plus", highlightColor: accentColor) {
                                habitScheduler.adjustActiveEyeRest(by: 60)
                            }
                        }
                    } else {
                        HStack(spacing: 8) {
                            OverlayPillButton(title: "-10s", systemImage: "minus", highlightColor: accentColor) {
                                habitScheduler.adjustActiveEyeRest(by: -10)
                            }

                            ForEach(HabitReminderScheduler.eyeRestDurationPresets, id: \.self) { preset in
                                OverlayPillButton(
                                    title: "\(preset)s",
                                    isHighlighted: habitScheduler.eyeRestDurationSeconds == preset,
                                    highlightColor: accentColor
                                ) {
                                    habitScheduler.setActiveEyeRestPreset(seconds: preset)
                                }
                            }

                            OverlayPillButton(title: "+10s", systemImage: "plus", highlightColor: accentColor) {
                                habitScheduler.adjustActiveEyeRest(by: 10)
                            }
                        }
                    }

                    // Primary Dismiss / Postpone Actions
                    HStack(spacing: 12) {
                        Button {
                            habitScheduler.postponeEyeRest()
                        } label: {
                            Label("Postpone \(habitScheduler.eyeRestPostponeMinutes)m", systemImage: "clock.arrow.circlepath")
                                .font(.system(size: 13, weight: .medium, design: .rounded))
                                .padding(.horizontal, 16)
                                .padding(.vertical, 9)
                                .background(Color.white.opacity(0.11), in: Capsule())
                                .overlay(
                                    Capsule()
                                        .strokeBorder(Color.white.opacity(0.15), lineWidth: 0.75)
                                )
                                .foregroundStyle(.white.opacity(0.92))
                        }
                        .buttonStyle(.plain)

                        Button {
                            habitScheduler.skipEyeRest()
                        } label: {
                            Label("Skip (Esc)", systemImage: "forward.end.fill")
                                .font(.system(size: 13, weight: .semibold, design: .rounded))
                                .padding(.horizontal, 18)
                                .padding(.vertical, 9)
                                .background(accentColor.opacity(0.32), in: Capsule())
                                .overlay(
                                    Capsule()
                                        .strokeBorder(accentColor.opacity(0.65), lineWidth: 1)
                                )
                                .foregroundStyle(.white)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 16)
                .background(
                    Color.white.opacity(0.06),
                    in: RoundedRectangle(cornerRadius: 22, style: .continuous)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 22, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.12), lineWidth: 1)
                )

                if !isPrimaryScreen {
                    Text("Press Esc on any display to dismiss")
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.42))
                }
            }
            .padding(40)
            .frame(maxWidth: 560)
        }
    }
}

private struct OverlayPillButton: View {
    let title: String
    var systemImage: String?
    var isHighlighted: Bool = false
    var highlightColor: Color = .teal
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                if let systemImage {
                    Image(systemName: systemImage)
                        .font(.system(size: 10, weight: .semibold))
                }
                Text(title)
                    .font(.system(size: 12, weight: .medium).monospacedDigit())
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(
                isHighlighted ? highlightColor.opacity(0.35) : Color.white.opacity(0.10),
                in: Capsule()
            )
            .overlay(
                Capsule()
                    .stroke(isHighlighted ? highlightColor.opacity(0.8) : Color.white.opacity(0.18), lineWidth: 1)
            )
            .foregroundStyle(.white.opacity(0.92))
        }
        .buttonStyle(.plain)
    }
}
