import Foundation
import Compression
import CryptoKit

enum ZipExportError: LocalizedError {
    case invalidSource, changedSource, unsafeDestination, sizeLimit, fileCreation
    var errorDescription: String? {
        switch self {
        case .invalidSource: return "Nur gespeicherte RoadSurvey-CSV-Dateien können archiviert werden."
        case .changedSource: return "Die Messdatei hat sich während des Exports verändert."
        case .unsafeDestination: return "Das temporäre Exportziel ist nicht eindeutig."
        case .sizeLimit: return "Die Messdatei oder das ZIP überschreitet das Exportlimit."
        case .fileCreation: return "Das lokale ZIP konnte nicht angelegt werden."
        }
    }
}

private struct CRC32 {
    private static let table: [UInt32] = (0..<256).map { value in
        var crc = UInt32(value)
        for _ in 0..<8 { crc = (crc & 1) != 0 ? (crc >> 1) ^ 0xedb88320 : crc >> 1 }
        return crc
    }
    private var state: UInt32 = 0xffffffff
    mutating func update(_ data: Data) {
        for byte in data { state = (state >> 8) ^ Self.table[Int((state ^ UInt32(byte)) & 0xff)] }
    }
    var value: UInt32 { state ^ 0xffffffff }
}

private extension Data {
    mutating func zip16(_ value: UInt16) {
        append(UInt8(truncatingIfNeeded: value)); append(UInt8(truncatingIfNeeded: value >> 8))
    }
    mutating func zip32(_ value: UInt32) {
        zip16(UInt16(truncatingIfNeeded: value)); zip16(UInt16(truncatingIfNeeded: value >> 16))
    }
}

// Classic ZIP, two entries, method 8 (DEFLATE), bit 3 data descriptor and
// bit 11 UTF-8. All counts/offsets below 140 MiB, so ZIP64 isn't needed.
// Compression.Algorithm.zlib emits raw RFC1951 DEFLATE (Apple documentation).
private final class ZipWriter {
    struct Entry {
        let name: Data
        let crc: UInt32
        let compressed: UInt32
        let uncompressed: UInt32
        let offset: UInt32
        let sha256: String
    }
    private let handle: FileHandle
    private let maxArchiveBytes: Int
    private var written = 0
    private var entries: [Entry] = []
    private let flags: UInt16 = 0x0808
    private let method: UInt16 = 8
    private let date: UInt16 = 0x0021 // neutral DOS date 1980-01-01

    init(handle: FileHandle, maxArchiveBytes: Int) {
        self.handle = handle; self.maxArchiveBytes = maxArchiveBytes
    }
    private func write(_ data: Data) throws {
        guard data.count <= maxArchiveBytes - written else { throw ZipExportError.sizeLimit }
        try handle.write(contentsOf: data)
        written += data.count
    }
    func entry(name: String, maxBytes: Int, read: () throws -> Data?) throws -> Entry {
        let nameData = Data(name.utf8)
        guard !nameData.isEmpty, nameData.count <= 255 else { throw ZipExportError.invalidSource }
        let offset = UInt32(written)
        var header = Data()
        header.zip32(0x04034b50) // local file header
        header.zip16(20); header.zip16(flags); header.zip16(method)
        header.zip16(0); header.zip16(date)
        header.zip32(0); header.zip32(0); header.zip32(0)
        header.zip16(UInt16(nameData.count)); header.zip16(0)
        header.append(nameData)
        try write(header)

        var crc = CRC32()
        var sha = SHA256()
        var inputBytes = 0
        let compressedStart = written
        let filter = try OutputFilter(.compress, using: .zlib, bufferCapacity: 64 * 1024) { [self] data in
            if let data = data, !data.isEmpty { try write(data) }
        }
        while let block = try read(), !block.isEmpty {
            guard block.count <= maxBytes - inputBytes else { throw ZipExportError.sizeLimit }
            inputBytes += block.count
            crc.update(block); sha.update(data: block)
            try filter.write(block)
        }
        try filter.finalize()
        let compressed = UInt32(written - compressedStart)
        let uncompressed = UInt32(inputBytes)
        var descriptor = Data()
        descriptor.zip32(0x08074b50)
        descriptor.zip32(crc.value); descriptor.zip32(compressed); descriptor.zip32(uncompressed)
        try write(descriptor)
        let entry = Entry(name: nameData, crc: crc.value, compressed: compressed,
                          uncompressed: uncompressed, offset: offset,
                          sha256: sha.finalize().map { String(format: "%02x", Int($0)) }.joined())
        entries.append(entry)
        return entry
    }
    func finish() throws {
        let centralOffset = UInt32(written)
        for entry in entries {
            var central = Data()
            central.zip32(0x02014b50)
            central.zip16(20); central.zip16(20)
            central.zip16(flags); central.zip16(method)
            central.zip16(0); central.zip16(date)
            central.zip32(entry.crc); central.zip32(entry.compressed); central.zip32(entry.uncompressed)
            central.zip16(UInt16(entry.name.count)); central.zip16(0); central.zip16(0)
            central.zip16(0); central.zip16(0)
            central.zip32(0); central.zip32(entry.offset)
            central.append(entry.name)
            try write(central)
        }
        let centralSize = UInt32(written) - centralOffset
        var end = Data()
        end.zip32(0x06054b50)
        end.zip16(0); end.zip16(0)
        end.zip16(UInt16(entries.count)); end.zip16(UInt16(entries.count))
        end.zip32(centralSize); end.zip32(centralOffset); end.zip16(0)
        try write(end)
        try handle.synchronize()
    }
}

