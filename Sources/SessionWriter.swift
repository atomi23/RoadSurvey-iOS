import Foundation

final class SessionWriter {
    static let maxBytes = 128 * 1024 * 1024
    let id = UUID()
    let mode: SurveyMode
    let url: URL
    let startEpoch: Double
    let startUptime: Double
    private var file: FileHandle?
    private var lastFlush: Double
    private(set) var bytes = 0

    static func directory() throws -> URL {
        let base = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                               appropriateFor: nil, create: true)
        var dir = base.appendingPathComponent("RoadSurveySessions", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        var resource = URLResourceValues()
        resource.isExcludedFromBackup = true
        try dir.setResourceValues(resource)
        return dir
    }

    init(mode: SurveyMode) throws {
        self.mode = mode
        startEpoch = Date().timeIntervalSince1970
        startUptime = ProcessInfo.processInfo.systemUptime
        lastFlush = startUptime
        let dateFormat = DateFormatter()
        dateFormat.locale = Locale(identifier: "en_US_POSIX")
        dateFormat.timeZone = TimeZone(secondsFromGMT: 0)
        dateFormat.dateFormat = "yyyyMMdd-HHmmss"
        let name = "RoadSurvey-" + dateFormat.string(from: Date(timeIntervalSince1970: startEpoch))
            + "-" + String(id.uuidString.prefix(8)) + ".csv"
        url = try Self.directory().appendingPathComponent(name)
        guard FileManager.default.createFile(atPath: url.path, contents: nil, attributes: [
            .protectionKey: FileProtectionType.completeUntilFirstUserAuthentication
        ]) else {
            throw CocoaError(.fileWriteUnknown)
        }
        file = try FileHandle(forWritingTo: url)
        try write(SurveyCSV.header)
        try append(kind: "start", epoch: startEpoch, uptime: startUptime, values: [
            "note": "app_version=\(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "unknown"); background_location_while_recording; target_motion_hz=50; motion_background_best_effort; motion_epoch_estimated; units_g; orientation_xArbitraryZVertical"
        ])
        try file?.synchronize()
    }

    func append(kind: String, epoch: Double, uptime: Double?, values: [String: String]) throws {
        try write(SurveyCSV.row(kind: kind, session: id, mode: mode,
                                epoch: epoch, uptime: uptime, values: values))
    }
    private func write(_ line: String) throws {
        let data = Data((line + "\n").utf8)
        guard let file = file else { throw CocoaError(.fileWriteUnknown) }
        guard bytes + data.count <= Self.maxBytes else { throw CocoaError(.fileWriteOutOfSpace) }
        try file.write(contentsOf: data)
        bytes += data.count
        let now = ProcessInfo.processInfo.systemUptime
        if now - lastFlush >= 1.0 {
            try file.synchronize()
            lastFlush = now
        }
    }

    func flush() throws {
        guard let current = file else { throw CocoaError(.fileWriteUnknown) }
        try current.synchronize()
        lastFlush = ProcessInfo.processInfo.systemUptime
    }
    func close(reason: String) throws {
        guard let current = file else { return }
        var firstError: Error?
        do {
            try append(kind: "stop", epoch: Date().timeIntervalSince1970,
                       uptime: ProcessInfo.processInfo.systemUptime, values: ["note": reason])
            try current.synchronize()
        } catch { firstError = error }
        do { try current.close() } catch { if firstError == nil { firstError = error } }
        file = nil
        if let firstError = firstError { throw firstError }
    }
    deinit { try? file?.close() }

    static func list() throws -> [URL] {
        let dir = try directory()
        return try FileManager.default.contentsOfDirectory(at: dir,
                      includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey],
                      options: [.skipsHiddenFiles])
            .filter { $0.pathExtension == "csv" && $0.lastPathComponent.hasPrefix("RoadSurvey-") &&
                (try? $0.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true && (try? $0.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) == false }
            .sorted { $0.lastPathComponent > $1.lastPathComponent }
    }
}
