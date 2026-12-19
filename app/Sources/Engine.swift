import Foundation

// Audio reduction runs in the Core Audio callback. HID operations and all
// connection state are serialized here, never on the audio or window thread.
final class MeterEngine {
    var onUpdate: ((MeterReading) -> Void)?
    private let queue = DispatchQueue(label: "io.github.rayhanadev.Air75Meter.output", qos: .userInitiated)
    private var source: DispatchSourceTimer?
    private let keyboard = BLEKeyboard()
    private var left = Envelope(), right = Envelope()
    private var previous: MeterReading?
    private var lastTick = 0.0, nextTry = 0.0, lastSignal = 0.0
    private var gain = 0.0
    private var autoRange = true
    private var range = MusicRange()
    private var followMic = false
    private var handoff = SourceHandoff()
    private var smooth = true
    private var previewStart: Double?
    private let mic = MicMeter()
    private var tapping = false, failed = false
    private var route: OutputRoute?
    private var nextRouteTry = 0.0
    private var failures = 0

    func start() {
        queue.async { [self] in
            guard source == nil else { return }
            nextTry = 0
            failed = false
            failures = 0
            nextRouteTry = 0
            let timer = DispatchSource.makeTimerSource(queue: queue)
            timer.setEventHandler { [weak self] in self?.tick() }
            timer.schedule(deadline: .now(), repeating: .milliseconds(42), leeway: .milliseconds(2))
            source = timer
            timer.resume()
        }
    }

    func pause() { queue.async { [self] in stop() } }
    func shutdown() { queue.sync { stop() } }
    func setGain(_ db: Double) { queue.async { [self] in gain = max(-12,min(12,db)) } }

    func setAutoRange(_ enabled: Bool) {
        queue.async { [self] in
            autoRange = enabled
            range = MusicRange()
            left = Envelope()
            right = Envelope()
        }
    }
    func setMicrophone(_ enabled: Bool) {
        queue.async { [self] in
            followMic = enabled
            if !enabled { mic.stop() }
        }
    }
    func previewColors() {
        queue.async { [self] in
            guard source != nil, keyboard.connected, !keyboard.caps, !failed else { return }
            previewStart = ProcessInfo.processInfo.systemUptime
        }
    }

    func setTheme(_ id: Int) { queue.async { [self] in keyboard.theme = id } }
    func setSmooth(_ enabled: Bool) { queue.async { [self] in smooth = enabled } }
    func setMicGain(_ db: Double) {
        queue.async { [self] in mic.gain = min(12,max(-12,db)) }
    }

    private func stopCapture() {
        if tapping { meter_end(); tapping = false }
        handoff.reset()
        previewStart = nil
        route = nil
        range = MusicRange()
        left = Envelope()
        right = Envelope()
        lastSignal = 0
        lastTick = 0
    }

    private func stop() {
        source?.cancel()
        source = nil
        mic.stop()
        stopCapture()
        keyboard.close()
        publish(MeterReading(device: "Air75 V3", status: "Paused"))
    }

    private func publish(_ value: MeterReading) {
        guard previous != value else { return }
        previous = value
        DispatchQueue.main.async { [weak self] in self?.onUpdate?(value) }
    }

