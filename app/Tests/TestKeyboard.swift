import Foundation
import IOKit.hid

// Model a changing set of HID services without opening a keyboard or requesting access.
private final class FakeHID: MeterHID {
    var caps = false
    var devices: [MeterEndpoint] = []
    var busy: MeterEndpoint?
    var baseline: UInt8? = 5
    var failOn: UInt8?
    var capsAfter: UInt8?
    private(set) var active: MeterEndpoint?
    private(set) var attempts: [MeterEndpoint] = []
    private(set) var sent: [UInt64: [UInt8]] = [:]

    func scan() -> [MeterEndpoint] { devices }

    func open(_ endpoint: MeterEndpoint) -> IOReturn {
        precondition(active == nil && devices.contains(endpoint))
        attempts.append(endpoint)
        guard endpoint != busy else { return kIOReturnExclusiveAccess }
        active = endpoint
        return kIOReturnSuccess
    }

    func indicators() -> UInt8? {
        precondition(active?.kind == .bluetooth)
        return baseline
    }

    func write(reportID: Int, bytes: [UInt8]) -> Bool {
        guard let endpoint = active, let byte = bytes.last else { preconditionFailure() }
        if endpoint.kind == .bluetooth {
            precondition(reportID == 6 && bytes == [6, byte])
        } else {
            precondition(reportID == 0 && bytes == [byte])
        }
        guard byte != failOn else { return false }
        sent[endpoint.id, default: []].append(byte)
        if byte == capsAfter {
            caps = true
            capsAfter = nil
        }
        return true
    }

    func close() { active = nil }
    func stop() { precondition(active == nil) }
}

@main
struct TestKeyboard {
    static let ble = MeterEndpoint(id: 1, location: 10, kind: .bluetooth)
    static let boot = MeterEndpoint(id: 2, location: 20, kind: .usbBoot)
    static let control = MeterEndpoint(id: 3, location: 20, kind: .usbControl)
    static let voice = StereoLevels(left: 7, right: 7, microphone: true)
    static let peak = StereoLevels(left: 10, right: 3)

    static func switchLinks() {
        let hid = FakeHID(), keyboard = MeterKeyboard(hid: hid)
        keyboard.theme = 3
        let frame = StereoLevels.selectTheme(3) + voice.reports
        precondition(!keyboard.refresh(now: 0))
        hid.devices = [ble]
        precondition(keyboard.refresh(now: 2) && keyboard.name.contains("Bluetooth"))
        precondition(keyboard.display(voice, now: 2))
        precondition(hid.sent[ble.id] == [5] + frame)

        // Charging must not steal an active Bluetooth meter.
        hid.devices = [control, ble, boot]
        precondition(keyboard.refresh(now: 2.5) && hid.active == ble)
        precondition(keyboard.display(voice, now: 2.5))
        hid.devices = [ble]
        precondition(keyboard.refresh(now: 3) && hid.attempts == [ble])
        precondition(hid.sent[ble.id] == [5] + frame)

        // The mode switch disconnects Bluetooth, leaving the USB interfaces.
        hid.devices = [control, boot]
        precondition(keyboard.refresh(now: 4) && keyboard.name.contains("USB"))
        precondition(hid.active == boot && hid.sent[ble.id]?.last == hid.baseline)
        precondition(keyboard.display(voice, now: 4))
        precondition(hid.sent[boot.id] == [0] + frame)
        precondition(keyboard.display(voice, now: 4.04))
        precondition(hid.sent[boot.id] == [0] + frame)

        // Switching back to wireless with the cable attached restores the
        // palette and microphone frame on Bluetooth.
        hid.devices = [control, ble, boot]
        precondition(keyboard.refresh(now: 6) && hid.active == ble)
        precondition(hid.sent[boot.id]?.last == 0)
        precondition(keyboard.display(voice, now: 6))
        precondition(hid.sent[ble.id]?.suffix(frame.count) == frame[...])
        hid.caps = true
        keyboard.releaseBars()
        precondition(hid.sent[ble.id]?.last == 7)
        hid.caps = false
        precondition(keyboard.display(voice, now: 6.1))
        precondition(hid.sent[ble.id]?.suffix(frame.count) == frame[...])
        hid.devices = []
        precondition(!keyboard.refresh(now: 8) && !keyboard.connected && hid.active == nil)
        hid.devices = [boot, ble, control]
        precondition(keyboard.refresh(now: 10))
        precondition(hid.active == ble)
        precondition(keyboard.display(peak, now: 10))
        let stereo = StereoLevels.selectTheme(3) + peak.reports
        precondition(hid.sent[ble.id]?.suffix(stereo.count) == stereo[...])
        keyboard.close()
        precondition(!keyboard.connected && hid.sent[ble.id]?.last == hid.baseline)
    }

