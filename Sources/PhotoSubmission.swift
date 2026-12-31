import Foundation
import CryptoKit

enum PhotoSurveyError: Error, LocalizedError {
    case invalidEndpoint, invalidToken, invalidPhoto, invalidMetadata, consentRequired, queueFull, invalidAck, unauthorized, transport, duplicateConflict
    var errorDescription: String? {
        switch self {
        case .invalidEndpoint: return "Nur eine gültige HTTPS-Serveradresse ohne Zugangsdaten, Query oder Fragment ist erlaubt."
        case .invalidToken: return "Der Einladungsschluessel fehlt oder ist ungültig."
        case .invalidPhoto: return "Foto ungültig oder zu groß."
        case .invalidMetadata: return "Bitte Angaben und Koordinaten korrigieren."
        case .consentRequired: return "Bitte Foto, Angaben und Datenschutz bewusst bestätigen."
        case .queueFull: return "Warteschlange voll (maximal 10 Fotos)."
        case .invalidAck: return "Keine eindeutige Serverbestätigung. Foto bleibt lokal."
        case .unauthorized: return "Einladungsschluessel nicht akzeptiert."
        case .transport: return "Upload nicht bestätigt. Foto bleibt lokal; erneut versuchen ist möglich."
        case .duplicateConflict: return "Server meldet einen Konflikt. Foto bleibt lokal."
        }
    }
}

enum PhotoCategory: String, Codable, CaseIterable, Identifiable {
    case facade, road, sidewalk, vegetation, water, sign, other
    var id: String { rawValue }
    var title: String {
        switch self {
        case .facade: return "Fassade / Gebäude"
        case .road: return "Straße"
        case .sidewalk: return "Gehweg"
        case .vegetation: return "Vegetation"
        case .water: return "Wasser"
        case .sign: return "Schild / Straßenmobiliar"
        case .other: return "Sonstiges"
        }
    }
}
enum PhotoShot: String, Codable, CaseIterable, Identifiable {
    case overview, front, side, detail, entrance, other
    var id: String { rawValue }
    var title: String {
        switch self {
        case .overview: return "Übersicht"
        case .front: return "Frontansicht"
        case .side: return "Seitenansicht"
        case .detail: return "Material / Detail"
        case .entrance: return "Eingang"
        case .other: return "Sonstiges"
        }
    }
}
struct PhotoPoint: Codable, Equatable {
    let lat: Double
    let lon: Double
    let accuracy_m: Double?
    var valid: Bool {
        lat.isFinite && lon.isFinite && (-90...90).contains(lat) && (-180...180).contains(lon) &&
        (accuracy_m.map { $0.isFinite && $0 >= 0 && $0 <= 100000 } ?? true)
    }
}
struct PhotoSubmission: Codable {
    static let maxPhoto = 2 * 1024 * 1024
    static let maxBody = 3 * 1024 * 1024
    let submission_id: String
    let jpeg_b64: String
    let sha256: String
    let category: PhotoCategory
    let comment: String
    let location: PhotoPoint?
    let cell_id: String?
    let building_id: String?
    let shot_type: PhotoShot?
    let view_direction_deg: Double?
    static func digest(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }
    static func endpoint(_ input: String) throws -> URL {
        let compact = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard var c = URLComponents(string: compact), c.scheme?.lowercased() == "https",
              let host = c.host, !host.isEmpty, c.user == nil, c.password == nil, c.query == nil, c.fragment == nil,
              c.percentEncodedPath == c.path, c.path.split(separator: "/").allSatisfy({ part in
                  part != "." && part != ".." && part.utf8.allSatisfy { (65...90).contains($0) || (97...122).contains($0) || (48...57).contains($0) || [45,46,95,126].contains($0) }
              }), !c.path.hasSuffix("/v1/photos"), c.port.map({ $0 > 0 && $0 <= 65535 }) ?? true
        else { throw PhotoSurveyError.invalidEndpoint }
        c.scheme = "https"; c.host = host.lowercased(); c.path = "/" + (c.path.split(separator: "/").map(String.init) + ["v1", "photos"]).joined(separator: "/")
        guard let url = c.url else { throw PhotoSurveyError.invalidEndpoint }
        return url
    }
    static func tokenValid(_ token: String) -> Bool {
        (16...512).contains(token.utf8.count) && token.utf8.allSatisfy {
            (65...90).contains($0) || (97...122).contains($0) || (48...57).contains($0) || [45,46,95,126,43,47,61].contains($0)
        }
    }
    static func validCell(_ value: String) -> Bool {
        guard value.count == 8, value.hasPrefix("cell-"), let n = Int(value.suffix(3)),
              (1...375).contains(n) else { return false }
        return value == String(format: "cell-%03d", n)
    }
    static func validBuilding(_ value: String) -> Bool {
        (1...128).contains(value.utf8.count) && value.utf8.allSatisfy {
            (65...90).contains($0) || (97...122).contains($0) || (48...57).contains($0) || [45,46,95,58].contains($0)
        }
    }
    static func make(jpeg: Data, category: PhotoCategory, comment: String, point: PhotoPoint?, cell: String?, building: String?,
                     consent: Bool, privacyConfirmed: Bool, shot: PhotoShot? = nil, bearing: Double? = nil, id: UUID = UUID()) throws -> PhotoSubmission {
        guard consent && privacyConfirmed else { throw PhotoSurveyError.consentRequired }
        guard jpeg.count >= 4, jpeg.count <= maxPhoto, jpeg.prefix(2).elementsEqual([0xff,0xd8]),
              jpeg.suffix(2).elementsEqual([0xff,0xd9]) else { throw PhotoSurveyError.invalidPhoto }
        guard comment.unicodeScalars.count <= 500, comment.utf8.count <= 2000, point?.valid ?? true, cell.map(validCell) ?? true,
              building.map(validBuilding) ?? true, bearing.map({ $0.isFinite && $0 >= 0 && $0 < 360 }) ?? true else { throw PhotoSurveyError.invalidMetadata }
        return PhotoSubmission(submission_id: id.uuidString.lowercased(), jpeg_b64: jpeg.base64EncodedString(), sha256: digest(jpeg),
                               category: category, comment: comment, location: point, cell_id: cell, building_id: building, shot_type: shot, view_direction_deg: bearing)
    }
    func body() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let data = try encoder.encode(self)
        guard data.count <= Self.maxBody else { throw PhotoSurveyError.invalidPhoto }
        return data
    }
}
struct PhotoAcknowledgement: Decodable {
    let submission_id: String
    let status: String
    let sha256: String
    static func verify(_ data: Data, httpStatus: Int, expectedID: String, expectedSHA: String) throws {
        if httpStatus == 401 || httpStatus == 403 { throw PhotoSurveyError.unauthorized }
        if httpStatus == 409 { throw PhotoSurveyError.duplicateConflict }
        guard httpStatus == 200 || httpStatus == 201,
              let ack = try? JSONDecoder().decode(Self.self, from: data),
              ack.submission_id == expectedID, ack.sha256 == expectedSHA, ack.status == "quarantined" else {
            throw PhotoSurveyError.invalidAck
        }
    }
}

