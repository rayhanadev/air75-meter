import Foundation

struct MeterReading: Equatable {
    var left = 0
    var right = 0
    var device = "Connecting…"
    var status = "Starting…"
    var connected = false
    var active = false
    var error = false
    var needsAccess = false
    var microphone = false
    var micStatus = "Mic idle"
}

struct StereoLevels: Equatable {
    var left = 0, right = 0
    var microphone = false

    // Report 6 leaves seven usable bits with Caps Lock clear.
    static func pack(_ n: Int) -> UInt8 {
        precondition((0...111).contains(n))
        return UInt8(((16 + n) & 126) << 1 | (n & 1))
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

struct Envelope {
    private var db = -100.0
    private static let thresholds: [Double] = [-70,-59,-50,-42,-35,-29,-23,-18,-13,-8]
    mutating func update(_ amplitude: UInt32, elapsed: Double, gain: Double,
                         output: OutputLevel = OutputLevel(mute:false,scalar:1,decibels:0,maximum:0),
                         range: MusicRange? = nil) -> Int {
        if output.muted { db = -100; return 0 }
        let value = amplitude == 0 ? -120 : 20 * log10(Double(amplitude) / 1_000_000)
        let input = value < -73 ? -100 : min(0, (range?.map(value) ?? value) + gain)
        // Smooth only the music. Mute and physical output gain act immediately.
        db = max(input, db - (db > -30 ? 118 : 175) * max(0,elapsed))
        return Self.thresholds.firstIndex(where: { db + output.db < $0 }) ?? 10
    }
}
