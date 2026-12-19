import Foundation
import CoreAudio
import AudioToolbox

struct OutputLevel: Equatable {
    let db: Double
    let muted: Bool
    let available: Bool

    // Device gain is already logarithmic. The scalar is a control position,
    // so avoid treating 50% as half amplitude unless there is no calibration.
    init(mute: Bool, scalar: Float?, decibels: Float?, maximum: Float?) {
        available = scalar != nil || decibels != nil
        muted = mute || scalar == 0 || decibels == -.infinity
        if muted {
            db = -120
        } else if let d = decibels, d.isFinite {
            let top = maximum.flatMap { $0.isFinite ? $0 : nil } ?? 0
            db = max(-120, min(0, Double(d - top)))
        } else if let s = scalar, s.isFinite, s > 0 {
            db = min(0, 20 * log10(Double(s)))
        } else {
            db = 0
        }
    }
}

private let global = kAudioObjectPropertyScopeGlobal
private let output = kAudioDevicePropertyScopeOutput

// All HAL reads happen on the control queue, never in the audio callback.
private func read<T>(_ device: AudioObjectID, _ key: AudioObjectPropertySelector,
                     _ scope: AudioObjectPropertyScope, _ element: UInt32, _ seed: T) -> T? {
    var address = AudioObjectPropertyAddress(mSelector:key, mScope:scope, mElement:element)
    guard AudioObjectHasProperty(device, &address) else { return nil }
    var value = seed, size = UInt32(MemoryLayout<T>.size)
    let rc = withUnsafeMutableBytes(of: &value) {
        AudioObjectGetPropertyData(device,&address,0,nil,&size,$0.baseAddress!)
    }
    return rc == noErr && size == MemoryLayout<T>.size ? value : nil
}

struct OutputRoute {
    let id: AudioDeviceID
    let name: String
    let rate: Double
    private let channels: (UInt32, UInt32)
    private let maxDB: [UInt32: Float]

    static var currentID: AudioDeviceID {
        read(AudioObjectID(kAudioObjectSystemObject),kAudioHardwarePropertyDefaultOutputDevice,
             global,0,UInt32(0)) ?? 0
    }
    static func rate(for device: AudioDeviceID) -> Double {
        read(device,kAudioDevicePropertyNominalSampleRate,global,0,0.0) ?? 0
    }
    init?(_ device: AudioDeviceID) {
        guard device != kAudioObjectUnknown,
              read(device,kAudioDevicePropertyDeviceIsAlive,global,0,UInt32(0)) != 0 else { return nil }
        id = device
        rate = Self.rate(for: device)
        let label: Unmanaged<CFString>? = read(device,kAudioObjectPropertyName,global,0,
                                               Optional<Unmanaged<CFString>>.none) ?? nil
        name = (label?.takeRetainedValue() as String?) ?? "Mac output"
        let pair = (UInt32(1),UInt32(2))
        channels = read(device,kAudioDevicePropertyPreferredChannelsForStereo,output,0,pair) ?? pair
        var maxima: [UInt32: Float] = [:]
        for channel in [0,channels.0,channels.1] {
            if let range = read(device,kAudioDevicePropertyVolumeRangeDecibels,output,channel,AudioValueRange()) {
                maxima[channel] = Float(range.mMaximum)
            }
        }
        maxDB = maxima
    }

    func levels() -> (OutputLevel,OutputLevel) {
        func isMuted(_ ch: UInt32) -> Bool {
            (read(id,kAudioDevicePropertyMute,output,ch,UInt32(0)) ?? 0) != 0
        }
        let mainMute = isMuted(0)
        func control(_ ch: UInt32, virtual: Bool = false) -> OutputLevel {
            let scalar = read(id, virtual ? kAudioHardwareServiceDeviceProperty_VirtualMainVolume :
                              kAudioDevicePropertyVolumeScalar, output, ch, Float(0))
            var db = read(id,kAudioDevicePropertyVolumeDecibels,output,ch,Float(0))
            if db == nil, let s = scalar {
                db = read(id,kAudioDevicePropertyVolumeScalarToDecibels,output,ch,s)
            }
            return OutputLevel(mute: mainMute || (ch != 0 && isMuted(ch)),
                               scalar: scalar, decibels: db, maximum: maxDB[ch])
        }
        let master = control(0)
        if master.muted || master.available { return (master,master) }
        let l = control(channels.0), r = control(channels.1)
        if l.available || r.available || l.muted || r.muted { return (l,r) }
        let fallback = control(0,virtual: true)
        return (fallback,fallback)
    }
}