    private func tick() {
        guard source != nil, !failed else { return }
        let now = ProcessInfo.processInfo.systemUptime
        if !keyboard.connected {
            guard now >= nextTry else { return }
            nextTry = now + 1.6
            guard keyboard.connect() else {
                let problem = keyboard.problem
                publish(MeterReading(device: "Air75 V3", status: problem.isEmpty ?
                    "Connect your Air75 V3 over Bluetooth to begin." : problem, error: !problem.isEmpty, needsAccess: keyboard.needsAccess))
                return
            }
        }
        var value = MeterReading(device: keyboard.name, connected: true)
        if keyboard.caps {
            mic.stop()
            keyboard.releaseBars()
            stopCapture()
            value.status = "Caps Lock is on. Turn it off to resume the meter."
            publish(value)
            return
        }
        let voice = mic.update(enabled:followMic, now:now)
        value.micStatus = voice.status
        if voice.inUse {
            // Keep a running playback tap warm so returning to it doesn't
            // introduce a gap. Drain it to avoid replaying old transients.
            if tapping {
                let pair = meter_take()
                if autoRange {
                    let l = UInt32(truncatingIfNeeded:pair)
                    let r = UInt32(truncatingIfNeeded:pair >> 32)
                    range.observe(max(l,r),elapsed:max(0,now-lastTick))
                }
                lastTick = now
                left = Envelope()
                right = Envelope()
                lastSignal = 0
            }
            value.left = voice.level
            value.right = voice.level
            value.microphone = true
            value.active = voice.level > 0
            value.status = "Microphone  ·  Both bars fill from the top."
            send(value, now:now)
            return
        }
        if handoff.visible?.microphone == true { nextRouteTry = 0 }
        let current = OutputRoute.currentID
        if let prior = route, prior.id != current || prior.rate != OutputRoute.rate(for: current) {
            // Release the old route before the new device can generate a frame.
            _ = keyboard.display(StereoLevels(),now:now)
            stopCapture()
            nextRouteTry = now + 0.18
            failures = 0
            value.status = "Switching audio output…"
            publish(value)
            return
        }
        guard now >= nextRouteTry else { return }
        if !tapping {
            guard let selected = OutputRoute(current) else {
                value.status = "Waiting for an audio output…"
                _ = keyboard.display(StereoLevels(),now:now)
                nextRouteTry = now + 1
                publish(value)
                return
            }
            value.status = "Allow system audio access for Air75 Meter if asked."
            publish(value)
            var message = [CChar](repeating: 0, count: 256)
            let result = meter_begin(selected.id, &message, 256)
            guard result == 0 else {
                failures += 1
                failed = failures >= 3
                value.status = failed ? "Check system audio access, then pause and resume. (\(result))" :
                                        "Waiting for \(selected.name)…"
                value.error = failed
                nextRouteTry = now + 1.5
                publish(value)
                if failed { keyboard.close() }
                return
            }
            route = selected
            tapping = true
            failures = 0
            lastTick = now
        }
        guard let route = route else { return }
        let (a,b) = route.levels()
        let samples = meter_take()
        let dt = max(0,now - lastTick)
        lastTick = now
        let l = UInt32(truncatingIfNeeded:samples)
        let r = UInt32(truncatingIfNeeded:samples >> 32)
        if autoRange { range.observe(max(l,r),elapsed:dt) }
        let curve: MusicRange? = autoRange ? range : nil
        value.left = left.update(l,elapsed:dt,gain:gain,output:a,range:curve)
        value.right = right.update(r,elapsed:dt,gain:gain,output:b,range:curve)
        if value.left + value.right > 0 { lastSignal = now }
        if a.muted && b.muted { lastSignal = 0 }
        value.active = lastSignal > 0 && (now - lastSignal) < 0.5
        let description: String
        if a.muted && b.muted {
            description = "Muted"
        } else if meter_ticks() == 0 {
            description = "Waiting for playback"
        } else if !a.available && !b.available {
            description = "Device volume unavailable"
        } else if a.muted || b.muted {
            description = a.muted ? "Left muted" : "Right muted"
        } else {
            description = String(format:"Output gain %+.0f dB",max(a.db,b.db))
        }
        value.status = "\(route.name)  ·  \(description)"
        send(value, now:now, muteMusic:a.muted && b.muted)
    }

    private func send(_ target: MeterReading, now: Double, muteMusic: Bool = false) {
        let requested = StereoLevels(left:target.left, right:target.right, microphone:target.microphone)
        let immediate = muteMusic && handoff.visible?.microphone != true
        let levels = handoff.frame(requested, at:now, enabled:smooth && !immediate)
        var value = target
        value.left = levels.left
        value.right = levels.right
        value.microphone = levels.microphone
        if levels.microphone != target.microphone {
            value.status = target.microphone ? "Switching to microphone…" : "Returning to music…"
        }
        var visible = levels
        if let start = previewStart {
            let t = now - start
            if t < 2.4 {
                let count = min(10, max(0, Int(min(t, 2.4 - t) * 16)))
                visible = StereoLevels(left: count, right: count, microphone: levels.microphone)
                value.left = count
                value.right = count
                value.status = "Previewing sidelight colors…"
            } else {
                previewStart = nil
            }
        }
        if !keyboard.display(visible, now: now) {
            nextTry = now + 1.5
            mic.stop()
            stopCapture()
            publish(MeterReading(device: "Air75 V3", status: "Bluetooth interrupted. Reconnecting…"))
        } else {
            publish(value)
        }
    }
}
