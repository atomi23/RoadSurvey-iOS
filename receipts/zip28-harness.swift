import Foundation
import CryptoKit

enum HarnessError: Error, CustomStringConvertible {
    case fail(String)
    var description: String {
        switch self { case .fail(let s): return s }
    }
}

func sha256Hex(_ url: URL) throws -> String {
    let handle = try FileHandle(forReadingFrom: url)
    defer { try? handle.close() }
    var hasher = SHA256()
    while true {
        let block = try handle.read(upToCount: 64 * 1024) ?? Data()
        if block.isEmpty { break }
        hasher.update(data: block)
    }
    return hasher.finalize().map { String(format: "%02x", Int($0)) }.joined()
}

func crc32Hex(_ url: URL) throws -> String {
    let table: [UInt32] = (0..<256).map { value in
        var crc = UInt32(value)
        for _ in 0..<8 { crc = (crc & 1) != 0 ? (crc >> 1) ^ 0xedb88320 : crc >> 1 }
        return crc
    }
    let handle = try FileHandle(forReadingFrom: url)
    defer { try? handle.close() }
    var state: UInt32 = 0xffffffff
    while true {
        let block = try handle.read(upToCount: 64 * 1024) ?? Data()
        if block.isEmpty { break }
        for byte in block { state = (state >> 8) ^ table[Int((state ^ UInt32(byte)) & 0xff)] }
    }
    return String(format: "%08x", state ^ 0xffffffff)
}

func fileSize(_ url: URL) throws -> Int {
    let values = try url.resourceValues(forKeys: [.fileSizeKey])
    guard let size = values.fileSize else { throw HarnessError.fail("missing size for \(url.path)") }
    return size
}

func listOwnedZipDirs(_ root: URL) throws -> [String] {
    let fm = FileManager.default
    guard fm.fileExists(atPath: root.path) else { return [] }
    return try fm.contentsOfDirectory(atPath: root.path).filter { $0.hasPrefix("RoadSurveyZip-") }.sorted()
}

func writeSyntheticCSV(_ url: URL, targetBytes: Int) throws {
    FileManager.default.createFile(atPath: url.path, contents: nil)
    let handle = try FileHandle(forWritingTo: url)
    defer { try? handle.close() }
    let header = "epoch_s,lat,lon,speed_mps,accuracy_m\n"
    try handle.write(contentsOf: Data(header.utf8))
    var written = header.utf8.count
    var row = 0
    var buffer = ""
    buffer.reserveCapacity(64 * 1024)
    while written < targetBytes {
        // Deterministic synthetic numbers only. Not a real GPS trace.
        let epoch = 1_700_000_000 + row
        let lat = 48.100000 + Double((row * 17) % 10000) / 1_000_000.0
        let lon = 11.500000 + Double((row * 31) % 10000) / 1_000_000.0
        let speed = Double((row * 13) % 3500) / 100.0
        let accuracy = 3.0 + Double((row * 7) % 120) / 10.0
        let line = String(format: "%d,%.6f,%.6f,%.2f,%.1f\n", epoch, lat, lon, speed, accuracy)
        buffer += line
        row += 1
        if buffer.utf8.count >= 64 * 1024 {
            let data = Data(buffer.utf8)
            try handle.write(contentsOf: data)
            written += data.count
            buffer.removeAll(keepingCapacity: true)
        }
    }
    if !buffer.isEmpty {
        let data = Data(buffer.utf8)
        try handle.write(contentsOf: data)
        written += data.count
    }
    try handle.synchronize()
}

func runProcess(_ launchPath: String, _ args: [String]) throws -> (Int32, String) {
    let proc = Process()
    proc.executableURL = URL(fileURLWithPath: launchPath)
    proc.arguments = args
    let pipe = Pipe()
    proc.standardOutput = pipe
    proc.standardError = pipe
    try proc.run()
    proc.waitUntilExit()
    let data = pipe.fileHandleForReading.readDataToEndOfFile()
    return (proc.terminationStatus, String(data: data, encoding: .utf8) ?? "")
}

