import Foundation
import CoreBluetooth
import Combine

// vLinker FD+ vendor confirms BLE in-app connection, but does not publish an
// exact verified FD+ GATT data profile here. Discovery is intentionally the
// only live BLE operation. No characteristic reads, notifications or writes.
final class OBDDiscovery: NSObject, ObservableObject, CBCentralManagerDelegate, CBPeripheralDelegate {
    struct Candidate: Identifiable {
        let id: UUID
        let name: String
    }
    @Published private(set) var candidates: [Candidate] = []
    @Published private(set) var services: [String] = []
    @Published private(set) var status = "OBD aus (optional)"
    @Published private(set) var busy = false
    private var central: CBCentralManager?
    private var peripherals: [UUID: CBPeripheral] = [:]
    private var selected: CBPeripheral?
    private var pendingServices = Set<ObjectIdentifier>()
    private var timer: DispatchWorkItem?
    private var generation = UUID()
    private var scanRequested = false
    private var surveyActive = false
    private var statusCode = "not_requested"

    func scan() {
        guard !surveyActive else { return }
        cancel(status: "Suche nach vLinker FD+ …", code: "scan_requested")
        candidates = []; services = []
        busy = true; scanRequested = true
        if central == nil { central = CBCentralManager(delegate: self, queue: .main) }
        else if let central = central { centralManagerDidUpdateState(central) }
        armTimeout()
    }

    func select(_ id: UUID) {
        guard !surveyActive, selected == nil, let central = central, central.state == .poweredOn,
              let peripheral = peripherals[id] else { return }
        timer?.cancel()
        generation = UUID()
        central.stopScan()
        scanRequested = false
        if let previous = selected { previous.delegate = nil; central.cancelPeripheralConnection(previous) }
        selected = peripheral
        pendingServices = []; services = []
        status = "Verbinde ausgewählten Adapter …"
        statusCode = "connecting"
        busy = true
        central.connect(peripheral, options: nil)
        armTimeout()
    }

    // The test connection is always closed before the journey. Only the
    // observed readiness status (not peripheral names or UUIDs) enters CSV.
    func beginSurvey() -> String {
        let code = statusCode
        cancel(status: code == "not_requested" ? "OBD aus (optional)" : "Keine OBD-Messung: GATT-Profil noch nicht freigegeben.", code: code)
        surveyActive = true
        return code
    }
    func endSurvey() {
        surveyActive = false
        cancel(status: "OBD aus", code: "not_requested")
        candidates = []; services = []
    }
    func suspendProbe() {
        if !surveyActive && busy { cancel(status: "Suche beendet – im Stand erneut starten.", code: "probe_interrupted") }
    }
    func stopProbe() {
        guard !surveyActive else { return }
        cancel(status: "OBD aus", code: "not_requested")
        candidates = []; services = []
    }

    private func armTimeout() {
        timer?.cancel()
        let marker = generation
        let work = DispatchWorkItem { [weak self] in
            guard let self = self, self.generation == marker, self.busy else { return }
            if self.scanRequested && !self.candidates.isEmpty {
                self.central?.stopScan()
                self.scanRequested = false; self.busy = false
                self.status = "Adapter auswählen (im Stand)."
                self.statusCode = "device_found"
            } else {
                self.cancel(status: "Zeitlimit erreicht. Adapter im Stand erneut suchen.", code: "timeout")
            }
        }
        timer = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 12, execute: work)
    }
    private func cancel(status: String, code: String) {
        generation = UUID(); timer?.cancel(); timer = nil
        scanRequested = false
        central?.stopScan()
        if let selected = selected {
            selected.delegate = nil
            central?.cancelPeripheralConnection(selected)
        }
        selected = nil; pendingServices = []; peripherals = [:]; candidates = []; busy = false
        self.status = status; statusCode = code
    }
    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        if central.state == .poweredOn && scanRequested && !surveyActive {
            // Foreground, bounded scan initiated by the parked user's button.
            central.scanForPeripherals(withServices: nil, options: [CBCentralManagerScanOptionAllowDuplicatesKey: false])
            return
        }
        switch central.state {
        case .poweredOn, .unknown, .resetting: break
        default:
            if busy || selected != nil { cancel(status: "Bluetooth nicht verfügbar oder Zugriff fehlt.", code: "bluetooth_unavailable") }
        }
    }
    func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral,
                        advertisementData: [String: Any], rssi RSSI: NSNumber) {
        guard scanRequested, !surveyActive else { return }
        guard let name = (advertisementData[CBAdvertisementDataLocalNameKey] as? String) ?? peripheral.name,
              name.lowercased().contains("vlinker fd") else { return }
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
        cancel(status: "Verbindung fehlgeschlagen. Keine Fahrzeugdaten gelesen.", code: "connection_failed")
    }
    func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        guard peripheral === selected else { return }
        cancel(status: "Adapter getrennt. Keine Fahrzeugdaten gelesen.", code: "disconnected")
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
            cancel(status: "GATT ermittelt. OBD bleibt gesperrt: Profil nicht verifiziert.", code: "profile_unverified")
        }
    }
}
