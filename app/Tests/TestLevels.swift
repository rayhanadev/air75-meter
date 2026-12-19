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
        // Reverse from the visible height twice. The unmuted right channel stays live.
        let rising = display.frame(music, at: 1.15, enabled: false)
        precondition(abs(rising.left - one.left) <= 1 && rising.right == music.right)
        let halfway = display.frame(music, at: 1.22, enabled: false)
        precondition(halfway.left > one.left && halfway.left < music.left)
        precondition(display.frame(silence, at: 1.23, enabled: false, muted: both) == halfway)
        precondition(display.frame(silence, at: 1.75, enabled: false, muted: both) == silence)

        display.reset()
        precondition(display.frame(music, at: 2, enabled: true) == music)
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
        // A muted launch has no previous release, but unmute should still fade in.
        let first = display.frame(music, at: 3.5, enabled: true)
        precondition(first.left == 1 && first.right == 1)
        precondition(display.frame(mic, at: 3.54, enabled: false) == mic)
        print("PASS mute release at all 121 heights, partial mute, rapid unmute, mic handoff and reset")
    }

    static func testUnmute() {
        let music = StereoLevels(left: 10, right: 6)
        let mic = StereoLevels(left: 8, right: 8, microphone: true)
        let zero = OutputLevel(mute: false, scalar: 0, decibels: -63.5, maximum: 0)
        var display = SourceHandoff(), fromMic = SourceHandoff()
        _ = display.frame(music, at: 0, enabled: true)
        for t in [0.1, 0.7] {
            _ = display.frame(StereoLevels(), at: t, enabled: true, muted: (true, zero.muted))
        }
        _ = fromMic.frame(mic, at: 0, enabled: true)
        _ = fromMic.frame(music, at: 0.79, enabled: true)
        // Unmuting during a return to silent playback should apply the rise once.
        var overlap = SourceHandoff()
        _ = overlap.frame(mic, at: 0, enabled: true)
        for t in [0.75, 0.96] {
            _ = overlap.frame(StereoLevels(), at: t, enabled: true, muted: (true, true))
        }
        // All three rises start at t=1. Follow the changing song throughout.
        var trace = [Int]()
        for tick in 0...5 {
            let t = 1 + Double(tick) * 0.042
            let target = StereoLevels(left: 10, right: tick.isMultiple(of: 2) ? 6 : 2)
            let frame = display.frame(target, at: t, enabled: true)
            precondition(frame == fromMic.frame(target, at: t, enabled: true))
            precondition(frame == overlap.frame(target, at: t, enabled: true))
            trace.append(frame.left)
        }
        precondition(trace == [1, 3, 6, 9, 10, 10])
        precondition(display.frame(music, at: 1.25, enabled: true) == music)
        print("PASS unmute and zero-volume return match microphone exit at 42 ms intervals", trace)
    }

    static func main() {
        testMuteRelease()
        testUnmute()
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
