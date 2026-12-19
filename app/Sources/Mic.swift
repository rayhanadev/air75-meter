import Foundation
import CoreAudio
import AudioToolbox
import AVFoundation

struct MicReading {
    var inUse = false
    var level = 0
    var status = ""
}

// Apps can open a specific input without changing the Mac's default. Only
// consider devices reported by an active client other than this meter.
struct MicActivity {
    private var inputs = Set<AudioDeviceID>()

    mutating func include(pid: pid_t, inputs devices: [AudioDeviceID]) {
        guard pid > 0, pid != getpid() else { return }
        inputs.formUnion(devices)
    }

    func select(keeping existing: AudioDeviceID?, defaultInput: AudioDeviceID,
                usable: (AudioDeviceID) -> Bool) -> AudioDeviceID? {
        let active = inputs.filter(usable)
        if let existing, active.contains(existing) { return existing }
        if active.contains(defaultInput) { return defaultInput }
        return active.min()
    }
}

// The only data read from the input queue is its built-in level meter.
// Buffers are returned directly to Core Audio, without touching the samples.
private func recycleMic(_ context: UnsafeMutableRawPointer?, _ queue: AudioQueueRef,
                        _ buffer: AudioQueueBufferRef, _ time: UnsafePointer<AudioTimeStamp>,
                        _ count: UInt32, _ descriptions: UnsafePointer<AudioStreamPacketDescription>?) {
    _ = AudioQueueEnqueueBuffer(queue, buffer, 0, nil)
}

private enum MicHAL {
    static let system = AudioObjectID(kAudioObjectSystemObject)
    static let global = kAudioObjectPropertyScopeGlobal
    static let input = kAudioDevicePropertyScopeInput

    static func scalar<T>(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector,
                          _ seed: T, scope: UInt32 = global, channel: UInt32 = 0) -> T? {
        var address = AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: channel)
        guard AudioObjectHasProperty(object, &address) else { return nil }
        var x = seed, size = UInt32(MemoryLayout<T>.size)
        let result = withUnsafeMutableBytes(of: &x) {
            AudioObjectGetPropertyData(object, &address, 0, nil, &size, $0.baseAddress!)
        }
        return result == noErr && size == MemoryLayout<T>.size ? x : nil
    }

    static func ids(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector,
                    scope: UInt32 = global) -> [AudioObjectID] {
        var address = AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: 0)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(object, &address, 0, nil, &size) == noErr,
              size > 0, size <= 262144, size % 4 == 0 else { return [] }
        var list = [AudioObjectID](repeating: 0, count: Int(size / 4))
        let status = list.withUnsafeMutableBytes {
            AudioObjectGetPropertyData(object, &address, 0, nil, &size, $0.baseAddress!)
        }
        return status == noErr ? Array(list.prefix(Int(size / 4))) : []
    }

    static var current: AudioDeviceID {
        scalar(system, kAudioHardwarePropertyDefaultInputDevice, UInt32(0)) ?? 0
    }

    static func isPhysical(_ device: AudioDeviceID) -> Bool {
        guard device != 0, let type = scalar(device, kAudioDevicePropertyTransportType, UInt32(0)) else {
            return false
        }
        switch type {
        case kAudioDeviceTransportTypeBuiltIn, kAudioDeviceTransportTypeUSB,
             kAudioDeviceTransportTypeBluetooth, kAudioDeviceTransportTypeBluetoothLE,
             kAudioDeviceTransportTypeThunderbolt, kAudioDeviceTransportTypePCI,
             kAudioDeviceTransportTypeFireWire, kAudioDeviceTransportTypeContinuityCaptureWired,
             kAudioDeviceTransportTypeContinuityCaptureWireless:
            return true
        default:
            return false   // Excludes system-audio taps, aggregate and virtual devices.
        }
    }

    static func muted(_ device: AudioDeviceID) -> Bool {
        for channel: UInt32 in [0, 1] {
            if scalar(device, kAudioDevicePropertyMute, UInt32(0), scope: input, channel: channel) == 1 ||
                scalar(device, kAudioDevicePropertyVolumeScalar, Float(0), scope: input, channel: channel) == 0 {
                return true
            }
        }
        return false
    }

    static func activeInput(keeping existing: AudioDeviceID?) -> AudioDeviceID? {
        var activity = MicActivity()
        for process in ids(system, kAudioHardwarePropertyProcessObjectList) {
            guard scalar(process, kAudioProcessPropertyIsRunningInput, UInt32(0)) == 1,
                  let pid = scalar(process, kAudioProcessPropertyPID, pid_t(0)) else { continue }
            activity.include(pid: pid, inputs: ids(process, kAudioProcessPropertyDevices, scope: input))
        }
        return activity.select(keeping: existing, defaultInput: current) { device in
            isPhysical(device) &&
            scalar(device, kAudioDevicePropertyDeviceIsAlive, UInt32(0)) == 1 &&
            scalar(device, kAudioDevicePropertyDeviceIsRunningSomewhere, UInt32(0)) == 1 &&
            !ids(device, kAudioDevicePropertyStreams, scope: input).isEmpty && !muted(device)
        }
    }

    static func name(_ id: AudioDeviceID) -> String? {
        let value = scalar(id, kAudioObjectPropertyName, Optional<Unmanaged<CFString>>.none) ?? nil
        return value?.takeRetainedValue() as String?
    }
}

