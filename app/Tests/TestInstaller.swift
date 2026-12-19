// Compile alongside FirmwareInstaller.swift only. These doubles replace both
// FirmwareImage and the C ABI. The test executable has no HID or network code.
import Foundation
import Combine

private struct Fixture {
    var ports: [UInt32] = []
    var loads = 0
    var workerThread: ObjectIdentifier?
    var writes = 0
    var failWrite = false
    var delayLoad = false
    var failLoad = false
    var restored = false
    var input: URL?
    var written = Data()
}

private final class Mock: @unchecked Sendable {
    private let lock = NSLock()
    private var fixture = Fixture()
    func with<T>(_ body: (inout Fixture) -> T) -> T {
        lock.lock()
        defer { lock.unlock() }
        return body(&fixture)
    }
}
private let mock = Mock()

// All HID calls must share a live thread, even across an async download.
private func verifyUSBThread() {
    mock.with { fixture in
        let current = ObjectIdentifier(Thread.current)
        if let first = fixture.workerThread { precondition(first == current) }
        fixture.workerThread = current
    }
}

enum FirmwareImage {
    static func load(from url: URL?, restore: Bool) async throws -> Data {
        dispatchPrecondition(condition: .notOnQueue(.main))
        let options = mock.with {
            $0.loads += 1
            $0.input = url
            $0.restored = restore
            return $0
        }
        if options.failLoad { throw CocoaError(.fileReadCorruptFile) }
        if options.delayLoad {
            // Deliberately return a valid image after cancellation.
            await withCheckedContinuation { continuation in
                DispatchQueue.global().asyncAfter(deadline: .now() + 0.12) { continuation.resume() }
            }
        }
        return Data([restore ? 1 : 2, 3, 4])
    }
}

func air75_probe(_ port: UnsafeMutablePointer<UInt32>, _ error: UnsafeMutablePointer<CChar>, _ size: Int) -> Int32 {
    dispatchPrecondition(condition: .notOnQueue(.main))
    verifyUSBThread()
    guard let token = mock.with({ $0.ports.isEmpty ? nil : $0.ports.removeFirst() }) else {
        _ = strlcpy(error, "Keyboard missing", size)
        return 1
    }
    port.pointee = token
    return 0
}

func air75_install(_ port: UInt32, _ bytes: UnsafePointer<UInt8>?, _ length: Int,
                   _ notify: @convention(c) (Int32, Int32, Int32) -> Void,
                   _ error: UnsafeMutablePointer<CChar>, _ size: Int) -> Int32 {
    dispatchPrecondition(condition: .notOnQueue(.main))
    precondition(port == 123 && length == 3)
    verifyUSBThread()
    let fail = mock.with { fixture in
        fixture.writes += 1
        fixture.written = Data(bytes: bytes!, count: length)
        return fixture.failWrite
    }
    notify(1, 0, 1)
    notify(2, 1, 1)
    notify(3, 4, 10)
    notify(3, 3, 10) // Out-of-order, invalid or unknown updates must be ignored.
    notify(4, 1, 0)
    notify(4, -1, 1)
    notify(4, 9, 1)
    notify(6, 1, 1)
    notify(4, 5, 10)
    if fail {
        _ = strlcpy(error, "Verification failed", size)
        return 1
    }
    notify(5, 1, 1)
    return 0
}

@main
struct TestInstaller {
    @MainActor
    static func waitFor(_ condition: () -> Bool) async {
        for _ in 0..<400 {
            if condition() { return }
            try? await Task.sleep(nanoseconds: 5_000_000)
        }
        preconditionFailure("Installer did not reach expected state")
    }

    @MainActor
    static func main() async throws {
        let installer = FirmwareInstaller()
        let file = URL(fileURLWithPath: "/fixture/stock.bin")
        installer.install()
        precondition(installer.state == .idle)
        installer.prepare(from: nil, restore: false)
        await waitFor { installer.state == .failed }
        precondition(installer.message == "Keyboard missing")
        mock.with { $0.ports = [0] }
        installer.prepare(from: nil, restore: false)
        await waitFor { installer.state == .failed }
        precondition(mock.with { $0.loads == 0 })
        mock.with { $0 = Fixture(ports: [123], failLoad: true) }
        installer.prepare(from: file, restore: false)
        await waitFor { installer.state == .failed }
        installer.install()
        precondition(mock.with { $0.writes == 0 })
        print("PASS missing keyboard, invalid USB token and failed image preflight")

        mock.with { $0 = Fixture(ports: [123], delayLoad: true) }
        installer.prepare(from: nil, restore: false)
        await waitFor { mock.with { $0.loads == 1 } }
        installer.reset()
        precondition(installer.state == .idle && installer.progress == 0)
        mock.with { $0 = Fixture(ports: [123, 456]) }
        installer.prepare(from: file, restore: true)
        await waitFor { installer.state == .ready }
        try await Task.sleep(nanoseconds: 180_000_000)
        precondition(installer.state == .ready && installer.message.contains("NuPhy"))
        precondition(mock.with { $0.input == file && $0.restored && $0.writes == 0 })
        installer.install()
        await waitFor { installer.state == .failed }
        precondition(installer.message.contains("port changed") && mock.with { $0.writes == 0 })
        print("PASS obsolete download ignored, explicit confirmation required and changed port rejected")

        var readings: [Double] = []
        let observations = installer.$progress.sink { value in
            dispatchPrecondition(condition: .onQueue(.main))
            readings.append(value)
        }
        let attempts = installer.$state.sink { state in
            if state == .ready || state == .writing { installer.install() }
        }
        defer { observations.cancel(); attempts.cancel() }

        for fail in [true, false] {
            readings = []
            mock.with { $0 = Fixture(ports: [123, 123], failWrite: fail) }
            installer.prepare(from: nil, restore: !fail)
            await waitFor { installer.state == .ready }
            precondition(mock.with { $0.writes == 0 })
            installer.install()
            installer.install()
            installer.reset()
            installer.prepare(from: file, restore: false)
            precondition(installer.writing)
            await waitFor { !installer.writing }
            precondition(mock.with { $0.writes == 1 && $0.loads == 1 && $0.written == Data([fail ? 2 : 1, 3, 4]) })
            precondition(readings == readings.sorted() && readings.allSatisfy { (0...1).contains($0) })
            precondition(readings.contains { $0 > 0.52 && $0 < 0.97 })
            if fail {
                precondition(installer.state == .failed && installer.message == "Verification failed" && installer.progress < 1)
            } else {
                precondition(installer.state == .success && installer.progress == 1 && installer.message.contains("restored"))
                precondition(installer.restoredOriginal)
            }
            installer.install()
            precondition(!installer.writing)
            installer.reset()
        }
        print("PASS serialized USB work, callback progress, error propagation, restore and reentrancy guards")
    }
}
