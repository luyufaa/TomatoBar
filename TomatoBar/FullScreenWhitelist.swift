import AppKit
import ApplicationServices
import CoreGraphics
import Foundation
import SwiftUI
import UniformTypeIdentifiers

struct WhitelistedApp: Codable, Equatable, Identifiable, Hashable {
    var bundleIdentifier: String
    var displayName: String
    var bundlePath: String?

    var id: String {
        bundleIdentifier.lowercased()
    }
}

@MainActor
final class FullScreenWhitelistManager: ObservableObject {
    private static let storageKey = "fullScreenWhitelistApps"

    @AppStorage("fullScreenWhitelistEnabled") var isEnabled: Bool = true {
        didSet {
            onWhitelistChanged?()
        }
    }

    @Published private(set) var apps: [WhitelistedApp] = []
    @Published private(set) var activeSuppressedAppName: String?
    @Published private(set) var runningCandidateApps: [NSRunningApplication] = []

    var onWhitelistChanged: (() -> Void)?

    private var workspaceObservers: [NSObjectProtocol] = []

    init() {
        loadApps()
        refreshRunningCandidateApps()
        installWorkspaceObservers()
    }

    deinit {
        for observer in workspaceObservers {
            NSWorkspace.shared.notificationCenter.removeObserver(observer)
        }
    }

    // MARK: - Whitelist Management

    @discardableResult
    func add(bundleURL: URL) -> Bool {
        guard let bundle = Bundle(url: bundleURL),
              let bundleID = bundle.bundleIdentifier?.trimmingCharacters(in: .whitespacesAndNewlines),
              !bundleID.isEmpty
        else {
            return false
        }
        let name = (bundle.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String)
            ?? (bundle.object(forInfoDictionaryKey: "CFBundleName") as? String)
            ?? bundleURL.deletingPathExtension().lastPathComponent
        return upsert(WhitelistedApp(
            bundleIdentifier: bundleID,
            displayName: name,
            bundlePath: bundleURL.path
        ))
    }

    @discardableResult
    func add(runningApp: NSRunningApplication) -> Bool {
        guard let bundleID = runningApp.bundleIdentifier?.trimmingCharacters(in: .whitespacesAndNewlines),
              !bundleID.isEmpty
        else {
            return false
        }
        let name = runningApp.localizedName
            ?? runningApp.bundleURL?.deletingPathExtension().lastPathComponent
            ?? bundleID
        return upsert(WhitelistedApp(
            bundleIdentifier: bundleID,
            displayName: name,
            bundlePath: runningApp.bundleURL?.path
        ))
    }

    func remove(_ app: WhitelistedApp) {
        let targetID = app.id
        let beforeCount = apps.count
        apps.removeAll { $0.id == targetID }
        guard apps.count != beforeCount else { return }
        saveApps()
        refreshRunningCandidateApps()
        refreshSuppressionState()
        onWhitelistChanged?()
    }

    func contains(bundleIdentifier: String) -> Bool {
        let normalized = bundleIdentifier.lowercased()
        return apps.contains { $0.id == normalized }
    }

    func refreshRunningCandidateApps() {
        runningCandidateApps = currentlyRunningCandidateApps()
    }

    func currentlyRunningCandidateApps() -> [NSRunningApplication] {
        let selfBundleID = Bundle.main.bundleIdentifier?.lowercased()
        var seen = Set<String>()
        return NSWorkspace.shared.runningApplications
            .filter { app in
                guard app.activationPolicy == .regular,
                      let bundleID = app.bundleIdentifier?.lowercased(),
                      !bundleID.isEmpty,
                      bundleID != selfBundleID,
                      !contains(bundleIdentifier: bundleID)
                else {
                    return false
                }
                return seen.insert(bundleID).inserted
            }
            .sorted {
                ($0.localizedName ?? $0.bundleIdentifier ?? "")
                    .localizedCaseInsensitiveCompare($1.localizedName ?? $1.bundleIdentifier ?? "") == .orderedAscending
            }
    }

