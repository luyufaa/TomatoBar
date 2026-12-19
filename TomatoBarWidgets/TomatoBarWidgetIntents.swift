import AppIntents
import AppKit
import Foundation
import WidgetKit

@available(macOS 14.0, *)
enum TomatoBarWidgetActionDispatcher {
    static func dispatch(_ command: TomatoBarWidgetCommand) async {
        let beforeTimestamp = TomatoBarSharedStore.loadSnapshot().updatedAt
        let isHostRunning = !NSRunningApplication
            .runningApplications(withBundleIdentifier: TomatoBarSharedConfig.hostBundleIdentifier)
            .isEmpty

        if isHostRunning && command != .openStats {
            TomatoBarSharedStore.enqueueCommand(command)
            await waitForSnapshotAdvance(after: beforeTimestamp)
        } else {
            _ = await MainActor.run {
                NSWorkspace.shared.open(command.deepLinkURL)
            }
            if isHostRunning {
                await waitForSnapshotAdvance(after: beforeTimestamp)
            }
        }

        WidgetCenter.shared.reloadTimelines(ofKind: TomatoBarSharedConfig.timerWidgetKind)
        if #available(macOS 26.0, *) {
            ControlCenter.shared.reloadAllControls()
        }
    }

    private static func waitForSnapshotAdvance(after previousTimestamp: Date) async {
        for _ in 0 ..< 8 {
            try? await Task.sleep(nanoseconds: 50_000_000)
            if TomatoBarSharedStore.loadSnapshot().updatedAt > previousTimestamp {
                return
            }
        }
    }
}

@available(macOS 14.0, *)
struct StartStopPomodoroIntent: AppIntent {
    static var title: LocalizedStringResource = "Start or Stop Pomodoro"
    static var description = IntentDescription("Starts a focus session or stops the active TomatoBar timer.")
    static var openAppWhenRun: Bool = false

    func perform() async throws -> some IntentResult {
        await TomatoBarWidgetActionDispatcher.dispatch(.startStop)
        return .result()
    }
}

@available(macOS 14.0, *)
struct SkipBreakIntent: AppIntent {
    static var title: LocalizedStringResource = "Skip Break"
    static var description = IntentDescription("Skips the current Pomodoro break and begins focus.")
    static var openAppWhenRun: Bool = false

    func perform() async throws -> some IntentResult {
        await TomatoBarWidgetActionDispatcher.dispatch(.skipBreak)
        return .result()
    }
}

@available(macOS 14.0, *)
struct TriggerEyeRestIntent: AppIntent {
    static var title: LocalizedStringResource = "Start Eye Rest"
    static var description = IntentDescription("Starts an immediate 20-20-20 eye rest break in TomatoBar.")
    static var openAppWhenRun: Bool = false

    func perform() async throws -> some IntentResult {
        await TomatoBarWidgetActionDispatcher.dispatch(.triggerEyeRest)
        return .result()
    }
}

@available(macOS 14.0, *)
struct OpenStatsIntent: AppIntent {
    static var title: LocalizedStringResource = "Open Focus Statistics"
    static var description = IntentDescription("Opens the TomatoBar Focus Statistics dashboard.")
    static var openAppWhenRun: Bool = false

    func perform() async throws -> some IntentResult {
        await TomatoBarWidgetActionDispatcher.dispatch(.openStats)
        return .result()
    }
}

@available(macOS 26.0, *)
struct TogglePomodoroControlIntent: SetValueIntent {
    static var title: LocalizedStringResource = "Toggle Pomodoro Timer"
    static var description = IntentDescription("Starts or stops the TomatoBar Pomodoro timer from Control Center.")
    static var openAppWhenRun: Bool = false

    @Parameter(title: "Timer Running")
    var value: Bool

    init() {}

    init(value: Bool) {
        self.value = value
    }

    func perform() async throws -> some IntentResult {
        await TomatoBarWidgetActionDispatcher.dispatch(value ? .startFocus : .stopSession)
        return .result()
    }
}
