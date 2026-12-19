import AppKit
import ServiceManagement
import SwiftUI

private let mint = Color(red: 0.34, green: 0.91, blue: 0.75)
private let panel = Color(white: 0.112)
private let defaults = UserDefaults.standard

private func storedGain(_ key: String) -> Double {
    min(12, max(-12, defaults.double(forKey: key)))
}

private final class Controller: ObservableObject {
    let engine = MeterEngine()
    @Published var reading = MeterReading()
    @Published var running = true
    @Published private var manual = storedGain("sensitivity")
    @Published private var trim = storedGain("autoTrim")
    @Published var autoRange = defaults.object(forKey: "autoRange") as? Bool ?? true {
        didSet {
            defaults.set(autoRange, forKey: "autoRange")
            engine.setAutoRange(autoRange)
            engine.setGain(musicGain)
        }
    }
    var musicGain: Double {
        get { autoRange ? trim : manual }
        set {
            if autoRange { trim = newValue } else { manual = newValue }
            defaults.set(newValue, forKey: autoRange ? "autoTrim" : "sensitivity")
            engine.setGain(newValue)
        }
    }
    @Published var smooth = defaults.object(forKey: "smooth") as? Bool ?? true {
        didSet {
            defaults.set(smooth, forKey:"smooth")
            engine.setSmooth(smooth)
        }
    }
    @Published var followMic = defaults.bool(forKey: "followMic") {
        didSet {
            defaults.set(followMic, forKey: "followMic")
            engine.setMicrophone(followMic)
        }
    }
    @Published var micGain = storedGain("micSensitivity") {
        didSet {
            defaults.set(micGain, forKey: "micSensitivity")
            engine.setMicGain(micGain)
        }
    }
    @Published private(set) var loginStatus: SMAppService.Status = .notRegistered
    @Published private(set) var loginError = ""

    func launch() {
        // The installer can request registration once. Subsequent user choices
        // in Login Items are authoritative, including removing the login item.
        if defaults.bool(forKey: "requestLogin") {
            defaults.removeObject(forKey: "requestLogin")
            setLogin(true)
        } else {
            refreshLogin()
        }
        engine.onUpdate = { [weak self] reading in self?.reading = reading }
        engine.setAutoRange(autoRange)
        engine.setGain(musicGain)
        engine.setSmooth(smooth)
        engine.setMicGain(micGain)
        engine.setMicrophone(followMic)
        engine.start()
    }

    func refreshLogin() {
        loginStatus = SMAppService.mainApp.status
        defaults.set(loginStatus.rawValue, forKey: "loginStatus")
        if loginStatus == .enabled || loginStatus == .requiresApproval { loginError = "" }
    }

    func setLogin(_ enabled: Bool) {
        loginError = ""
        let service = SMAppService.mainApp
        defer { refreshLogin() }
        do {
            let current = service.status
            if enabled && current != .enabled && current != .requiresApproval {
                try service.register()
            } else if !enabled && current == .enabled {
                try service.unregister()
            }
        } catch {
            loginError = error.localizedDescription
        }
    }

    func toggle() {
        running.toggle()
        if running { engine.start() } else { engine.pause() }
    }
}

