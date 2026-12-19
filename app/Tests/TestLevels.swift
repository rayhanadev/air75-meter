import Foundation
@main
struct TestLevels {
    static func testMuteRelease() {
        let silence = StereoLevels()
        let both = (true, true)
        for l in 0...10 {
            for r in 0...10 {
                var display = SourceHandoff()
                let initial = StereoLevels(left: l, right: r)
                var previous = display.frame(initial, at: 0, enabled: true)
                var trace = [Int]()
                for tick in 0...12 {
                    let frame = display.frame(silence, at: 1 + Double(tick) * 0.042,
                                              enabled: true, muted: both)
                    if tick == 0 { precondition(frame == initial) }
                    precondition(frame.left <= previous.left && frame.right <= previous.right)
                    if tick >= 11 { precondition(frame == silence) }
                    if l == 10 && tick == 5 { precondition((3...5).contains(frame.left)) }
                    if r == 5 && tick == 7 { precondition(frame.right == 0) }
                    trace.append(frame.left)
                    previous = frame
                }
                if l == 10 && r == 5 {
                    precondition(Set(trace) == Set(0...10))
                    print("Mute from full scale at 42 ms intervals", trace)
                }
                // Even a loud pre-mute tap must not restart the tail.
                precondition(display.frame(initial, at: 3, enabled: true, muted: both) == silence)
            }
        }

        var display = SourceHandoff()
        let music = StereoLevels(left: 10, right: 7)
        let mic = StereoLevels(left: 8, right: 8, microphone: true)
        _ = display.frame(music, at: 0, enabled: false)
        _ = display.frame(silence, at: 1, enabled: false, muted: (true, false))
        let one = display.frame(StereoLevels(left: 0, right: 4), at: 1.14,
                                enabled: false, muted: (true, false))
        precondition((1..<10).contains(one.left) && one.right == 4)
        // Unmute, then mute again while playing much more quietly.
        let quiet = StereoLevels(left: 2, right: 3)
        precondition(display.frame(quiet, at: 1.15, enabled: false) == quiet)
        precondition(display.frame(silence, at: 1.16, enabled: false, muted: both) == quiet)
        precondition(display.frame(silence, at: 1.4, enabled: false, muted: both) == silence)

        _ = display.frame(music, at: 2, enabled: true)
        _ = display.frame(silence, at: 2.1, enabled: true, muted: both)
        let tail = display.frame(silence, at: 2.25, enabled: true, muted: both)
        precondition(display.frame(mic, at: 2.26, enabled: true) == tail)
        _ = display.frame(mic, at: 2.5, enabled: true)
        precondition(display.frame(mic, at: 2.8, enabled: true, muted: both) == mic)
        _ = display.frame(music, at: 3, enabled: true)
        let arriving = display.frame(music, at: 3.22, enabled: true)
        precondition(!arriving.microphone && arriving.left < 10)
        precondition(display.frame(silence, at: 3.26, enabled: true, muted: both) == arriving)
        display.reset()
        precondition(display.frame(silence, at: 3.3, enabled: true, muted: both) == silence)
        print("PASS mute release at all 121 heights, partial mute, rapid unmute, mic handoff and reset")
    }

