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
    private var spacing = OBDReadPlanner.minimumSpacing
    private var index = 0

    mutating func start(verifiedTransport: Bool, userSessionActive: Bool) {
        stop()
        active = verifiedTransport && userSessionActive
    }
    // Only the already verified speed PID; no capability query, no extra
    // adapter settings and slower traffic during explicit parked hold.
    mutating func startParkedHold(verifiedTransport: Bool, verifiedSpeed: Bool) {
        stop()
        guard verifiedTransport, verifiedSpeed else { return }
        active = true; allowed = [.speed]; capabilityRead = true
        spacing = OBDParkedHold.spacing
    }
    mutating func stop() { active = false; allowed = []; pending = nil; lastRequest = -.infinity; capabilityRead = false; index = 0; spacing = Self.minimumSpacing }
    mutating func tick(monotonic: Double, epoch: Double) -> OBDPID? {
        guard active, monotonic.isFinite, epoch.isFinite else { return nil }
        if let request = pending {
            if monotonic - request.monotonic >= (request.pid == .supported ? Self.capabilityTimeout : Self.timeout) { stop() }
            return nil
        }
        guard monotonic - lastRequest >= spacing else { return nil }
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
// Public default remains generic: the exact FD+ GATT profile identifies the
// adapter, not the vehicle. Only an explicit parked target selects ECM 7E8.
enum ELMResponsePolicy: String, CaseIterable, Identifiable {
    case singleResponder, verifiedPriusECM
    var id: String { rawValue }
    var title: String {
        switch self {
        case .singleResponder: return "Standard (eindeutig)"
        case .verifiedPriusECM: return "Prius+ · ECM 7E8 (manuell)"
        }
    }
}
struct OBDTargetSelection {
    private(set) var selected: ELMResponsePolicy = .singleResponder
    private(set) var active: ELMResponsePolicy?
    @discardableResult
    mutating func choose(_ target: ELMResponsePolicy, parked: Bool) -> Bool {
        guard parked, active == nil else { return false }
        selected = target; return true
    }
    @discardableResult
    mutating func lock(parked: Bool) -> Bool {
        guard parked, active == nil else { return false }
        active = selected; return true
    }
    mutating func release() { active = nil }
}
enum ELMReplyShape: String, Equatable {
    case headerFree, can11SingleFrame, adapterStatus, empty
    case overflow, nonASCII, trailingAfterPrompt, invalidHex, noPrompt
    case unsupportedHeader, canLengthMismatch, canPadding, unexpectedPID
    case sourceConflict, negative, unknownText, can11PrimarySelected, primaryResponderMissing
    case headeredMultiResponder, headerFreeConflict, mixedFraming, primaryHeaderRequired, sameResponderConflict, sourceContinuityChanged
}
// Bounded counts and a fixed enum only. Never include bytes, raw text, headers,
// ECU IDs, VIN, unrelated payload, device identity or locations.
struct ELMReplyDiagnostic: Equatable {
    let byteCount: Int
    let fragmentCount: Int
    let lineCount: Int
    let prompt: Bool
    let shape: ELMReplyShape
    let validatedCANCount: Int?
    let sawHeaderless: Bool?
    var summary: String {
        var result = "bytes=\(byteCount);fragments=\(fragmentCount);lines=\(lineCount);prompt=\(prompt ? 1 : 0);shape=\(shape.rawValue)"
        if let n = validatedCANCount, let headerless = sawHeaderless {
            result += ";validatedCAN=\(n);headerless=\(headerless ? 1 : 0)"
        }
        return result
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
                           prompt: false, shape: .noPrompt, validatedCANCount: nil, sawHeaderless: nil)
    }

    private mutating func complete(_ result: ELMReplyResult, shape: ELMReplyShape,
                                   lines: Int, prompt: Bool, count: Int? = nil,
                                   acceptedSource: ELMResponseSource? = nil,
                                   validatedCANCount: Int? = nil, sawHeaderless: Bool? = nil) -> ELMReplyResult {
        lastDiagnostic = ELMReplyDiagnostic(byteCount: min(Self.maxBytes + 1, count ?? buffer.count),
                                            fragmentCount: min(Self.maxFragments + 1, fragments),
                                            lineCount: min(Self.maxBytes, lines), prompt: prompt, shape: shape,
                                            validatedCANCount: validatedCANCount.map { min(8, max(0, $0)) },
                                            sawHeaderless: sawHeaderless)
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
    mutating func push(_ fragment: [UInt8], expected: OBDPID,
                       policy: ELMResponsePolicy = .singleResponder,
                       requiredSource: ELMResponseSource? = nil) -> ELMReplyResult {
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
        var validCANReplies: [UInt16: [UInt8]] = [:]
        var unaddressedReply: [UInt8]?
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
            if policy == .verifiedPriusECM {
                // In explicit Prius ECM mode we require header-on, never infer
                // 7E8 from an unaddressed response. Every line already passed
                // the same requested PID, length, padding and frame validation.
                switch replySource {
                case .headerFree:
                    if let prior = unaddressedReply, prior != payload {
                        return complete(.failed(.conflictingResponses), shape: .headerFreeConflict, lines: lines.count, prompt: true,
                                        validatedCANCount: validCANReplies.count, sawHeaderless: true)
                    }
                    unaddressedReply = payload
                case .can11(let id):
                    if let prior = validCANReplies[id], prior != payload {
                        return complete(.failed(.conflictingResponses), shape: .sameResponderConflict, lines: lines.count, prompt: true,
                                        validatedCANCount: validCANReplies.count, sawHeaderless: unaddressedReply != nil)
                    }
                    validCANReplies[id] = payload
                }
                // Used solely to prohibit late echo/SEARCHING after any data.
                // Selection is not finalized until the complete prompt.
                if accepted == nil { accepted = payload }
            } else {
                if let prior = accepted, prior != payload || acceptedSource != replySource {
                    let failure: ELMReplyShape
                    let count: Int
                    let headerless: Bool
                    switch (acceptedSource, replySource) {
                    case (.some(.can11(let previous)), .can11(let current)):
                        failure = previous == current ? .sameResponderConflict : .headeredMultiResponder
                        count = previous == current ? 1 : 2; headerless = false
                    case (.some(.headerFree), .headerFree):
                        failure = .headerFreeConflict; count = 0; headerless = true
                    default:
                        failure = .mixedFraming; count = 1; headerless = true
                    }
                    return complete(.failed(.conflictingResponses), shape: failure, lines: lines.count, prompt: true,
                                    validatedCANCount: count, sawHeaderless: headerless)
                }
                accepted = payload; acceptedSource = replySource; acceptedShape = shape
            }
        }
        if policy == .verifiedPriusECM {
            if accepted == nil {
                return complete(.failed(.empty), shape: .empty, lines: lines.count, prompt: true)
            }
            if unaddressedReply != nil {
                let reason: ELMReplyShape = validCANReplies.isEmpty ? .primaryHeaderRequired : .mixedFraming
                return complete(.failed(.conflictingResponses), shape: reason, lines: lines.count, prompt: true,
                                validatedCANCount: validCANReplies.count, sawHeaderless: true)
            }
            guard let primary = validCANReplies[0x7E8] else {
                return complete(.failed(.conflictingResponses), shape: .primaryResponderMissing, lines: lines.count, prompt: true,
                                validatedCANCount: validCANReplies.count, sawHeaderless: false)
            }
            accepted = primary; acceptedSource = .can11(0x7E8)
            acceptedShape = validCANReplies.count > 1 ? .can11PrimarySelected : .can11SingleFrame
        }
        guard let accepted = accepted, let acceptedSource = acceptedSource else {
            return complete(.failed(.empty), shape: .empty, lines: lines.count, prompt: true)
        }
        guard requiredSource == nil || requiredSource == acceptedSource else {
            return complete(.failed(.conflictingResponses), shape: .sourceContinuityChanged, lines: lines.count, prompt: true,
                            validatedCANCount: policy == .verifiedPriusECM ? validCANReplies.count : (acceptedSource == .headerFree ? 0 : 1),
                            sawHeaderless: acceptedSource == .headerFree)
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
        guard !expired(now: now), fragments < 16,
              fragment.count <= 64 - bytes.count,
              fragment.allSatisfy({ $0 == 9 || $0 == 10 || $0 == 13 || (32...126).contains($0) }) else { return fail() }
        fragments += 1; bytes.append(contentsOf: fragment)
        if staged != nil {
            guard !fragment.isEmpty, fragment.allSatisfy({ [UInt8(9),10,13,32].contains($0) }) else { return fail() }
            return .waiting
        }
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

// Sanitized phase and terminal reason, independent of BLE/UI status strings.
// A subsequent scan may change phase, but only an explicit ECU attempt clears
// the previous failure. No raw bytes, device identifiers or ECU values.
struct ECUProbeTrace {
    enum Phase: String { case idle, adapterCheck, adapterReady, capability, protocolRecheck, stationaryReadings, verified, parkedHold, survey }
    enum LinkEnd: String { case none, applicationDisconnect, transportDisconnect, noConnection }
    private(set) var phase: Phase = .idle
    private(set) var failure: String?
    private(set) var failedPhase: Phase?
    private(set) var linkEnd: LinkEnd = .none

    mutating func mark(_ phase: Phase) { self.phase = phase }
    mutating func beginECU() { phase = .capability; failure = nil; failedPhase = nil; linkEnd = .none }
    mutating func end(code: String, link: LinkEnd) {
        // Only fixed internal status codes are allowed; never arbitrary errors.
        let safeCodes: Set<String> = ["adapter_unverified", "adapter_protocol_hold", "ecu_protocol_hold", "ecu_test_expired",
            "stationary_test_expired", "notification_timeout", "adapter_response_timeout", "adapter_notification_timeout",
            "adapter_ready_guard", "probe_interrupted", "transport_unavailable", "write_timeout",
            "response_timeout_or_unsupported", "pid_not_allowed", "delivery_gate_busy", "notify_failed",
            "unexpected_response", "malformed", "adapterError", "negativeResponse", "empty",
            "conflictingResponses", "response_source_unknown", "ecu_source_mismatch", "response_source_changed",
            "response_rejected", "delivery_rejected", "unsupported_pids", "invalid_value", "vehicle_not_stationary", "parked_hold_expired", "parked_hold_not_stationary",
            "bluetooth_unavailable", "connection_failed", "disconnected", "profile_changed", "discovery_failed",
            "profile_unverified", "connection_timeout", "scan_timeout", "header_test_failed", "header_test_timeout", "header_restore_expired"]
        guard code != "scan_requested", code != "not_requested", code != "adapter_ready", code != "ecu_verified" else { return }
        guard phase != .idle || failure == nil else { return }
        if failure != nil { return } // retain first causal terminal outcome until explicit ECU retry
        failure = safeCodes.contains(code) ? code : "other"
        failedPhase = phase; linkEnd = link
    }
    var summary: String {
        var result = "phase=" + phase.rawValue
        if let failure = failure, let failedPhase = failedPhase {
            result += ";lastFailure=" + failure + ";failedPhase=" + failedPhase.rawValue + ";linkEnd=" + linkEnd.rawValue
        }
        return result
    }
}

// Permit only bounded whitespace that is separately delivered immediately after
// a verified prompt. Never absorb a second prompt, any data, or stale noise.
struct ELMTrailingWhitespaceGate {
    private var completion: Double?
    private var fragments = 0
    private var bytes = 0
    mutating func reset() { completion = nil; fragments = 0; bytes = 0 }
    mutating func completed(now: Double) { reset(); if now.isFinite { completion = now } }
    mutating func consume(_ fragment: [UInt8], now: Double) -> Bool {
        guard let time = completion, now.isFinite, now >= time, now - time <= 0.5,
              fragments < 4, !fragment.isEmpty, fragment.count <= 64 - bytes,
              fragment.allSatisfy({ [UInt8(9),10,13,32].contains($0) }) else { return false }
        fragments += 1; bytes += fragment.count; return true
    }
}

struct OBDParkedHold {
    static let duration = 120.0
    static let spacing = 5.0
    static let maxRequests = 24
    static let freshness = 8.0
    private var startedAt: Double?
    private(set) var requests = 0
    private var lastRequestAt: Double?
    private(set) var surveyRequested = false
    var active: Bool { startedAt != nil }

    mutating func begin(verifiedECM: Bool, parked: Bool, now: Double) -> Bool {
        guard verifiedECM, parked, !active, now.isFinite else { return false }
        startedAt = now; requests = 0; lastRequestAt = nil; surveyRequested = false; return true
    }
    func expired(now: Double) -> Bool {
        guard let start = startedAt else { return false }
        return !now.isFinite || now < start || now - start >= Self.duration
    }
    func mayIssueRequest(now: Double) -> Bool {
        guard let start = startedAt, !surveyRequested, !expired(now: now), requests < Self.maxRequests else { return false }
        if let prior = lastRequestAt { return now - prior >= Self.spacing }
        return now - start >= OBDReadPlanner.minimumSpacing
    }
    mutating func registerRequest(now: Double) -> Bool {
        guard mayIssueRequest(now: now) else { return false }
        requests += 1; lastRequestAt = now; return true
    }
    mutating func requestSurvey() { if active { surveyRequested = true } }
    func readyForSurvey(pendingPID: Bool, pendingACK: Bool) -> Bool {
        active && surveyRequested && !pendingPID && !pendingACK
    }
    mutating func stop() { startedAt = nil; requests = 0; lastRequestAt = nil; surveyRequested = false }
    static func sampleAge(now: Double, last: Double?) -> Double? {
        guard let last = last, now.isFinite, last.isFinite, now >= last else { return nil }
        return now - last
    }
}

// Experimental FD+ adapter-local display only. Manufacturer documents ELM AT compatibility;
// specific FD+ firmware persistence/restoration is NOT established. No payload leaves this gate.
// All baseline lines must be exact, header-free 0100 replies; differing bitmaps are never used.
enum ELMHeaderRequest: String, Equatable {
    case baseline = "0100\r"
    case enable = "AT H1\r"
    case restore = "AT H0\r"
    var deadline: Double { self == .baseline ? 12 : 2 }
}
enum ELMHeaderResult: Equatable { case waiting, accepted(ELMHeaderRequest), failed }
struct ELMHeaderGate {
    private(set) var request: ELMHeaderRequest?
    private var started: Double?
    private var generation: UUID?
    private var acknowledged = false
    private var staged = false
    private var bytes: [UInt8] = []
    private var fragments = 0
    var active: Bool { request != nil }
    mutating func stop() { request = nil; started = nil; generation = nil; acknowledged = false; staged = false; bytes = []; fragments = 0 }
    mutating func begin(_ command: ELMHeaderRequest, parked: Bool, generation: UUID, now: Double) -> Bool {
        guard parked, !active, now.isFinite else { return false }
        stop(); request = command; started = now; self.generation = generation; return true
    }
    private func valid(_ generation: UUID, now: Double) -> Bool {
        guard let start = started, let request = request, self.generation == generation, now.isFinite,
              now >= start, now - start < request.deadline else { return false }
        return true
    }
    private mutating func fail() -> ELMHeaderResult { stop(); return .failed }
    private mutating func finish() -> ELMHeaderResult {
        guard acknowledged, staged, let command = request else { return .waiting }
        stop(); return .accepted(command)
    }
    mutating func ack(generation: UUID, success: Bool, now: Double) -> ELMHeaderResult {
        guard valid(generation, now: now), let start = started, now-start < 2, !acknowledged, success else { return fail() }
        acknowledged = true; return finish()
    }
    mutating func push(_ fragment: [UInt8], generation: UUID, now: Double) -> ELMHeaderResult {
        guard valid(generation, now: now), let command = request, fragments < 32,
              !fragment.isEmpty, fragment.count <= 256 - bytes.count,
              fragment.allSatisfy({ $0 == 9 || $0 == 10 || $0 == 13 || (32...126).contains($0) }) else { return fail() }
        fragments += 1
        if staged {
            guard fragment.allSatisfy({ [UInt8(9),10,13,32].contains($0) }) else { return fail() }
            bytes.append(contentsOf: fragment); return .waiting
        }
        bytes.append(contentsOf: fragment)
        guard let prompt = bytes.firstIndex(of: 62) else { return .waiting }
        guard bytes.dropFirst(prompt + 1).allSatisfy({ [UInt8(9),10,13,32].contains($0) }),
              let body = String(bytes: bytes.prefix(prompt), encoding: .ascii) else { return fail() }
        var lines = body.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespacesAndNewlines).uppercased() }.filter { !$0.isEmpty }
        let echo = command.rawValue.filter { $0 != " " && $0 != "\r" }
        if lines.first?.filter({ $0 != " " && $0 != "\t" }) == echo { lines.removeFirst() }
        if command == .baseline {
            guard (2...8).contains(lines.count) else { return fail() }
            var replies = Set<String>()
            for line in lines {
                let tokens = line.split(whereSeparator: { $0 == " " || $0 == "\t" })
                guard tokens.count == 1 || (tokens.count == 6 && tokens.allSatisfy({ $0.count == 2 })) else { return fail() }
                let compact = tokens.joined()
                guard compact.count == 12, compact.hasPrefix("4100"),
                      compact.utf8.allSatisfy({ (48...57).contains($0) || (65...70).contains($0) }) else { return fail() }
                replies.insert(compact)
            }
            guard replies.count > 1 else { return fail() }
        } else {
            guard lines == ["OK"] else { return fail() }
        }
        staged = true; return finish()
    }
}
