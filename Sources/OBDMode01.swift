import Foundation

// SAE J1979 Mode 01 only. Transport profile is intentionally not guessed.
// This parser expects the exact header-free Mode 01 response payload from a
// separately verified adapter framing layer, not raw CAN or arbitrary text.
enum OBDPID: UInt8, CaseIterable {
    case supported = 0x00, engineLoad = 0x04, coolant = 0x05, rpm = 0x0C, speed = 0x0D, throttle = 0x11
    var request: String { String(format: "01%02X\r", Int(rawValue)) }
    var unit: String {
        switch self {
        case .supported: return "bitmap"
        case .engineLoad, .throttle: return "percent"
        case .coolant: return "degC"
        case .rpm: return "rpm"
        case .speed: return "km/h"
        }
    }
    var dataBytes: Int {
        switch self {
        case .supported: return 4
        case .rpm: return 2
        default: return 1
        }
    }
}

struct OBDReading {
    let pid: OBDPID
    let requestedEpoch: Double
    let receivedEpoch: Double
    let receivedUptime: Double
    let raw: String
    let value: Double?
    let quality: String
    var csvValues: [String: String] {
        ["obd_pid": String(format: "%02X", Int(pid.rawValue)),
         "obd_requested_epoch_s": SurveyCSV.number(requestedEpoch),
         "obd_received_epoch_s": SurveyCSV.number(receivedEpoch),
         "obd_raw": raw, "obd_value": SurveyCSV.number(value),
         "obd_unit": pid.unit, "obd_quality": quality]
    }
}

enum OBDMode01 {
    static func decode(pid: OBDPID, payload: [UInt8]) -> Double? {
        guard payload.count == pid.dataBytes + 2, payload[0] == 0x41, payload[1] == pid.rawValue else { return nil }
        let a = Double(payload[2])
        switch pid {
        case .supported: return nil
        case .engineLoad, .throttle: return a * 100 / 255
        case .coolant: return a - 40
        case .rpm: return (a * 256 + Double(payload[3])) / 4
        case .speed: return a
        }
    }

    static func supported(_ payload: [UInt8]) -> [OBDPID]? {
        guard payload.count == 6, payload[0] == 0x41, payload[1] == 0x00 else { return nil }
        let mask = payload.dropFirst(2).reduce(UInt32(0)) { ($0 << 8) | UInt32($1) }
        return OBDPID.allCases.filter { $0 != .supported && (mask & (UInt32(1) << (32 - Int($0.rawValue)))) != 0 }
    }
}

// Dormant until an exact verified transport exists. One outstanding request,
// <=2 requests/s, capability bitmap first; timeout/malformed response fails closed.
struct OBDReadPlanner {
    static let minimumSpacing = 0.5
    static let timeout = 2.0
    static let capabilityTimeout = 12.0
    private(set) var active = false
    private(set) var allowed: [OBDPID] = []
    private var pending: (pid: OBDPID, monotonic: Double, epoch: Double)?
    var pendingPID: OBDPID? { pending?.pid }
    private var lastRequest = -Double.infinity
    private var capabilityRead = false
    private var index = 0