    func icon(for app: WhitelistedApp) -> NSImage? {
        if let path = app.bundlePath, FileManager.default.fileExists(atPath: path) {
            return NSWorkspace.shared.icon(forFile: path)
        }
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: app.bundleIdentifier) {
            return NSWorkspace.shared.icon(forFile: url.path)
        }
        return nil
    }

    func presentAddAppPanel(reopenPopoverOnComplete: Bool = true) {
        let panel = NSOpenPanel()
        panel.title = "Select Applications for Full-Screen Whitelist"
        panel.message = "Reminders will be paused while any selected app is in full-screen mode."
        panel.allowedContentTypes = [.application]
        panel.allowsMultipleSelection = true
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.directoryURL = URL(fileURLWithPath: "/Applications")

        NSApp.activate(ignoringOtherApps: true)
        panel.begin { [weak self] response in
            Task { @MainActor [weak self] in
                guard let self else { return }
                if response == .OK {
                    for url in panel.urls {
                        self.add(bundleURL: url)
                    }
                }
                if reopenPopoverOnComplete {
                    TBStatusItem.shared.showPopover(nil)
                }
            }
        }
    }

    // MARK: - Full-Screen Suppression Detection

    func suppressedFullScreenApp() -> WhitelistedApp? {
        guard isEnabled, !apps.isEmpty else {
            updateActiveSuppressedAppName(nil)
            return nil
        }

        guard let frontmost = NSWorkspace.shared.frontmostApplication,
              let bundleID = frontmost.bundleIdentifier?.lowercased(),
              let matched = apps.first(where: { $0.id == bundleID })
        else {
            updateActiveSuppressedAppName(nil)
            return nil
        }

        if isApplicationInFullScreen(frontmost) {
            updateActiveSuppressedAppName(matched.displayName)
            return matched
        }

        updateActiveSuppressedAppName(nil)
        return nil
    }

    func refreshSuppressionState() {
        _ = suppressedFullScreenApp()
    }

    private func isApplicationInFullScreen(_ app: NSRunningApplication) -> Bool {
        // 1. Optional Accessibility check (only if already trusted; never prompts for permission).
        var axReportedNotFullScreen = false
        if AXIsProcessTrusted() {
            let axApp = AXUIElementCreateApplication(app.processIdentifier)
            if let axFullScreen = queryAXFullScreen(axApp: axApp) {
                if axFullScreen {
                    return true
                }
                axReportedNotFullScreen = true
            }
        }

        // 2. CoreGraphics on-screen window inspection (works without Accessibility or Screen Recording).
        let options: CGWindowListOption = [.optionOnScreenOnly]
        guard let windowInfoList = CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]] else {
            return false
        }

        let screenMetrics = currentScreenMetrics()
        guard !screenMetrics.isEmpty else { return false }

        let targetPID = app.processIdentifier
        let tolerance: CGFloat = 2.0

        for windowInfo in windowInfoList {
            guard let ownerPID = windowInfo[kCGWindowOwnerPID as String] as? pid_t,
                  ownerPID == targetPID
            else {
                continue
            }

            let layer = (windowInfo[kCGWindowLayer as String] as? Int) ?? 0
            guard layer >= 0 else { continue }

            let alpha = (windowInfo[kCGWindowAlpha as String] as? Double) ?? 1.0
            guard alpha > 0.01 else { continue }

            guard let boundsDict = windowInfo[kCGWindowBounds as String] as? NSDictionary,
                  let bounds = CGRect(dictionaryRepresentation: boundsDict),
                  bounds.width > 100,
                  bounds.height > 100
            else {
                continue
            }

            for metric in screenMetrics {
                let display = metric.cgBounds

                // Case A: Covers the entire display (native full-screen on non-notched displays,
                // borderless full-screen games, video players, presentations).
                let coversFullDisplay =
                    bounds.minX <= display.minX + tolerance &&
                    bounds.minY <= display.minY + tolerance &&
                    bounds.maxX >= display.maxX - tolerance &&
                    bounds.maxY >= display.maxY - tolerance &&
                    bounds.width <= display.width + 8.0 &&
                    bounds.height <= display.height + 8.0

                if coversFullDisplay {
                    return true
                }

                // Case B: Native macOS full-screen below the camera notch on notched displays.
                if !axReportedNotFullScreen && metric.safeTop > 0 {
                    let fillsBelowNotch =
                        abs(bounds.minX - display.minX) <= tolerance &&
                        abs(bounds.width - display.width) <= tolerance &&
                        bounds.minY >= display.minY &&
                        bounds.minY <= display.minY + metric.safeTop + 6.0 &&
                        bounds.maxY >= display.maxY - tolerance

                    if fillsBelowNotch && !hasVisibleMenuBar(on: display, in: windowInfoList) {
                        return true
                    }
                }
            }
        }

        return false
    }

    private func queryAXFullScreen(axApp: AXUIElement) -> Bool? {
        for attr in [kAXFocusedWindowAttribute, kAXMainWindowAttribute] {
            var windowRef: CFTypeRef?
            let err = AXUIElementCopyAttributeValue(axApp, attr as CFString, &windowRef)
            guard err == .success, let windowRef else { continue }
            // swiftlint:disable:next force_cast
            let axWindow = windowRef as! AXUIElement
            var fullScreenValue: CFTypeRef?
            let fsErr = AXUIElementCopyAttributeValue(axWindow, "AXFullScreen" as CFString, &fullScreenValue)
            if fsErr == .success, let boolVal = (fullScreenValue as? NSNumber)?.boolValue {
                return boolVal
            }
        }
        return nil
    }

    private func currentScreenMetrics() -> [(cgBounds: CGRect, safeTop: CGFloat)] {
        NSScreen.screens.compactMap { screen in
            guard let screenNumber = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else {
                return nil
            }
            let displayID = CGDirectDisplayID(screenNumber.uint32Value)
            let cgBounds = CGDisplayBounds(displayID)
            guard cgBounds.width > 0, cgBounds.height > 0 else { return nil }
            return (cgBounds: cgBounds, safeTop: screen.safeAreaInsets.top)
        }
    }

    private func hasVisibleMenuBar(on display: CGRect, in windowInfoList: [[String: Any]]) -> Bool {
        let menuBarLayer = Int(CGWindowLevelForKey(.mainMenuWindow))
        for windowInfo in windowInfoList {
            let layer = (windowInfo[kCGWindowLayer as String] as? Int) ?? 0
            guard layer == menuBarLayer else { continue }
            guard let ownerName = windowInfo[kCGWindowOwnerName as String] as? String,
                  ownerName == "Window Server"
            else {
                continue
            }
            let alpha = (windowInfo[kCGWindowAlpha as String] as? Double) ?? 1.0
            guard alpha > 0.01 else { continue }
            guard let boundsDict = windowInfo[kCGWindowBounds as String] as? NSDictionary,
                  let bounds = CGRect(dictionaryRepresentation: boundsDict)
            else {
                continue
            }
            let matchesDisplayHorizontally =
                bounds.minX <= display.minX + 4.0 &&
                bounds.maxX >= display.maxX - 4.0
            let isOnTopOfDisplay =
                bounds.minY >= display.minY - 2.0 &&
                bounds.minY <= display.minY + 4.0 &&
                bounds.height >= 20.0
            if matchesDisplayHorizontally && isOnTopOfDisplay {
                return true
            }
        }
        return false
    }

    // MARK: - Persistence & Workspace Observation

    @discardableResult
    private func upsert(_ app: WhitelistedApp) -> Bool {
        let selfBundleID = Bundle.main.bundleIdentifier?.lowercased()
        guard app.id != selfBundleID else { return false }

        if let index = apps.firstIndex(where: { $0.id == app.id }) {
            apps[index] = app
        } else {
            apps.append(app)
        }
        apps.sort {
            $0.displayName.localizedCaseInsensitiveCompare($1.displayName) == .orderedAscending
        }
        saveApps()
        refreshRunningCandidateApps()
        refreshSuppressionState()
        onWhitelistChanged?()
        return true
    }

    private func loadApps() {
        guard let data = UserDefaults.standard.data(forKey: Self.storageKey),
              let decoded = try? JSONDecoder().decode([WhitelistedApp].self, from: data)
        else {
            apps = []
            return
        }
        apps = decoded.sorted {
            $0.displayName.localizedCaseInsensitiveCompare($1.displayName) == .orderedAscending
        }
    }

    private func saveApps() {
        guard let data = try? JSONEncoder().encode(apps) else { return }
        UserDefaults.standard.set(data, forKey: Self.storageKey)
    }

    private func updateActiveSuppressedAppName(_ name: String?) {
        if activeSuppressedAppName != name {
            activeSuppressedAppName = name
        }
    }

    private func installWorkspaceObservers() {
        let center = NSWorkspace.shared.notificationCenter
        let names: [NSNotification.Name] = [
            NSWorkspace.didActivateApplicationNotification,
            NSWorkspace.activeSpaceDidChangeNotification,
        ]
        for name in names {
            let observer = center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.refreshSuppressionState()
                }
            }
            workspaceObservers.append(observer)
        }
    }
}