private struct Strip: View {
    let side: String
    let level: Int
    let downward: Bool
    static let gradient: [Color] = [
        (0,95,80), (0,103,72), (0,110,57), (0,112,35), (8,116,15),
        (42,116,0), (96,94,0), (122,62,0), (127,25,0), (127,0,4)
    ].map { (r: Int, g: Int, b: Int) in
        Color(red: Double(r)/127, green: Double(g)/127, blue: Double(b)/127)
    }
    var body: some View {
        VStack(spacing: 7) {
            Text(side).font(.system(size: 11, weight: .semibold, design: .monospaced))
                .foregroundStyle(.secondary)
            VStack(spacing: 3) {
                ForEach(0..<10, id: \.self) { row in
                    let i = downward ? row + 1 : 10 - row
                    let color = Self.gradient[i-1]
                    RoundedRectangle(cornerRadius: 1.7)
                        .fill(i <= level ? color : Color(white: 0.18))
                        .frame(width: 15, height: 7)
                        .shadow(color: i <= level ? color.opacity(0.37) : .clear, radius: 3)
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(side == "L" ? "Left" : "Right")
        .accessibilityValue("\(level) of 10")
    }
}

private struct Keyboard: View {
    // Relative key widths, including the knob and the inverted T arrow cluster.
    static let rows: [[CGFloat]] = [
        Array(repeating: 1, count: 16),
        Array(repeating: 1, count: 13) + [2, 1],
        [1.5] + Array(repeating: 1, count: 12) + [1.5,1],
        [1.75] + Array(repeating: 1, count: 11) + [2.25,1],
        [2.25] + Array(repeating: 1, count: 10) + [1.75,1,1],
        [1.25,1.25,1.25,6.25,1,1,1,1,1,1]
    ]
    var body: some View {
        Canvas { context, size in
            let w = size.width / 16, h = size.height / 6
            for (row, widths) in Self.rows.enumerated() {
                var x: CGFloat = 0
                for (index,width) in widths.enumerated() {
                    let rect = CGRect(x: x, y: CGFloat(row)*h, width: w*width, height: h).insetBy(dx: 1.1, dy: 1.1)
                    let knob = row == 0 && index == 15
                    let accent = knob || (row == 0 && index == 0) || (row == 3 && index == 12)
                    let color = accent ? mint.opacity(0.63) : Color(white: width == 1 ? 0.28 : 0.39)
                    context.fill(knob ? Path(ellipseIn: rect) : Path(roundedRect: rect, cornerRadius: 2.4), with: .color(color))
                    x += w * width
                }
            }
        }
        .frame(height: 97).accessibilityHidden(true)
    }
}

private struct GainControl: View {
    let label: String
    @Binding var gain: Double

    var body: some View {
        HStack(spacing: 10) {
            Text(label).font(.system(size: 12, weight: .medium)).frame(width: 93, alignment: .leading)
            Slider(value: $gain, in: -12...12, step: 1)
                .tint(mint).accessibilityLabel(label)
                .accessibilityValue("\(Int(gain)) decibels")
            Button { gain = 0 } label: {
                Text(String(format: "%+.0f dB", gain))
                    .font(.system(size: 12, weight: .medium, design: .monospaced))
                    .foregroundStyle(mint)
                    .frame(width: 49, alignment: .trailing)
            }
            .buttonStyle(.plain)
            .help("Reset to 0 dB")
            .accessibilityLabel("Reset \(label) to zero")
        }
    }
}

private struct Preferences: View {
    @ObservedObject var controller: Controller

    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            Divider()
            Label("Settings", systemImage: "slider.horizontal.3")
                .font(.system(size: 13, weight: .semibold))
            Toggle(isOn: $controller.autoRange) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Auto range for music")
                    Text("Keeps strong beats visible at full volume.")
                        .foregroundStyle(.secondary).font(.system(size: 11))
                }.frame(maxWidth: .infinity, alignment: .leading)
            }
            Toggle(isOn: $controller.followMic) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Follow microphone")
                    Text("Both bars drop from the top while another app uses the mic.")
                        .foregroundStyle(.secondary).font(.system(size: 11))
                        .fixedSize(horizontal: false, vertical: true)
                }.frame(maxWidth: .infinity, alignment: .leading)
            }
            if controller.followMic {
                VStack(alignment: .leading, spacing: 5) {
                    let live = controller.running && controller.reading.microphone
                    Label(controller.running ? controller.reading.micStatus : "Microphone paused",
                          systemImage: live ? "mic.fill" : "mic")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(live ? mint : Color.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    GainControl(label: "Mic sensitivity", gain: $controller.micGain)
                    Toggle(isOn: $controller.smooth) {
                        Text("Smooth transitions").frame(maxWidth: .infinity, alignment: .leading)
                    }.help("Ease the bars back before changing direction.")
                }
            }
            Toggle(isOn: Binding(
                get: { controller.loginStatus == .enabled },
                set: { controller.setLogin($0) }
            )) {
                Text("Open at Login").frame(maxWidth: .infinity, alignment: .leading)
            }
            .disabled(controller.loginStatus == .requiresApproval)
            if controller.loginStatus == .requiresApproval {
                Button("Allow Air75 Meter in Login Items…") {
                    SMAppService.openSystemSettingsLoginItems()
                }
            } else if !controller.loginError.isEmpty {
                Text(controller.loginError).font(.caption).foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .toggleStyle(.switch)
        .controlSize(.small)
        .tint(mint)
    }
}

