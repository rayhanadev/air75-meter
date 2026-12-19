import Combine
import Foundation

private struct USBFailure: LocalizedError {
    let errorDescription: String?
    init(_ message: String) { errorDescription = message }
}

private struct Selection: Sendable {
    let port: UInt32
    let image: Data
    let restore: Bool
}

// The C ABI calls progress synchronously on the installing thread and has no
// context argument. Scope the callback to exactly one invocation of air75_install.
private final class USBProgress {
    static let key = "Air75Meter.usbProgress"
    let report: @Sendable (Int32, Int32, Int32) -> Void

    init(_ report: @escaping @Sendable (Int32, Int32, Int32) -> Void) {
        self.report = report
    }
}

// hidapi schedules its process-wide IOHIDManager on the first caller's run
// loop. Keep that thread alive across checks, downloads and the USB restart.
// A serial dispatch queue can change threads between two consecutive jobs.
private final class USBWorker: @unchecked Sendable {
    private let condition = NSCondition()
    private var pending: [@Sendable () -> Void] = []

    init() {
        let thread = Thread { [self] in
            while true {
                condition.lock()
                while pending.isEmpty { condition.wait() }
                let job = pending.removeFirst()
                condition.unlock()
                autoreleasepool(invoking: job)
            }
        }
        thread.name = "Air75 Meter USB"
        thread.qualityOfService = .userInitiated
        thread.start()
    }

    func async(_ job: @escaping @Sendable () -> Void) {
        condition.lock()
        pending.append(job)
        condition.signal()
        condition.unlock()
    }
}

private enum USB {
    static let worker = USBWorker()

    private static func checked(_ call: (UnsafeMutablePointer<CChar>, Int) -> Int32) throws {
        var error = [CChar](repeating: 0, count: 1024)
        let status = error.withUnsafeMutableBufferPointer { call($0.baseAddress!, $0.count) }
        if status != 0 {
            let message = String(cString: error)
            throw USBFailure(message.isEmpty ? "USB communication failed. Check the keyboard and cable." : message)
        }
    }

    static func probe() throws -> UInt32 {
        var port: UInt32 = 0
        try checked { air75_probe(&port, $0, $1) }
        guard port != 0 else { throw USBFailure("Couldn’t identify the keyboard’s USB port.") }
        return port
    }

    static func transfer(_ selection: Selection) -> AsyncThrowingStream<(Int32, Int32, Int32), Error> {
        AsyncThrowingStream { events in
            worker.async {
                do {
                    try write(selection) { phase, done, total in
                        events.yield((phase, done, total))
                    }
                    events.finish()
                } catch {
                    events.finish(throwing: error)
                }
            }
        }
    }

    private static func write(_ selection: Selection, report: @escaping @Sendable (Int32, Int32, Int32) -> Void) throws {
        let process = ProcessInfo.processInfo
        let activity = process.beginActivity(options: [.userInitiated, .idleSystemSleepDisabled],
                                             reason: "Installing Air75 firmware")
        defer { process.endActivity(activity) }

        // Refresh the USB identity after downloading and waiting for confirmation.
        // Rust independently checks the open device and image again before erase.
        guard try probe() == selection.port else {
            throw USBFailure("The keyboard’s USB port changed. Check the keyboard again before installing.")
        }
        let local = Thread.current.threadDictionary
        local[USBProgress.key] = USBProgress(report)
        defer { local.removeObject(forKey: USBProgress.key) }
        try selection.image.withUnsafeBytes { raw in
            let bytes = raw.bindMemory(to: UInt8.self)
            try checked { error, size in
                air75_install(selection.port, bytes.baseAddress, bytes.count, { phase, done, total in
                    let callback = Thread.current.threadDictionary[USBProgress.key] as? USBProgress
                    callback?.report(phase, done, total)
                }, error, size)
            }
        }
    }
}

/// All state and publications belong to the main queue. Only prepare is
/// cancellable. Once writing starts, the transfer must run through verification.
final class FirmwareInstaller: ObservableObject {
    enum State: Equatable { case idle, checking, ready, writing, success, failed }

