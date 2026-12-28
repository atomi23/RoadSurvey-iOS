import Foundation
import CoreBluetooth
import Combine

// Explicit vLinker FD+ device selection + exact GATT profile observed on the
// user's adapter. Unknown services (including E7810A71) are never accessed.
final class OBDDiscovery: NSObject, ObservableObject, CBCentralManagerDelegate, CBPeripheralDelegate {
    private static let serviceUUID = CBUUID(string: "18F0")
    private static let receiveUUID = CBUUID(string: "2AF0")
    private static let sendUUID = CBUUID(string: "2AF1")

    struct Candidate: Identifiable {
        let id: UUID
        let name: String
    }
    @Published private(set) var candidates: [Candidate] = []
    @Published private(set) var services: [String] = []
    @Published private(set) var status = "OBD aus (optional)"
    @Published private(set) var busy = false
    @Published private(set) var profileReady = false
    @Published private(set) var stationaryPassed = false
    @Published private(set) var sampleCount = 0
    @Published private(set) var latestRPM: Double?
    @Published private(set) var latestSpeed: Double?
    var onReading: ((OBDReading) -> Void)?
    var onStatus: ((String) -> Void)?

    private var central: CBCentralManager?
    private var peripherals: [UUID: CBPeripheral] = [:]
    private var selected: CBPeripheral?
    private var pendingServices = Set<ObjectIdentifier>()
    private var receiveCharacteristic: CBCharacteristic?
    private var sendCharacteristic: CBCharacteristic?
    private var timer: DispatchWorkItem?
    private var pollTimer: Timer?
    private var generation = UUID()
    private var scanRequested = false
    private var surveyActive = false
    private var probing = false
    private var deliveryGate = OBDDeliveryGate()
    private var needed = Set<OBDPID>()
    private var planner = OBDReadPlanner()
    private var parser = ELMReplyParser()
    private var statusCode = "not_requested"

    func scan() {
        guard !surveyActive else { return }
        cancel(status: "Suche nach vLinker FD+ …", code: "scan_requested")
        services = []; latestSpeed = nil; latestRPM = nil; sampleCount = 0
        busy = true; scanRequested = true
        if central == nil { central = CBCentralManager(delegate: self, queue: .main) }
        else if let central = central { centralManagerDidUpdateState(central) }
        armTimeout(seconds: 12, code: "scan_timeout")
    }

    func select(_ id: UUID) {
        guard !surveyActive, selected == nil, let central = central, central.state == .poweredOn,
              let peripheral = peripherals[id] else { return }
        timer?.cancel(); generation = UUID()
        central.stopScan(); scanRequested = false
        selected = peripheral
        pendingServices = []; services = []
        status = "Verbinde ausgewählten Adapter …"
        statusCode = "connecting"; busy = true
        central.connect(peripheral, options: nil)
        armTimeout(seconds: 12, code: "connection_timeout")
    }

    // Only this explicit parked-car action enables notification and Mode01
    // traffic. Discovery by itself sends no OBD commands.
    func stationaryTest() {
        guard !surveyActive, !busy, profileReady, !stationaryPassed,
              let selected = selected, selected.state == .connected,
              let rx = receiveCharacteristic, sendCharacteristic != nil else { return }
        timer?.cancel()
        latestSpeed = nil; latestRPM = nil; sampleCount = 0
        probing = true; busy = true; needed = []
        status = "Leseprüfung im Stand: unterstützte PIDs ermitteln."
        statusCode = "stationary_testing"
        if rx.isNotifying { startPolling() }
        else {
            selected.setNotifyValue(true, for: rx)
            armTimeout(seconds: 10, code: "notification_timeout")
        }
    }