private struct Panel: View {
    @ObservedObject var controller: Controller
    let resize: (CGSize) -> Void
    private var reading: MeterReading { controller.reading }
    private var voice: Bool {
        controller.running && controller.followMic && reading.microphone
    }
    private var state: String {
        if !controller.running { return "Paused" }
        if reading.error { return "Check setup" }
        if !reading.connected { return "Waiting" }
        if voice { return "Mic live" }
        return reading.active ? "Live" : "Ready"
    }
    private var icon: String {
        if !controller.running { return "pause.fill" }
        return voice ? "mic.fill" : "waveform"
    }
    private var header: some View {
        HStack(spacing: 7) {
            Circle().fill(reading.connected ? mint : Color.secondary).frame(width: 7, height: 7)
            Text(reading.device).fontWeight(.semibold)
            if reading.connected { Text("Bluetooth").font(.caption).foregroundStyle(.secondary) }
            Spacer()
            Label(state, systemImage: icon)
                .foregroundStyle(reading.error ? Color.orange : (controller.running && (reading.active || voice) ? mint : Color.secondary))
        }
    }
    private var preview: some View {
        HStack(alignment: .bottom, spacing: 12) {
            Strip(side: "L", level: controller.running ? reading.left : 0, downward: voice)
            VStack(spacing: 7) {
                Text(voice ? "MICROPHONE" : "STEREO OUTPUT")
                    .font(.system(size: 10, weight: .medium, design: .monospaced))
                    .tracking(1.6).foregroundStyle(voice ? mint : Color.secondary)
                Keyboard()
            }
            Strip(side: "R", level: controller.running ? (voice ? reading.left : reading.right) : 0, downward: voice)
        }
        .padding(13)
        .background(Color(white: 0.063), in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(.white.opacity(0.07)))
    }
    private var actions: some View {
        HStack {
            Button { controller.toggle() } label: {
                Label(controller.running ? "Pause" : "Resume", systemImage: controller.running ? "pause.fill" : "play.fill")
                    .font(.system(size: 13, weight: .semibold))
                    .frame(minWidth: 105, minHeight: 32)
                    .foregroundStyle(Color.black)
                    .background(mint, in: Capsule())
                    .contentShape(Capsule())
            }.buttonStyle(.plain)
            Spacer()
            Button("Quit Air75 Meter") { NSApp.terminate(nil) }.keyboardShortcut("q")
        }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            header
            preview
            Text(controller.running ? reading.status : "Paused. Resume to follow audio.")
                .font(.system(size: 12)).foregroundStyle(reading.error && controller.running ? Color.orange : Color.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            if controller.running && reading.needsAccess {
                Button("Open Input Monitoring…") {
                    if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ListenEvent") {
                        NSWorkspace.shared.open(url)
                    }
                }
            }
            GainControl(label: controller.autoRange ? "Music trim" : "Sensitivity", gain: $controller.musicGain)
            Preferences(controller: controller)
            Divider()
            actions
            Label("Processed on this Mac. No audio is saved.", systemImage: "lock.shield")
                .font(.system(size: 11)).foregroundStyle(.secondary)
        }
        .padding(18)
        .frame(width: 380)
        .fixedSize(horizontal: true, vertical: true)
        .background(panel)
        .preferredColorScheme(.dark)
        .onGeometryChange(for: CGSize.self) { $0.size } action: { resize($0) }
    }
}

@main
private final class AppDelegate: NSObject, NSApplicationDelegate, NSPopoverDelegate {
    private let controller = Controller()
    private var item: NSStatusItem?
    private let popover = NSPopover()

    static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.setActivationPolicy(.accessory)
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        let menu = NSMenu()
        let applicationMenu = NSMenu()
        let close = applicationMenu.addItem(withTitle: "Close Air75 Meter", action: #selector(closePanel), keyEquivalent: "w")
        close.target = self
        applicationMenu.addItem(withTitle: "Quit Air75 Meter", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        let rootItem = NSMenuItem()
        rootItem.submenu = applicationMenu
        menu.addItem(rootItem)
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
        popover.appearance = NSAppearance(named: .darkAqua)
        popover.delegate = self
        popover.animates = false
        controller.launch()
    }

    private func showPanel() {
        guard let button = item?.button else { return }
        controller.refreshLogin()
        guard !popover.isShown else { return }
        // Only create the live SwiftUI preview when the controls are open.
        let root = Panel(controller: controller) { [weak self] size in
            guard let popover = self?.popover, popover.isShown, size.height > 0 else { return }
            let target = CGSize(width: size.width, height: ceil(size.height))
            if popover.contentSize != target { popover.contentSize = target }
        }
        let host = NSHostingController(rootView: root)
        host.sizingOptions = [.preferredContentSize, .intrinsicContentSize]
        popover.contentViewController = host
        popover.contentSize = host.view.fittingSize
        NSApp.activate()
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
    }

    @objc private func closePanel() { popover.performClose(nil) }
    @objc private func togglePanel() {
        if popover.isShown { closePanel() } else { showPanel() }
    }
    func popoverDidClose(_ notification: Notification) {
        popover.contentViewController = nil
    }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showPanel()
        return false
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
    func applicationWillTerminate(_ notification: Notification) { controller.engine.shutdown() }
}
