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
    @Published private(set) var adapterReady = false
    private var adapterProbe = ELMAdapterProbe()
    private var adapterChecking = false
    private var adapterSent = false
    private var adapterAfterCapability = false
    private var ecuProtocolVerified = false
    @Published private(set) var stationaryPassed = false
    @Published private(set) var sampleCount = 0
    @Published private(set) var latestRPM: Double?
    @Published private(set) var latestSpeed: Double?
    @Published private(set) var diagnosticSummary: String?
    @Published private(set) var ecuTrace = ECUProbeTrace()
    @Published private(set) var parkedHold = OBDParkedHold()
    @Published private(set) var lastReadingUptime: Double?
    private var confirmedSpeed = false
    private var reportedCAN11 = false
    private var selectedAdapterName: String?
    private var headerGate = ELMHeaderGate()
    private var headerBaselineProven = false
    private var headerChangePossible = false
    private var headerEnabled = false
    private var headerRestorePending = false
    @Published private(set) var headerNotice: String?

    var canTryHeaderMode: Bool {
        !surveyActive && !busy && !probing && !stationaryPassed && !headerChangePossible &&
        profileReady && adapterReady && reportedCAN11 && readTarget == .verifiedPriusECM &&
        ["vlinker fd-ios", "vlinker fd+"].contains(selectedAdapterName ?? "") &&
        selected?.state == .connected && receiveCharacteristic?.isNotifying == true && sendCharacteristic != nil
    }
    var awaitingHeaderRestoration: Bool { headerRestorePending }
    var canRestoreHeaderMode: Bool {
        !surveyActive && !busy && !probing && !parkedHold.active &&
        headerBaselineProven && headerEnabled && headerChangePossible && !headerGate.active &&
        planner.pendingPID == nil && !deliveryGate.isActive && selected?.state == .connected &&
        receiveCharacteristic?.isNotifying == true && sendCharacteristic != nil &&
        latestSpeed == 0 && (OBDParkedHold.sampleAge(now: ProcessInfo.processInfo.systemUptime, last: lastReadingUptime) ?? .infinity) < OBDParkedHold.freshness
    }
    // Called only after explicit user confirmation with the vehicle parked.
    func startExperimentalHeaderMode() {
        guard canTryHeaderMode, targetSelection.lock(parked: true) else { return }
        ecuTrace.beginECU()
        timer?.cancel(); pollTimer?.invalidate(); pollTimer = nil
        planner.stop(); parser.reset(); deliveryGate.stop()
        latestSpeed = nil; latestRPM = nil; sampleCount = 0; lastReadingUptime = nil
        responseSource = nil; diagnosticSummary = nil
        headerBaselineProven = false; probing = true; busy = true; needed = []
        status = "Experiment: Header-freie Konfliktantwort im Stand neu prüfen."
        statusCode = "header_baseline"
        sendHeaderRequest(.baseline)
    }
    func restoreHeaderMode() {
        guard canRestoreHeaderMode else {
            headerNotice = "Keine Rückstellung: aktueller Fahrzeugstillstand oder Transport nicht bestätigt. Keine neuen Adapterbefehle."
            return
        }
        stationaryPassed = false; busy = true; headerRestorePending = true
        planner.stop(); parser.reset(); deliveryGate.stop()
        status = "Experiment: ursprüngliche Header-Anzeige im Stand zurückstellen."
        statusCode = "header_restoring"
        // Respect the prior prompt settle interval even after recent zero-speed proof.
        let marker = generation
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
            guard let self = self, self.generation == marker, self.headerRestorePending, !self.surveyActive else { return }
            self.sendHeaderRequest(.restore)
        }
    }
    private func sendHeaderRequest(_ request: ELMHeaderRequest) {
        guard !surveyActive, profileReady, adapterReady, !headerGate.active,
              let selected = selected, selected.state == .connected,
              let tx = sendCharacteristic, tx.uuid == Self.sendUUID, tx.service?.uuid == Self.serviceUUID,
              ["vlinker fd-ios", "vlinker fd+"].contains(selectedAdapterName ?? ""), tx.properties.contains(.write), receiveCharacteristic?.isNotifying == true,
              activeReadTarget == .verifiedPriusECM,
              !deliveryGate.isActive, planner.pendingPID == nil else {
            cancel(status: "Header-Test beendet: Transport nicht eindeutig.", code: "header_test_failed"); return
        }
        switch request {
        case .baseline:
            guard probing, reportedCAN11, !headerChangePossible, !headerBaselineProven else { return }
        case .enable:
            guard probing, reportedCAN11, headerBaselineProven, !headerChangePossible else { return }
            // Even a missing ACK cannot prove that the local adapter setting stayed unchanged.
            headerChangePossible = true
            headerNotice = "Experiment: Header-Anzeige möglicherweise geändert. Nur im Stand zurückstellen; bei Trennung Zustand unbekannt."
        case .restore:
            guard headerRestorePending, headerBaselineProven, headerEnabled, headerChangePossible,
                  latestSpeed == 0,
                  (OBDParkedHold.sampleAge(now: ProcessInfo.processInfo.systemUptime, last: lastReadingUptime) ?? .infinity) < OBDParkedHold.freshness else {
                cancel(status: "Header-Rückstellung nicht gestartet: aktueller Stillstand nicht bestätigt.", code: "header_restore_expired"); return
            }
        }
        guard headerGate.begin(request, parked: true, generation: generation, now: ProcessInfo.processInfo.systemUptime) else {
            cancel(status: "Header-Test beendet: Zustandsfehler.", code: "header_test_failed"); return
        }
        selected.writeValue(Data(request.rawValue.utf8), for: tx, type: .withResponse)
        armTimeout(seconds: request.deadline, code: "header_test_timeout")
    }
    private func handleHeaderResult(_ result: ELMHeaderResult) {
        switch result {
        case .waiting: return
        case .failed:
            cancel(status: "Header-Test beendet: Antwort oder Schreibbestätigung nicht eindeutig.", code: "header_test_failed")
        case .accepted(let request):
            timer?.cancel(); timer = nil
            trailingWhitespace.completed(now: ProcessInfo.processInfo.systemUptime)
            switch request {
            case .baseline:
                headerBaselineProven = true
                status = "Header-freier Konflikt bestätigt. Adapter-Anzeige experimentell aktivieren."
                let marker = generation
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
                    guard let self = self, self.generation == marker, self.probing, self.headerBaselineProven else { return }
                    self.sendHeaderRequest(.enable)
                }
            case .enable:
                headerEnabled = true
                headerNotice = "Experiment: Adapter hat H1 bestätigt. ECU 7E8 muss jetzt vollständig geprüft werden. Rückstellung nach Fahrt nur im Stand."
                let marker = generation
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
                    guard let self = self, self.generation == marker, self.probing, self.headerEnabled else { return }
                    self.startPolling()
                }
            case .restore:
                headerChangePossible = false
                headerNotice = "Adapter hat H0 bestätigt. FD+-Firmwarezustand nach Trennung nicht physisch überprüft."
                cancel(status: "Header-Rückstellung bestätigt. OBD getrennt.", code: "not_requested")
            }
        }
    }

    var canStartParkedHold: Bool {
        stationaryPassed && !headerRestorePending && !surveyActive && !probing && !busy && !parkedHold.active &&
        profileReady && adapterReady && ecuProtocolVerified && confirmedSpeed &&
        responseSource == .can11(0x7E8) && selected?.state == .connected &&
        receiveCharacteristic?.isNotifying == true && sendCharacteristic != nil
    }
    func livenessText() -> String {
        let connected = selected?.state == .connected
        let now = ProcessInfo.processInfo.systemUptime
        let label = !connected ? "Bluetooth nicht verbunden" :
            (surveyActive ? (parkedHold.active ? "Bluetooth verbunden · Aufnahme wartet" : "Bluetooth verbunden · Aufnahme") :
             (parkedHold.active ? "Bluetooth verbunden · Stand-Halten" :
              (stationaryPassed ? "Bluetooth verbunden · nur Leseprüfung" : "Bluetooth verbunden")))
        guard let age = OBDParkedHold.sampleAge(now: now, last: lastReadingUptime) else {
            return label + " · noch kein bestätigter Messwert"
        }
        let seconds = Int(min(age, Double(Int32.max)))
        return label + " · letzter gültiger Messwert vor " + String(seconds) + " s"
            + (age >= OBDParkedHold.freshness ? " (nicht aktuell)" : "")
    }

    // One explicit parked hold, no auto-connect or idle background activity.
    func startParkedHold() {
        guard canStartParkedHold,
              parkedHold.begin(verifiedECM: true, parked: true, now: ProcessInfo.processInfo.systemUptime) else { return }
        timer?.cancel(); timer = nil
        parser.reset(); deliveryGate.stop()
        planner.startParkedHold(verifiedTransport: true, verifiedSpeed: confirmedSpeed)
        status = "OBD Stand-Halten aktiv: nur Geschwindigkeit, höchstens 2 Minuten."
        statusCode = "parked_hold"
        ecuTrace.mark(.parkedHold)
        resumePolling()
    }
    private func transitionHoldToSurvey() {
        guard surveyActive, parkedHold.readyForSurvey(pendingPID: planner.pendingPID != nil,
                                                      pendingACK: deliveryGate.isActive) else { return }
        parkedHold.stop()
        status = "OBD aktiv: unterstützte PIDs neu prüfen."
        statusCode = "stationary_passed_polling"
        ecuTrace.mark(.survey)
        onStatus?(statusCode)
        startPolling()
    }
    @Published private var targetSelection = OBDTargetSelection()
    var readTarget: ELMResponsePolicy { targetSelection.selected }
    private var activeReadTarget: ELMResponsePolicy? { targetSelection.active }

    func setReadTarget(_ target: ELMResponsePolicy) {
        guard !surveyActive, !busy, !probing, !stationaryPassed, !headerRestorePending else { return }
        targetSelection.choose(target, parked: true)
    }
    private var trailingWhitespace = ELMTrailingWhitespaceGate()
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
    private var responseSource: ELMResponseSource?
    private var statusCode = "not_requested"

    func scan() {
        guard !surveyActive else { return }
        diagnosticSummary = nil
        cancel(status: "Suche nach vLinker FD+ …", code: "scan_requested")
        services = []; latestSpeed = nil; latestRPM = nil; sampleCount = 0
        lastReadingUptime = nil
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
        selectedAdapterName = candidates.first(where: { $0.id == id })?.name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        pendingServices = []; services = []
        status = "Verbinde ausgewählten Adapter …"
        statusCode = "connecting"; busy = true
        central.connect(peripheral, options: nil)
        armTimeout(seconds: 12, code: "connection_timeout")
    }

    // Only this explicit parked-car action enables notification and Mode01
    // traffic. Discovery by itself sends no OBD commands.
    func checkAdapter() {
        guard !surveyActive, !busy, profileReady, !adapterReady,
              let selected = selected, selected.state == .connected,
              let rx = receiveCharacteristic, sendCharacteristic != nil else { return }
        busy = true; adapterChecking = true; adapterSent = false; adapterProbe.stop()
        ecuTrace.mark(.adapterCheck)
        status = "Bluetooth verbunden - Adapterprotokoll lesen."
        statusCode = "adapter_checking"; diagnosticSummary = nil
        if rx.isNotifying { sendAdapterQuery() }
        else { selected.setNotifyValue(true, for: rx); armTimeout(seconds: 10, code: "adapter_notification_timeout") }
    }
    private func sendAdapterQuery() {
        guard adapterChecking, !adapterSent, !surveyActive, profileReady,
              let selected = selected, selected.state == .connected, let tx = sendCharacteristic,
              receiveCharacteristic?.isNotifying == true,
              adapterProbe.begin(parked: true, now: ProcessInfo.processInfo.systemUptime) else { return }
        adapterSent = true
        selected.writeValue(Data(ELMAdapterProbe.request.utf8), for: tx, type: .withResponse)
        armTimeout(seconds: 2, code: "adapter_response_timeout")
    }
    private func handleAdapter(_ result: ELMAdapterProbeResult) {
        switch result {
        case .waiting: return
        case .failed:
            diagnosticSummary = "adapter=invalid_or_unacknowledged"
            cancel(status: "Adapterantwort nicht eindeutig. Keine ECU-Abfrage.", code: "adapter_unverified", includeDiagnostic: true)
        case .ready(let kind):
            timer?.cancel(); adapterChecking = false; adapterSent = false
            trailingWhitespace.completed(now: ProcessInfo.processInfo.systemUptime)
            diagnosticSummary = "adapterProtocol=" + kind.rawValue
            if adapterAfterCapability {
                adapterAfterCapability = false
                guard kind == .fixedCAN11 || kind == .automaticCAN11 else {
                    cancel(status: "ECU-Protokoll nach 0100 nicht als 6/A6 bestaetigt.", code: "ecu_protocol_hold", includeDiagnostic: true); return
                }
                ecuProtocolVerified = true
                ecuTrace.mark(.stationaryReadings)
                status = "ECU-Protokoll 6/A6 bestätigt. Geschwindigkeit/Drehzahl im Stand lesen."
                statusCode = "ecu_stationary_readings"
                // Keep planner capability result; no extra 0100 or hidden retry.
                let marker = generation
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
                    guard let self = self, self.generation == marker, self.probing, self.ecuProtocolVerified else { return }
                    self.resumePolling()
                }
                return
            }
            busy = false
            guard kind != .unsupported else {
                cancel(status: "Adapter meldet anderes Protokoll; keine ECU-Abfrage.", code: "adapter_protocol_hold", includeDiagnostic: true); return
            }
            reportedCAN11 = kind == .fixedCAN11 || kind == .automaticCAN11
            adapterReady = true; ecuTrace.mark(.adapterReady)
            status = "Adapter bereit - ECU im Stand separat verbinden (60 s Zeitfenster)."
            statusCode = "adapter_ready"
            armTimeout(seconds: 60, code: "ecu_test_expired")
        }
    }
    func stationaryTest() {
        guard !surveyActive else { return }
        guard !busy, profileReady, adapterReady, !stationaryPassed, !headerRestorePending,
              let selected = selected, selected.state == .connected,
              let rx = receiveCharacteristic, sendCharacteristic != nil else {
            // Previously silent: the UI could remain at "Adapter bereit" although
            // this explicit tap was rejected by current transport state.
            ecuTrace.beginECU()
            ecuTrace.end(code: "adapter_ready_guard", link: .noConnection)
            status = "ECU-Leseprüfung nicht gestartet: Adapterzustand nicht bestätigt. Im Stand erneut suchen."
            statusCode = "adapter_ready_guard"
            return
        }
        ecuTrace.beginECU()
        guard targetSelection.lock(parked: true) else {
            cancel(status: "ECU-Leseziel nicht bestätigt.", code: "adapter_ready_guard"); return
        }
        timer?.cancel()
        latestSpeed = nil; latestRPM = nil; sampleCount = 0
        diagnosticSummary = nil; responseSource = nil
        probing = true; busy = true; needed = []
        status = "ECU wird gesucht: standardisierte PIDs im Stand pruefen."
        statusCode = "ecu_searching"
        if rx.isNotifying { startPolling() }
        else {
            selected.setNotifyValue(true, for: rx)
            armTimeout(seconds: 10, code: "notification_timeout")
        }
    }

    func beginSurvey() -> String {
        let code = statusCode
        if stationaryPassed, !headerRestorePending, profileReady, adapterReady, ecuProtocolVerified, activeReadTarget != nil, let peripheral = selected, peripheral.state == .connected,
           receiveCharacteristic?.isNotifying == true, sendCharacteristic != nil, !probing {
            timer?.cancel()
            surveyActive = true
            sampleCount = 0; latestSpeed = nil; latestRPM = nil
            status = "OBD aktiv: unterstützte PIDs neu prüfen."
            statusCode = "stationary_passed_polling"
            if parkedHold.active {
                // A hold request may have been sent already. Do not clear the
                // gate or send capability until both its response and BLE ACK
                // arrive. Its sample will never enter the recording CSV.
                parkedHold.requestSurvey()
                status = "OBD-Aufnahme wartet auf Ende der Stand-Abfrage."
                statusCode = "parked_hold_draining"
                transitionHoldToSurvey()
            } else {
                ecuTrace.mark(.survey)
                startPolling()
            }
            return statusCode
        }
        cancel(status: code == "not_requested" ? "OBD aus (optional)" : "Keine OBD-Messung: Leseprüfung nicht bestätigt.",
               code: code)
        surveyActive = true
        return code
    }
    func endSurvey() {
        surveyActive = false
        if headerEnabled, headerChangePossible, headerBaselineProven,
           !probing, !busy, !headerGate.active, planner.pendingPID == nil, !deliveryGate.isActive,
           selected?.state == .connected, latestSpeed == 0,
           (OBDParkedHold.sampleAge(now: ProcessInfo.processInfo.systemUptime, last: lastReadingUptime) ?? .infinity) < OBDParkedHold.freshness {
            // No traffic after recording. Only explicit parked restoration may send H0.
            pollTimer?.invalidate(); pollTimer = nil; planner.stop(); parser.reset(); deliveryGate.stop()
            parkedHold.stop(); stationaryPassed = false; headerRestorePending = true
            status = "Aufnahme beendet. Nur im Stand Header-Anzeige zurückstellen."
            statusCode = "header_restore_pending"
            armTimeout(seconds: OBDParkedHold.freshness, code: "header_restore_expired")
            return
        }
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
                if self.adapterChecking { self.diagnosticSummary = "adapter=timeout" }
                self.cancel(status: "Zeitlimit erreicht. Adapter im Stand erneut suchen.", code: code, includeDiagnostic: self.adapterChecking)
            }
        }
        timer = work
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: work)
    }
    private func cancel(status: String, code: String, includeDiagnostic: Bool = false) {
        // Distinguish an app-requested disconnect from radio/other-client loss.
        let linkEnd: ECUProbeTrace.LinkEnd
        if code == "disconnected" || code == "bluetooth_unavailable" || code == "connection_failed" {
            linkEnd = .transportDisconnect
        } else if selected?.state == .connected || selected?.state == .connecting {
            linkEnd = .applicationDisconnect
        } else { linkEnd = .noConnection }
        ecuTrace.end(code: code, link: linkEnd)
        if headerChangePossible {
            headerNotice = "Header-Anzeige nach Abbruch/Trennung unbekannt. Keine Rückstellung behauptet. Adapter ggf. im Stand separat prüfen."
        }
        headerGate.stop(); headerBaselineProven = false; headerChangePossible = false
        headerEnabled = false; headerRestorePending = false; reportedCAN11 = false; selectedAdapterName = nil
        trailingWhitespace.reset()
        generation = UUID(); timer?.cancel(); timer = nil
        pollTimer?.invalidate(); pollTimer = nil
        planner.stop(); parser.reset(); deliveryGate.stop(); responseSource = nil
        parkedHold.stop(); confirmedSpeed = false
        scanRequested = false; probing = false; needed = []
        central?.stopScan()
        if let selected = selected {
            selected.delegate = nil
            central?.cancelPeripheralConnection(selected)
        }
        selected = nil; receiveCharacteristic = nil; sendCharacteristic = nil
        pendingServices = []; peripherals = [:]; candidates = []; busy = false
        profileReady = false; stationaryPassed = false; adapterReady = false
        adapterChecking = false; adapterSent = false; adapterProbe.stop()
        adapterAfterCapability = false; ecuProtocolVerified = false
        targetSelection.release()
        latestSpeed = nil; latestRPM = nil
        self.status = status; statusCode = code
        if surveyActive {
            let note = includeDiagnostic ? (diagnosticSummary.map { code + ";diag=" + $0 } ?? code) : code
            onStatus?(note)
        }
    }
    private func startPolling() {
        guard probing || surveyActive, profileReady, receiveCharacteristic?.isNotifying == true else { return }
        timer?.cancel(); timer = nil; parser.reset(); deliveryGate.stop()
        planner.start(verifiedTransport: true, userSessionActive: true)
        resumePolling()
    }
    private func resumePolling() {
        pollTimer?.invalidate()
        let t = Timer(timeInterval: 0.1, repeats: true) { [weak self] _ in self?.poll() }
        pollTimer = t
        RunLoop.main.add(t, forMode: .common)
    }
    private func poll() {
        guard probing || surveyActive || parkedHold.active, planner.active, profileReady,
              let selected = selected, selected.state == .connected,
              let tx = sendCharacteristic, tx.uuid == Self.sendUUID,
              tx.service?.uuid == Self.serviceUUID, tx.properties.contains(.write),
              receiveCharacteristic?.isNotifying == true else {
            cancel(status: "OBD unterbrochen – GPS und Bewegung laufen weiter.", code: "transport_unavailable")
            return
        }
        let now = ProcessInfo.processInfo.systemUptime
        if parkedHold.expired(now: now) {
            cancel(status: "Stand-Halten nach 2 Minuten beendet. Im Stand erneut verbinden.", code: "parked_hold_expired")
            return
        }
        if parkedHold.readyForSurvey(pendingPID: planner.pendingPID != nil, pendingACK: deliveryGate.isActive) {
            transitionHoldToSurvey(); return
        }
        if deliveryGate.ackExpired(now: now) {
            diagnosticSummary = parser.lastDiagnostic?.summary ?? parser.pendingDiagnostic.summary
            cancel(status: "OBD-Schreibbestätigung fehlt.", code: "write_timeout", includeDiagnostic: true); return
        }
        if deliveryGate.awaitingACK { return }
        // Never start a hold request sooner than the settled prior prompt.
        // Existing pending requests still pass through timeout checking.
        if parkedHold.active, planner.pendingPID == nil,
           !parkedHold.mayIssueRequest(now: now) { return }
        let pid = planner.tick(monotonic: now, epoch: Date().timeIntervalSince1970)
        if !planner.active {
            diagnosticSummary = parser.pendingDiagnostic.summary
            cancel(status: "Keine gültige OBD-Antwort / unterstützte PIDs.", code: "response_timeout_or_unsupported", includeDiagnostic: true); return
        }
        guard let pid = pid else { return }
        if parkedHold.active {
            guard pid == .speed, parkedHold.registerRequest(now: now) else {
                cancel(status: "Stand-Halten begrenzt beendet.", code: "parked_hold_expired"); return
            }
        }
        guard pid == .supported || pid == .speed || pid == .rpm else {
            cancel(status: "OBD-Abfrage nicht freigegeben.", code: "pid_not_allowed"); return
        }
        guard deliveryGate.begin(generation: generation, pid: pid, sentAt: now) else {
            cancel(status: "OBD-Abfragezustand ungültig.", code: "delivery_gate_busy"); return
        }
        parser.reset()
        // Single typed Mode01 request; separate parked adapter setup only.
        // No ECU reset, fault clear, manufacturer services or raw CAN access.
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
            status = "Bluetooth verbunden. Adapter im Stand pruefen."
            statusCode = "bluetooth_linked"
            armTimeout(seconds: 60, code: "stationary_test_expired")
        }
    }
    func peripheral(_ peripheral: CBPeripheral, didUpdateNotificationStateFor characteristic: CBCharacteristic, error: Error?) {
        guard peripheral === selected, characteristic === receiveCharacteristic, probing || surveyActive || adapterChecking || parkedHold.active || headerGate.active || headerRestorePending else { return }
        guard error == nil, characteristic.isNotifying else {
            cancel(status: "OBD-Empfang nicht verfügbar.", code: "notify_failed"); return
        }
        if adapterChecking { sendAdapterQuery() }
        else if probing && pollTimer == nil { startPolling() }
    }
    func peripheral(_ peripheral: CBPeripheral, didWriteValueFor characteristic: CBCharacteristic, error: Error?) {
        guard peripheral === selected, characteristic === sendCharacteristic, probing || surveyActive || adapterChecking || parkedHold.active || headerGate.active || headerRestorePending else { return }
        if headerGate.active {
            handleHeaderResult(headerGate.ack(generation: generation, success: error == nil, now: ProcessInfo.processInfo.systemUptime)); return
        }
        if adapterChecking { handleAdapter(adapterProbe.ack(success: error == nil, now: ProcessInfo.processInfo.systemUptime)); return }
        let result = deliveryGate.ack(generation: generation, success: error == nil,
                                      now: ProcessInfo.processInfo.systemUptime)
        handleDelivery(result)
    }
    private func finishStationary() {
        guard probing, ecuProtocolVerified, needed.isEmpty, !deliveryGate.isActive else { return }
        confirmedSpeed = planner.allowed.contains(.speed) && latestSpeed == 0
        planner.stop(); parser.reset(); pollTimer?.invalidate(); pollTimer = nil
        probing = false; busy = false; stationaryPassed = true
        status = responseSource == .can11(0x7E8) ? "ECU 7E8 verbunden. Aufnahme im Stand starten." : "Mode01 verbunden; ECU-ID ohne Header nicht verifiziert. Aufnahme im Stand starten."
        statusCode = "ecu_verified"
        ecuTrace.mark(.verified)
        armTimeout(seconds: 60, code: "stationary_test_expired")
    }
    func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        let receivedUptime = ProcessInfo.processInfo.systemUptime
        let receivedEpoch = Date().timeIntervalSince1970
        guard peripheral === selected, characteristic === receiveCharacteristic, probing || surveyActive || adapterChecking || parkedHold.active || headerGate.active || headerRestorePending else { return }
        if headerGate.active {
            guard error == nil, let value = characteristic.value else { handleHeaderResult(.failed); return }
            handleHeaderResult(headerGate.push(Array(value), generation: generation, now: receivedUptime)); return
        }
        if error == nil, let value = characteristic.value, planner.pendingPID == nil,
           (!adapterChecking || !adapterSent),
           trailingWhitespace.consume(Array(value), now: receivedUptime) { return }
        if adapterChecking {
            guard error == nil, let value = characteristic.value else { handleAdapter(.failed); return }
            handleAdapter(adapterProbe.push(Array(value), now: receivedUptime)); return
        }
        guard error == nil, let value = characteristic.value, let expected = planner.pendingPID else {
            cancel(status: "Unerwartete OBD-Antwort.", code: "unexpected_response"); return
        }
        guard let policy = activeReadTarget else {
            cancel(status: "ECU-Leseziel nicht bestätigt.", code: "response_source_unknown"); return
        }
        switch parser.push(Array(value), expected: expected, policy: policy, requiredSource: responseSource) {
        case .waiting: return
        case .failed(let issue):
            diagnosticSummary = parser.lastDiagnostic?.summary
            cancel(status: "OBD-Antwort nicht eindeutig: " + issue.rawValue, code: issue.rawValue, includeDiagnostic: true)
        case .payload(let payload):
            trailingWhitespace.completed(now: receivedUptime)
            guard let source = parser.source else { cancel(status: "OBD-Quellenformat nicht bestätigt.", code: "response_source_unknown"); return }
            guard !headerEnabled || source == .can11(0x7E8) else {
                cancel(status: "Header-Test beendet: 7E8 nicht bestätigt.", code: "ecu_source_mismatch"); return
            }
            guard source == .can11(0x7E8) || source == .headerFree else {
                diagnosticSummary = parser.lastDiagnostic.map { $0.summary + ";sourceProfileMismatch=1" }
                cancel(status: "ECU-Quelle passt nicht zum Prius-Profil.", code: "ecu_source_mismatch", includeDiagnostic: true); return
            }
            if let prior = responseSource, prior != source {
                diagnosticSummary = parser.lastDiagnostic.map { $0.summary + ";sourceChanged=1" }
                cancel(status: "OBD-Antwortquelle geändert - im Stand erneut prüfen.", code: "response_source_changed", includeDiagnostic: true); return
            }
            responseSource = source
            if probing { diagnosticSummary = parser.lastDiagnostic.map { "protocol6=" + (ecuProtocolVerified ? "1" : "0") + ";" + $0.summary } }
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
        guard probing || surveyActive || parkedHold.active else { return }
        if parkedHold.active {
            // Held only in the foreground on the previously verified 7E8.
            // No held sample is published to the trip writer.
            guard reading.pid == .speed, reading.value == 0, responseSource == .can11(0x7E8) else {
                cancel(status: "Stand-Halten beendet: Fahrzeugstillstand oder ECU nicht bestätigt.", code: "parked_hold_not_stationary")
                return
            }
            latestSpeed = reading.value
            lastReadingUptime = reading.receivedUptime
            if parkedHold.surveyRequested { transitionHoldToSurvey() }
            return
        }
        if reading.pid == .supported {
                guard planner.allowed.contains(.speed) else {
                    cancel(status: "Geschwindigkeit/Drehzahl nicht bestätigt.", code: "unsupported_pids"); return
                }
                if probing {
                    needed = Set(planner.allowed)
                    pollTimer?.invalidate(); pollTimer = nil
                    adapterAfterCapability = true; adapterChecking = true; adapterSent = false
                    ecuTrace.mark(.protocolRecheck)
                    status = "ECU-Fähigkeiten gelesen. CAN-Protokoll 6/A6 erneut bestätigen."
                    statusCode = "ecu_protocol_recheck"
                    let marker = generation
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
                        guard let self = self, self.generation == marker, self.probing, self.adapterAfterCapability else { return }
                        self.sendAdapterQuery()
                    }
                }
            } else {
                guard let decoded = reading.value else {
                    cancel(status: "OBD-Wert ungültig.", code: "invalid_value"); return
                }
                if probing && reading.pid == .speed && decoded != 0 {
                    cancel(status: "Leseprüfung nur bei stehendem Fahrzeug.", code: "vehicle_not_stationary"); return
                }
                if reading.pid == .speed { latestSpeed = decoded }
                if reading.pid == .rpm { latestRPM = decoded }
                lastReadingUptime = reading.receivedUptime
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
