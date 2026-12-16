import SwiftUI
import ServiceManagement

final class AppDelegate: NSObject, NSApplicationDelegate, NSPopoverDelegate {
    private let model = Monitor()
    private let panel = NSPopover()
    private var item: NSStatusItem!
    private var activity: NSObjectProtocol?

    func applicationDidFinishLaunching(_ note: Notification) {
        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = item.button {
            button.imagePosition = .imageLeading
            button.font = .monospacedDigitSystemFont(ofSize: 12, weight: .medium)
            button.target = self
            button.action = #selector(togglePanel)
        }
        panel.behavior = .transient
        panel.delegate = self
        model.statusUpdate = { [weak self] in self?.updateItem() }
        // Keep sampling while the menu is hidden, while still allowing normal Mac sleep.
        activity = ProcessInfo.processInfo.beginActivity(options: .userInitiatedAllowingIdleSystemSleep,
                                                         reason: "메모리 사용률 감시")
        model.start()
    }

    private func updateItem() {
        guard let button = item.button else { return }
        let title = model.reading.map { " " + String(Int($0.percent)) + "%" } ?? " —"
        let symbol = !model.policy.enabled ? "pause.circle" : (model.policy.recovering ? "exclamationmark.triangle.fill" : "memorychip")
        let hint = "메모리 가드 · " + model.state
        if button.title != title || button.toolTip != hint {
            button.title = title
            button.toolTip = hint
            button.image = NSImage(systemSymbolName: symbol, accessibilityDescription: hint)
        }
    }

    @objc private func togglePanel() {
        if panel.isShown { panel.performClose(nil) }
        else if let button = item.button {
            // Give AppKit the final dimensions before it anchors the popover.
            // Its 320×320 default otherwise places the top of the dashboard offscreen.
            let host = NSHostingController(rootView: Dashboard(model: model))
            let size = host.view.fittingSize
            host.preferredContentSize = size
            panel.contentViewController = host
            panel.contentSize = size
            model.showing = true
            model.syncLogin()
            if model.ranking { model.refreshUsage() } else { model.refresh() }
            panel.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
            panel.contentViewController?.view.window?.makeKey()
        }
    }

    func popoverDidClose(_ notification: Notification) {
        model.showing = false
        model.ranking = false
        model.usage = nil
        panel.contentViewController = nil
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if item != nil && !panel.isShown { togglePanel() }
        return true
    }
}

@main
enum Application {
    static func main() {
        if CommandLine.arguments.contains("--login-status") || CommandLine.arguments.contains("--enable-login") {
            let service = SMAppService.mainApp
            if CommandLine.arguments.contains("--enable-login"), service.status != .enabled {
                do { try service.register() } catch { print(error.localizedDescription) }
            }
            print("Login item:", service.status == .enabled ? "enabled" : "not enabled", service.status.rawValue)
            exit(service.status == .enabled ? 0 : 1)
        }
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let delegate = AppDelegate()
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }
}
