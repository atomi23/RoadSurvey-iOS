import SwiftUI
import UIKit
import MessageUI

@main
struct RoadSurveyApp: App {
    @StateObject private var recorder = RoadRecorder()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            SurveyView(recorder: recorder)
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

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("OBD/Bluetooth · optional").font(.headline)
            Text(obd.status).font(.footnote).foregroundStyle(.secondary)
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
            if obd.adapterReady && !obd.stationaryPassed {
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
    @State private var splitDirectory: URL?
    @State private var exportError: String?
    @State private var exportNotice: String?
    @State private var zipDirectory: URL?
    @State private var zipBusy = false
    private var elapsed: String {
        let seconds = Int(recorder.duration)
        return String(format: "%02d:%02d:%02d", seconds / 3600, (seconds / 60) % 60, seconds % 60)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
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
                    .disabled(recorder.requestingPermission || zipBusy)
                    VStack(alignment: .leading, spacing: 6) {
                        Label("Vor der Fahrt starten, erst im Stand stoppen.", systemImage: "exclamationmark.triangle")
                            .font(.footnote.weight(.semibold))
                        Text("Display darf gesperrt werden. Standort läuft mit iOS-Anzeige weiter; Bewegung erfasst nur, solange iOS Daten liefert. Lücken stehen in der CSV. App nicht beenden. *Stöße sind Kandidaten, keine nachgewiesenen Schlaglöcher.")
                            .font(.footnote).foregroundStyle(.secondary)
                        Text("Alle Daten bleiben lokal. Die CSV mit Standortdaten wird nur bewusst geteilt.")
                            .font(.footnote).foregroundStyle(.secondary)
                    }

                    Divider()
                    Text("Gespeicherte Messungen").font(.headline)
                    if zipBusy { ProgressView("ZIP wird lokal erstellt …").accessibilityLabel("ZIP wird lokal erstellt") }
                    if recorder.sessions.isEmpty {
                        Text("Noch keine Messung gespeichert.").foregroundStyle(.secondary)
                    }
                    ForEach(recorder.sessions, id: \.self) { url in
                        HStack(alignment: .center) {
                            VStack(alignment: .leading) {
                                Text(url.deletingPathExtension().lastPathComponent)
                                    .font(.footnote).lineLimit(2)
                                let n = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
                                Text(ByteCountFormatter.string(fromByteCount: Int64(n), countStyle: .file))
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            VStack(alignment: .trailing) {
                                Button {
                                    share = ExportItem(urls: [url])
                                } label: {
                                    Label("Teilen", systemImage: "square.and.arrow.up").font(.subheadline)
                                }.buttonStyle(.bordered)
                                Button {
                                    do {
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
                            }
                        }
                    }
                    .disabled(recorder.isRecording || recorder.requestingPermission || zipBusy)
                    if let exportError = exportError { Text(exportError).font(.footnote).foregroundStyle(.red) }
                    if let exportNotice = exportNotice { Text(exportNotice).font(.footnote).foregroundStyle(.secondary) }
                }.padding(20)
            }
            .navigationTitle("ASPHALT · Survey")
            .navigationBarTitleDisplayMode(.inline)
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

    private func prepareZip(source: URL, wantsMail: Bool) {
        guard !recorder.isRecording, !recorder.requestingPermission, !zipBusy,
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
                    guard !recorder.isRecording else {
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