func require(_ cond: Bool, _ message: String) throws {
    if !cond { throw HarnessError.fail(message) }
}

@main
struct Zip28Harness {
    static func main() {
        do {
            try run()
        } catch {
            fputs("HARNESS_FAIL: \(error)\n", stderr)
            exit(1)
        }
    }

    static func run() throws {
let work = URL(fileURLWithPath: "/tmp/RoadSurvey-v1.4.0-zip28", isDirectory: true)
let csv = work.appendingPathComponent("RoadSurvey-synthetic-28m.csv")
let staging = work.appendingPathComponent("staging", isDirectory: true)
let recoverDir = work.appendingPathComponent("recover", isDirectory: true)
let fm = FileManager.default

    try? fm.removeItem(at: csv)
    try? fm.removeItem(at: staging)
    try? fm.removeItem(at: recoverDir)
    try fm.createDirectory(at: staging, withIntermediateDirectories: true)
    try fm.createDirectory(at: recoverDir, withIntermediateDirectories: true)

    print("HARNESS_START")
    try writeSyntheticCSV(csv, targetBytes: 28_000_000)
    let originalSize = try fileSize(csv)
    try require(originalSize >= 27_500_000 && originalSize <= 28_500_000, "CSV size \(originalSize) outside 27500000...28500000")
    let originalSHA = try sha256Hex(csv)
    let originalCRC = try crc32Hex(csv)
    print("ORIGINAL_PATH=\(csv.path)")
    print("ORIGINAL_SIZE=\(originalSize)")
    print("ORIGINAL_SHA256=\(originalSHA)")
    print("ORIGINAL_CRC32=\(originalCRC)")

    let zip1 = try ZipExport.makeArchive(source: csv, stagingRoot: staging)
    let zip1Size = try fileSize(zip1)
    let zip1SHA = try sha256Hex(zip1)
    print("ZIP1_PATH=\(zip1.path)")
    print("ZIP1_SIZE=\(zip1Size)")
    print("ZIP1_SHA256=\(zip1SHA)")

    let unzipT = try runProcess("/usr/bin/unzip", ["-t", zip1.path])
    print("UNZIP_T_STATUS=\(unzipT.0)")
    print(unzipT.1)
    try require(unzipT.0 == 0, "unzip -t failed")

    let names = try runProcess("/usr/bin/unzip", ["-Z1", zip1.path])
    print("UNZIP_Z1_STATUS=\(names.0)")
    print("ZIP_ENTRIES_BEGIN")
    print(names.1, terminator: names.1.hasSuffix("\n") ? "" : "\n")
    print("ZIP_ENTRIES_END")
    let entryLines = names.1.split(whereSeparator: \.isNewline).map(String.init)
    try require(entryLines == ["RoadSurvey-synthetic-28m.csv", "manifest.json"], "unexpected ZIP entries: \(entryLines)")

    let extract = try runProcess("/usr/bin/unzip", ["-o", zip1.path, "RoadSurvey-synthetic-28m.csv", "-d", recoverDir.path])
    try require(extract.0 == 0, "unzip extract failed")
    let extractedCSV = recoverDir.appendingPathComponent("RoadSurvey-synthetic-28m.csv")
    try require(fm.contentsEqual(atPath: csv.path, andPath: extractedCSV.path), "recovered CSV is not byte-equal")
    print("CMP_ZIP1=equal")

    let afterSize = try fileSize(csv)
    let afterSHA = try sha256Hex(csv)
    try require(afterSize == originalSize && afterSHA == originalSHA, "original changed after first ZIP")
    print("ORIGINAL_UNCHANGED_AFTER_ZIP1=yes")
    print("ORIGINAL_SIZE_AFTER_ZIP1=\(afterSize)")
    print("ORIGINAL_SHA256_AFTER_ZIP1=\(afterSHA)")

    let zip2 = try ZipExport.makeArchive(source: csv, stagingRoot: staging)
    try require(zip2.path != zip1.path, "second archive path did not differ")
    print("ZIP2_PATH=\(zip2.path)")
    let zip2Size = try fileSize(zip2)
    let zip2SHA = try sha256Hex(zip2)
    print("ZIP2_SIZE=\(zip2Size)")
    print("ZIP2_SHA256=\(zip2SHA)")
    let recover2 = work.appendingPathComponent("recover2", isDirectory: true)
    try? fm.removeItem(at: recover2)
    try fm.createDirectory(at: recover2, withIntermediateDirectories: true)
    _ = try runProcess("/usr/bin/unzip", ["-o", zip2.path, "RoadSurvey-synthetic-28m.csv", "-d", recover2.path])
    let extracted2 = recover2.appendingPathComponent("RoadSurvey-synthetic-28m.csv")
    try require(fm.contentsEqual(atPath: csv.path, andPath: extracted2.path), "second recovered CSV is not byte-equal")
    print("CMP_ZIP2=equal")
    let after2Size = try fileSize(csv)
    let after2SHA = try sha256Hex(csv)
    try require(after2Size == originalSize && after2SHA == originalSHA, "original changed after second ZIP")
    print("ORIGINAL_UNCHANGED_AFTER_ZIP2=yes")

    // Cancel/cleanup uses the process temporary directory because discardTemporaryDirectory
    // only removes RoadSurveyZip-* children of FileManager.default.temporaryDirectory.
    let tempRoot = fm.temporaryDirectory
    let zipCleanup = try ZipExport.makeArchive(source: csv, stagingRoot: tempRoot)
    let ownedDir = zipCleanup.deletingLastPathComponent()
    print("CLEANUP_DIR=\(ownedDir.path)")
    try require(fm.fileExists(atPath: ownedDir.path), "owned ZIP dir missing before discard")
    ZipExport.discardTemporaryDirectory(ownedDir)
    try require(!fm.fileExists(atPath: ownedDir.path), "discardTemporaryDirectory did not remove owned dir")
    print("DISCARD_TEMPORARY_DIRECTORY=removed")

    let beforeFailDirs = try listOwnedZipDirs(staging)
    var sourceLimitThrew = false
    do {
        _ = try ZipExport.makeArchive(source: csv, stagingRoot: staging, maxSourceBytes: 1024, maxArchiveBytes: ZipExport.archiveLimit)
    } catch {
        sourceLimitThrew = true
        print("MAX_SOURCE_BYTES_TOO_SMALL_ERROR=\(error)")
    }
    try require(sourceLimitThrew, "maxSourceBytes too small did not throw")
    var archiveLimitThrew = false
    do {
        _ = try ZipExport.makeArchive(source: csv, stagingRoot: staging, maxSourceBytes: ZipExport.sourceLimit, maxArchiveBytes: 1024)
    } catch {
        archiveLimitThrew = true
        print("MAX_ARCHIVE_BYTES_TOO_SMALL_ERROR=\(error)")
    }
    try require(archiveLimitThrew, "maxArchiveBytes too small did not throw")
    let afterFailSize = try fileSize(csv)
    let afterFailSHA = try sha256Hex(csv)
    try require(afterFailSize == originalSize && afterFailSHA == originalSHA, "original changed after failure cases")
    print("ORIGINAL_UNCHANGED_AFTER_FAILURES=yes")
    let afterFailDirs = try listOwnedZipDirs(staging)
    print("STAGING_ZIP_DIRS_BEFORE_FAILURES=\(beforeFailDirs)")
    print("STAGING_ZIP_DIRS_AFTER_FAILURES=\(afterFailDirs)")
    // Successful archives remain; failures must not add leftover dirs beyond zip1/zip2 parents.
    let leftoverNew = Set(afterFailDirs).subtracting(Set(beforeFailDirs))
    try require(leftoverNew.isEmpty, "stale RoadSurveyZip-* dirs after failures: \(leftoverNew)")
    print("FAILURE_CLEANUP=no_stale_partial_dirs")

    print("MAIL_ATTACHMENT_LIMIT=\(ZipExport.mailAttachmentLimit)")
    print("ZIP1_LE_20MIB=\(zip1Size <= ZipExport.mailAttachmentLimit)")
    print("HARNESS_OK")
    }
}
