import Foundation

struct MeterReading: Equatable {
    var left = 0
    var right = 0
    var device = "Connecting…"
    var status = "Starting…"
    var connected = false
    var capsPaused = false
    var active = false
    var error = false
    var needsAccess = false
    var microphone = false
    var micStatus = "Mic idle"
}

struct StereoLevels: Equatable {
    var left = 0, right = 0
    var microphone = false

    // Both transports use seven bits of the LED byte, with Caps Lock clear.
    static func pack(_ n: Int) -> UInt8 {
        precondition((0...111).contains(n))
        return UInt8(((16 + n) & 126) << 1 | (n & 1))
    }
    static func selectTheme(_ id: Int) -> [UInt8] {
        precondition((0...9).contains(id))
        return [0xfd, pack(41 + id)]
    }

    var reports: [UInt8] {
        precondition((0...10).contains(left) && (0...10).contains(right))
        if microphone {
            precondition(left == right)
            return [0xfd,Self.pack(30 + left)]
        }
        if left == 10 && right != 10 { return [0xfd, Self.pack(right)] }
        return [Self.pack(left == 10 ? 110 : left * 11 + right)]
    }
    func transition(from last: StereoLevels?, reselect: Bool = false) -> [UInt8] {
        if last?.microphone == true {
            if !microphone { return [Self.pack(0)] + reports }
            if !reselect { return [Self.pack(30 + left)] }
        }
        return reports
    }
}

// Track the music BEFORE device gain. One common curve keeps real channel
// differences and makes turning down the speakers reduce both bars immediately.
struct MusicRange {
    private var history = [Double]()
    private var cursor = 0, counter = 0
    private var quiet = 0.0
    private(set) var top = -12.0
    private(set) var width = 6.0
    private var initialized = false

    mutating func observe(_ peak: UInt32, elapsed: Double) {
        let db = peak > 0 ? 20 * log10(Double(peak) / 1e6) : -120
        guard db > -49 else {
            quiet += elapsed
            if quiet > 1.6 && !history.isEmpty { self = MusicRange() }
            return
        }
        quiet = 0
        if history.count < 240 { history.append(db) }
        else { history[cursor] = db; cursor = (cursor + 1) % 240 }
        counter += 1
        guard history.count >= 24 && counter % 6 == 0 else { return }
        let sorted = history.sorted()
        let median = sorted[sorted.count/2]
        let strong = sorted[Int(Double(sorted.count-1)*0.96)]
        let target = max(-20, strong, median + 0.7)
        let spread = min(12.0,max(2.0,target - median))
        // A louder section can outgrow the old range quickly. Quiet breakdowns
        // should not abruptly inflate to full scale.
        if initialized {
            top += min(2.5, max(-0.45, (target - top) * 0.55))
            width += (spread - width) * 0.34
        } else {
            top = target
            width = spread
            initialized = true
        }
    }

    func map(_ db: Double) -> Double {
        // In the adaptive part, send a typical beat to about 7 lights and
        // reserve 10 for the strongest moments. Preserve the quiet tail.
        let distance = db - top
        if distance < -width { return -19 + (distance + width) * 1.4 }
        return -8 + distance * 11 / width
    }
}

// Use the same rise for an unmute and a return from the microphone. Start
// partway into the curve so the first 42 ms frame can light an LED.
private func arrivalProgress(_ elapsed: Double) -> Double {
    (elapsed + 0.035) / 0.210
}

private func blend(_ a: Int, _ b: Int, _ progress: Double) -> Int {
    let x = min(1, max(0, progress))
    let ease = x * x * (3 - 2 * x)
    return Int((Double(a) + Double(b - a) * ease).rounded())
}

struct Envelope {
    private var db = -100.0
    private static let thresholds: [Double] = [-70,-59,-50,-42,-35,-29,-23,-18,-13,-8]
    private static func height(at db: Double) -> Int {
        thresholds.firstIndex(where: { db < $0 }) ?? thresholds.count
    }

    // Fade the display independently of capture. The audio tap can still be
    // loud while the device is muted, so never feed those samples into the tail.
    enum MuteFade {
        case live
        case muted(since: Double, db: Double)
        case returning(since: Double, from: Int)