    mutating func start(verifiedTransport: Bool, userSessionActive: Bool) {
        stop()
        active = verifiedTransport && userSessionActive
    }
    mutating func stop() { active = false; allowed = []; pending = nil; lastRequest = -.infinity; capabilityRead = false; index = 0 }
    mutating func tick(monotonic: Double, epoch: Double) -> OBDPID? {
        guard active, monotonic.isFinite, epoch.isFinite else { return nil }
        if let request = pending {
            if monotonic - request.monotonic >= (request.pid == .supported ? Self.capabilityTimeout : Self.timeout) { stop() }
            return nil
        }
        guard monotonic - lastRequest >= Self.minimumSpacing else { return nil }
        let pid: OBDPID
        if !capabilityRead { pid = .supported }
        else {
            guard !allowed.isEmpty else { stop(); return nil }
            pid = allowed[index % allowed.count]
            index += 1
        }
        pending = (pid, monotonic, epoch)
        lastRequest = monotonic
        return pid
    }
    mutating func receive(payload: [UInt8], monotonic: Double, epoch: Double) -> OBDReading? {
        guard active, let request = pending, monotonic.isFinite, epoch.isFinite else { return nil }
        guard monotonic >= request.monotonic, monotonic - request.monotonic < (request.pid == .supported ? Self.capabilityTimeout : Self.timeout),
              payload.count == request.pid.dataBytes + 2, payload[0] == 0x41, payload[1] == request.pid.rawValue else {
            stop(); return nil
        }
        pending = nil
        if request.pid == .supported {
            guard let found = OBDMode01.supported(payload) else { stop(); return nil }
            allowed = found.filter { $0 == .speed || $0 == .rpm }; capabilityRead = true
        }
        return OBDReading(pid: request.pid, requestedEpoch: request.epoch, receivedEpoch: epoch, receivedUptime: monotonic,
                          raw: payload.map { String(format: "%02X", Int($0)) }.joined(),
                          value: OBDMode01.decode(pid: request.pid, payload: payload),
                          quality: request.pid == .supported ? "capability_bitmap" : "mode01_decoded")
    }
}

// ELM serial prompt framing only, plus the documented 11-bit ISO 15765
// response-header/single-frame display (ELM ATH1). No raw CAN command or export.
enum ELMReplyIssue: String {
    case malformed, adapterError, negativeResponse, empty
    case conflictingResponses
}
enum ELMReplyResult: Equatable {
    case waiting
    case payload([UInt8])
    case failed(ELMReplyIssue)
}
// Only used in memory to prevent mixing responders across one verified session.
enum ELMResponseSource: Equatable {
    case headerFree
    case can11(UInt16)
}
enum ELMReplyShape: String, Equatable {
    case headerFree, can11SingleFrame, adapterStatus, empty
    case overflow, nonASCII, trailingAfterPrompt, invalidHex, noPrompt
    case unsupportedHeader, canLengthMismatch, canPadding, unexpectedPID
    case sourceConflict, negative, unknownText
}
// Bounded counts and a fixed enum only. Never include bytes, raw text, headers,
// ECU IDs, VIN, unrelated payload, device identity or locations.
struct ELMReplyDiagnostic: Equatable {
    let byteCount: Int
    let fragmentCount: Int
    let lineCount: Int
    let prompt: Bool
    let shape: ELMReplyShape
    var summary: String {
        "bytes=\(byteCount);fragments=\(fragmentCount);lines=\(lineCount);prompt=\(prompt ? 1 : 0);shape=\(shape.rawValue)"
    }
}
struct ELMReplyParser {
    static let maxBytes = 512
    static let maxFragments = 64
    private var buffer: [UInt8] = []
    private var fragments = 0
    private(set) var source: ELMResponseSource?
    private(set) var lastDiagnostic: ELMReplyDiagnostic?

    mutating func reset() { buffer = []; fragments = 0; source = nil; lastDiagnostic = nil }
    var pendingDiagnostic: ELMReplyDiagnostic {
        ELMReplyDiagnostic(byteCount: buffer.count, fragmentCount: fragments,
                           lineCount: buffer.filter { $0 == 13 }.count,
                           prompt: false, shape: .noPrompt)
    }

