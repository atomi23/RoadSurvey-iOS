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
    private(set) var active = false
    private var allowed: [OBDPID] = []
    private var pending: (pid: OBDPID, monotonic: Double, epoch: Double)?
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
            if monotonic - request.monotonic >= Self.timeout { stop() }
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
        guard monotonic >= request.monotonic, monotonic - request.monotonic < Self.timeout,
              payload.count == request.pid.dataBytes + 2, payload[0] == 0x41, payload[1] == request.pid.rawValue else {
            stop(); return nil
        }
        pending = nil
        if request.pid == .supported {
            guard let found = OBDMode01.supported(payload) else { stop(); return nil }
            allowed = found; capabilityRead = true
        }
        return OBDReading(pid: request.pid, requestedEpoch: request.epoch, receivedEpoch: epoch,
                          raw: payload.map { String(format: "%02X", Int($0)) }.joined(),
                          value: OBDMode01.decode(pid: request.pid, payload: payload),
                          quality: request.pid == .supported ? "capability_bitmap" : "mode01_decoded")
    }
}
