import Foundation
import SwiftUI

@MainActor
final class FocusShortcutBridge: ObservableObject {
    static let shortcutsExecutablePath = "/usr/bin/shortcuts"

    @AppStorage("focusShortcutEnabled") var isEnabled: Bool = false
    @AppStorage("startFocusShortcutName") var startShortcutName: String = "Start Focus"
    @AppStorage("stopFocusShortcutName") var stopShortcutName: String = "Stop Focus"

    @Published private(set) var lastStatus: String = "Ready"
    @Published private(set) var lastRunSucceeded: Bool?

    private let processQueue = DispatchQueue(label: "com.tomatobar.focus.shortcuts", qos: .utility)

    func enterFocus() {
        guard isEnabled else { return }
        runShortcut(named: startShortcutName)
    }

    func exitFocus() {
        guard isEnabled else { return }
        runShortcut(named: stopShortcutName)
    }

    func testStartShortcut() {
        runShortcut(named: startShortcutName)
    }

    func testStopShortcut() {
        runShortcut(named: stopShortcutName)
    }

    private func runShortcut(named rawName: String) {
        let name = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else {
            lastStatus = "Shortcut name is empty"
            lastRunSucceeded = false
            return
        }

        let executablePath = Self.shortcutsExecutablePath
        processQueue.async { [weak self] in
            guard FileManager.default.isExecutableFile(atPath: executablePath) else {
                Task { @MainActor [weak self] in
                    self?.lastStatus = "shortcuts CLI unavailable"
                    self?.lastRunSucceeded = false
                }
                return
            }

            let result = Self.executeProcess(
                executablePath: executablePath,
                arguments: ["run", name],
                timeout: 10.0
            )

            Task { @MainActor [weak self] in
                guard let self else { return }
                if result.exitCode == 0 && !result.timedOut {
                    self.lastStatus = "Ran \"\(name)\""
                    self.lastRunSucceeded = true
                } else if result.timedOut {
                    self.lastStatus = "Timed out running \"\(name)\""
                    self.lastRunSucceeded = false
                } else {
                    let detail = result.stderr.isEmpty ? "exit \(result.exitCode)" : result.stderr
                    self.lastStatus = "Failed \"\(name)\": \(detail)"
                    self.lastRunSucceeded = false
                }
            }
        }
    }

    private struct ProcessResult {
        let exitCode: Int32
        let stdout: String
        let stderr: String
        let timedOut: Bool
    }

    private static func executeProcess(
        executablePath: String,
        arguments: [String],
        timeout: TimeInterval
    ) -> ProcessResult {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executablePath)
        process.arguments = arguments
        process.standardInput = FileHandle.nullDevice

        let stdoutPipe = Pipe()
        let stderrPipe = Pipe()
        process.standardOutput = stdoutPipe
        process.standardError = stderrPipe

        do {
            try process.run()
        } catch {
            return ProcessResult(exitCode: -1, stdout: "", stderr: error.localizedDescription, timedOut: false)
        }

        var stdoutData = Data()
        var stderrData = Data()
        let ioGroup = DispatchGroup()

        ioGroup.enter()
        DispatchQueue.global(qos: .utility).async {
            stdoutData = stdoutPipe.fileHandleForReading.readDataToEndOfFile()
            ioGroup.leave()
        }

        ioGroup.enter()
        DispatchQueue.global(qos: .utility).async {
            stderrData = stderrPipe.fileHandleForReading.readDataToEndOfFile()
            ioGroup.leave()
        }

        let exitSemaphore = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in
            exitSemaphore.signal()
        }

        let waitResult = exitSemaphore.wait(timeout: .now() + timeout)
        var didTimeout = false
        if waitResult == .timedOut {
            didTimeout = true
            if process.isRunning {
                process.terminate()
            }
            _ = exitSemaphore.wait(timeout: .now() + 1.0)
        }

        _ = ioGroup.wait(timeout: .now() + 1.0)

        let stdoutText = String(data: stdoutData, encoding: .utf8)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let stderrText = String(data: stderrData, encoding: .utf8)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""

        return ProcessResult(
            exitCode: process.terminationStatus,
            stdout: stdoutText,
            stderr: stderrText,
            timedOut: didTimeout
        )
    }
}
