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

// ELM-style serial response, terminated by the actual ">" prompt. ASCII
// framing only; no guessed headers or CAN messages. Ambiguous distinct ECU
// replies cannot safely be attributed without headers, so fail closed.
enum ELMReplyIssue: String {
    case malformed, adapterError, negativeResponse, empty
    case conflictingResponses
}
enum ELMReplyResult: Equatable {
    case waiting
    case payload([UInt8])
    case failed(ELMReplyIssue)
}
struct ELMReplyParser {
    static let maxBytes = 512
    private var buffer: [UInt8] = []
    mutating func reset() { buffer = [] }
    mutating func push(_ fragment: [UInt8], expected: OBDPID) -> ELMReplyResult {
        guard buffer.count + fragment.count <= Self.maxBytes,
              fragment.allSatisfy({ $0 == 9 || $0 == 10 || $0 == 13 || (32...126).contains($0) }) else {
            reset(); return .failed(.malformed)
        }
        buffer.append(contentsOf: fragment)
        guard let prompt = buffer.firstIndex(of: 62) else { return .waiting }
        let remainder = buffer.dropFirst(prompt + 1)
        guard remainder.allSatisfy({ $0 == 9 || $0 == 10 || $0 == 13 || $0 == 32 }),
              let body = String(bytes: buffer.prefix(prompt), encoding: .ascii) else {
            reset(); return .failed(.malformed)
        }
        reset()
        let lines = body.components(separatedBy: CharacterSet.newlines)
        let echo = expected.request.trimmingCharacters(in: .whitespacesAndNewlines)
        var accepted: [UInt8]?
        var echoSeen = false
        for line in lines {
            let text = line.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
            if text.isEmpty { continue }
            let compact = text.filter { $0 != " " && $0 != "\t" }
            if compact == echo && !echoSeen && accepted == nil { echoSeen = true; continue }
            if text == "SEARCHING..." && expected == .supported && accepted == nil { continue }
            if ["NO DATA", "UNABLE TO CONNECT", "STOPPED", "CAN ERROR", "BUS ERROR", "?", "ERROR"].contains(text) {
                return .failed(.adapterError)
            }
            guard compact.count % 2 == 0, compact.count <= 12 else { return .failed(.malformed) }
            var bytes: [UInt8] = []
            var i = compact.startIndex
            while i < compact.endIndex {
                let j = compact.index(i, offsetBy: 2)
                guard let byte = UInt8(compact[i..<j], radix: 16) else { return .failed(.malformed) }
                bytes.append(byte)
                i = j
            }
            if bytes.first == 0x7F { return .failed(.negativeResponse) }
            guard bytes.count == expected.dataBytes + 2, bytes[0] == 0x41, bytes[1] == expected.rawValue else {
                return .failed(.malformed)
            }
            if let prior = accepted, prior != bytes { return .failed(.conflictingResponses) }
            accepted = bytes
        }
        guard let accepted = accepted else { return .failed(.empty) }
        return .payload(accepted)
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