    static func main() {
        testMuteRelease()
        for theme in 0..<10 {
            let bytes = StereoLevels.selectTheme(theme)
            precondition(bytes == [0xfd, StereoLevels.pack(41 + theme)])
            precondition(bytes.allSatisfy { $0 & 2 == 0 })
        }
        print("PASS ten theme selectors with Caps Lock clear")
        var seen = Set<[UInt8]>()
        for l in 0...10 {
            for r in 0...10 {
                let bytes = StereoLevels(left: l, right: r).reports
                precondition(bytes.allSatisfy { $0 & 2 == 0 && $0 >= 32 })
                let last = Int(bytes.last!)
                let n = ((last >> 1) & ~1) + (last & 1) - 16
                precondition(n >= 0 && n <= 110)
                if bytes.count == 2 {
                    precondition(bytes[0] == 253 && l == 10 && n == r && r < 10)
                } else {
                    precondition(n == 110 ? (l == 10 && r == 10) : (l == n / 11 && r == n % 11))
                }
                seen.insert(bytes)
            }
        }
        precondition(seen.count == 121)
        print("PASS all 121 stereo level pairs round-trip without setting Caps Lock")
        for v in 0...10 {
            let voice = StereoLevels(left:v, right:v, microphone:true)
            precondition(voice.transition(from:nil) == [253, StereoLevels.pack(30+v)])
            for t in 0...10 {
                let next = StereoLevels(left:t,right:t,microphone:true)
                precondition(next.transition(from:voice) == [StereoLevels.pack(30+t)])
            }
            for l in 0...10 { for r in 0...10 {
                let music = StereoLevels(left:l,right:r)
                precondition(music.transition(from:voice) == [32] + music.reports)
            }}
        }
        print("PASS all 121 microphone transitions and 1331 exits to stereo")
        let loud = OutputLevel(mute:false,scalar:1,decibels:0,maximum:0)
        let soft = OutputLevel(mute:false,scalar:0.5,decibels:-31.75,maximum:0)
        var tracking = MusicRange(), bright = Envelope(), dim = Envelope()
        var hist = [Int](repeating:0,count:11)
        for n in 0..<1152 {
            // The test excerpt has only 3.8 dB of dynamic range.
            let db = -15 + 1.3*sin(Double(n)*0.52) + 0.6*cos(Double(n)*0.2)
            let v = UInt32(pow(10,db/20) * 1e6)
            tracking.observe(v,elapsed:0.042)
            let x = bright.update(v,elapsed:0.042,gain:0,output:loud,range:tracking)
            let y = dim.update(v,elapsed:0.042,gain:0,output:soft,range:tracking)
            precondition(y <= x && y < 10)
            if n >= 240 { hist[x] += 1 }
        }
        print("Adaptive meter distribution by LED height",hist)
        precondition(hist[10] > 0 && hist[10] < 190 && hist.filter({$0>0}).count >= 4)
        precondition(bright.update(0,elapsed:1,gain:0,output:loud,range:tracking) == 0)
        print("PASS dynamic range, stereo calibration, output attenuation and silence")
        let stereo = StereoLevels(left:10, right:6)
        let mic = StereoLevels(left:8,right:8,microphone:true)
        for (a,b) in [(stereo,mic),(mic,stereo)] {
            var change = SourceHandoff()
            precondition(change.frame(a,at:0,enabled:true) == a)
            var trace = [StereoLevels]()
            for i in 0..<13 {
                trace.append(change.frame(b,at:1 + Double(i)*0.042,enabled:true))
            }
            precondition(trace.first == a && trace.last == b)
            let old = trace.prefix(while: { $0.microphone == a.microphone })
            let new = trace.dropFirst(old.count)
            precondition(old.count >= 4 && new.count >= 4)
            precondition(old.last!.left <= 2 && new.first!.left <= 2)
            for (l,r) in zip(old,old.dropFirst()) {
                precondition(l.left >= r.left && l.right >= r.right)
            }
            for (l,r) in zip(new,new.dropFirst()) {
                precondition(l.left <= r.left && l.right <= r.right)
            }
            print("Source change",trace.map { ($0.microphone ? "voice" : "music") + String($0.left) })
            _ = change.frame(a,at:2,enabled:true)
            let halfway = change.frame(a,at:2.12,enabled:true)
            let reverse = change.frame(b,at:2.13,enabled:true)
            precondition(abs(halfway.left-reverse.left) <= 1)
            precondition(change.frame(b,at:2.5,enabled:true) == b)
            precondition(change.frame(a,at:3.0,enabled:false) == a)
            change.reset()
            precondition(change.frame(b,at:4.0,enabled:true) == b)
        }
        print("PASS both handoffs, interruption, instant mode and reset")
        meter_simulate()
        let x = meter_take()
        precondition((x >> 32) > 710_000 && UInt32(truncatingIfNeeded:x) == 0 && meter_take() == 0)
        var left = Envelope(), right = Envelope()
        precondition(left.update(UInt32(truncatingIfNeeded:x),elapsed:0.04,gain:0) == 0)
        precondition(right.update(UInt32(x >> 32),elapsed:0.04,gain:0) == 10)
        var r = 10
        for _ in 0..<16 {
            let after = right.update(0,elapsed:0.042,gain:0)
            precondition(r >= after)
            r = after
        }
        precondition(r == 0 && right.update(10,elapsed:0.042,gain:12) == 0)
        let off = OutputLevel(mute:true,scalar:1,decibels:0,maximum:0)
        let zero = OutputLevel(mute:false,scalar:0,decibels:-63.5,maximum:0)
        let half = OutputLevel(mute:false,scalar:0.5,decibels:-31.75,maximum:0)
        let noGain = OutputLevel(mute:false,scalar:nil,decibels:nil,maximum:nil)
        precondition(!noGain.muted && !noGain.available && noGain.db == 0)
        precondition(right.update(1_000_000,elapsed:0.04,gain:0) == 10)
        precondition(right.update(1_000_000,elapsed:0.04,gain:0,output:half) == 5)
        precondition(right.update(1_000_000,elapsed:0.04,gain:12,output:off) == 0)
        precondition(right.update(0,elapsed:0,gain:12) == 0)
        precondition(right.update(1_000_000,elapsed:0.04,gain:0) == 10)
        precondition(right.update(1_000_000,elapsed:0,gain:12,output:zero) == 0)
        var last = 0
        for step in 0...100 {
            let v = Float(step)/100
            let level = OutputLevel(mute:false,scalar:v,decibels:(v-1)*63.5,maximum:0)
            let n = right.update(320_000,elapsed:0.042,gain:-6,output:level)
            precondition(n >= last)
            last = n
        }
        right = Envelope()
        print("PASS mute, zero volume, fixed device, 101 calibrated volume positions")
        var values = Set<Int>()
        for db in -80...0 { values.insert(right.update(UInt32(1e6 * pow(10.0, Double(db)/20.0)), elapsed:0.042,gain:0)) }
        precondition(values.count == 11)
        print("PASS independent audio channels, silent reset, noise gate, decay and full range")
    }
}
