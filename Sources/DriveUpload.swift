import Foundation
import CryptoKit

/// Upload only one explicitly selected completed local recording. ZipExport's neutral
/// timestamp and exact manifest make same-source retries deterministic; ID is pinned to
/// original filename+CSV SHA, so a changed ZIP cannot silently become another upload.
enum DriveUpload {
    private static func digest(_ url: URL, max: Int) throws -> (hash: String, bytes: Int) {
        let values = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
        guard values.isRegularFile == true, values.isSymbolicLink == false, let size = values.fileSize,
              size > 0, size <= max else { throw ZipExportError.sizeLimit }
        let f = try FileHandle(forReadingFrom: url); defer { try? f.close() }
        var h = SHA256(), count = 0
        while let block = try f.read(upToCount: 65536), !block.isEmpty {
            guard block.count <= max - count else { throw ZipExportError.sizeLimit }
            h.update(data: block); count += block.count
        }
        guard count == size else { throw ZipExportError.changedSource }
        return (h.finalize().map { String(format: "%02x", $0) }.joined(), count)
    }
    static func send(source: URL, base: String, token: String, cleanup: Bool) async throws -> DriveReceipt {
        let root = try SessionWriter.directory()
        guard source.deletingLastPathComponent().standardizedFileURL == root.standardizedFileURL, SessionCatalog.startDate(source.lastPathComponent) != nil else { throw ZipExportError.invalidSource }
        let before = try digest(source, max: ZipExport.sourceLimit)
        let archive = try ZipExport.makeArchive(source: source, maxArchiveBytes: DriveContract.maxZIP)
        defer { ZipExport.discardTemporaryDirectory(archive.deletingLastPathComponent()) }
        let after = try digest(source, max: ZipExport.sourceLimit)
        guard before.hash == after.hash, before.bytes == after.bytes else { throw ZipExportError.changedSource }
        let zipped = try digest(archive, max: DriveContract.maxZIP)
        let id = DriveContract.recordingID(filename: source.lastPathComponent, originalSHA: before.hash)
        let request = try DriveContract.request(base: base, token: token, id: id, sha: zipped.hash, bytes: zipped.bytes)
        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = false; config.httpCookieStorage = nil
        config.urlCredentialStorage = nil; config.urlCache = nil
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.timeoutIntervalForRequest = 180; config.timeoutIntervalForResource = 300
        let session = URLSession(configuration: config, delegate: PhotoNoRedirect(), delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        let (data, response) = try await session.upload(for: request, fromFile: archive)
        guard let http = response as? HTTPURLResponse, http.url == request.url else { throw PhotoSurveyError.invalidAck }
        try DriveContract.verify(data, httpStatus: http.statusCode, id: id, sha: zipped.hash)
        // This is the only upload-triggered deletion path: exact authenticated ACK,
        // durable receipt first, original direct child with matching SHA second.
        var receipt = DriveReceipt(id: id, csvName: source.lastPathComponent, csvSHA: before.hash, zipSHA: zipped.hash,
                                   acceptedAt: Date(), cleanupRequested: cleanup, cleaned: false)
        try DriveReceiptStore.write(receipt)
        if cleanup { try? clean(&receipt) }
        return receipt
    }
    private static func clean(_ receipt: inout DriveReceipt) throws {
        guard receipt.cleanupRequested, !receipt.cleaned,
              SessionCatalog.startDate(receipt.csvName) != nil,
              DriveContract.recordingID(filename: receipt.csvName, originalSHA: receipt.csvSHA) == receipt.id else { return }
        let root = try SessionWriter.directory()
        let rootAttrs = try root.resourceValues(forKeys: [.isDirectoryKey,.isSymbolicLinkKey])
        guard rootAttrs.isDirectory == true, rootAttrs.isSymbolicLink == false else { throw ZipExportError.unsafeDestination }
        let source = root.appendingPathComponent(receipt.csvName)
        guard source.deletingLastPathComponent().standardizedFileURL == root.standardizedFileURL else { throw ZipExportError.invalidSource }
        if FileManager.default.fileExists(atPath: source.path) {
            let actual = try digest(source, max: ZipExport.sourceLimit)
            guard DriveContract.canCleanup(durableReceipt: true, requested: receipt.cleanupRequested, appOwned: true, id: receipt.id, filename: receipt.csvName, expectedSHA: receipt.csvSHA, actualSHA: actual.hash) else { throw ZipExportError.changedSource }
            try FileManager.default.removeItem(at: source)
        }
        receipt.cleaned = true
        try DriveReceiptStore.write(receipt)
    }
    static func recover(cleanupEnabled: Bool) throws -> [DriveReceipt] {
        var items = try DriveReceiptStore.list()
        if cleanupEnabled {
            for i in items.indices where items[i].cleanupRequested && !items[i].cleaned { try? clean(&items[i]) }
        }
        return items
    }
}

struct DriveReceipt: Codable, Identifiable {
    let id: String
    let csvName: String
    let csvSHA: String
    let zipSHA: String
    let acceptedAt: Date
    let cleanupRequested: Bool
    var cleaned: Bool
}
enum DriveReceiptStore {
    private static func folder() throws -> URL {
        let fm = FileManager.default
        var root = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("DriveReceipts", isDirectory: true)
        try fm.createDirectory(at: root, withIntermediateDirectories: true, attributes: [.protectionKey: FileProtectionType.complete])
        let attrs = try root.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
        guard attrs.isDirectory == true, attrs.isSymbolicLink == false else { throw ZipExportError.unsafeDestination }
        var values = URLResourceValues(); values.isExcludedFromBackup = true; try root.setResourceValues(values)
        return root
    }
    static func write(_ value: DriveReceipt) throws {
        guard UUID(uuidString: value.id)?.uuidString.lowercased() == value.id else { throw ZipExportError.invalidSource }
        let url = try folder().appendingPathComponent(value.id + ".json")
        try JSONEncoder().encode(value).write(to: url, options: [.atomic, .completeFileProtection])
        let handle = try FileHandle(forWritingTo: url)
        defer { try? handle.close() }
        try handle.synchronize()
    }
    static func list() throws -> [DriveReceipt] {
        let urls = try FileManager.default.contentsOfDirectory(at: folder(), includingPropertiesForKeys: [.isRegularFileKey,.isSymbolicLinkKey,.fileSizeKey])
        return urls.compactMap { url -> DriveReceipt? in
            guard url.pathExtension == "json",
                  let attrs = try? url.resourceValues(forKeys: [.isRegularFileKey,.isSymbolicLinkKey,.fileSizeKey]),
                  attrs.isRegularFile == true, attrs.isSymbolicLink == false, let n = attrs.fileSize, n > 0, n <= 8192,
                  let bytes = try? Data(contentsOf: url), let item = try? JSONDecoder().decode(DriveReceipt.self, from: bytes),
                  item.id + ".json" == url.lastPathComponent,
                  UUID(uuidString: item.id)?.uuidString.lowercased() == item.id,
                  SessionCatalog.startDate(item.csvName) != nil,
                  DriveContract.recordingID(filename: item.csvName, originalSHA: item.csvSHA) == item.id
            else { return nil }
            return item
        }.sorted { $0.acceptedAt > $1.acceptedAt }
    }
}
