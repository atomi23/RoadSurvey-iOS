import Foundation
import CoreLocation
import CoreMotion
import UIKit
import Combine
import SwiftUI

final class RoadRecorder: NSObject, ObservableObject, CLLocationManagerDelegate {
    @Published var mode: SurveyMode = .console
    @Published private(set) var isRecording = false
    @Published private(set) var requestingPermission = false
    @Published private(set) var status = "Bereit. Nur im Stand bedienen."
    @Published private(set) var gpsStatus = "Noch kein GPS"
    @Published private(set) var motionStatus = "Bewegung aus"
    @Published private(set) var motionCount = 0
    @Published private(set) var gpsCount = 0
    @Published private(set) var candidateCount = 0
    @Published private(set) var duration: Double = 0
    @Published private(set) var fileBytes = 0
    @Published private(set) var sessions: [URL] = []

    let obd = OBDDiscovery()
    private let motion = CMMotionManager()
    private let location = CLLocationManager()
    private var writer: SessionWriter?
    private var lastMotionUptime = -Double.infinity
    private var lastMotionRestart = -Double.infinity
    private var nMotion = 0
    private var nGPS = 0
    private var nCandidate = 0
    private var lastCandidateUptime = -Double.infinity
    private var lastDisplay = 0.0
    private var lastLocationEpoch = -Double.infinity
    private var requestedMode: SurveyMode?

    override init() {
        super.init()
        location.delegate = self
        location.activityType = .automotiveNavigation
        location.desiredAccuracy = kCLLocationAccuracyBest
        location.distanceFilter = kCLDistanceFilterNone
        location.pausesLocationUpdatesAutomatically = false
        location.allowsBackgroundLocationUpdates = false
        location.showsBackgroundLocationIndicator = true
        obd.onReading = { [weak self] reading in self?.recordOBD(reading) }
        obd.onStatus = { [weak self] code in self?.recordOBDStatus(code) }
        refreshSessions()
    }

    private func recordOBD(_ reading: OBDReading) {
        guard isRecording, let session = writer else { return }
        do {
            try session.append(kind: "obd", epoch: reading.receivedEpoch,
                uptime: reading.receivedUptime, values: reading.csvValues)
        } catch { writingFailed(error) }
    }
    private func recordOBDStatus(_ code: String) {
        guard isRecording, let session = writer else { return }
        do {
            try session.append(kind: "obd_status", epoch: Date().timeIntervalSince1970,
                uptime: ProcessInfo.processInfo.systemUptime,
                values: ["note": code, "obd_quality": code == "stationary_passed_polling" ? "starting_verified_mode01" : "obd_unavailable"])
            try session.flush()
        } catch { writingFailed(error) }
    }

    func refreshSessions() {
        do { sessions = try SessionWriter.list() }
        catch { status = "Lokale Dateien konnten nicht gelesen werden: " + error.localizedDescription }
    }

    func deleteSavedSession(_ url: URL, sharing: Bool) throws {
        guard !isRecording, !requestingPermission, writer == nil, !sharing else {
            throw SessionCatalog.DeleteError.busy
        }
        try SessionCatalog.delete(url, known: sessions, sessionsRoot: SessionWriter.directory(),
                                  stagingRoot: FileManager.default.temporaryDirectory, busy: sharing)
        refreshSessions()
    }

    func start() {
        guard !isRecording, !requestingPermission else { return }
        guard motion.isDeviceMotionAvailable else {
            status = "Bewegungssensoren nicht verfügbar."; return
        }
        requestedMode = mode
        switch location.authorizationStatus {
        case .notDetermined:
            requestingPermission = true
            status = "Bitte Standortzugriff erlauben."
            location.requestWhenInUseAuthorization()
        case .authorizedWhenInUse, .authorizedAlways:
            beginRecording()
        case .denied, .restricted:
            requestedMode = nil
            status = "Standortzugriff fehlt. In iOS Einstellungen erlauben."
        @unknown default:
            requestedMode = nil
            status = "Standortberechtigung unklar. Kein Start."
        }
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        switch manager.authorizationStatus {
        case .authorizedWhenInUse, .authorizedAlways:
            if requestingPermission && requestedMode != nil { beginRecording() }
        case .denied, .restricted:
            requestedMode = nil
            requestingPermission = false
            if isRecording { stop(reason: "location_permission_revoked") }
            status = "Standortzugriff fehlt. In iOS Einstellungen erlauben."
        case .notDetermined:
            if isRecording { stop(reason: "location_permission_revoked") }
        @unknown default:
            requestedMode = nil
            requestingPermission = false
            if isRecording { stop(reason: "location_permission_unknown") }
        }
    }

