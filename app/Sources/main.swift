import AppKit
import SwiftUI

@main
final class AppDelegate: NSObject, NSApplicationDelegate, NSPopoverDelegate, NSWindowDelegate {
    let controller = Controller()
    private var item: NSStatusItem?
    private let popover = NSPopover()
    private var preferences: SettingsWindow?

    static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.setActivationPolicy(.accessory)
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        let menu = NSMenu()
        let application = NSMenu()
        application.addItem(withTitle: "Settings…", action: #selector(showSettings), keyEquivalent: ",").target = self
        application.addItem(withTitle: "Close", action: #selector(closePanel), keyEquivalent: "w").target = self
        application.addItem(withTitle: "Quit Air75 Meter", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        let appItem = NSMenuItem()
        appItem.submenu = application
        menu.addItem(appItem)
        NSApp.mainMenu = menu
        let status = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item = status
        let icon = NSImage(systemSymbolName: "waveform", accessibilityDescription: "Air75 Meter")
        icon?.isTemplate = true
        status.button?.image = icon
        status.button?.target = self
        status.button?.action = #selector(togglePanel)
        status.button?.toolTip = "Air75 Meter"
        popover.behavior = .transient
        popover.delegate = self
        controller.launch()
    }

    private func showPanel() {
        guard let button = item?.button, !popover.isShown else { return }
        let root = MeterPanel(controller: controller, installer: controller.installer,
                              open: { [weak self] in self?.open($0) })
        let host = NSHostingController(rootView: root)
        host.sizingOptions = [.preferredContentSize, .intrinsicContentSize]
        popover.contentViewController = host
        popover.contentSize = host.view.fittingSize
        NSApp.activate()
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
    }

    private func open(_ page: SettingsPage?) {
        popover.performClose(nil)
        controller.refreshLogin()
        if preferences == nil {
            preferences = SettingsWindow(controller: controller)
            preferences?.delegate = self
        }
        preferences?.show(page)
    }
    @objc private func showSettings() { open(nil) }
    @objc private func closePanel() {
        if popover.isShown { popover.performClose(nil) }
        else { NSApp.keyWindow?.performClose(nil) }
    }
    @objc private func togglePanel() {
        if popover.isShown { closePanel() } else { showPanel() }
    }
    func popoverDidClose(_ notification: Notification) {
        popover.contentViewController = nil
    }
    func windowDidBecomeKey(_ notification: Notification) { controller.refreshLogin() }
    func windowShouldClose(_ sender: NSWindow) -> Bool {
        if controller.installer.writing { NSSound.beep(); return false }
        return true
    }
    func windowWillClose(_ notification: Notification) {
        controller.installer.reset()
        preferences = nil
    }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        open(nil)
        return false
    }
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard !controller.installer.writing else {
            open(.firmware)
            NSSound.beep()
            return .terminateCancel
        }
        return .terminateNow
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
    func applicationWillTerminate(_ notification: Notification) { controller.engine.shutdown() }
}
