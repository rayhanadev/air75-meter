import CryptoKit
import Foundation

/// Prepares an Air75 V3 ANSI image in memory. This type never opens the keyboard.
enum FirmwareImage {
    private static let source = URL(string: "https://cdn.nuphy.io/image/2026/12/08/6a5d5d6ec8404eb99d687fc1b65043cd.zip")!
    private static let member = "Air75V3_ANSI_v2.0.2.8_20261130.bin"
    private static let archiveSize = 363_458
    private static let stockSize = 363_292
    private static let archiveHash = "40185af7e416af9f1d94d0400efe36eca8864b54bfd7940ba93671ec95f43de4"
    private static let stockHash = "a5a0450dc2a6cf2d5e4906264f4c0fce00c5d1e053d763e1822c485d1ab256f0"
    private static let meterHash = "4ed004a0f2468bf064327294ac96409dae6a2105e6184f31e1961d7a93c5942d"

    enum Failure: LocalizedError {
        case source, read, download, archive, stock, patch

        var errorDescription: String? {
            switch self {
            case .source:
                return "Choose a local .zip or .bin file for the Air75 V3 ANSI."
            case .read:
                return "Couldn’t read the firmware file. Check that it’s downloaded and accessible."
            case .download:
                return "Couldn’t download firmware from NuPhy. Try again or choose a local .zip or .bin file."
            case .archive:
                return "The ZIP doesn’t match NuPhy’s original Air75 V3 ANSI 2.0.2.8 download. Use the original archive or its extracted .bin."
            case .stock:
                return "This file doesn’t match the original Air75 V3 ANSI 2.0.2.8 firmware. Choose an unmodified copy."
            case .patch:
                return "The meter image failed its integrity check. Reinstall Air75 Meter before trying again."
            }
        }
    }

    /// A nil URL selects the pinned NuPhy download. Both paths require a verified stock image.
    static func load(from url: URL? = nil, restore: Bool) async throws -> Data {
        try Task.checkCancellation()
        let input: Data
        let archived: Bool
        if let file = url {
            let ext = file.pathExtension.lowercased()
            guard file.isFileURL, (file.host ?? "").isEmpty || file.host == "localhost",
                  ext == "bin" || ext == "zip" else { throw Failure.source }
            archived = ext == "zip"
            let size = archived ? archiveSize : stockSize
            do {
                let info = try file.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
                guard info.isRegularFile == true else { throw Failure.read }
                guard info.fileSize == size else { throw archived ? Failure.archive : Failure.stock }
                let handle = try FileHandle(forReadingFrom: file)
                defer { try? handle.close() }
                input = try handle.read(upToCount: size + 1) ?? Data()
            } catch let failure as Failure {
                throw failure
            } catch {
                throw Failure.read
            }
        } else {
            archived = true
            input = try await download()
        }
        try Task.checkCancellation()
        let stock = try archived ? extract(input) : input
        guard stock.count == stockSize, digest(stock) == stockHash else { throw Failure.stock }
        if restore { return stock }

        guard let patch = Data(base64Encoded: overlay, options: .ignoreUnknownCharacters),
              patch.count == 12 + 1216 else { throw Failure.patch }
        var image = stock
        image.replaceSubrange(0x116D2..<0x116D6, with: patch[0..<4])
        image.replaceSubrange(0x138EC..<0x138F0, with: patch[4..<8])
        image.replaceSubrange(0x1CAB8..<0x1CABC, with: patch[8..<12])
        image.append(patch.dropFirst(12))
        guard image.count == 364_508, digest(image) == meterHash else { throw Failure.patch }
        return image
    }