    private func beginRecording() {
        guard !isRecording, let chosen = requestedMode else { return }
        requestedMode = nil
        requestingPermission = false
        guard UIApplication.shared.applicationState != .background else {
            status = "Bitte im Vordergrund neu starten."; return
        }
        do {
            let session = try SessionWriter(mode: chosen)
            writer = session
            let priorOBDDiagnostic = obd.diagnosticSummary
            let obdStatus = obd.beginSurvey()
            let obdNote = obdStatus != "stationary_passed_polling" && obdStatus != "parked_hold_draining" && obdStatus != "not_requested" ? (priorOBDDiagnostic.map { obdStatus + ";diag=" + $0 } ?? obdStatus) : obdStatus
            try session.append(kind: "obd_status", epoch: Date().timeIntervalSince1970,
                uptime: ProcessInfo.processInfo.systemUptime,
                values: ["note": obdNote, "obd_quality": obdStatus == "stationary_passed_polling" ? "starting_verified_mode01" : (obdStatus == "parked_hold_draining" ? "verified_hold_draining" : (obdStatus == "not_requested" ? "not_requested" : "obd_unavailable"))])
            nMotion = 0; nGPS = 0; nCandidate = 0
            motionCount = 0; gpsCount = 0; candidateCount = 0
            duration = 0; fileBytes = session.bytes
            lastDisplay = session.startUptime
            lastCandidateUptime = -Double.infinity
            lastLocationEpoch = session.startEpoch
            lastMotionUptime = session.startUptime
            lastMotionRestart = -Double.infinity
            gpsStatus = location.accuracyAuthorization == .reducedAccuracy
                ? "Ungefähre Position – Messqualität gering" : "Warte auf GPS …"
            location.allowsBackgroundLocationUpdates = true
            isRecording = true
            status = "AUFNAHME LÄUFT · Display darf gesperrt werden"
            motionStatus = "Warte auf Bewegung"
            startMotion(session: session)
            location.startUpdatingLocation()
        } catch {
            obd.endSurvey()
            writer = nil
            status = "Aufnahme konnte nicht starten: " + error.localizedDescription
            refreshSessions()
        }
    }

    private func startMotion(session: SessionWriter) {
        guard isRecording, writer?.id == session.id, motion.isDeviceMotionAvailable else { return }
        lastMotionRestart = ProcessInfo.processInfo.systemUptime
        let id = session.id
        motion.deviceMotionUpdateInterval = 1.0 / 50.0
        motion.startDeviceMotionUpdates(using: .xArbitraryZVertical, to: .main) { [weak self] data, error in
            guard let self = self, self.writer?.id == id, self.isRecording else { return }
            if error != nil {
                // Location continues if iOS temporarily withdraws CoreMotion.
                self.motion.stopDeviceMotionUpdates()
                self.motionStatus = "Bewegung unterbrochen"
                do {
                    try session.append(kind: "motion_error", epoch: Date().timeIntervalSince1970,
                        uptime: ProcessInfo.processInfo.systemUptime,
                        values: ["note": "coremotion_error; location_continues"])
                    try session.flush()
                } catch { self.writingFailed(error) }
            } else if let data = data {
                self.recordMotion(data)
            }
        }
    }