    static func exclusiveAccess() {
        let hid = FakeHID(), keyboard = MeterKeyboard(hid: hid)
        hid.devices = [boot, control]
        hid.busy = boot
        precondition(keyboard.refresh(now: 0) && hid.active == control)
        precondition(hid.attempts == [boot, control])
        precondition(keyboard.display(peak, now: 0))
        precondition(hid.sent[control.id] == [0] + peak.reports)
        precondition(keyboard.refresh(now: 2) && hid.attempts.count == 2)
        hid.caps = true
        keyboard.releaseBars()
        precondition(hid.sent[control.id]?.last == 2)
        hid.caps = false
        precondition(keyboard.display(peak, now: 2.1))
        // Reattaching at the same physical port creates a new registry ID.
        let replacement = MeterEndpoint(id: 6, location: control.location, kind: .usbControl)
        hid.devices = [replacement]
        precondition(keyboard.refresh(now: 4) && hid.active == replacement)
        precondition(keyboard.display(peak, now: 4))
        precondition(hid.sent[replacement.id] == [0] + peak.reports)
        keyboard.close()
        precondition(hid.sent[replacement.id]?.last == 0)
    }

    static func capsDuringFirstFrame() {
        for port in [ble, boot, control] {
            let hid = FakeHID(), keyboard = MeterKeyboard(hid: hid)
            keyboard.theme = 3
            hid.devices = [port]
            let baseline: UInt8 = port == ble ? 5 : 0
            precondition(keyboard.refresh(now: 0))
            hid.capsAfter = 0xfd
            precondition(keyboard.display(voice, now: 0) && hid.caps)
            let interrupted: [UInt8] = [baseline, 0xfd, baseline | 2]
            precondition(hid.sent[port.id] == interrupted)
            keyboard.releaseBars()
            precondition(hid.sent[port.id] == interrupted)
            hid.caps = false
            precondition(keyboard.display(voice, now: 0.1))
            precondition(hid.sent[port.id] == interrupted + StereoLevels.selectTheme(3) + voice.reports)
            keyboard.close()
        }
    }

    static func failClosed() {
        let hid = FakeHID(), keyboard = MeterKeyboard(hid: hid)
        hid.devices = [ble, MeterEndpoint(id: 4, location: 11, kind: .bluetooth)]
        precondition(!keyboard.refresh(now: 0))
        hid.devices = [boot, control, MeterEndpoint(id: 5, location: 21, kind: .usbBoot)]
        precondition(!keyboard.refresh(now: 2))
        precondition(hid.attempts.isEmpty && hid.sent.isEmpty)
        hid.devices = [ble]
        hid.baseline = nil
        precondition(!keyboard.refresh(now: 4) && hid.active == nil && hid.sent.isEmpty)
        // A stale prefix needs a reset. A failed second byte must not carry over.
        hid.baseline = 0xfd
        precondition(keyboard.refresh(now: 6) && hid.sent[ble.id] == [0])
        hid.failOn = peak.reports.last
        precondition(!keyboard.display(peak, now: 6) && !keyboard.connected)
        hid.failOn = nil
        hid.devices = [boot]
        precondition(keyboard.refresh(now: 8))
        precondition(keyboard.display(peak, now: 8))
        precondition(hid.sent[boot.id] == [0] + peak.reports)
        keyboard.close()
    }

    static func main() {
        switchLinks()
        exclusiveAccess()
        capsDuringFirstFrame()
        failClosed()
        print("PASS USB and Bluetooth handoff, theme replay, indicator restoration, contention and recovery")
    }
}
