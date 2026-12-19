import Foundation
import CoreAudio
@main
struct TestMic {
    static func testRouting() {
        let laptop: AudioDeviceID = 89, headset: AudioDeviceID = 102
        let helper = getpid() + 1
        var activity = MicActivity()
        activity.include(pid: getpid(), inputs: [headset])
        activity.include(pid: 0, inputs: [laptop])
        activity.include(pid: helper, inputs: [])
        precondition(activity.select(keeping: headset, defaultInput: headset) { _ in true } == nil)

        // A dictation app explicitly chose the laptop while the headset is the default.
        activity.include(pid: helper, inputs: [laptop])
        precondition(activity.select(keeping: nil, defaultInput: headset) { _ in true } == laptop)
        precondition(activity.select(keeping: nil, defaultInput: headset) { _ in false } == nil)

        // Keep a working input across a second app starting and changes of default.
        activity.include(pid: helper + 1, inputs: [headset, laptop])
        precondition(activity.select(keeping: laptop, defaultInput: headset) { _ in true } == laptop)
        precondition(activity.select(keeping: nil, defaultInput: headset) { _ in true } == headset)
        precondition(activity.select(keeping: laptop, defaultInput: laptop) { $0 != laptop } == headset)

        // After dictation ends our own queue must not keep the microphone open.
        var after = MicActivity()
        after.include(pid: getpid(), inputs: [laptop])
        precondition(after.select(keeping: laptop, defaultInput: laptop) { _ in true } == nil)
        print("PASS nondefault dictation input, concurrent devices, unusable inputs and self exclusion")
    }

    static func main() {
        testRouting()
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
