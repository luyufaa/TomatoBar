import Foundation
import SwiftUI

@MainActor
final class EmacsClockBridge: ObservableObject {
    @AppStorage("emacsClockEnabled") var isEnabled: Bool = false
    @AppStorage("emacsClientPath") var emacsClientPath: String = "/opt/homebrew/bin/emacsclient"
    @AppStorage("emacsOrgTaskId") var orgTaskId: String = ""

    @Published private(set) var lastStatus: String = "Ready"
    @Published private(set) var lastRunSucceeded: Bool?

    private let processQueue = DispatchQueue(label: "com.tomatobar.emacs.clock", qos: .utility)

    func clockIn(taskId overrideTaskId: String? = nil) {
        guard isEnabled else { return }
        let targetId = (overrideTaskId ?? orgTaskId).trimmingCharacters(in: .whitespacesAndNewlines)
        let elisp: String
        if targetId.isEmpty {
            elisp = "(progn (require 'org-clock nil t) (when (fboundp 'org-clock-in-last) (org-clock-in-last)))"
        } else {
            let escaped = Self.escapeElispString(targetId)
            elisp = "(condition-case nil (progn (require 'org-id) (require 'org-clock) (save-window-excursion (org-id-goto \"\(escaped)\") (org-clock-in))) (error (progn (require 'org-clock nil t) (when (fboundp 'org-clock-in-last) (org-clock-in-last)))))"
        }
        evaluate(elisp: elisp, actionLabel: targetId.isEmpty ? "Clock in (last)" : "Clock in (\(targetId))")
    }

    func clockOut() {
        guard isEnabled else { return }
        let elisp = "(when (and (fboundp 'org-clocking-p) (org-clocking-p)) (org-clock-out))"
        evaluate(elisp: elisp, actionLabel: "Clock out")
    }

    func testConnection() {
        evaluate(elisp: "(emacs-version)", actionLabel: "Ping Emacs server")
    }

    static func escapeElispString(_ value: String) -> String {
        value
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
            .replacingOccurrences(of: "\n", with: "\\n")
            .replacingOccurrences(of: "\r", with: "\\r")
            .replacingOccurrences(of: "\t", with: "\\t")
    }

    private func evaluate(elisp: String, actionLabel: String) {
        let expandedPath = (emacsClientPath.trimmingCharacters(in: .whitespacesAndNewlines) as NSString)
            .expandingTildeInPath

        guard !expandedPath.isEmpty else {
            lastStatus = "emacsclient path is empty"
            lastRunSucceeded = false
            return
        }

        processQueue.async { [weak self] in
            guard FileManager.default.isExecutableFile(atPath: expandedPath) else {
                Task { @MainActor [weak self] in
                    self?.lastStatus = "Missing binary: \(expandedPath)"
                    self?.lastRunSucceeded = false
                }
                return
            }

            let result = Self.executeEmacsClient(
                executablePath: expandedPath,
                elisp: elisp,
                timeout: 5.0
            )

            Task { @MainActor [weak self] in
                guard let self else { return }
                if result.exitCode == 0 && !result.timedOut {
                    self.lastStatus = "\(actionLabel): OK"
                    self.lastRunSucceeded = true
                } else if result.timedOut {
                    self.lastStatus = "\(actionLabel): timed out"
                    self.lastRunSucceeded = false
                } else {
                    let message = result.stderr.isEmpty ? "server not running" : result.stderr
                    self.lastStatus = "\(actionLabel): \(message)"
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

    private static func executeEmacsClient(
        executablePath: String,
        elisp: String,
        timeout: TimeInterval
    ) -> ProcessResult {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executablePath)
        process.arguments = ["-e", elisp]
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

        // Drain stdout and stderr concurrently so pipe buffers never stall or block.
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