    private static func digest(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    private static func extract(_ zip: Data) throws -> Data {
        // This exact ZIP stores a single uncompressed file with no extra field.
        // Verify the entire container before using the known layout. No file paths
        // from the archive are ever passed to the filesystem or a shell.
        guard zip.count == archiveSize, digest(zip) == archiveHash else { throw Failure.archive }
        let start = 30 + member.utf8.count
        guard zip[8] == 0, zip[9] == 0, zip[30..<start].elementsEqual(member.utf8),
              start + stockSize <= zip.count else { throw Failure.archive }
        return zip.subdata(in: start..<(start + stockSize))
    }

    private final class NoRedirects: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask,
                        willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                        completionHandler: @escaping (URLRequest?) -> Void) {
            completionHandler(nil)
        }
    }

    private static func download() async throws -> Data {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForResource = 60
        config.urlCache = nil
        config.urlCredentialStorage = nil
        config.httpCookieStorage = nil
        let session = URLSession(configuration: config, delegate: NoRedirects(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        do {
            let (bytes, response) = try await session.bytes(from: source)
            guard let http = response as? HTTPURLResponse, http.statusCode == 200,
                  http.url == source else { throw Failure.download }
            var data = Data()
            data.reserveCapacity(archiveSize)
            for try await byte in bytes {
                guard data.count < archiveSize else { throw Failure.archive }
                data.append(byte)
            }
            return data
        } catch let failure as Failure {
            throw failure
        } catch {
            try Task.checkCancellation()
            throw Failure.download
        }
    }

    // Generated from firmware/src/sidelights.S by firmware/tools/export-patch.py.
    // Three four-byte hooks in file order, followed by the 1216-byte addition.
    private static let overlay = """
    73CkUm9QpGPvwANDg8fxyBP3Jw/BRmMW1wRjhNcEA8eBvmMQ9wQDp4Gat5YGAJOGhkdjGNcCA8chwAXH
    A8cRwQ3jA4fxgwUHCe8D18GmEesDxwGnGecDx4FSAccDx4GCGeNvcLvivReFgxlHs4fnAm8E4AJAAABA
    AAAAQAAAQAAAAEAAAEAAAAAAAABAGAAAAAAAAAAAMEBAAAAAAEA+lIPEoVITCUAFEwdABmNzlwC6hINF
    BAADRhQAg0YkALOFlQIzBpYCs4aWArPV5QIzVuYCs9bmAkqF73DL5w0EKQkTB4AG42Lp/G+A+62Dx/HI
    EwcAAmPz5wARvxP3JwBN5wPHgb6TddcBxUZj77YIE3cnDpMGAApjfdcCkwYAAmMK1wCTBgAEYwbXAJMG
    AAhjHdcGA6eBmjeWBgATBoZHYxXHBgPHIcAtwwPHEcEx7y2oA6aBmrdmACCThgaTYxbWBAPGAYSRRmMR
    1gQDxtG7fRYF7pN2JwCN6pMGB/gTBgAGY5TGAJMGAAgDh/GDBQcJ7wPXwaYR6wPHAacZ5wPHgVIBxwPH
    gYIZ429wW84T9xcAhYP5m9mPwRcTBwAIY4zmAhMHAARjgeYCEwfgBuNu9/xjlOcAkweABy1Hs9TnAjP5
    5wJ9Wz2gKUdj/ucAqUQ+iX1bBaCJFylH42j3+r6EPol5WwGoeUfj8ef6E4unBIFEAUkT9xUAhYHZjXlK
    Mwq6Au9wa9CDyaFSkwdABmPzNwG+iRMEQAXvCgATAF9QAGdIAG45AHAjCHQPKnQAYF4Aej4AfxkAfwAE
    f2Q8f1okf0kTfzcAfyMAfxQAfwMnfwA8ZwBfSwB/fwBWdQBcYQBeOAA8GgAkGAAqMABQRAB2TwB/XAB/
    fzcAfyQHfxMdfwAuegBCYgBSSABgNgBlIgBVEwBAfwMcfy0Af2UAT38AAH8YAH9lAF9/AB5/PgB/fwBY
    Ggg8ExliAjt3AG98Xn1/f39/AGx/Aj9/ER5oFwZGf25Af2k0f2Qsf1wdf1IVf0oNf0IHfzsCfzQAfywA
    AH8tAHs/AHZVAGxlAGF3AFF/ADh/Gx1/Mgd/SwB/OQAKSQAKWwAMawAQdgATfwMXfxEefxskfysyf0pM
    f2kof1YSf0AAfzAAfx0AfxAAcAsAZAgAUAQAPAEA0popSlKH+VdjFfsALUczB0dBYwSLAGPr5AKTFxcA
    PpdWl4NF1/8DRuf/g0b3/xMHQAazhTUDMwY2A7OGNgOz1eUCM1bmArPW5gIhoIFFAUaBRiKF7zD7sAUE
    fRrjFAr6EwfgBWMV5ADKhClKYb9vgCv/kwcAAmNl9Q4TdyUAbeMD12G8hUdjEfcCN4cAQANHhwBjG/cA
    g8bxyKOHociTBQAIme4BRomoo4cByG9AzMuBRZMHAAJjZfUKE3clAE3jA8eBvgFGk3YnDpP3JgCN55MH
    AAZjh/YAjY5jlPYAkwYACJnKkwcACGPo1wB1i8VHY+TnADqGEaCBRhMH0A9jDOUEE3cVAJNXFQDZj5OH
    J/0pR2Ng9wITBwAGY4bmABMHAAhjmOYAEwUACJXJEwUADj2gEwUAAhMHAAZjkeYCEwUABNUXJUdja/cA
    E/YXAPmbhgddjiGgEwUABhGgTY1RjW9AjMAAAA==
    """
}
