import Foundation
import CryptoKit
import IOKit.hid
import CoreGraphics

struct MeterEndpoint: Equatable {
    enum Kind {
        case usbBoot, usbControl, bluetooth
    }
    let id: UInt64
    let location: UInt32
    let kind: Kind

    // Pin the individual report maps. A wired Air75 also exposes an NKRO
    // keyboard and a 64-byte configuration interface. Neither is an LED port.
    static func identify(vendor: Int, product: Int, name: String, transport: String,
                         usage: Int, size: Int, descriptor: Data) -> Kind? {
        let digest = SHA256.hash(data: descriptor).map { String(format: "%02x", $0) }.joined()
        switch (transport, vendor, usage, size, descriptor.count) {
        case ("USB", 0x19f5, _, 1, _) where product == 0x1028 && name == "Air75 V3":
            // Interface 0 has no interrupt OUT pipe. If another keyboard utility
            // owns it, interface 2 reaches the same HID SET_REPORT control path.
            if usage == 6 && digest == "f9655a3edfbbd6456802a9643cd138ee859aa1f1ae03bc21c522edfac1343ae2" {
                return .usbBoot
            }
            if usage == 2 && digest == "a98f77e877f23f8f629525688782e034c9b56cca7f4606354abdd8f0605b3baa" {
                return .usbControl
            }
        case ("Bluetooth Low Energy", 0x07d7, 6, 2, 249):
            if ["Air75 V3-1", "Air75 V3-2", "Air75 V3-3"].contains(name),
               digest == "1f9f292b262fa0afbe1c941f6039e85e0e5beeb4c6aebf141a52c2ca129a5114" {
                return .bluetooth
            }
        default: break
        }
        return nil
    }
}

protocol MeterHID: AnyObject {
    var caps: Bool { get }
    func scan() -> [MeterEndpoint]
    func open(_ endpoint: MeterEndpoint) -> IOReturn
    func indicators() -> UInt8?
    func write(reportID: Int, bytes: [UInt8]) -> Bool
    func close()
    func stop()
}

// Track arrival/removal on the engine queue, including during silence and
// Caps Lock. No input reports, input callbacks or exclusive opens.
final class MacMeterHID: MeterHID {
    private let queue: DispatchQueue
    private var manager: IOHIDManager?
    private var ports = [UInt64: IOHIDDevice]()
    private var device: IOHIDDevice?

    init(queue: DispatchQueue) { self.queue = queue }
    var caps: Bool {
        CGEventSource.flagsState(.combinedSessionState).contains(.maskAlphaShift)
    }

    private func discover() -> IOHIDManager {
        if let manager { return manager }
        let m = IOHIDManagerCreate(kCFAllocatorDefault, IOHIDManagerOptions.independentDevices.rawValue)
        let matches: [[String: Any]] = [
            [kIOHIDVendorIDKey: 0x07d7, kIOHIDTransportKey: "Bluetooth Low Energy",
             kIOHIDPrimaryUsagePageKey: 1, kIOHIDPrimaryUsageKey: 6],
            [kIOHIDVendorIDKey: 0x19f5, kIOHIDProductIDKey: 0x1028,
             kIOHIDTransportKey: "USB", kIOHIDPrimaryUsagePageKey: 1]
        ]
        IOHIDManagerSetDeviceMatchingMultiple(m, matches as CFArray)
        IOHIDManagerSetDispatchQueue(m, queue)
        // Cancellation completes asynchronously, even when stop() runs on this queue.
        let lifetime = Unmanaged.passRetained(m)
        IOHIDManagerSetCancelHandler(m) { lifetime.release() }
        IOHIDManagerActivate(m)
        manager = m
        return m
    }

    func scan() -> [MeterEndpoint] {
        let devices = IOHIDManagerCopyDevices(discover()) as? Set<IOHIDDevice> ?? []
        ports.removeAll(keepingCapacity: true)
        return devices.compactMap { d in
            func number(_ key: String) -> Int {
                IOHIDDeviceGetProperty(d, key as CFString) as? Int ?? -1
            }
            func string(_ key: String) -> String {
                IOHIDDeviceGetProperty(d, key as CFString) as? String ?? ""
            }
            var id: UInt64 = 0
            guard IORegistryEntryGetRegistryEntryID(IOHIDDeviceGetService(d), &id) == KERN_SUCCESS,
                  let data = IOHIDDeviceGetProperty(d, "ReportDescriptor" as CFString) as? Data,
                  let kind = MeterEndpoint.identify(
                    vendor: number(kIOHIDVendorIDKey), product: number(kIOHIDProductIDKey),
                    name: string(kIOHIDProductKey), transport: string(kIOHIDTransportKey),
                    usage: number(kIOHIDPrimaryUsageKey), size: number("MaxOutputReportSize"),
                    descriptor: data) else { return nil }
            let location = UInt32(exactly: number(kIOHIDLocationIDKey)) ?? 0
            guard kind == .bluetooth || location != 0 else { return nil }
            ports[id] = d
            return MeterEndpoint(id: id, location: location, kind: kind)
        }
    }

    func open(_ endpoint: MeterEndpoint) -> IOReturn {
        guard let d = ports[endpoint.id] else { return kIOReturnNoDevice }
        let rc = IOHIDDeviceOpen(d, 0)
        if rc == kIOReturnSuccess { device = d }
        return rc
    }

    func indicators() -> UInt8? {
        guard let device else { return nil }
        var report: [UInt8] = [6, 0], length = 2
        guard IOHIDDeviceGetReport(device, kIOHIDReportTypeOutput, 6, &report, &length) == kIOReturnSuccess,
              length == 2, report[0] == 6 else { return nil }
        return report[1]
    }