private final class InputLevels {
    let device: AudioDeviceID
    private let queue: AudioQueueRef

    init?(_ id: AudioDeviceID) {
        guard let rate = MicHAL.scalar(id, kAudioDevicePropertyNominalSampleRate, 0.0),
              rate.isFinite, (8000...384000).contains(rate),
              let uid = MicHAL.scalar(id, kAudioDevicePropertyDeviceUID,
                                      Optional<Unmanaged<CFString>>.none) ?? nil else { return nil }
        defer { uid.release() }
        var format = AudioStreamBasicDescription(
            mSampleRate: rate, mFormatID: kAudioFormatLinearPCM,
            mFormatFlags: kAudioFormatFlagIsSignedInteger | kAudioFormatFlagIsPacked,
            mBytesPerPacket: 2, mFramesPerPacket: 1, mBytesPerFrame: 2,
            mChannelsPerFrame: 1, mBitsPerChannel: 16, mReserved: 0)
        var handle: AudioQueueRef?
        guard AudioQueueNewInput(&format, recycleMic, nil, nil, nil, 0, &handle) == noErr,
              let q = handle else { return nil }
        var started = false
        defer { if !started { AudioQueueDispose(q, true) } }
        var target = uid, enabled: UInt32 = 1
        guard AudioQueueSetProperty(q, kAudioQueueProperty_CurrentDevice, &target,
                                    UInt32(MemoryLayout.size(ofValue: target))) == noErr,
              AudioQueueSetProperty(q, kAudioQueueProperty_EnableLevelMetering, &enabled, 4) == noErr
        else { return nil }
        for _ in 0..<3 {
            var slot: AudioQueueBufferRef?
            guard AudioQueueAllocateBuffer(q, UInt32(rate / 50) * 2, &slot) == noErr,
                  let buffer = slot, AudioQueueEnqueueBuffer(q,buffer,0,nil) == noErr else { return nil }
        }
        // Recheck immediately before starting, including after a permission dialog.
        guard MicHAL.activeInput(keeping: id) == id,
              AudioQueueStart(q, nil) == noErr else { return nil }
        started = true
        device = id
        queue = q
    }

    deinit {
        AudioQueueStop(queue, true)
        AudioQueueDispose(queue, true)
    }

    func readDB() -> Double? {
        var power = AudioQueueLevelMeterState(), size = UInt32(MemoryLayout<AudioQueueLevelMeterState>.size)
        guard AudioQueueGetProperty(queue, kAudioQueueProperty_CurrentLevelMeterDB,
                                    &power, &size) == noErr else { return nil }
        let rms = Double(power.mAveragePower)
        return rms.isFinite ? min(0, rms) : -120
    }
}

struct VoiceEnvelope {
    private var last = 0.0, db = -100.0
    mutating func update(_ sample: Double, now: Double) -> Int {
        db = max(sample, db - max(0, now - last) * 185)
        last = now
        let limits: [Double] = [-57, -51, -46, -41, -36, -32, -28, -24, -19, -13]
        return limits.firstIndex(where: { db < $0 }) ?? 10
    }
}

// update() and stop() are both called from the meter's serial control queue.
final class MicMeter {
    var gain: Double = 0
    private var readAfter = 0.0
    private var stream: InputLevels?
    private var nextScan = 0.0, nextTry = 0.0
    private var asked = false
    private var message = "Mic idle"
    private var envelope = VoiceEnvelope()

    func stop() {
        stream = nil
        envelope = VoiceEnvelope()
        nextScan = 0
        nextTry = 0
        message = "Mic idle"
    }

    func update(enabled: Bool, now: Double) -> MicReading {
        guard enabled else { stop(); return MicReading() }
        if let capture = stream, MicHAL.muted(capture.device) {
            stop()
        }
        if now >= nextScan {
            let id = MicHAL.activeInput(keeping: stream?.device)
            if stream != nil && stream?.device != id { stop() }
            nextScan = now + 0.12
            guard let id else {
                nextTry = 0
                message = "Mic idle"
                return MicReading(status: message)
            }
            switch AVCaptureDevice.authorizationStatus(for: .audio) {
            case .authorized:
                if stream == nil, now >= nextTry {
                    nextTry = now + 1.2
                    stream = InputLevels(id)
                    readAfter = now + 0.06
                    message = stream == nil ? "Mic unavailable" :
                        MicHAL.name(id).map { "Mic active · \($0)" } ?? "Mic active"
                }
            case .notDetermined:
                if !asked {
                    asked = true
                    AVCaptureDevice.requestAccess(for: .audio) { _ in }
                }
                message = "Allow mic access"
            default:
                stream = nil
                message = "Mic access blocked"
            }
        }
        guard let capture = stream else { return MicReading(status: message) }
        if now < readAfter { return MicReading(inUse: true, status: message) }
        guard let db = capture.readDB() else {
            stop()
            message = "Mic unavailable"
            nextScan = now + 1.2
            return MicReading(status: message)
        }
        let level = envelope.update(db + min(12, max(-12, gain)), now: now)
        return MicReading(inUse: true, level: level, status: message)
    }
}