    private func restartMotionIfNeeded(session: SessionWriter) {
        let now = ProcessInfo.processInfo.systemUptime
        guard isRecording, now - lastMotionRestart >= 10,
              !motion.isDeviceMotionActive || now - lastMotionUptime > 2 else { return }
        motion.stopDeviceMotionUpdates()
        startMotion(session: session)
    }
    private func recordMotion(_ data: CMDeviceMotion) {
        guard let session = writer, isRecording, data.timestamp.isFinite, data.timestamp > lastMotionUptime else { return }
        if let gap = RoadMath.gapDuration(previous: lastMotionUptime, current: data.timestamp, threshold: 0.1) {
            do {
                try session.append(kind: "motion_gap", epoch: RoadMath.approximateEpoch(sensorUptime: data.timestamp, startUptime: session.startUptime, startEpoch: session.startEpoch), uptime: data.timestamp,
                    values: ["note": "from_uptime_s=\(SurveyCSV.number(lastMotionUptime));interval_s=\(SurveyCSV.number(gap))"])
            } catch { writingFailed(error); return }
        }
        lastMotionUptime = data.timestamp
        let a = data.userAcceleration
        let g = data.gravity
        let r = data.rotationRate
        let q = data.attitude.quaternion
        let vertical = RoadMath.vertical(ax: a.x, ay: a.y, az: a.z, gx: g.x, gy: g.y, gz: g.z)
        let candidate = vertical.map { RoadMath.candidate(verticalG: $0, mode: session.mode) } ?? false
        if candidate && data.timestamp - lastCandidateUptime >= 0.35 {
            nCandidate += 1
            lastCandidateUptime = data.timestamp
        }
        let fmt = SurveyCSV.number
        let values = [
            "ax_g":fmt(a.x), "ay_g":fmt(a.y), "az_g":fmt(a.z),
            "gravity_x_g":fmt(g.x), "gravity_y_g":fmt(g.y), "gravity_z_g":fmt(g.z),
            "rot_x_rad_s":fmt(r.x), "rot_y_rad_s":fmt(r.y), "rot_z_rad_s":fmt(r.z),
            "quat_x":fmt(q.x), "quat_y":fmt(q.y), "quat_z":fmt(q.z), "quat_w":fmt(q.w),
            "vertical_g":fmt(vertical), "impact_candidate":candidate ? "1" : "0"
        ]
        do {
            try session.append(kind: "motion",
                 epoch: RoadMath.approximateEpoch(sensorUptime: data.timestamp,
                    startUptime: session.startUptime, startEpoch: session.startEpoch),
                 uptime: data.timestamp, values: values)
            nMotion += 1
            updateDisplay()
        } catch { writingFailed(error) }
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let session = writer, isRecording else { return }
        for location in locations {
            guard isRecording, writer?.id == session.id else { return }
            let epoch = location.timestamp.timeIntervalSince1970
            guard epoch >= session.startEpoch, epoch > lastLocationEpoch,
                  epoch <= Date().timeIntervalSince1970 + 5.0,
                  RoadMath.validPosition(latitude: location.coordinate.latitude,
                      longitude: location.coordinate.longitude, accuracy: location.horizontalAccuracy) else { continue }
            if let gap = RoadMath.gapDuration(previous: lastLocationEpoch, current: epoch, threshold: 5) {
                do {
                    try session.append(kind: "gps_gap", epoch: epoch, uptime: nil, values: ["note": "from_epoch_s=\(SurveyCSV.number(lastLocationEpoch));interval_s=\(SurveyCSV.number(gap))"])
                } catch { writingFailed(error); return }
            }
            lastLocationEpoch = epoch
            let quality = RoadMath.locationQuality(accuracy: location.horizontalAccuracy)
            let fmt = SurveyCSV.number
            let nonneg = SurveyCSV.nonnegative
            let values = [
                "latitude_deg":fmt(location.coordinate.latitude), "longitude_deg":fmt(location.coordinate.longitude),
                "altitude_m":location.verticalAccuracy >= 0 ? fmt(location.altitude) : "",
                "h_accuracy_m":nonneg(location.horizontalAccuracy), "v_accuracy_m":nonneg(location.verticalAccuracy),
                "speed_m_s":nonneg(location.speed), "course_deg":nonneg(location.course),
                "speed_accuracy_m_s":nonneg(location.speedAccuracy), "course_accuracy_deg":nonneg(location.courseAccuracy),
                "gps_quality":quality
            ]
            do {
                // Location timestamp is Apple's measured time; uptime is intentionally blank.
                try session.append(kind: "gps", epoch: epoch, uptime: nil, values: values)
                nGPS += 1
                gpsStatus = "GPS ±" + String(Int(min(location.horizontalAccuracy, 99999).rounded())) + " m"
            } catch { writingFailed(error); return }
        }
        restartMotionIfNeeded(session: session)
        updateDisplay()
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        guard isRecording else { return }
        if (error as? CLError)?.code == .denied {
            stop(reason: "gps_denied")
            status = "Standortaufnahme beendet: Zugriff verweigert."
        } else {
            gpsStatus = "GPS vorübergehend nicht verfügbar"
            // Motion stays active; the export visibly has a GPS gap.
        }
    }