    private mutating func complete(_ result: ELMReplyResult, shape: ELMReplyShape,
                                   lines: Int, prompt: Bool, count: Int? = nil,
                                   acceptedSource: ELMResponseSource? = nil) -> ELMReplyResult {
        lastDiagnostic = ELMReplyDiagnostic(byteCount: min(Self.maxBytes + 1, count ?? buffer.count),
                                            fragmentCount: min(Self.maxFragments + 1, fragments),
                                            lineCount: min(Self.maxBytes, lines), prompt: prompt, shape: shape)
        buffer.removeAll(keepingCapacity: false)
        fragments = 0
        source = acceptedSource
        return result
    }
    private func hexBytes(_ text: String) -> [UInt8]? {
        guard text.count % 2 == 0, !text.isEmpty, text.utf8.allSatisfy({ (48...57).contains($0) || (65...70).contains($0) }) else { return nil }
        var result: [UInt8] = []
        var i = text.startIndex
        while i < text.endIndex {
            let j = text.index(i, offsetBy: 2)
            guard let byte = UInt8(text[i..<j], radix: 16) else { return nil }
            result.append(byte); i = j
        }
        return result
    }
    mutating func push(_ fragment: [UInt8], expected: OBDPID) -> ELMReplyResult {
        if fragments == 0 { source = nil; lastDiagnostic = nil }
        fragments = min(Self.maxFragments + 1, fragments + 1)
        let boundedCount = min(Self.maxBytes + 1, buffer.count + min(fragment.count, Self.maxBytes + 1))
        guard fragments <= Self.maxFragments, fragment.count <= Self.maxBytes - buffer.count else {
            return complete(.failed(.malformed), shape: .overflow, lines: 0,
                            prompt: buffer.contains(62) || fragment.prefix(Self.maxBytes).contains(62), count: boundedCount)
        }
        guard fragment.allSatisfy({ $0 == 9 || $0 == 10 || $0 == 13 || (32...126).contains($0) }) else {
            return complete(.failed(.malformed), shape: .nonASCII, lines: 0,
                            prompt: buffer.contains(62) || fragment.contains(62), count: boundedCount)
        }
        buffer.append(contentsOf: fragment)
        guard let prompt = buffer.firstIndex(of: 62) else { return .waiting }
        let remainder = buffer.dropFirst(prompt + 1)
        guard remainder.allSatisfy({ $0 == 9 || $0 == 10 || $0 == 13 || $0 == 32 }),
              let body = String(bytes: buffer.prefix(prompt), encoding: .ascii) else {
            return complete(.failed(.malformed), shape: .trailingAfterPrompt, lines: 0, prompt: true)
        }
        let lines = body.components(separatedBy: CharacterSet.newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines).uppercased() }
            .filter { !$0.isEmpty }
        let echo = expected.request.trimmingCharacters(in: .whitespacesAndNewlines)
        var accepted: [UInt8]?
        var acceptedSource: ELMResponseSource?
        var acceptedShape: ELMReplyShape = .empty
        var echoSeen = false
        for text in lines {
            let compact = text.filter { $0 != " " && $0 != "\t" }
            if compact == echo && !echoSeen && accepted == nil { echoSeen = true; continue }
            if text == "SEARCHING..." && expected == .supported && accepted == nil { continue }
            if ["NO DATA", "UNABLE TO CONNECT", "STOPPED", "CAN ERROR", "BUS ERROR", "?", "ERROR"].contains(text) {
                return complete(.failed(.adapterError), shape: .adapterStatus, lines: lines.count, prompt: true)
            }
            var payload: [UInt8]
            let replySource: ELMResponseSource
            let shape: ELMReplyShape
            // ELM327 documented 11-bit OBD functional reply IDs 7E8..7EF,
            // ISO-TP *single-frame* PCI length, optional displayed DLC and
            // optional zero fill to 8 bytes. No multi-frame or arbitrary ID.
            if compact.count >= 3, let id = UInt16(compact.prefix(3), radix: 16), (0x7E8...0x7EF).contains(id) {
                replySource = .can11(id); shape = .can11SingleFrame
                let tokens = text.split(whereSeparator: { $0 == " " || $0 == "\t" })
                if tokens.count > 1 {
                    let parts = Array(tokens.dropFirst())
                    let standardBytes = parts.allSatisfy { $0.count == 2 }
                    let displayedDLC = parts.first?.count == 1 && parts.dropFirst().allSatisfy { $0.count == 2 }
                    guard tokens.first?.count == 3, standardBytes || displayedDLC else {
                        return complete(.failed(.malformed), shape: .unsupportedHeader, lines: lines.count, prompt: true)
                    }
                }
                var frameText = String(compact.dropFirst(3))
                var dlc: Int?
                if frameText.count % 2 != 0 {
                    guard let d = frameText.first, let v = Int(String(d), radix: 16), (1...8).contains(v) else {
                        return complete(.failed(.malformed), shape: .canLengthMismatch, lines: lines.count, prompt: true)
                    }
                    dlc = v; frameText = String(frameText.dropFirst())
                }
                guard frameText.count <= 16, let frame = hexBytes(frameText), let pci = frame.first else {
                    return complete(.failed(.malformed), shape: .invalidHex, lines: lines.count, prompt: true)
                }
                let length = Int(pci)
                guard (1...7).contains(length), frame.count >= 1 + length,
                      dlc == nil || dlc == frame.count else {
                    return complete(.failed(.malformed), shape: .canLengthMismatch, lines: lines.count, prompt: true)
                }
                let fill = frame.dropFirst(1 + length)
                guard fill.isEmpty || (frame.count == 8 && fill.allSatisfy { $0 == 0 }) else {
                    return complete(.failed(.malformed), shape: .canPadding, lines: lines.count, prompt: true)
                }
                payload = Array(frame.dropFirst().prefix(length))
            } else {
                replySource = .headerFree; shape = .headerFree
                guard compact.count % 2 == 0, compact.count <= 12, let decoded = hexBytes(compact) else {
                    let isHex = compact.utf8.allSatisfy { (48...57).contains($0) || (65...70).contains($0) }
                    let failure: ELMReplyShape = isHex && compact.count > 12 ? .unsupportedHeader : (isHex ? .invalidHex : .unknownText)
                    return complete(.failed(.malformed), shape: failure, lines: lines.count, prompt: true)
                }
                payload = decoded
            }
            if payload.first == 0x7F {
                return complete(.failed(.negativeResponse), shape: .negative, lines: lines.count, prompt: true)
            }
            guard payload.count == expected.dataBytes + 2 else {
                return complete(.failed(.malformed), shape: shape == .can11SingleFrame ? .canLengthMismatch : .unexpectedPID,
                                lines: lines.count, prompt: true)
            }
            guard payload[0] == 0x41, payload[1] == expected.rawValue else {
                return complete(.failed(.malformed), shape: .unexpectedPID, lines: lines.count, prompt: true)
            }
            if let prior = accepted, prior != payload || acceptedSource != replySource {
                return complete(.failed(.conflictingResponses), shape: .sourceConflict, lines: lines.count, prompt: true)
            }
            accepted = payload; acceptedSource = replySource; acceptedShape = shape
        }
        guard let accepted = accepted, let acceptedSource = acceptedSource else {
            return complete(.failed(.empty), shape: .empty, lines: lines.count, prompt: true)
        }
        return complete(.payload(accepted), shape: acceptedShape, lines: lines.count,
                        prompt: true, acceptedSource: acceptedSource)
    }
}

