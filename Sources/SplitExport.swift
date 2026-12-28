import Foundation
import CryptoKit

private enum SplitExportError: LocalizedError {
    case sizeLimit
    var errorDescription: String? { "Die originale Messdatei überschreitet das Exportlimit." }
}

enum SplitExport {
    static let partBytes = 4_000_000
    private struct Part: Codable {
        let name: String
        let bytes: Int
        let sha256: String
    }
    private struct Manifest: Codable {
        let original: String
        let originalBytes: Int
        let originalSHA256: String
        let parts: [Part]
        let instructions: String
    }
    private static func hex<D: Digest>(_ digest: D) -> String {
        digest.map { String(format: "%02x", Int($0)) }.joined()
    }

    // Byte-exact chunks, no lossy sampling and original CSV untouched. Share
    // explicitly through the existing system sheet. No networking.
    static func makeParts(source: URL) throws -> [URL] {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("RoadSurveyExport-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false)
        do {
            let file = try FileHandle(forReadingFrom: source)
            defer { try? file.close() }
            var hash = SHA256()
            var total = 0
            var parts: [Part] = []
            var urls: [URL] = []
            while let block = try file.read(upToCount: partBytes), !block.isEmpty {
                var data = block
                // Prefer row boundaries; no bytes discarded or duplicated.
                if block.count == partBytes, let newline = block.lastIndex(of: 10), newline + 1 < block.endIndex {
                    let remainder = block.endIndex - newline - 1
                    let offset = try file.offset()
                    try file.seek(toOffset: offset - UInt64(remainder))
                    data = Data(block.prefix(newline + 1))
                }
                hash.update(data: data)
                total += data.count
                guard total <= SessionWriter.maxBytes else { throw SplitExportError.sizeLimit }
                let name = source.deletingPathExtension().lastPathComponent + String(format: ".part%03d.txt", parts.count + 1)
                let url = dir.appendingPathComponent(name)
                try data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
                parts.append(Part(name: name, bytes: data.count, sha256: hex(SHA256.hash(data: data))))
                urls.append(url)
            }
            let manifest = Manifest(original: source.lastPathComponent, originalBytes: total, originalSHA256: hex(hash.finalize()),
                parts: parts, instructions: "Concatenate listed files in order as bytes; verify each SHA-256 and original SHA-256. Parts may split CSV rows.")
            let manifestURL = dir.appendingPathComponent("RoadSurvey-parts-manifest.json")
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            try encoder.encode(manifest).write(to: manifestURL, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            return [manifestURL] + urls
        } catch {
            try? FileManager.default.removeItem(at: dir)
            throw error
        }
    }
}
