import Foundation

// Filename carries the immutable UTC trip start; grouping uses the device calendar.
enum SessionCatalog {
    struct Trip: Identifiable {
        let url: URL
        let date: Date
        var id: URL { url }
    }
    struct Day: Identifiable {
        let date: Date
        let trips: [Trip]
        var id: Date { date }
    }
    enum DeleteError: Error { case busy, invalidSelection, unsafeDirectory }

    static func startDate(_ name: String) -> Date? {
        guard name.range(of: "^RoadSurvey-[0-9]{8}-[0-9]{6}-[A-Fa-f0-9]{8}\\.csv$", options: .regularExpression) != nil else { return nil }
        let stamp = String(name.dropFirst("RoadSurvey-".count).prefix(15))
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        formatter.isLenient = false
        guard let date = formatter.date(from: stamp), formatter.string(from: date) == stamp else { return nil }
        return date
    }

    static func days(_ urls: [URL], calendar: Calendar = .autoupdatingCurrent) -> [Day] {
        let trips = urls.compactMap { url -> Trip? in
            guard let date = startDate(url.lastPathComponent) ??
                (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) else { return nil }
            return Trip(url: url, date: date)
        }.sorted { a, b in
            a.date == b.date ? a.url.lastPathComponent > b.url.lastPathComponent : a.date > b.date
        }
        let groups = Dictionary(grouping: trips) { calendar.startOfDay(for: $0.date) }
        return groups.keys.sorted(by: >).map { Day(date: $0, trips: groups[$0] ?? []) }
    }

    private static func regularFile(_ url: URL) throws -> Bool {
        let values = try URL(fileURLWithPath: url.path).resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
        return values.isRegularFile == true && values.isSymbolicLink == false
    }

    // Only the explicitly selected, known app-generated CSV and same-name
    // derived ZIP in an app-owned temporary UUID directory are eligible.
    // Never delete a directory recursively, follow a symlink, or touch another trip.
    static func delete(_ selection: URL, known: [URL], sessionsRoot: URL, stagingRoot: URL,
                       busy: Bool) throws {
        guard !busy else { throw DeleteError.busy }
        let fm = FileManager.default
        let root = sessionsRoot.standardizedFileURL
        let temp = stagingRoot.standardizedFileURL
        let target = selection.standardizedFileURL
        guard selection.isFileURL, known.contains(selection),
              target.deletingLastPathComponent().path == root.path,
              startDate(target.lastPathComponent) != nil else { throw DeleteError.invalidSelection }
        for directory in [root, temp] {
            let values = try directory.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
            guard values.isDirectory == true, values.isSymbolicLink == false else { throw DeleteError.unsafeDirectory }
        }
        guard try regularFile(target) else { throw DeleteError.invalidSelection }
        let archiveName = target.deletingPathExtension().lastPathComponent + ".zip"
        let candidates = try fm.contentsOfDirectory(at: temp, includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey], options: [.skipsHiddenFiles])
        for directory in candidates {
            let name = directory.lastPathComponent
            guard name.hasPrefix("RoadSurveyZip-"),
                  UUID(uuidString: String(name.dropFirst("RoadSurveyZip-".count))) != nil else { continue }
            let values = try directory.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
            guard values.isDirectory == true, values.isSymbolicLink == false else { continue }
            let archive = directory.appendingPathComponent(archiveName)
            if fm.fileExists(atPath: archive.path), try regularFile(archive) {
                try fm.removeItem(at: archive)
            }
        }
        // Recheck CSV after derivative cleanup; CSV is the last operation.
        guard try regularFile(target) else { throw DeleteError.invalidSelection }
        try fm.removeItem(at: target)
    }
}