    func write(reportID: Int, bytes: [UInt8]) -> Bool {
        guard let device else { return false }
        return IOHIDDeviceSetReport(device, kIOHIDReportTypeOutput, CFIndex(reportID),
                                    bytes, bytes.count) == kIOReturnSuccess
    }

    func close() {
        if let device { IOHIDDeviceClose(device, 0) }
        device = nil
    }

    func stop() {
        close()
        ports.removeAll()
        if let manager { IOHIDManagerCancel(manager) }
        manager = nil
    }
}

final class MeterKeyboard {
    private let hid: MeterHID
    private var active: MeterEndpoint?
    private var nextScan = 0.0
    private var asked = false
    private(set) var needsAccess = false
    private(set) var problem = ""
    private var baseline: UInt8 = 0
    private var last: StereoLevels?
    private var lastSent = 0.0
    var theme = 0
    private var selectedTheme: Int?
    private var lastSelection = 0.0

    init(hid: MeterHID) { self.hid = hid }
    var connected: Bool { active != nil }
    var caps: Bool { hid.caps }
    var name: String {
        guard let active else { return "Air75 V3" }
        return active.kind == .bluetooth ? "Air75 V3 · Bluetooth" : "Air75 V3 · USB"
    }

    func refresh(now: Double) -> Bool {
        guard now >= nextScan else { return connected }
        nextScan = now + 0.35
        problem = ""
        needsAccess = false
        let devices = hid.scan()
        let wired = devices.filter { $0.kind != .bluetooth }
        let wireless = devices.filter { $0.kind == .bluetooth }
        // The USB interfaces enumerate even when the cable is only charging
        // the board. Switching to wired mode removes the Bluetooth service.
        let candidates = wireless.isEmpty
            ? wired.sorted { $0.kind == .usbBoot && $1.kind != .usbBoot }
            : wireless
        guard Set(wired.map(\.location)).count <= 1,
              Set(devices.map(\.kind)).count == devices.count else {
            disconnect()
            problem = "Connect just one Air75 V3."
            return false
        }
        if let active, candidates.contains(active) { return true }
        disconnect()
        var error: IOReturn = kIOReturnSuccess
        for port in candidates {
            let rc = hid.open(port)
            guard rc == kIOReturnSuccess else { error = rc; continue }
            active = port
            baseline = 0
            // Only BLE implements GET_REPORT. Wired SET_REPORT uses one
            // unnumbered byte. Reset any half-finished packet on either link.
            if port.kind == .bluetooth {
                guard let value = hid.indicators() else {
                    disconnect()
                    problem = "Can’t read the keyboard indicators. Reconnecting…"
                    return false
                }
                baseline = value < 32 ? value & 0xfd : 0
            }
            if write(baseline | (caps ? 2 : 0)) { return true }
            disconnect()
            error = kIOReturnIOError
        }
        if error != kIOReturnSuccess { explain(error) }
        return false
    }

    private func explain(_ rc: IOReturn) {
        if rc == kIOReturnNotPermitted {
            if IOHIDCheckAccess(kIOHIDRequestTypeListenEvent) != kIOHIDAccessTypeGranted {
                needsAccess = true
                problem = "Allow Input Monitoring for keyboard LED access. Air75 Meter never reads keystrokes."
                if !asked {
                    asked = true
                    DispatchQueue.main.async { _ = IOHIDRequestAccess(kIOHIDRequestTypeListenEvent) }
                }
            } else {
                problem = "Quit and reopen Air75 Meter to finish enabling keyboard access."
            }
        } else if rc == kIOReturnExclusiveAccess {
            problem = "The keyboard is busy. Close other keyboard utilities."
        } else {
            problem = String(format: "Cannot open LED controls (0x%08x).", rc)
        }
    }

    private func write(_ value: UInt8) -> Bool {
        guard let active else { return false }
        if active.kind == .bluetooth { return hid.write(reportID: 6, bytes: [6, value]) }
        return hid.write(reportID: 0, bytes: [value])
    }

    func releaseBars(force: Bool = false) {
        selectedTheme = nil
        if force || last != nil {
            _ = write(baseline | (caps ? 2 : 0))
            last = nil
        }
    }

    func display(_ levels: StereoLevels, now: Double) -> Bool {
        // Never retransmit both parts of a steady extended peak. Reassert only
        // periodically in case macOS has refreshed its ordinary indicator byte.
        let select = theme != selectedTheme || (theme != 0 && now - lastSelection >= 5)
        guard select || last != levels || now - lastSent >= 1.5 else { return true }
        let resync = last == levels && levels.microphone && levels.left == 0 && now - lastSent >= 1.5
        // A palette selection leaves voice mode. Reselect the full frame afterward.
        // Older firmware ignores the reserved selector and keeps its classic colors.
        var packets = levels.transition(from: last, reselect: resync)
        if select {
            if theme != 0 || selectedTheme != nil {
                packets = StereoLevels.selectTheme(theme) + levels.reports
            }
            lastSelection = now
        }
        for byte in packets {
            // A prefix can already be on the wire before the first frame
            // finishes, while last is still nil. Clear that prefix too.
            if caps { releaseBars(force: true); return true }
            guard write(byte) else {
                _ = write(baseline | (caps ? 2 : 0))
                disconnect(restore: false)
                nextScan = now + 0.25
                return false
            }
        }
        selectedTheme = theme
        last = levels
        lastSent = now
        return true
    }

    private func disconnect(restore: Bool = true) {
        if restore { releaseBars() }
        if active != nil { hid.close() }
        active = nil
        baseline = 0
        selectedTheme = nil
        last = nil
    }

    func close() {
        disconnect()
        hid.stop()
        nextScan = 0
    }
}