// BLE may deliver the response notification before the write-with-response
// acknowledgement. Neither order may publish a sample before both succeed.
enum OBDDeliveryResult {
    case waiting
    case commit(OBDReading)
    case reject
}
struct OBDDeliveryGate {
    private struct Attempt {
        let generation: UUID
        let pid: OBDPID
        let sentAt: Double
        var acknowledged = false
        var staged: OBDReading? = nil
    }
    private var attempt: Attempt?
    var isActive: Bool { attempt != nil }
    var awaitingACK: Bool { attempt.map { !$0.acknowledged } ?? false }

    mutating func begin(generation: UUID, pid: OBDPID, sentAt: Double) -> Bool {
        guard attempt == nil, sentAt.isFinite else { stop(); return false }
        attempt = Attempt(generation: generation, pid: pid, sentAt: sentAt)
        return true
    }
    mutating func stop() { attempt = nil }
    func ackExpired(now: Double) -> Bool {
        guard let current = attempt, !current.acknowledged else { return false }
        return !now.isFinite || now < current.sentAt || now - current.sentAt >= 2
    }
    mutating func ack(generation: UUID, success: Bool, now: Double) -> OBDDeliveryResult {
        guard var current = attempt, current.generation == generation, !current.acknowledged,
              success, !ackExpired(now: now) else { stop(); return .reject }
        current.acknowledged = true
        if let staged = current.staged { stop(); return .commit(staged) }
        attempt = current
        return .waiting
    }
    mutating func stage(generation: UUID, reading: OBDReading) -> OBDDeliveryResult {
        guard var current = attempt, current.generation == generation, current.pid == reading.pid,
              current.staged == nil, reading.receivedUptime.isFinite,
              reading.receivedUptime >= current.sentAt, !ackExpired(now: reading.receivedUptime) else {
            stop(); return .reject
        }
        if current.acknowledged { stop(); return .commit(reading) }
        current.staged = reading
        attempt = current
        return .waiting
    }
}