    @Published private(set) var state = State.idle
    @Published private(set) var message = ""
    @Published private(set) var progress = 0.0
    var writing: Bool { state == .writing }
    private(set) var restoredOriginal = false

    private var selection: Selection?
    private var checking: Task<Void, Never>?
    private var revision: UInt64 = 0
    private var publishing = false

    deinit { checking?.cancel() }

    private func publish(_ next: State, _ text: String, _ fraction: Double = 0) {
        dispatchPrecondition(condition: .onQueue(.main))
        // @Published delivers synchronously before setting the new value.
        publishing = true
        defer { publishing = false }
        if text != message { message = text }
        if progress != fraction { progress = fraction }
        if state != next { state = next }
    }

    private func invalidate() {
        revision &+= 1
        checking?.cancel()
        checking = nil
        selection = nil
        restoredOriginal = false
    }

    func reset() {
        dispatchPrecondition(condition: .onQueue(.main))
        guard !writing, !publishing else { return }
        invalidate()
        publish(.idle, "")
    }

    @MainActor func prepare(from url: URL?, restore: Bool) {
        dispatchPrecondition(condition: .onQueue(.main))
        guard !writing, !publishing else { return }
        invalidate()
        let revision = self.revision
        publish(.checking, "Checking the wired keyboard…")
        checking = Task { @MainActor [weak self] in
            defer { if self?.revision == revision { self?.checking = nil } }
            do {
                try Task.checkCancellation()
                let port: UInt32 = try await withCheckedThrowingContinuation { continuation in
                    USB.worker.async { continuation.resume(with: Result { try USB.probe() }) }
                }
                try Task.checkCancellation()
                guard self?.revision == revision else { return }
                self?.publish(.checking, url == nil ? "Downloading and verifying NuPhy firmware…" : "Verifying firmware…")
                let image = try await FirmwareImage.load(from: url, restore: restore)
                try Task.checkCancellation()
                guard let self, self.revision == revision else { return }
                guard !image.isEmpty else { throw USBFailure("The firmware image is empty.") }
                self.selection = Selection(port: port, image: image, restore: restore)
                self.publish(.ready, restore ? "Verified the original NuPhy firmware." : "Verified the Air75 Meter firmware.")
            } catch {
                guard let self, self.revision == revision else { return }
                self.publish(.failed, error.localizedDescription)
            }
        }
    }

    @MainActor func install() {
        dispatchPrecondition(condition: .onQueue(.main))
        guard !publishing, state == .ready, let selection else { return }
        self.selection = nil
        publish(.writing, "Rechecking the wired keyboard…")
        // Keep the installer alive until the final USB result is published.
        Task { @MainActor [self] in
            do {
                for try await (phase, done, total) in USB.transfer(selection) {
                    report(phase, done, total)
                }
                restoredOriginal = selection.restore
                let text = selection.restore ? "NuPhy firmware restored and verified." : "Air75 Meter firmware installed and verified."
                publish(.success, text, 1)
            } catch {
                publish(.failed, error.localizedDescription, progress)
            }
        }
    }

    private func report(_ phase: Int32, _ done: Int32, _ total: Int32) {
        guard writing, total > 0, done >= 0, done <= total else { return }
        let part = Double(done) / Double(total)
        let value: Double
        let text: String
        switch phase {
        case 1: value = 0.03 * part; text = "Entering update mode…"
        case 2: value = 0.03 + 0.04 * part; text = "Erasing the previous firmware…"
        case 3: value = 0.07 + 0.45 * part; text = "Writing block \(done) of \(total)…"
        case 4: value = 0.52 + 0.45 * part; text = "Verifying block \(done) of \(total)…"
        case 5: value = 0.97 + 0.02 * part; text = "Checking the keyboard after restart…"
        default: return
        }
        guard value >= progress else { return }
        publish(.writing, text, value)
    }
}
