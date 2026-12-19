import AppKit
import ServiceManagement
import SwiftUI

enum SettingsPage: String, CaseIterable {
    case meter = "Meter", themes = "Themes", firmware = "Firmware", general = "General"
    var symbol: String {
        switch self {
        case .meter: return "waveform"
        case .themes: return "paintpalette"
        case .firmware: return "keyboard"
        case .general: return "gearshape"
        }
    }
    var identifier: NSToolbarItem.Identifier { .init(rawValue) }
}

final class SettingsWindow: NSWindow, NSToolbarDelegate {
    private let controller: Controller
    private var page: SettingsPage?

    init(controller: Controller) {
        self.controller = controller
        super.init(contentRect: NSRect(x: 0, y: 0, width: 560, height: 490),
                   styleMask: [.titled, .closable, .miniaturizable],
                   backing: .buffered, defer: false)
        isReleasedWhenClosed = false
        title = "Air75 Meter"
        toolbarStyle = .preference
        let bar = NSToolbar(identifier: "Air75Preferences")
        bar.delegate = self
        bar.displayMode = .iconAndLabel
        bar.allowsUserCustomization = false
        toolbar = bar
        center()
        setFrameAutosaveName("Air75Settings")
    }

    func show(_ requested: SettingsPage?) {
        let last = UserDefaults.standard.string(forKey: "settingsPage").flatMap(SettingsPage.init)
        select(requested ?? page ?? last ?? .meter)
        NSApp.activate()
        makeKeyAndOrderFront(nil)
    }

    private func select(_ requested: SettingsPage) {
        let next: SettingsPage = controller.installer.writing ? .firmware : requested
        toolbar?.selectedItemIdentifier = next.identifier
        guard next != page else { return }
        if page == .firmware { controller.installer.reset() }
        page = next
        UserDefaults.standard.set(next.rawValue, forKey: "settingsPage")
        let view = SettingsContent(controller: controller, page: next) { [weak self] in self?.select($0) }
        let host = NSHostingController(rootView: view)
        host.sizingOptions = []
        host.view.frame = NSRect(x: 0, y: 0, width: 560, height: 490)
        contentViewController = host
        setContentSize(NSSize(width: 560, height: 490))
    }

    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        SettingsPage.allCases.map(\.identifier)
    }
    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        toolbarDefaultItemIdentifiers(toolbar)
    }
    func toolbarSelectableItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        toolbarDefaultItemIdentifiers(toolbar)
    }
    func toolbar(_ toolbar: NSToolbar, itemForItemIdentifier id: NSToolbarItem.Identifier,
                 willBeInsertedIntoToolbar flag: Bool) -> NSToolbarItem? {
        guard let page = SettingsPage(rawValue: id.rawValue) else { return nil }
        let item = NSToolbarItem(itemIdentifier: id)
        item.image = NSImage(systemSymbolName: page.symbol, accessibilityDescription: page.rawValue)
        item.label = page.rawValue
        item.target = self
        item.action = #selector(choose(_:))
        return item
    }
    @objc private func choose(_ item: NSToolbarItem) {
        if let page = SettingsPage(rawValue: item.itemIdentifier.rawValue) { select(page) }
    }
}

struct SettingsContent: View {
    let controller: Controller
    let page: SettingsPage
    let select: (SettingsPage) -> Void
    var body: some View {
        Group {
            switch page {
            case .meter: MeterSettings(controller: controller)
            case .themes: ThemeSettings(controller: controller) { select(.firmware) }
            case .firmware: FirmwareSettings(installer: controller.installer)
            case .general: GeneralSettings(controller: controller)
            }
        }
        .frame(width: 560, height: 490)
        .formStyle(.grouped)
        .toggleStyle(.switch)
    }
}

private struct Gain: View {
    let title: String
    @Binding var value: Double
    var body: some View {
        HStack(spacing: 14) {
            Text(title)
            Spacer(minLength: 8)
            Slider(value: $value, in: -12...12, step: 1)
                .frame(width: 205).accessibilityLabel(title)
                .accessibilityValue("\(Int(value)) decibels")
            Button { value = 0 } label: {
                Text(String(format: "%+.0f dB", value)).monospacedDigit()
                    .frame(width: 54, alignment: .trailing)
            }
            .buttonStyle(.link)
            .help("Reset to 0 dB")
            .accessibilityLabel("Reset \(title) to 0 dB")
        }
    }
}

private struct MeterSettings: View {
    @ObservedObject var controller: Controller
    var body: some View {
        Form {
            Section("Playback") {
                Toggle("Automatic range", isOn: $controller.autoRange)
                Text(controller.autoRange
                     ? "Adapts to the music so quieter songs can use the full height of both bars."
                     : "Uses a fixed scale across songs. Louder sounds light more LEDs.")
                    .font(.callout).foregroundStyle(.secondary)
                Gain(title: controller.autoRange ? "Music trim" : "Sensitivity", value: $controller.musicGain)
            }
            Section("Microphone") {
                Toggle("Follow microphone", isOn: $controller.followMic)
                Text("Both bars follow the microphone another app is using, even if it differs from your Mac’s default input.")
                    .font(.callout).foregroundStyle(.secondary)
                Gain(title: "Mic sensitivity", value: $controller.micGain)
                    .disabled(!controller.followMic)
                Toggle("Smooth transitions", isOn: $controller.smooth)
                    .disabled(!controller.followMic)
            }
            if controller.followMic && controller.running && controller.reading.connected {
                Label(controller.reading.micStatus, systemImage: controller.reading.microphone ? "mic.fill" : "mic")
                    .foregroundStyle(.secondary)
            }
        }
    }
}

private struct GeneralSettings: View {
    @ObservedObject var controller: Controller
    private var version: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
    }
    var body: some View {
        Form {
            Section {
                HStack(spacing: 12) {
                    Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 48, height: 48)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Air75 Meter").font(.headline)
                        Text("Version \(version)").foregroundStyle(.secondary).font(.callout)
                    }
                    Spacer()
                    Link("GitHub", destination: URL(string: "https://github.com/rayhanadev/air75-meter")!)
                }
                Toggle("Open at login", isOn: Binding(get: { controller.loginStatus == .enabled },
                                                     set: controller.setLogin))
                    .disabled(controller.loginStatus == .requiresApproval)
                if controller.loginStatus == .requiresApproval {
                    Button("Allow Air75 Meter in Login Items…") { SMAppService.openSystemSettingsLoginItems() }
                } else if !controller.loginError.isEmpty {
                    Text(controller.loginError).foregroundStyle(.orange).font(.callout)
                }
            }
            Section("Permissions") {
                permission("Input Monitoring", "Opens the keyboard’s Bluetooth controls.", "Privacy_ListenEvent")
                permission("System Audio Recording", "Measures playback on the current output.", "Privacy_ScreenCapture")
                permission("Microphone", "Optional. Used when Follow microphone is on.", "Privacy_Microphone")
            }
            Text("Audio stays on this Mac and is never recorded. After changing permissions, quit and reopen Air75 Meter.")
                .foregroundStyle(.secondary).font(.callout)
        }
    }

    private func permission(_ title: String, _ detail: String, _ pane: String) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                Text(detail).foregroundStyle(.secondary).font(.callout)
            }
            Spacer()
            Button("Open…") {
                if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)") {
                    NSWorkspace.shared.open(url)
                }
            }.accessibilityLabel("Open \(title) settings")
        }
    }
}