struct PendingPhoto: Codable, Identifiable {
    let id: String
    let endpoint: URL
    let body: Data
    let photoSHA: String
    let category: PhotoCategory
    let created: Date
    static func make(_ submission: PhotoSubmission, endpoint: URL) throws -> Self {
        Self(id: submission.submission_id, endpoint: endpoint, body: try submission.body(), photoSHA: submission.sha256,
             category: submission.category, created: Date())
    }
    func request(token: String) throws -> URLRequest {
        guard PhotoSubmission.tokenValid(token), endpoint.scheme == "https", endpoint.path.hasSuffix("/v1/photos"),
              endpoint.user == nil, endpoint.password == nil, endpoint.query == nil, endpoint.fragment == nil,
              body.count <= PhotoSubmission.maxBody else { throw PhotoSurveyError.invalidToken }
        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.timeoutInterval = 45
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
        request.httpBody = body
        return request
    }
}
/// Strip metadata containers from a JPEG byte stream without changing compressed
/// scan data. Preserve only canonical no-thumbnail JFIF APP0 and Adobe APP14.
enum PhotoJPEG {
    static func withoutMetadata(_ input: Data) throws -> Data {
        let b = [UInt8](input)
        guard b.count >= 4, b[0] == 0xff, b[1] == 0xd8 else { throw PhotoSurveyError.invalidPhoto }
        var result = Data([0xff, 0xd8]), i = 2, sawScan = false
        while i < b.count {
            let start = i
            guard b[i] == 0xff else { throw PhotoSurveyError.invalidPhoto }
            while i < b.count && b[i] == 0xff { i += 1 }
            guard i < b.count else { throw PhotoSurveyError.invalidPhoto }
            let marker = b[i]; i += 1
            if marker == 0xd9 {
                guard sawScan, i == b.count else { throw PhotoSurveyError.invalidPhoto }
                result.append(contentsOf: [0xff, 0xd9]); return result
            }
            guard marker != 0, marker != 0xd8, !(0xd0...0xd7).contains(marker), marker != 1,
                  i + 1 < b.count else { throw PhotoSurveyError.invalidPhoto }
            let length = Int(b[i]) * 256 + Int(b[i+1])
            guard length >= 2, i + length <= b.count else { throw PhotoSurveyError.invalidPhoto }
            let end = i + length
            let payload = Array(b[(i+2)..<end])
            let metadata = (0xe0...0xef).contains(marker) || marker == 0xfe
            let jfif = marker == 0xe0 && payload.count == 14 && payload.prefix(5).elementsEqual([74,70,73,70,0]) && payload[12] == 0 && payload[13] == 0
            let adobe = marker == 0xee && payload.count == 12 && payload.prefix(5).elementsEqual([65,100,111,98,101])
            if !metadata || jfif || adobe { result.append(contentsOf: b[start..<end]) }
            i = end
            if marker == 0xda {
                sawScan = true
                let scanStart = i
                while i < b.count {
                    if b[i] != 0xff { i += 1; continue }
                    let prefix = i
                    i += 1
                    while i < b.count && b[i] == 0xff { i += 1 }
                    guard i < b.count else { throw PhotoSurveyError.invalidPhoto }
                    if b[i] == 0 || (0xd0...0xd7).contains(b[i]) { i += 1; continue }
                    i = prefix; break
                }
                result.append(contentsOf: b[scanStart..<i])
            }
        }
        throw PhotoSurveyError.invalidPhoto
    }
}

