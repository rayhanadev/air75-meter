import Combine
import AppKit
import ServiceManagement
import SwiftUI

private let defaults = UserDefaults.standard

private func storedGain(_ key: String) -> Double {
    min(12, max(-12, defaults.double(forKey: key)))
}

final class Controller: ObservableObject {
    let engine = MeterEngine()
    let installer = FirmwareInstaller()
    private var updateWatcher: AnyCancellable?
    private var resumeAfterUpdate = false
    @Published var reading = MeterReading()
    @Published var running = true
    @Published var theme = MeterTheme(rawValue: defaults.integer(forKey: "theme")) ?? .classic {
        didSet {
            defaults.set(theme.rawValue, forKey: "theme")
            engine.setTheme(theme.rawValue)
        }
    }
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
        updateWatcher = installer.$state.sink { [weak self] state in
            guard let self else { return }
            if state == .writing {
                // Synchronously release LED control before the updater reboots the board.
                resumeAfterUpdate = running
                running = false
                engine.shutdown()
            } else if resumeAfterUpdate && (state == .success || state == .failed) {
                resumeAfterUpdate = false
                // Stock firmware uses ordinary keyboard indicators on both links.
                if !installer.restoredOriginal && !running { toggle() }
            }
        }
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
        engine.setTheme(theme.rawValue)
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