enum ZipExport {
    static let sourceLimit = 128 * 1024 * 1024
    static let archiveLimit = 140 * 1024 * 1024
    static let mailAttachmentLimit = 20 * 1024 * 1024
    private struct Manifest: Codable {
        let format: String
        let original: String
        let originalBytes: Int
        let originalSHA256: String
        let originalCRC32: String
    }

    // Only the app's unique temp child is eligible for cleanup, never the source.
    static func discardTemporaryDirectory(_ directory: URL) {
        let root = FileManager.default.temporaryDirectory.standardizedFileURL
        let candidate = directory.standardizedFileURL
        guard candidate.deletingLastPathComponent().path == root.path,
              candidate.lastPathComponent.hasPrefix("RoadSurveyZip-"),
              UUID(uuidString: String(candidate.lastPathComponent.dropFirst("RoadSurveyZip-".count))) != nil else { return }
        try? FileManager.default.removeItem(at: candidate)
    }

    private static func safeName(_ name: String) -> Bool {
        guard name.hasPrefix("RoadSurvey-"), name.hasSuffix(".csv"), name.utf8.count <= 160 else { return false }
        return name.utf8.allSatisfy {
            (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) || $0 == 45 || $0 == 95 || $0 == 46
        } && !name.contains("..")
    }

    // Only the app's selected saved CSV is passed by the UI. No upload,
    // no mutation of the original, no arbitrary names or destination.
    // Test callers can lower size bounds and use a synthetic temporary root.
    static func makeArchive(source: URL, stagingRoot: URL = FileManager.default.temporaryDirectory,
                            maxSourceBytes: Int = ZipExport.sourceLimit, maxArchiveBytes: Int = ZipExport.archiveLimit) throws -> URL {
        let fm = FileManager.default
        guard maxSourceBytes > 0, maxSourceBytes <= sourceLimit,
              maxArchiveBytes > 0, maxArchiveBytes <= archiveLimit else { throw ZipExportError.sizeLimit }
        guard source.isFileURL, safeName(source.lastPathComponent) else { throw ZipExportError.invalidSource }
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey, .contentModificationDateKey]
        let original = try source.resourceValues(forKeys: keys)
        guard original.isRegularFile == true, original.isSymbolicLink == false, let expectedSize = original.fileSize,
              expectedSize > 0 else { throw ZipExportError.invalidSource }
        guard expectedSize <= maxSourceBytes else { throw ZipExportError.sizeLimit }
        let root = try stagingRoot.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
        guard root.isDirectory == true, root.isSymbolicLink == false else { throw ZipExportError.unsafeDestination }
        // Random child, never replace pre-existing files. Only this owned
        // directory is ever removed on failure or after explicit sharing.
        var directory = stagingRoot.appendingPathComponent("RoadSurveyZip-" + UUID().uuidString, isDirectory: true)
        guard !fm.fileExists(atPath: directory.path) else { throw ZipExportError.unsafeDestination }
        #if os(iOS)
        try fm.createDirectory(at: directory, withIntermediateDirectories: false,
                               attributes: [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication])
        #else
        try fm.createDirectory(at: directory, withIntermediateDirectories: false,
                               attributes: [.posixPermissions: 0o700])
        #endif
        do {
            #if os(iOS)
            var resource = URLResourceValues()
            resource.isExcludedFromBackup = true
            try directory.setResourceValues(resource)
            #endif
            let output = directory.appendingPathComponent(source.deletingPathExtension().lastPathComponent + ".zip")
            guard !fm.fileExists(atPath: output.path) else { throw ZipExportError.unsafeDestination }
            #if os(iOS)
            let attributes: [FileAttributeKey: Any] = [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication]
            #else
            let attributes: [FileAttributeKey: Any] = [.posixPermissions: 0o600]
            #endif
            guard fm.createFile(atPath: output.path, contents: nil, attributes: attributes) else { throw ZipExportError.fileCreation }
            let input = try FileHandle(forReadingFrom: source)
            defer { try? input.close() }
            let destination = try FileHandle(forWritingTo: output)
            var destinationClosed = false
            defer { if !destinationClosed { try? destination.close() } }
            let writer = ZipWriter(handle: destination, maxArchiveBytes: maxArchiveBytes)
            let csv = try writer.entry(name: source.lastPathComponent, maxBytes: maxSourceBytes) {
                try input.read(upToCount: 64 * 1024)
            }
            // Recreate URL so final metadata is requested rather than cached.
            let afterward = try URL(fileURLWithPath: source.path).resourceValues(forKeys: keys)
            guard Int(csv.uncompressed) == expectedSize, afterward.fileSize == expectedSize,
                  afterward.contentModificationDate == original.contentModificationDate,
                  afterward.isRegularFile == true, afterward.isSymbolicLink == false else { throw ZipExportError.changedSource }
            let manifest = Manifest(format: "roadsurvey-zip-v1", original: source.lastPathComponent,
                originalBytes: expectedSize, originalSHA256: csv.sha256,
                originalCRC32: String(format: "%08x", csv.crc))
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            var manifestData: Data? = try encoder.encode(manifest)
            _ = try writer.entry(name: "manifest.json", maxBytes: 8192) {
                defer { manifestData = nil }
                return manifestData
            }
            try writer.finish()
            try destination.close()
            destinationClosed = true
            return output
        } catch {
            try? fm.removeItem(at: directory)
            throw error
        }
    }
}