    // A lifecycle transition does not establish that the screen was physically locked.
    func sceneChanged(_ phase: ScenePhase) {
        if phase == .background && !isRecording { obd.suspendProbe() }
        guard let session = writer, isRecording else { return }
        let name: String
        switch phase {
        case .inactive: name = "scene_inactive"
        case .background:
            name = "scene_background"
        case .active:
            name = "scene_active"
        @unknown default: return
        }
        do {
            try session.append(kind: name, epoch: Date().timeIntervalSince1970, uptime: ProcessInfo.processInfo.systemUptime,
                values: ["note": "observed_lifecycle; location_active; motion_best_effort"])
            try session.flush()
            if phase == .active { restartMotionIfNeeded(session: session) }
            updateDisplay()
        } catch { writingFailed(error) }
    }
    private func updateDisplay(force: Bool = false) {
        let now = ProcessInfo.processInfo.systemUptime
        guard force || now - lastDisplay >= 0.30 else { return }
        lastDisplay = now
        motionCount = nMotion
        gpsCount = nGPS
        candidateCount = nCandidate
        if let session = writer {
            duration = max(0, now - session.startUptime)
            motionStatus = now - lastMotionUptime <= 1 && nMotion > 0
                ? "Bewegung aktuell" : "Bewegung unterbrochen / wartet"
            fileBytes = session.bytes
            if !force && duration >= 4 * 3600 { stop(reason: "four_hour_limit") }
        }
    }

    private func writingFailed(_ error: Error) {
        stop(reason: "write_error")
        status = "Aufnahme gestoppt. Datei soweit möglich gespeichert: " + error.localizedDescription
    }

    func stop(reason: String = "user_stop") {
        requestedMode = nil
        requestingPermission = false
        guard isRecording, let session = writer else { return }
        isRecording = false
        obd.endSurvey()
        motion.stopDeviceMotionUpdates()
        location.stopUpdatingLocation()
        location.allowsBackgroundLocationUpdates = false
        updateDisplay(force: true)
        writer = nil
        do {
            let nowUptime = ProcessInfo.processInfo.systemUptime
            let nowEpoch = Date().timeIntervalSince1970
            if let gap = RoadMath.gapDuration(previous: lastMotionUptime, current: nowUptime, threshold: 0.1) {
                try session.append(kind: "motion_gap", epoch: nowEpoch, uptime: nowUptime,
                    values: ["note": "tail;from_uptime_s=\(SurveyCSV.number(lastMotionUptime));interval_s=\(SurveyCSV.number(gap))"])
            }
            if let gap = RoadMath.gapDuration(previous: lastLocationEpoch, current: nowEpoch, threshold: 5) {
                try session.append(kind: "gps_gap", epoch: nowEpoch, uptime: nil,
                    values: ["note": "tail;from_epoch_s=\(SurveyCSV.number(lastLocationEpoch));interval_s=\(SurveyCSV.number(gap))"])
            }
            try session.close(reason: reason)
            fileBytes = session.bytes
            status = "Aufnahme gespeichert."
        } catch {
            status = "Aufnahme beendet. Datei möglicherweise unvollständig: " + error.localizedDescription
        }
        gpsStatus = "GPS aus"
        motionStatus = "Bewegung aus"
        refreshSessions()
    }
}
