import CryptoKit
import Foundation

// Standalone with Sources/FirmwareImage.swift. No files or network needed for
// rejection tests. Additional arguments can be local images or --download.
@main
struct TestFirmwareImage {
    private static func expectFailure(_ url: URL, _ reason: FirmwareImage.Failure) async throws {
        for restore in [false, true] {
            do {
                _ = try await FirmwareImage.load(from: url, restore: restore)
                preconditionFailure("Accepted unexpected input")
            } catch let error as FirmwareImage.Failure {
                precondition(error == reason, "Expected \(reason), got \(error)")
            }
        }
    }

    private static func hash(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    private static func checkImage(_ url: URL?, in dir: URL) async throws {
        let original = try await FirmwareImage.load(from: url, restore: true)
        precondition(original.count == 363_292)
        precondition(hash(original) == "a5a0450dc2a6cf2d5e4906264f4c0fce00c5d1e053d763e1822c485d1ab256f0")
        let bin = dir.appendingPathComponent("original.BIN")
        try original.write(to: bin)

        // Reuse the checked download to avoid a second request. For local inputs
        // test both operations directly, including the archive path.
        let patched = try await FirmwareImage.load(from: url ?? bin, restore: false)
        precondition(patched.count == original.count + 1056)
        precondition(hash(patched) == "8c144ab4ae3ec05ad8a8214c319d00179243b9bb341782666c2dccf77088ddd5")
        precondition(patched[..<0x116D2] == original[..<0x116D2])
        precondition(patched[0x116D2..<0x116D6].elementsEqual([0xef, 0x70, 0xa4, 0x52]))
        precondition(patched[0x116D6..<0x138EC] == original[0x116D6..<0x138EC])
        precondition(patched[0x138EC..<0x138F0].elementsEqual([0x6f, 0x50, 0xa4, 0x5b]))
        precondition(patched[0x138F0..<original.count] == original[0x138F0...])

        var corrupted = original
        corrupted[0] ^= 1
        try corrupted.write(to: bin)
        try await expectFailure(bin, .stock)
        try patched.write(to: bin)
        try await expectFailure(bin, .stock)
        print("PASS \(url?.pathExtension.uppercased() ?? "NuPhy download") stock restore, exact patch, corruption and double patch rejection")
    }

    static func main() async throws {
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: dir, withIntermediateDirectories: false,
                               attributes: [.posixPermissions: 0o700])
        defer { try? fm.removeItem(at: dir) }

        try await expectFailure(URL(string: "https://example.invalid/stock.zip")!, .source)
        try await expectFailure(dir.appendingPathComponent("image.txt"), .source)
        let bin = dir.appendingPathComponent("stock.bin")
        let zip = dir.appendingPathComponent("firmware.ZIP")
        try await expectFailure(bin, .read)
        for size in [0, 363_291, 363_292, 363_293] {
            try Data(repeating: 0, count: size).write(to: bin)
            try await expectFailure(bin, .stock)
        }
        for size in [0, 363_457, 363_458, 363_459] {
            try Data(repeating: 0, count: size).write(to: zip)
            try await expectFailure(zip, .archive)
        }
        print("PASS invalid source, missing file, truncated, oversized and wrong-digest BIN and ZIP rejection")
        for argument in CommandLine.arguments.dropFirst() {
            let url = argument == "--download" ? nil : URL(fileURLWithPath: argument)
            try await checkImage(url, in: dir)
        }
    }
}
