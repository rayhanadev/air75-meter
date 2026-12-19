import Foundation
import IOKit.hid
import CoreGraphics

/// One output report, on the BLE keyboard interface only. No input callbacks.
final class BLEKeyboard {
    private var manager: IOHIDManager?
    private var device: IOHIDDevice?
    private var asked = false
    private(set) var needsAccess = false
    private var baseline: UInt8 = 0
    private var last: StereoLevels?
    private var lastSent = 0.0
    var theme = 0
    private var selectedTheme: Int?
    private var lastSelection = 0.0
    private(set) var name = "Air75 V3"
    private(set) var problem = ""
    var connected: Bool { device != nil }
    var caps: Bool {
        CGEventSource.flagsState(.combinedSessionState).contains(.maskAlphaShift)
    }

    func connect() -> Bool {
        problem = ""
        needsAccess = false
        let m = IOHIDManagerCreate(kCFAllocatorDefault, 0)
        let match: [String: Any] = [
            kIOHIDVendorIDKey: 0x07d7, kIOHIDTransportKey: "Bluetooth Low Energy",
            kIOHIDPrimaryUsagePageKey: 1, kIOHIDPrimaryUsageKey: 6
        ]
        IOHIDManagerSetDeviceMatching(m, match as CFDictionary)
        let targets = (IOHIDManagerCopyDevices(m) as? Set<IOHIDDevice> ?? []).filter {
            let n = IOHIDDeviceGetProperty($0, kIOHIDProductKey as CFString) as? String ?? ""
            return ["Air75 V3-1","Air75 V3-2","Air75 V3-3"].contains(n)
        }
        guard targets.count == 1, let d = targets.first else {
            if targets.count > 1 { problem = "Connect just one Air75 V3 over Bluetooth." }
            return false
        }
        // Check the public descriptor for the output report, without enumerating
        // input events. macOS gates opening this interface on Input Monitoring.
        let ledHeader: [UInt8] = [
            0x05,0x01,0x09,0x06,0xa1,0x01,0x05,0x07,0x85,0x06,0x19,0xe0,0x29,0xe7,
            0x15,0x00,0x25,0x01,0x75,0x01,0x95,0x08,0x81,0x02,0x05,0x08,0x95,0x05,
            0x75,0x01,0x19,0x01,0x29,0x05,0x91,0x02,0x95,0x01,0x75,0x03,0x91,0x01
        ]
        guard let descriptor = IOHIDDeviceGetProperty(d,"ReportDescriptor" as CFString) as? Data,
              descriptor.count == 249, descriptor.starts(with: ledHeader),
              IOHIDDeviceGetProperty(d, "MaxOutputReportSize" as CFString) as? Int == 2 else {
            problem = "Could not verify the Air75 V3 LED output report."
            return false
        }
        let rc = IOHIDDeviceOpen(d, 0)
        guard rc == kIOReturnSuccess else {
            if rc == kIOReturnNotPermitted {
                let access = IOHIDCheckAccess(kIOHIDRequestTypeListenEvent)
                if access != kIOHIDAccessTypeGranted {
                    needsAccess = true
                    problem = "macOS requires Input Monitoring for keyboard LED access. Air75 Meter never reads keystrokes."
                    if !asked {
                        asked = true
                        DispatchQueue.main.async { _ = IOHIDRequestAccess(kIOHIDRequestTypeListenEvent) }
                    }
                } else {
                    problem = "Quit and reopen Air75 Meter to finish enabling keyboard access."
                }
            } else {
                problem = String(format: "Cannot open LED controls (0x%08x).", rc)
            }
            return false
        }
        var report: [UInt8] = [6, 0], length = 2
        guard IOHIDDeviceGetReport(d, kIOHIDReportTypeOutput, 6, &report, &length) == kIOReturnSuccess,
              length == 2, report[0] == 6 else {
            IOHIDDeviceClose(d,0)
            problem = "Can't read the keyboard indicators. Reconnecting…"
            return false
        }
        // Clear any interrupted extended sequence before sending an ordinary level.
        manager = m
        device = d
        name = IOHIDDeviceGetProperty(d, kIOHIDProductKey as CFString) as? String ?? "Air75 V3"
        baseline = report[1] < 32 ? report[1] & 0xfd : 0
        if report[1] >= 0x20 && !write(baseline | (caps ? 2 : 0)) {
            close(restore: false)
            problem = "Bluetooth interrupted. Reconnecting…"
            return false
        }
        return true
    }

    private func write(_ value: UInt8) -> Bool {
        guard let d = device else { return false }
        let bytes: [UInt8] = [6,value]
        return IOHIDDeviceSetReport(d,kIOHIDReportTypeOutput,6,bytes,bytes.count) == kIOReturnSuccess
    }

    func releaseBars() {
        selectedTheme = nil
        if last != nil {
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
            if caps { releaseBars(); return true }
            guard write(byte) else {
                _ = write(baseline | (caps ? 2 : 0))
                close(restore: false)
                return false
            }
        }
        selectedTheme = theme
        last = levels
        lastSent = now
        return true
    }

    func close(restore: Bool = true) {
        if restore { releaseBars() }
        selectedTheme = nil
        if let d = device { IOHIDDeviceClose(d,0) }
        last = nil
        device = nil
        manager = nil
    }
}
