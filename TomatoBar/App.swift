import AppKit
import LaunchAtLogin
import SwiftUI

extension NSImage.Name {
    static let idle = Self("BarIconIdle")
    static let work = Self("BarIconWork")
    static let shortRest = Self("BarIconShortRest")
    static let longRest = Self("BarIconLongRest")
}

private let digitFont = NSFont.monospacedDigitSystemFont(ofSize: 0, weight: .regular)

@main
struct TBApp: App {
    @NSApplicationDelegateAdaptor(TBStatusItem.self) var appDelegate

    init() {
        TBStatusItem.shared = appDelegate
        LaunchAtLogin.migrateIfNeeded()
        logger.append(event: TBLogEventAppStart())
    }

    var body: some Scene {
        Settings {}
    }
}

@MainActor
final class TBStatusItem: NSObject, NSApplicationDelegate, NSPopoverDelegate {
    private let popover = NSPopover()
    private var statusBarItem: NSStatusItem?
    private var popoverPreviouslyActiveApp: NSRunningApplication?
    private(set) var coordinator: SessionCoordinator!

    static var shared: TBStatusItem!

    func applicationDidFinishLaunching(_: Notification) {
        coordinator = SessionCoordinator()

        statusBarItem = NSStatusBar.system.statusItem(
            withLength: NSStatusItem.variableLength
        )
        statusBarItem?.button?.imagePosition = .imageLeft
        statusBarItem?.button?.target = self
        statusBarItem?.button?.action = #selector(togglePopover(_:))

        coordinator.onStatusBarUpdate = { [weak self] icon, title in
            self?.setIcon(name: icon)
            self?.setTitle(title: title)
        }
        coordinator.refreshStatusBar()

        let rootView = TBPopoverView(coordinator: coordinator)
        let hostingController = NSHostingController(rootView: rootView)
        popover.behavior = .transient
        popover.delegate = self
        popover.contentViewController = hostingController
        popover.contentSize = NSSize(width: 330, height: 470)
    }

    func popoverWillShow(_: Notification) {
        if let frontmost = NSWorkspace.shared.frontmostApplication,
           frontmost.bundleIdentifier != Bundle.main.bundleIdentifier {
            popoverPreviouslyActiveApp = frontmost
        }
        coordinator?.setPopoverVisible(true)
    }

    func popoverDidClose(_: Notification) {
        coordinator?.setPopoverVisible(false)
        let targetApp = popoverPreviouslyActiveApp
        popoverPreviouslyActiveApp = nil

        DispatchQueue.main.async { [weak self] in
            guard let self,
                  !self.popover.isShown,
                  self.coordinator?.habitScheduler.isEyeRestOverlayActive != true,
                  NSApp.isActive,
                  !self.hasOtherVisibleAppWindows()
            else {
                return
            }
            if let targetApp, !targetApp.isTerminated {
                if #available(macOS 14.0, *) {
                    NSApp.yieldActivation(to: targetApp)
                    targetApp.activate()
                } else {
                    targetApp.activate(options: .activateIgnoringOtherApps)
                }
            }
        }
    }

    private func hasOtherVisibleAppWindows() -> Bool {
        NSApp.windows.contains { window in
            guard window.isVisible else { return false }
            let className = NSStringFromClass(type(of: window))
            if className.contains("StatusBar") || className.contains("Popover") {
                return false
            }
            return true
        }
    }

    func applicationWillTerminate(_: Notification) {
        coordinator?.handleApplicationWillTerminate()
    }

    func setTitle(title: String?) {
        let paragraphStyle = NSMutableParagraphStyle()
        paragraphStyle.lineHeightMultiple = 0.9
        paragraphStyle.alignment = .center

        let attributedTitle = NSAttributedString(
            string: title.map { " \($0)" } ?? "",
            attributes: [
                .font: digitFont,
                .paragraphStyle: paragraphStyle,
            ]
        )
        statusBarItem?.button?.attributedTitle = attributedTitle
    }

    func setIcon(name: NSImage.Name) {
        statusBarItem?.button?.image = NSImage(named: name)
    }

    func showPopover(_: AnyObject?) {
        if let button = statusBarItem?.button {
            popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
            popover.contentViewController?.view.window?.makeKey()
        }
    }

    func closePopover(_ sender: AnyObject?) {
        popover.performClose(sender)
    }

    @objc func togglePopover(_ sender: AnyObject?) {
        if popover.isShown {
            closePopover(sender)
        } else {
            showPopover(sender)
        }
    }
}