        // Only override the source handoff while this channel is fading.
        mutating func level(_ target: Int, muted: Bool, previous: Int, at now: Double) -> Int? {
            if muted {
                if case let .muted(start, db) = self {
                    // At 144 dB/s a full bar takes 458 ms.
                    return height(at: db - 144 * max(0, now - start))
                }
                // Remember even a silent mute. Otherwise the next loud frame
                // would skip the rise. Start lit bars at the midpoint of the band.
                let lower = previous > 0 ? thresholds[previous - 1] : -.infinity
                let upper = previous < thresholds.count ? thresholds[previous] : 0
                self = .muted(since: now, db: (lower + upper) / 2)
                return previous
            }
            if case .muted = self { self = .returning(since: now, from: previous) }
            guard case let .returning(start, from) = self else { return nil }
            let progress = arrivalProgress(now - start)
            if progress >= 1 { self = .live }
            return blend(from, target, progress)
        }
    }

    mutating func update(_ amplitude: UInt32, elapsed: Double, gain: Double,
                         output: OutputLevel = OutputLevel(mute:false,scalar:1,decibels:0,maximum:0),
                         range: MusicRange? = nil) -> Int {
        // Discard the captured envelope immediately. Only the display fades.
        if output.muted { db = -100; return 0 }
        let value = amplitude == 0 ? -120 : 20 * log10(Double(amplitude) / 1_000_000)
        let input = value < -73 ? -100 : min(0, (range?.map(value) ?? value) + gain)
        db = max(input, db - (db > -30 ? 118 : 175) * max(0,elapsed))
        return Self.height(at: db + output.db)
    }
}

// Both the preview and the keyboard use this last displayed frame.
struct SourceHandoff {
    private(set) var visible: StereoLevels?
    private var leftFade = Envelope.MuteFade.live, rightFade = Envelope.MuteFade.live
    private var origin = StereoLevels()
    private var targetMic = false
    private var start = 0.0
    private var leaving = 0.0
    private var moving = false
    private var arrival: Double?

    mutating func frame(_ target: StereoLevels, at now: Double, enabled: Bool,
                        muted: (left: Bool, right: Bool) = (false, false)) -> StereoLevels {
        var result = transition(target, at: now, enabled: enabled)
        if target.microphone || result.microphone {
            leftFade = .live
            rightFade = .live
        } else {
            let prior = visible?.microphone == false ? visible : nil
            // Aim at live playback directly so overlapping fades never compound.
            result.left = leftFade.level(target.left, muted: muted.left,
                                         previous: prior?.left ?? 0, at: now) ?? result.left
            result.right = rightFade.level(target.right, muted: muted.right,
                                           previous: prior?.right ?? 0, at: now) ?? result.right
        }
        visible = result
        return result
    }

    private mutating func transition(_ target: StereoLevels, at now: Double, enabled: Bool) -> StereoLevels {
        guard enabled, let prior = visible else {
            moving = false
            return target
        }
        if (moving ? targetMic : prior.microphone) != target.microphone {
            targetMic = target.microphone
            origin = prior
            start = now
            arrival = nil
            // If a call toggles rapidly, reverse course from the actual
            // displayed height. Never flash a previous full-height frame.
            leaving = origin.microphone == targetMic ? 0 : min(0.210, 0.042 * Double(max(origin.left,origin.right)))
            moving = true
        }
        guard moving else { return target }
        let t = max(0,now - start)
        var result = target
        if t + 0.002 < leaving {
            result = origin
            result.left = blend(origin.left,0,t / leaving)
            result.right = blend(origin.right,0,t / leaving)
        } else {
            let from = origin.microphone == targetMic ? origin : StereoLevels()
            let began = arrival ?? now
            arrival = began
            let progress = arrivalProgress(now - began)
            result.left = blend(from.left,target.left,progress)
            result.right = blend(from.right,target.right,progress)
            if progress >= 1 { moving = false }
        }
        return result
    }

    mutating func reset() { self = SourceHandoff() }
}