    func beginSurvey() -> String {
        let code = statusCode
        if stationaryPassed, profileReady, let peripheral = selected, peripheral.state == .connected,
           receiveCharacteristic?.isNotifying == true, sendCharacteristic != nil, !probing {
            timer?.cancel()
            surveyActive = true
            sampleCount = 0; latestSpeed = nil; latestRPM = nil
            status = "OBD aktiv: unterstützte PIDs neu prüfen."
            statusCode = "stationary_passed_polling"
            startPolling()
            return statusCode
        }
        cancel(status: code == "not_requested" ? "OBD aus (optional)" : "Keine OBD-Messung: Leseprüfung nicht bestätigt.",
               code: code)
        surveyActive = true
        return code
    }
    func endSurvey() {
        surveyActive = false
        cancel(status: "OBD aus", code: "not_requested")
        services = []; latestSpeed = nil; latestRPM = nil
    }
    func suspendProbe() {
        if !surveyActive && (busy || selected != nil) {
            cancel(status: "Leseprüfung beendet – im Stand erneut starten.", code: "probe_interrupted")
        }
    }
    func stopProbe() {
        guard !surveyActive else { return }
        cancel(status: "OBD aus", code: "not_requested")
        services = []
    }

    private func armTimeout(seconds: Double, code: String) {
        timer?.cancel()
        let marker = generation
        let work = DispatchWorkItem { [weak self] in
            guard let self = self, self.generation == marker else { return }
            if self.scanRequested && !self.candidates.isEmpty {
                self.central?.stopScan(); self.scanRequested = false; self.busy = false
                self.status = "Adapter auswählen (im Stand)."; self.statusCode = "device_found"
            } else {
                self.cancel(status: "Zeitlimit erreicht. Adapter im Stand erneut suchen.", code: code)
            }
        }
        timer = work
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: work)
    }
    private func cancel(status: String, code: String) {
        generation = UUID(); timer?.cancel(); timer = nil
        pollTimer?.invalidate(); pollTimer = nil
        planner.stop(); parser.reset(); deliveryGate.stop()
        scanRequested = false; probing = false; needed = []
        central?.stopScan()
        if let selected = selected {
            selected.delegate = nil
            central?.cancelPeripheralConnection(selected)
        }
        selected = nil; receiveCharacteristic = nil; sendCharacteristic = nil
        pendingServices = []; peripherals = [:]; candidates = []; busy = false
        profileReady = false; stationaryPassed = false
        latestSpeed = nil; latestRPM = nil
        self.status = status; statusCode = code
        if surveyActive { onStatus?(code) }
    }
    private func startPolling() {
        guard probing || surveyActive, profileReady, receiveCharacteristic?.isNotifying == true else { return }
        timer?.cancel(); timer = nil; parser.reset(); deliveryGate.stop()
        planner.start(verifiedTransport: true, userSessionActive: true)
        pollTimer?.invalidate()
        let t = Timer(timeInterval: 0.1, repeats: true) { [weak self] _ in self?.poll() }
        pollTimer = t
        RunLoop.main.add(t, forMode: .common)
    }
    private func poll() {
        guard probing || surveyActive, planner.active, profileReady,
              let selected = selected, selected.state == .connected,
              let tx = sendCharacteristic, tx.uuid == Self.sendUUID,
              tx.service?.uuid == Self.serviceUUID, tx.properties.contains(.write),
              receiveCharacteristic?.isNotifying == true else {
            cancel(status: "OBD unterbrochen – GPS und Bewegung laufen weiter.", code: "transport_unavailable")
            return
        }
        let now = ProcessInfo.processInfo.systemUptime
        if deliveryGate.ackExpired(now: now) {
            cancel(status: "OBD-Schreibbestätigung fehlt.", code: "write_timeout"); return
        }
        if deliveryGate.awaitingACK { return }
        let pid = planner.tick(monotonic: now, epoch: Date().timeIntervalSince1970)
        if !planner.active {
            cancel(status: "Keine gültige OBD-Antwort / unterstützte PIDs.", code: "response_timeout_or_unsupported"); return
        }
        guard let pid = pid else { return }
        guard pid == .supported || pid == .speed || pid == .rpm else {
            cancel(status: "OBD-Abfrage nicht freigegeben.", code: "pid_not_allowed"); return
        }
        guard deliveryGate.begin(generation: generation, pid: pid, sentAt: now) else {
            cancel(status: "OBD-Abfragezustand ungültig.", code: "delivery_gate_busy"); return
        }
        parser.reset()
        // Single typed Mode01 request; no AT commands, reset, protocol change,
        // diagnostic fault clear, manufacturer services or raw CAN access.
        selected.writeValue(Data(pid.request.utf8), for: tx, type: .withResponse)
    }

    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        if central.state == .poweredOn && scanRequested && !surveyActive {
            central.scanForPeripherals(withServices: nil, options: [CBCentralManagerScanOptionAllowDuplicatesKey: false])
            return
        }
        if selected != nil && central.state != .poweredOn {
            cancel(status: "Bluetooth-Verbindung nicht mehr bestätigt.", code: "bluetooth_unavailable"); return
        }
        switch central.state {
        case .poweredOn, .unknown: break
        default:
            if busy || selected != nil { cancel(status: "Bluetooth nicht verfügbar oder Zugriff fehlt.", code: "bluetooth_unavailable") }
        }
    }
    func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral,
                        advertisementData: [String: Any], rssi RSSI: NSNumber) {
        guard scanRequested, !surveyActive else { return }
        guard let name = (advertisementData[CBAdvertisementDataLocalNameKey] as? String) ?? peripheral.name else { return }
        let normalized = name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard ["vlinker fd-ios", "vlinker fd+", "vlinker fd"].contains(normalized) else { return }
        if peripherals[peripheral.identifier] == nil && candidates.count < 12 {
            peripherals[peripheral.identifier] = peripheral
            candidates.append(Candidate(id: peripheral.identifier, name: name))
        }
    }
    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        guard !surveyActive, peripheral === selected else { central.cancelPeripheralConnection(peripheral); return }
        peripheral.delegate = self
        peripheral.discoverServices(nil)
    }
    func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        guard peripheral === selected else { return }
        cancel(status: "Verbindung fehlgeschlagen.", code: "connection_failed")
    }
    func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        guard peripheral === selected else { return }
        cancel(status: "OBD getrennt – GPS und Bewegung laufen weiter.", code: "disconnected")
    }
    func peripheral(_ peripheral: CBPeripheral, didModifyServices invalidatedServices: [CBService]) {
        guard peripheral === selected else { return }
        cancel(status: "GATT-Dienste geändert – Profil erneut im Stand prüfen.", code: "profile_changed")
    }
    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        guard !surveyActive, peripheral === selected else { return }
        guard error == nil, let found = peripheral.services, !found.isEmpty, found.count <= 64 else {
            cancel(status: "GATT-Dienstsuche fehlgeschlagen.", code: "discovery_failed"); return
        }
        pendingServices = Set(found.map { ObjectIdentifier($0) })
        for service in found { peripheral.discoverCharacteristics(nil, for: service) }
    }
    func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        guard !surveyActive, peripheral === selected,
              pendingServices.remove(ObjectIdentifier(service)) != nil else { return }
        guard error == nil, let found = service.characteristics, found.count <= 64,
              services.count + found.count <= 256 else {
            cancel(status: "GATT-Merkmalsuche unvollständig.", code: "discovery_failed"); return
        }
        for characteristic in found {
            let properties = characteristic.properties
            let flags = [(CBCharacteristicProperties.read, "read"), (.write, "write"),
                         (.writeWithoutResponse, "writeNoAck"), (.notify, "notify"), (.indicate, "indicate")]
                .filter { properties.contains($0.0) }.map { $0.1 }.joined(separator: ", ")
            services.append("\(service.uuid.uuidString) / \(characteristic.uuid.uuidString) [\(flags)]")
        }
        if pendingServices.isEmpty {
            services.sort()
            let matches = peripheral.services?.filter { $0.uuid == Self.serviceUUID } ?? []
            guard matches.count == 1, let chars = matches[0].characteristics else {
                cancel(status: "Exaktes FD+-Profil fehlt. Keine Abfrage.", code: "profile_unverified"); return
            }
            let receivers = chars.filter { $0.uuid == Self.receiveUUID }
            let senders = chars.filter { $0.uuid == Self.sendUUID }
            guard receivers.count == 1, senders.count == 1,
                  receivers[0].properties.contains(.notify), receivers[0].properties.contains(.indicate),
                  !receivers[0].properties.contains(.write), !receivers[0].properties.contains(.writeWithoutResponse),
                  senders[0].properties.contains(.write), senders[0].properties.contains(.writeWithoutResponse),
                  !senders[0].properties.contains(.notify), !senders[0].properties.contains(.indicate) else {
                cancel(status: "GATT-Richtung nicht eindeutig. Keine Abfrage.", code: "profile_unverified"); return
            }
            receiveCharacteristic = receivers[0]; sendCharacteristic = senders[0]
            profileReady = true; busy = false
            status = "FD+-Profil erkannt. Leseprüfung im Stand starten."
            statusCode = "profile_matched"
            armTimeout(seconds: 60, code: "stationary_test_expired")
        }
    }
    func peripheral(_ peripheral: CBPeripheral, didUpdateNotificationStateFor characteristic: CBCharacteristic, error: Error?) {
        guard peripheral === selected, characteristic === receiveCharacteristic, probing || surveyActive else { return }
        guard error == nil, characteristic.isNotifying else {
            cancel(status: "OBD-Empfang nicht verfügbar.", code: "notify_failed"); return
        }
        if probing && pollTimer == nil { startPolling() }
    }
    func peripheral(_ peripheral: CBPeripheral, didWriteValueFor characteristic: CBCharacteristic, error: Error?) {
        guard peripheral === selected, characteristic === sendCharacteristic, probing || surveyActive else { return }
        let result = deliveryGate.ack(generation: generation, success: error == nil,
                                      now: ProcessInfo.processInfo.systemUptime)
        handleDelivery(result)
    }
    private func finishStationary() {
        guard probing, needed.isEmpty, !deliveryGate.isActive else { return }
        planner.stop(); parser.reset(); pollTimer?.invalidate(); pollTimer = nil
        probing = false; busy = false; stationaryPassed = true
        status = "Leseprüfung bestanden. Im Stand Aufnahme starten."
        statusCode = "stationary_passed"
        armTimeout(seconds: 60, code: "stationary_test_expired")
    }
    func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        let receivedUptime = ProcessInfo.processInfo.systemUptime
        let receivedEpoch = Date().timeIntervalSince1970
        guard peripheral === selected, characteristic === receiveCharacteristic, probing || surveyActive else { return }
        guard error == nil, let value = characteristic.value, let expected = planner.pendingPID else {
            cancel(status: "Unerwartete OBD-Antwort.", code: "unexpected_response"); return
        }
        switch parser.push(Array(value), expected: expected) {
        case .waiting: return
        case .failed(let issue):
            cancel(status: "OBD-Antwort nicht eindeutig: " + issue.rawValue, code: issue.rawValue)
        case .payload(let payload):
            guard let reading = planner.receive(payload: payload, monotonic: receivedUptime,
                                                epoch: receivedEpoch) else {
                cancel(status: "OBD-Antwort außerhalb des Zeitfensters.", code: "response_rejected"); return
            }
            let result = deliveryGate.stage(generation: generation, reading: reading)
            handleDelivery(result)
        }
    }

    private func handleDelivery(_ result: OBDDeliveryResult) {
        switch result {
        case .waiting: return
        case .reject:
            cancel(status: "OBD-Schreibbestätigung oder Antwort ungültig.", code: "delivery_rejected")
        case .commit(let reading): commitReading(reading)
        }
    }

    // Sole publication path: gate has already received the valid prompt AND
    // a successful, timely BLE write acknowledgement for this request.
    private func commitReading(_ reading: OBDReading) {
        guard probing || surveyActive else { return }
        if reading.pid == .supported {
                guard !planner.allowed.isEmpty else {
                    cancel(status: "Geschwindigkeit/Drehzahl nicht bestätigt.", code: "unsupported_pids"); return
                }
                if probing { needed = Set(planner.allowed) }
            } else {
                guard let decoded = reading.value else {
                    cancel(status: "OBD-Wert ungültig.", code: "invalid_value"); return
                }
                if probing && reading.pid == .speed && decoded != 0 {
                    cancel(status: "Leseprüfung nur bei stehendem Fahrzeug.", code: "vehicle_not_stationary"); return
                }
                if reading.pid == .speed { latestSpeed = decoded }
                if reading.pid == .rpm { latestRPM = decoded }
                sampleCount += 1
                if probing { needed.remove(reading.pid) }
            }
            if surveyActive { onReading?(reading) }
            if probing && reading.pid != .supported && needed.isEmpty {
                finishStationary()
            } else if surveyActive {
                status = "OBD aktiv · \(sampleCount) Messwerte"
            }
    }
}
