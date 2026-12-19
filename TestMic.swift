import Foundation
@main
struct TestMic {
    static func main() {
        var e = VoiceEnvelope(), t = 1.0, steps = Set<Int>()
        for db in -80...0 {
            steps.insert(e.update(Double(db), now:t))
            t += 0.042
        }
        precondition(steps == Set(0...10))
        precondition(e.update(-140, now:t) > 0)
        precondition(e.update(-140, now:t+0.3) == 0)
        precondition(e.update(-26, now:t+0.34) == 7)
        precondition(e.update(-14, now:t+0.38) == 9)
        let mic = MicMeter()
        mic.gain = 8
        // Only exercise the disabled path. No input access or TCC request.
        let silent = mic.update(enabled: false, now: t)
        precondition(!silent.inUse && silent.level == 0 && silent.status.isEmpty)
        mic.stop()
        print("PASS all voice steps, speech release and disabled input")
    }
}
