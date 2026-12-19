import AppIntents
import SwiftUI
import WidgetKit

@available(macOS 26.0, *)
struct PomodoroControlValue: Sendable {
    let isRunning: Bool
    let phase: SessionPhase
    let remainingLabel: String

    static var preview: PomodoroControlValue {
        PomodoroControlValue(isRunning: true, phase: .focus, remainingLabel: "18:40")
    }
}

@available(macOS 26.0, *)
struct PomodoroControlValueProvider: ControlValueProvider {
    var previewValue: PomodoroControlValue {
        .preview
    }

    func currentValue() async throws -> PomodoroControlValue {
        let now = Date()
        let snapshot = TomatoBarSharedStore.loadSnapshot()
        let phase = snapshot.effectivePhase(at: now)
        return PomodoroControlValue(
            isRunning: phase.isActive,
            phase: phase,
            remainingLabel: phase.isActive ? snapshot.formattedRemaining(at: now) : "Idle"
        )
    }
}

@available(macOS 26.0, *)
struct TomatoBarTimerControlWidget: ControlWidget {
    let kind: String = TomatoBarSharedConfig.timerControlKind

    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(
            kind: kind,
            provider: PomodoroControlValueProvider()
        ) { value in
            ControlWidgetToggle(
                "TomatoBar",
                isOn: value.isRunning,
                action: TogglePomodoroControlIntent()
            ) { isOn in
                Label(
                    isOn ? "\(value.phase.displayName) · \(value.remainingLabel)" : "Start Focus",
                    systemImage: symbolName(for: value.phase, isOn: isOn)
                )
            }
            .tint(tintColor(for: value.phase))
        }
        .displayName("Pomodoro Timer")
        .description("Start or stop your TomatoBar Pomodoro session from Control Center.")
    }

    private func symbolName(for phase: SessionPhase, isOn: Bool) -> String {
        guard isOn else { return "timer" }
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

    private func tintColor(for phase: SessionPhase) -> Color {
        switch phase {
        case .focus:
            return Color(red: 0.96, green: 0.34, blue: 0.27)
        case .shortBreak:
            return .teal
        case .longBreak:
            return .indigo
        case .idle:
            return Color(red: 0.96, green: 0.34, blue: 0.27)
        }
    }
}

@available(macOS 26.0, *)
struct TomatoBarEyeRestControlWidget: ControlWidget {
    let kind: String = TomatoBarSharedConfig.eyeRestControlKind

    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: kind) {
            ControlWidgetButton(action: TriggerEyeRestIntent()) {
                Label("Eye Rest", systemImage: "eye")
            }
        }
        .displayName("Eye Rest Break")
        .description("Trigger an immediate 20-20-20 eye rest break in TomatoBar.")
    }
}