/// A private enrollment link is a secret-bearing local message, not a network request.
/// It never changes an existing endpoint silently; the UI confirms before Keychain storage.
struct PhotoEnrollment {
    let base: String
    let token: String
    let endpoint: URL
    static func parse(_ url: URL) throws -> Self {
        guard url.absoluteString.utf8.count <= 2048,
              let c = URLComponents(url: url, resolvingAgainstBaseURL: false),
              c.scheme?.lowercased() == "asphalt-survey", c.host == "enroll",
              c.user == nil, c.password == nil, c.port == nil,
              c.path.isEmpty, c.query == nil,
              let fragment = c.percentEncodedFragment,
              let fields = URLComponents(string: "https://local.invalid/?" + fragment)?.queryItems,
              fields.count == 2, Set(fields.map(\.name)) == Set(["endpoint", "token"]),
              let base = fields.first(where: { $0.name == "endpoint" })?.value,
              let token = fields.first(where: { $0.name == "token" })?.value,
              PhotoSubmission.tokenValid(token)
        else { throw PhotoSurveyError.invalidToken }
        let endpoint = try PhotoSubmission.endpoint(base)
        return Self(base: base, token: token, endpoint: endpoint)
    }
}

struct DriveContract {
    static let maxZIP = 64 * 1024 * 1024
    static func endpoint(_ base: String) throws -> URL {
        let photo = try PhotoSubmission.endpoint(base)
        return photo.deletingLastPathComponent().appendingPathComponent("drives")
    }
    static func canCleanup(durableReceipt: Bool, requested: Bool, appOwned: Bool, id: String, filename: String, expectedSHA: String, actualSHA: String) -> Bool {
        durableReceipt && requested && appOwned && expectedSHA.count == 64 &&
        expectedSHA.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) } &&
        expectedSHA == actualSHA && recordingID(filename: filename, originalSHA: expectedSHA) == id
    }
    static func recordingID(filename: String, originalSHA: String) -> String {
        var b = Array(SHA256.hash(data: Data((filename + "\n" + originalSHA).utf8)).prefix(16))
        b[6] = (b[6] & 0x0f) | 0x50
        b[8] = (b[8] & 0x3f) | 0x80
        return UUID(uuid: (b[0],b[1],b[2],b[3],b[4],b[5],b[6],b[7],b[8],b[9],b[10],b[11],b[12],b[13],b[14],b[15])).uuidString.lowercased()
    }
    static func request(base: String, token: String, id: String, sha: String, bytes: Int) throws -> URLRequest {
        guard PhotoSubmission.tokenValid(token), UUID(uuidString: id)?.uuidString.lowercased() == id,
              sha.count == 64, sha.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }),
              bytes > 0, bytes <= maxZIP else { throw PhotoSurveyError.invalidMetadata }
        var request = URLRequest(url: try endpoint(base))
        request.httpMethod = "POST"; request.timeoutInterval = 180
        request.setValue("application/zip", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
        request.setValue(id, forHTTPHeaderField: "X-Survey-Recording-Id")
        request.setValue(sha, forHTTPHeaderField: "X-Survey-SHA256")
        request.setValue(String(bytes), forHTTPHeaderField: "Content-Length")
        return request
    }
    struct Ack: Decodable { let recording_id: String; let status: String; let sha256: String }
    static func verify(_ data: Data, httpStatus: Int, id: String, sha: String) throws {
        if httpStatus == 401 || httpStatus == 403 { throw PhotoSurveyError.unauthorized }
        if httpStatus == 409 { throw PhotoSurveyError.duplicateConflict }
        guard data.count <= 65536, httpStatus == 200 || httpStatus == 201,
              let ack = try? JSONDecoder().decode(Ack.self, from: data),
              ack.recording_id == id, ack.sha256 == sha,
              (ack.status == "quarantined" || (httpStatus == 200 && ack.status == "archived")) else { throw PhotoSurveyError.invalidAck }
    }
}
