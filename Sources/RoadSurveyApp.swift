import SwiftUI
import UIKit
import MessageUI

@main
struct RoadSurveyApp: App {
    @StateObject private var recorder = RoadRecorder()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            SurveyHome(recorder: recorder)
                .onChange(of: scenePhase) { phase in
                    recorder.sceneChanged(phase)
                }
        }
    }
}

private struct ExportItem: Identifiable {
    let urls: [URL]
    let mailData: Data?
    let id = UUID()
    init(urls: [URL], mailData: Data? = nil) { self.urls = urls; self.mailData = mailData }
}
private struct ShareSheet: UIViewControllerRepresentable {
    let urls: [URL]
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: urls, applicationActivities: nil)
    }
    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

private struct MailComposeSheet: UIViewControllerRepresentable {
    let url: URL
    let data: Data
    let onFinish: (String, Bool) -> Void

    final class Coordinator: NSObject, MFMailComposeViewControllerDelegate {
        let onFinish: (String, Bool) -> Void
        init(onFinish: @escaping (String, Bool) -> Void) { self.onFinish = onFinish }
        func mailComposeController(_ controller: MFMailComposeViewController,
                                   didFinishWith result: MFMailComposeResult, error: Error?) {
            switch result {
            case .sent: onFinish("Mail an die Mail-App zur Übermittlung übergeben.", false)
            case .saved: onFinish("Mail-Entwurf gespeichert.", false)
            case .cancelled: onFinish("Mail verworfen.", false)
            case .failed: onFinish("Mail konnte nicht übergeben werden.", true)
            @unknown default: onFinish("Mail-Status nicht bestätigt.", true)
            }
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator(onFinish: onFinish) }
    func makeUIViewController(context: Context) -> UIViewController {
        // Mail availability can change between the user's tap and presentation.
        guard MFMailComposeViewController.canSendMail() else {
            return UIActivityViewController(activityItems: [url], applicationActivities: nil)
        }
        let composer = MFMailComposeViewController()
        composer.mailComposeDelegate = context.coordinator
        composer.setSubject("RoadSurvey Messfahrt")
        composer.setMessageBody("Im Anhang befindet sich die ausgewählte Messdatei als ZIP. Sie enthält Standortdaten.", isHTML: false)
        composer.addAttachmentData(data, mimeType: "application/zip", fileName: url.lastPathComponent)
        // No preset recipient and no automatic send: user manages both in Mail.
        return composer
    }
    func updateUIViewController(_ controller: UIViewController, context: Context) {}
}

private struct OBDDiscoveryView: View {
    @ObservedObject var obd: OBDDiscovery
    @State private var confirmHeaderMode = false
    @State private var confirmHeaderRestore = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("OBD/Bluetooth · optional").font(.headline)
            Text(obd.status).font(.footnote).foregroundStyle(.secondary)
            TimelineView(.periodic(from: .now, by: 1)) { _ in
                Text(obd.livenessText()).font(.caption).foregroundStyle(.secondary)
            }
            if obd.canStartParkedHold {
                Button("OBD im Stand 2 Min. aktiv halten") { obd.startParkedHold() }
                    .buttonStyle(.bordered)
                Text("Nur im Vordergrund und bei bestätigtem Stillstand. Liest alle 5 s ausschließlich Geschwindigkeit. Ohne Halten endet die Leseprüfung nach 60 s.")
                    .font(.caption).foregroundStyle(.secondary)
            } else if obd.parkedHold.active {
                Text("Stand-Halten: bei Aufnahmebeginn wechselt die App nach bestätigter Antwort zur normalen Messung.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if obd.ecuTrace.phase != .idle || obd.ecuTrace.failure != nil {
                Text("ECU-Phase (ohne Nutzdaten): " + obd.ecuTrace.summary)
                    .font(.caption2).foregroundStyle(.secondary).textSelection(.enabled)
                if obd.ecuTrace.linkEnd == .applicationDisconnect {
                    Text("Die App hat nach dem Fehler oder Zeitlimit Bluetooth bewusst getrennt. Nur im Stand erneut verbinden.")
                        .font(.caption).foregroundStyle(.secondary)
                } else if obd.ecuTrace.linkEnd == .transportDisconnect {
                    Text("Bluetooth-Verbindung verloren. Möglicherweise nutzt ein anderes Gerät den Adapter. Im Stand erneut verbinden.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            if let diagnosis = obd.diagnosticSummary {
                Text("Diagnose (ohne Nutzdaten): " + diagnosis).font(.caption2).foregroundStyle(.secondary).textSelection(.enabled)
            }
            HStack {
                Button("vLinker FD+ suchen") { obd.scan() }.buttonStyle(.bordered)
                    .disabled(obd.busy)
                Button("Abbrechen") { obd.stopProbe() }.buttonStyle(.bordered)
            }
            ForEach(obd.candidates) { device in
                Button("Verbinden: " + device.name) { obd.select(device.id) }
                    .buttonStyle(.bordered)
            }
            if obd.profileReady && !obd.adapterReady {
                Button("Prius-Profil 11 Bit / 500 kbit im Stand vorbereiten") { obd.checkAdapter() }
                    .buttonStyle(.borderedProminent).disabled(obd.busy)
            }
            if obd.adapterReady {
                Picker("ECU-Leseziel", selection: Binding(get: { obd.readTarget }, set: { obd.setReadTarget($0) })) {
                    ForEach(ELMResponsePolicy.allCases) { target in Text(target.title).tag(target) }
                }
                .pickerStyle(.menu)
                .disabled(obd.busy || obd.stationaryPassed)
                Text(obd.readTarget == .verifiedPriusECM
                     ? "Nur auswählen, wenn ECM 7E8 am Prius+ bestätigt ist. Erfordert Antworten mit CAN-Header."
                     : "Standard: keine Auswahl zwischen mehreren Steuergeräten.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if let notice = obd.headerNotice {
                Text(notice).font(.caption).foregroundStyle(.orange)
            }
            if obd.canTryHeaderMode {
                Button("Experiment: fehlende CAN-Header im Stand aktivieren") { confirmHeaderMode = true }
                    .buttonStyle(.bordered)
                    .confirmationDialog("Fahrzeug steht sicher? Nur eigener vLinker FD+.", isPresented: $confirmHeaderMode, titleVisibility: .visible) {
                        Button("Im Stand testen (H1)") { obd.startExperimentalHeaderMode() }
                        Button("Abbrechen", role: .cancel) {}
                    } message: {
                        Text("Nur wenn 0100 erneut widersprüchliche Header-freie Antworten liefert, wird die Adapter-Anzeige mit H1 geändert. Keine Fahrzeugsteuerung. Firmware-Persistenz unbestätigt; H0 nur nach eigener Stand-Bestätigung und belegtem Ausgangszustand. Bei Abbruch/Trennung bleibt die Rückstellung unbekannt.")
                    }
            }
            if obd.canRestoreHeaderMode {
                Button("Header-Anzeige im Stand zurückstellen (H0)") { confirmHeaderRestore = true }
                    .buttonStyle(.bordered)
                    .confirmationDialog("Fahrzeug steht sicher? Header-Anzeige zurückstellen.", isPresented: $confirmHeaderRestore, titleVisibility: .visible) {
                        Button("Im Stand zurückstellen") { obd.restoreHeaderMode() }
                        Button("Abbrechen", role: .cancel) {}
                    } message: {
                        Text("Belegter Header-freier Ausgangszustand. H0 ändert nur die Adapter-Anzeige; Bestätigung der Firmware nach Trennung ist nicht verfügbar.")
                    }
            }
            if obd.adapterReady && !obd.stationaryPassed && !obd.awaitingHeaderRestoration {
                Button("ECU im Stand verbinden / Leseprüfung") { obd.stationaryTest() }
                    .buttonStyle(.borderedProminent).disabled(obd.busy)
            }
            if let speed = obd.latestSpeed {
                Text("Letzte OBD-Geschwindigkeit: " + speed.formatted(.number.precision(.fractionLength(0))) + " km/h")
                    .font(.caption)
            }
            if let rpm = obd.latestRPM {
                Text("Letzte OBD-Drehzahl: " + rpm.formatted(.number.precision(.fractionLength(0))) + " U/min")
                    .font(.caption)
            }
            if !obd.services.isEmpty {
                Button("GATT-Liste kopieren") {
                    UIPasteboard.general.string = obd.services.joined(separator: "\n")
                }.buttonStyle(.bordered)
                DisclosureGroup("Tatsächlich gefundene GATT-Merkmale") {
                    ForEach(Array(obd.services.enumerated()), id: \.offset) { item in
                        Text(item.element).font(.caption2.monospaced()).textSelection(.enabled)
                    }
                }
            }
            Text("Nur im Stand: Eigenen FD+ auswählen, Leseprüfung im Stand starten und erst nach Bestätigung Aufnahme starten. Nur unterstützte Geschwindigkeit/Drehzahl werden gelesen. GPS und Bewegung funktionieren auch ohne Adapter.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }
}

struct SurveyView: View {
    @ObservedObject var recorder: RoadRecorder
    @State private var share: ExportItem?
    @Environment(\.dismiss) private var dismiss
    @AppStorage("photoSurveyHTTPSHost") private var savedHost = ""
    @AppStorage("deleteConfirmedUploads") private var deleteConfirmedUploads = true
    @State private var driveUploadSelection: URL?
    @State private var driveUploadConfirm = false
    @State private var driveUploading = false
    @State private var driveStatus = ""
    @State private var driveReceipts: [DriveReceipt] = []
    @State private var splitDirectory: URL?
    @State private var exportError: String?
    @State private var exportNotice: String?
    @State private var zipDirectory: URL?
    @State private var zipBusy = false
    @State private var pendingDeletion: URL?
    @State private var deletePresented = false
    @State private var savedDays: [SessionCatalog.Day] = []
    @Environment(\.scenePhase) private var recordingListPhase
    private var sharing: Bool { zipBusy || share != nil || splitDirectory != nil || zipDirectory != nil || driveUploading || driveUploadConfirm }
    private var sessionActionsBlocked: Bool {
        recorder.isRecording || recorder.requestingPermission || sharing || deletePresented
    }
    private var elapsed: String {
        let seconds = Int(recorder.duration)
        return String(format: "%02d:%02d:%02d", seconds / 3600, (seconds / 60) % 60, seconds % 60)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    recordingPanel
                    savedMeasurements
                }.padding(20)
            }
            .onAppear { savedDays = SessionCatalog.days(recorder.sessions); recoverDriveReceipts() }
            .onChange(of: recorder.sessions) { urls in savedDays = SessionCatalog.days(urls) }
            .onChange(of: recordingListPhase) { phase in
                if phase == .active { savedDays = SessionCatalog.days(recorder.sessions) }
            }
            .navigationTitle("Messfahrt")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Übersicht") { dismiss() }.disabled(sessionActionsBlocked) } }
            .interactiveDismissDisabled(sessionActionsBlocked)
            .alert("Messfahrt freigeben?", isPresented: $driveUploadConfirm, presenting: driveUploadSelection) { url in
                Button("An Projekt senden") { uploadDrive(url) }
                Button("Abbrechen", role: .cancel) { driveUploadSelection = nil }
            } message: { _ in
                Text("Die vollständige GPS-, Bewegungs- und gegebenenfalls OBD-Messung wird an den privaten Projektserver übertragen. " + (deleteConfirmedUploads ? "Nach eindeutiger Serverbestätigung wird die lokale Messdatei entfernt." : "Die lokale Datei bleibt erhalten."))
            }
            .alert("Messung endgültig löschen?", isPresented: $deletePresented, presenting: pendingDeletion) { url in
                Button("Löschen", role: .destructive) { confirmDelete(url) }
                Button("Abbrechen", role: .cancel) { pendingDeletion = nil }
            } message: { url in
                Text("Nur diese lokale Messung und ihr temporäres ZIP werden gelöscht. Bereits geteilte Kopien bleiben erhalten.\n" + url.lastPathComponent)
            }
            .sheet(item: $share, onDismiss: {
                if let directory = splitDirectory {
                    try? FileManager.default.removeItem(at: directory)
                    splitDirectory = nil
                }
                if let directory = zipDirectory {
                    ZipExport.discardTemporaryDirectory(directory)
                    zipDirectory = nil
                }
            }) { item in
                if let data = item.mailData, let url = item.urls.first {
                    MailComposeSheet(url: url, data: data) { message, failed in
                        if failed { exportError = message } else { exportNotice = message }
                        share = nil
                    }
                } else {
                    ShareSheet(urls: item.urls)
                }
            }
        }
    }

    private var versionLabel: String {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "?"
        return "Version " + version + " (" + build + ")"
    }
    private var recordingPanel: some View {
        VStack(alignment: .leading, spacing: 18) {
                    HStack {
                        Image(systemName: recorder.isRecording ? "record.circle.fill" : "road.lanes")
                            .font(.system(size: 36))
                            .foregroundStyle(recorder.isRecording ? Color.red : Color.teal)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(recorder.isRecording ? "Aufnahme aktiv" : "Straßenmessung")
                                .font(.title2.bold())
                            Text(recorder.gpsStatus)
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                            Text(recorder.motionStatus)
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                    }
                    Text(recorder.status)
                        .font(.callout.weight(.medium))
                        .accessibilityLabel("Status: " + recorder.status)
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Telefonablage").font(.headline)
                        Picker("Telefonablage", selection: $recorder.mode) {
                            ForEach(SurveyMode.allCases) { mode in Text(mode.title).tag(mode) }
                        }.pickerStyle(.segmented)
                            .disabled(recorder.isRecording || recorder.requestingPermission)
                        Text(recorder.mode.detail)
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                    OBDDiscoveryView(obd: recorder.obd)
                        .disabled(recorder.isRecording || recorder.requestingPermission || zipBusy)
                    VStack(spacing: 12) {
                        Text(elapsed)
                            .font(.system(size: 42, weight: .semibold, design: .monospaced))
                            .monospacedDigit()
                        HStack(spacing: 16) {
                            metric("Bewegung", recorder.motionCount)
                            metric("GPS", recorder.gpsCount)
                            metric("Stöße*", recorder.candidateCount)
                        }
                        Text(ByteCountFormatter.string(fromByteCount: Int64(recorder.fileBytes), countStyle: .file))
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(16)
                    .background(Color.secondary.opacity(0.10), in: RoundedRectangle(cornerRadius: 16))
                    Button {
                        if recorder.isRecording { recorder.stop() } else { recorder.start() }
                    } label: {
                        Label(recorder.isRecording ? "Aufnahme stoppen" : "Aufnahme starten",
                              systemImage: recorder.isRecording ? "stop.fill" : "record.circle")
                            .font(.headline).frame(maxWidth: .infinity).padding(.vertical, 10)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(recorder.isRecording ? .red : .teal)
                    .disabled(recorder.requestingPermission || (!recorder.isRecording && (sharing || deletePresented)))
                    VStack(alignment: .leading, spacing: 6) {
                        Label("Vor der Fahrt starten, erst im Stand stoppen.", systemImage: "exclamationmark.triangle")
                            .font(.footnote.weight(.semibold))
                        Text("Display darf gesperrt werden. Standort läuft mit iOS-Anzeige weiter; Bewegung erfasst nur, solange iOS Daten liefert. Lücken stehen in der CSV. App nicht beenden. *Stöße sind Kandidaten, keine nachgewiesenen Schlaglöcher.")
                            .font(.footnote).foregroundStyle(.secondary)
                        Text("Messfahrt bleibt lokal, bis du die Übertragung ausdrücklich freigibst.")
                            .font(.footnote).foregroundStyle(.secondary)
                    }

                    Text(versionLabel).font(.caption2).foregroundStyle(.secondary)

        }
    }
    private var savedMeasurements: some View {
        VStack(alignment: .leading, spacing: 12) {
                    Divider()
                    Text("Gespeicherte Messungen").font(.headline)
                    if !recorder.isRecording, let latest = recorder.sessions.first {
                        Button { requestDriveUpload(latest) } label: {
                            Label("Letzte Messfahrt an Projekt senden", systemImage: "icloud.and.arrow.up")
                                .font(.headline).frame(maxWidth: .infinity)
                        }.buttonStyle(.borderedProminent).tint(.teal).disabled(sessionActionsBlocked)
                    }
                    if driveUploading { ProgressView("Messfahrt wird übertragen …") }
                    if !driveStatus.isEmpty { Text(driveStatus).font(.footnote).foregroundStyle(.secondary) }
                    if !driveReceipts.isEmpty {
                        DisclosureGroup("Bestätigte Übertragungen (" + String(driveReceipts.count) + ")") {
                            ForEach(Array(driveReceipts.prefix(20))) { item in receiptRow(item) }
                        }
                    }
                    if zipBusy { ProgressView("ZIP wird lokal erstellt …").accessibilityLabel("ZIP wird lokal erstellt") }
                    if recorder.sessions.isEmpty {
                        Text("Noch keine Messung gespeichert.").foregroundStyle(.secondary)
                    }
                    ForEach(savedDays) { day in
                        VStack(alignment: .leading, spacing: 10) {
                            Text(day.date.formatted(date: .complete, time: .omitted))
                                .font(.subheadline.bold()).accessibilityAddTraits(.isHeader)
                            ForEach(day.trips) { trip in
                                savedTripRow(trip)
                            }
                        }
                    }
                    .disabled(sessionActionsBlocked)
                    if let exportError = exportError { Text(exportError).font(.footnote).foregroundStyle(.red) }
                    if let exportNotice = exportNotice { Text(exportNotice).font(.footnote).foregroundStyle(.secondary) }
        }
    }
    private func receiptRow(_ item: DriveReceipt) -> some View {
        let date = item.acceptedAt.formatted(date: .abbreviated, time: .shortened)
        let state = item.cleaned ? "lokal entfernt" : "lokal erhalten"
        return Label(date + " · " + state, systemImage: "checkmark.circle")
            .font(.caption).foregroundStyle(.secondary)
    }

    private func savedTripRow(_ trip: SessionCatalog.Trip) -> some View {
        let url = trip.url
        return HStack(alignment: .center) {
                            VStack(alignment: .leading) {
                                Text(trip.date.formatted(date: .omitted, time: .shortened))
                                    .font(.subheadline.bold())
                                Text(url.deletingPathExtension().lastPathComponent)
                                    .font(.footnote).lineLimit(2)
                                let n = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
                                Text(ByteCountFormatter.string(fromByteCount: Int64(n), countStyle: .file))
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            VStack(alignment: .trailing) {
                                Button { requestDriveUpload(url) } label: {
                                    Label("Senden", systemImage: "icloud.and.arrow.up").font(.subheadline)
                                }.buttonStyle(.borderedProminent).tint(.teal)
                                DisclosureGroup("Weitere Aktionen") {
                                Button {
                                    guard !sessionActionsBlocked, recorder.sessions.contains(url) else { return }
                                    share = ExportItem(urls: [url])
                                } label: {
                                    Label("Teilen", systemImage: "square.and.arrow.up").font(.subheadline)
                                }.buttonStyle(.bordered)
                                Button {
                                    do {
                                        guard !sessionActionsBlocked, recorder.sessions.contains(url) else { return }
                                        let urls = try SplitExport.makeParts(source: url)
                                        splitDirectory = urls.first?.deletingLastPathComponent()
                                        share = ExportItem(urls: urls)
                                    } catch {
                                        exportError = "Teilexport fehlgeschlagen: " + error.localizedDescription
                                    }
                                } label: {
                                    Text("Teilen in Teilen").font(.caption)
                                }.buttonStyle(.bordered)
                                Button("ZIP teilen") { prepareZip(source: url, wantsMail: false) }
                                    .buttonStyle(.bordered)
                                    .accessibilityHint("Erstellt lokal ein ZIP und öffnet die Teilen-Funktion.")
                                Button("ZIP per E-Mail") { prepareZip(source: url, wantsMail: true) }
                                    .buttonStyle(.bordered)
                                    .accessibilityHint("Öffnet einen Mail-Entwurf mit ZIP-Anhang. Empfänger und Senden bestimmst du.")
                                Button(role: .destructive) {
                                    guard !sessionActionsBlocked, recorder.sessions.contains(url) else { return }
                                    pendingDeletion = url
                                    deletePresented = true
                                } label: {
                                    Label("Löschen", systemImage: "trash").font(.caption)
                                }.buttonStyle(.bordered)
                                 .accessibilityHint("Fragt vor dem endgültigen Löschen dieser Messung nach.")
                                }
                            }
                        }

    }

    private func requestDriveUpload(_ url: URL) {
        guard !sessionActionsBlocked, recorder.sessions.contains(url), !recorder.isRecording else { return }
        guard let ep = try? PhotoSubmission.endpoint(savedHost), PhotoTokenStore.get(ep) != nil else {
            driveStatus = "Projektzugang fehlt. Bitte den persönlichen Einladungslink öffnen."; return
        }
        driveUploadSelection = url; driveUploadConfirm = true
    }
    private func uploadDrive(_ url: URL) {
        guard driveUploadSelection == url, recorder.sessions.contains(url), !recorder.isRecording,
              !recorder.requestingPermission, !driveUploading,
              let ep = try? PhotoSubmission.endpoint(savedHost), let token = PhotoTokenStore.get(ep) else {
            driveUploadSelection = nil; return
        }
        let base = savedHost, cleanup = deleteConfirmedUploads
        driveUploadSelection = nil; driveUploading = true; driveStatus = "Messfahrt wird vorbereitet …"
        Task {
            defer { driveUploading = false }
            do {
                let receipt = try await DriveUpload.send(source: url, base: base, token: token, cleanup: cleanup)
                driveReceipts = (try? DriveReceiptStore.list()) ?? [receipt]
                recorder.refreshSessions()
                driveStatus = receipt.cleaned ? "Messfahrt bestätigt. Lokale Messdatei entfernt." : "Messfahrt bestätigt. Lokale Datei erhalten."
            } catch {
                driveStatus = "Upload nicht bestätigt. Messfahrt bleibt lokal; erneut senden ist möglich. " + ((error as? PhotoSurveyError)?.localizedDescription ?? "")
            }
        }
    }
    private func recoverDriveReceipts() {
        guard !recorder.isRecording, !recorder.requestingPermission, !driveUploading else { return }
        let cleanup = deleteConfirmedUploads
        driveUploading = true
        Task {
            let items = await Task.detached { try? DriveUpload.recover(cleanupEnabled: cleanup) }.value
            if let items = items { driveReceipts = items; recorder.refreshSessions() }
            driveUploading = false
        }
    }
    private func confirmDelete(_ url: URL) {
        defer { pendingDeletion = nil }
        guard pendingDeletion == url, !sharing else { return }
        do {
            try recorder.deleteSavedSession(url, sharing: sharing)
            exportError = nil
            exportNotice = "Messung gelöscht."
        } catch {
            exportNotice = nil
            exportError = "Messung konnte nicht gelöscht werden: " + error.localizedDescription
            recorder.refreshSessions()
        }
    }

    private func prepareZip(source: URL, wantsMail: Bool) {
        guard !sessionActionsBlocked,
              share == nil, recorder.sessions.contains(source) else { return }
        zipBusy = true; exportError = nil; exportNotice = nil
        let mailAvailable = wantsMail && MFMailComposeViewController.canSendMail()
        DispatchQueue.global(qos: .userInitiated).async {
            do {
                let archive = try ZipExport.makeArchive(source: source)
                let size = (try? archive.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? Int.max
                // MailCompose accepts Data; keep memory bounded. Larger
                // archives can still be passed as URLs to system sharing.
                let attachment = (mailAvailable && size <= ZipExport.mailAttachmentLimit)
                    ? (try? Data(contentsOf: archive, options: .mappedIfSafe)) : nil
                DispatchQueue.main.async {
                    zipBusy = false
                    guard !recorder.isRecording, !recorder.requestingPermission, !deletePresented else {
                        ZipExport.discardTemporaryDirectory(archive.deletingLastPathComponent())
                        exportError = "ZIP-Export beendet: Aufnahme aktiv."
                        return
                    }
                    zipDirectory = archive.deletingLastPathComponent()
                    if wantsMail && attachment == nil {
                        exportNotice = "Mail nicht verfügbar oder ZIP zu groß für den direkten Mail-Entwurf. Bitte die Teilen-Funktion verwenden."
                    }
                    share = ExportItem(urls: [archive], mailData: attachment)
                }
            } catch {
                DispatchQueue.main.async {
                    zipBusy = false
                    exportError = "ZIP-Export fehlgeschlagen: " + error.localizedDescription
                }
            }
        }
    }

    private func metric(_ title: String, _ count: Int) -> some View {
        VStack(spacing: 3) {
            Text(count.formatted()).font(.headline).monospacedDigit()
            Text(title).font(.caption).foregroundStyle(.secondary)
        }.frame(maxWidth: .infinity)
    }
}
