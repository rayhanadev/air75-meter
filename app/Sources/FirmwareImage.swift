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
    private static let meterHash = "8c144ab4ae3ec05ad8a8214c319d00179243b9bb341782666c2dccf77088ddd5"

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
              patch.count == 8 + 1056 else { throw Failure.patch }
        var image = stock
        image.replaceSubrange(0x116D2..<0x116D6, with: patch[0..<4])
        image.replaceSubrange(0x138EC..<0x138F0, with: patch[4..<8])
        image.append(patch.dropFirst(8))
        guard image.count == 364_348, digest(image) == meterHash else { throw Failure.patch }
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
    // Two four-byte hooks in file order, followed by the 1056-byte addition.
    private static let overlay = """
    73CkUm9QpFuDx/HIE/cnD8FGYxbXBGOE1wQDx4G+YxD3BAOngZq3lgYAk4aGR2MY1wIDxyHABccDxxHB
    DeMDh/GDBQcJ7wPXwaYR6wPHAacZ5wPHgVIBxwPHgYIZ429wu+K9F4WDGUezh+cCbwTgAkAAAEAAAABA
    AABAAAAAQAAAQAAAAAAAAEAYAAAAAAAAAAAwQEAAAAAAQD6Ug8ShUhMJQAUTB0AGY3OXALqEg0UEAANG
    FACDRiQAs4WVAjMGlgKzhpYCs9XlAjNW5gKz1uYCSoXvcMvnDQQpCRMHgAbjYun8b4D7rYPH8cgTBwAC
    Y/PnABG/E/cnACXnA8eBvpN11wHFRmPutgQTdycOkwYAAmMK1wCTBgAEYwbXAJMGAAhjENcEA6eBmjeW
    BgATBoZHYxjHAgPHIcAFxwPHEcEN4wOH8YMFBwnvA9fBphHrA8cBpxnnA8eBUgHHA8eBghnjb3B70hP3
    FwCFg/mb2Y/BFxMHAAhjjOYCEwcABGOB5gITB+AG4273/GOU5wCTB4AHLUez1OcCM/nnAn1bPaApR2P+
    5wCpRD6JfVsFoIkXKUfjaPf6voQ+iXlbAah5R+Px5/oTi6cEgUQBSRP3FQCFgdmNeUozCroC73CL1IPJ
    oVKTB0AGY/M3Ab6JEwRABe8KABMAX1AAZ0gAbjkAcCMIdA8qdABgXgB6PgB/GQB/AAR/ZDx/WiR/SRN/
    NwB/IwB/FAB/Ayd/ADxnAF9LAH9/AFZ1AFxhAF44ADwaACQYACowAFBEAHZPAH9cAH9/NwB/JAd/Ex1/
    AC56AEJiAFJIAGA2AGUiAFUTAEB/Axx/LQB/ZQBPfwAAfxgAf2UAX38AHn8+AH9/AFgaCDwTGWICO3cA
    b3xefX9/f38AbH8CP38RHmgXBkZ/bkB/aTR/ZCx/XB1/UhV/Sg1/Qgd/OwJ/NAB/LAAAfy0Aez8AdlUA
    bGUAYXcAUX8AOH8bHX8yB39LAH85AApJAApbAAxrABB2ABN/Axd/ER5/GyR/KzJ/Skx/aSh/VhJ/QAB/
    MAB/HQB/EABwCwBkCABQBAA8AQDSmilKUof5V2MV+wAtRzMHR0FjBIsAY+vkApMXFwA+l1aXg0XX/wNG
    5/+DRvf/EwdABrOFNQMzBjYDs4Y2A7PV5QIzVuYCs9bmAiGggUUBRoFGIoXvMBu1BQR9GuMUCvoTB+AF
    YxXkAMqEKUphv2+AW4OTBwACY2f1CBN3JQBZ4wPHgb4BRpN2Jw6T9yYAge+ZypMHAAhj6NcAdYvFR2Pk
    5wA6hhGggUYTB9APYwnlBBN3FQCTVxUA2Y+Thyf9KUdjbfcAEwcABmOG5gATBwAIY5XmABMFAAgtoBMF
    AAITBwAGY5DmAhMFAATVFyVHY2r3ABP2FwD5m4YHXY4ZoBMFAAZRjW9AbMo=
    """
}