// Adapter-local read-only DPN query. No memory, protocol or format settings.
enum ELMProtocolClass: String, Equatable {
    case automaticCAN11, fixedCAN11, automaticUnresolved, unsupported
}
enum ELMAdapterProbeResult: Equatable {
    case waiting, ready(ELMProtocolClass), failed
}
struct ELMAdapterProbe {
    static let request = "AT DPN\r"
    private var started: Double?
    private var acknowledged = false
    private var staged: ELMProtocolClass?
    private var bytes: [UInt8] = []
    private var fragments = 0
    var active: Bool { started != nil }
    mutating func stop() { started = nil; acknowledged = false; staged = nil; bytes = []; fragments = 0 }
    mutating func begin(parked: Bool, now: Double) -> Bool {
        guard parked, !active, now.isFinite else { return false }
        stop(); started = now; return true
    }
    func expired(now: Double) -> Bool {
        guard let start = started else { return true }
        return !now.isFinite || now < start || now - start >= 2.0
    }
    private mutating func fail() -> ELMAdapterProbeResult { stop(); return .failed }
    private mutating func finish() -> ELMAdapterProbeResult {
        guard acknowledged, let result = staged else { return .waiting }
        stop(); return .ready(result)
    }
    mutating func ack(success: Bool, now: Double) -> ELMAdapterProbeResult {
        guard !expired(now: now), !acknowledged, success else { return fail() }
        acknowledged = true; return finish()
    }
    mutating func push(_ fragment: [UInt8], now: Double) -> ELMAdapterProbeResult {
        guard !expired(now: now), staged == nil, fragments < 16,
              fragment.count <= 64 - bytes.count,
              fragment.allSatisfy({ $0 == 9 || $0 == 10 || $0 == 13 || (32...126).contains($0) }) else { return fail() }
        fragments += 1; bytes.append(contentsOf: fragment)
        guard let prompt = bytes.firstIndex(of: 62) else { return .waiting }
        guard bytes.dropFirst(prompt + 1).allSatisfy({ [UInt8(9),10,13,32].contains($0) }),
              let body = String(bytes: bytes.prefix(prompt), encoding: .ascii) else { return fail() }
        var lines = body.components(separatedBy: .newlines).map {
            $0.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        }.filter { !$0.isEmpty }
        if lines.first?.filter({ $0 != " " && $0 != "\t" }) == "ATDPN" { lines.removeFirst() }
        guard lines.count == 1 else { return fail() }
        switch lines[0] {
        case "6": staged = .fixedCAN11
        case "A6": staged = .automaticCAN11
        case "0", "A0": staged = .automaticUnresolved
        case "1","2","3","4","5","7","8","9","A","B","C","A1","A2","A3","A4","A5","A7","A8","A9","AA","AB","AC": staged = .unsupported
        default: return fail()
        }
        return finish()
    }
}
