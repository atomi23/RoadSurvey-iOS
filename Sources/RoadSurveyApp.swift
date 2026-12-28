import SwiftUI
import UIKit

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
    let id = UUID()
}
private struct ShareSheet: UIViewControllerRepresentable {
    let urls: [URL]
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: urls, applicationActivities: nil)
    }
    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

private struct OBDDiscoveryView: View {
    @ObservedObject var obd: OBDDiscovery

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("OBD/Bluetooth · optional").font(.headline)
            Text(obd.status).font(.footnote).foregroundStyle(.secondary)
            HStack {
                Button("vLinker FD+ suchen") { obd.scan() }.buttonStyle(.bordered)
                    .disabled(obd.busy)
                Button("Abbrechen") { obd.stopProbe() }.buttonStyle(.bordered)
            }
            ForEach(obd.candidates) { device in
                Button("Verbinden: " + device.name) { obd.select(device.id) }
                    .buttonStyle(.bordered)
            }
            if obd.profileReady && !obd.stationaryPassed {
                Button("OBD-Leseprüfung im Stand starten") { obd.stationaryTest() }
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
                        .disabled(recorder.isRecording || recorder.requestingPermission)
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
                    .disabled(recorder.requestingPermission)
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
                            }
                        }
                    }
                    .disabled(recorder.isRecording || recorder.requestingPermission)
                    if let exportError = exportError { Text(exportError).font(.footnote).foregroundStyle(.red) }
                }.padding(20)
            }
            .navigationTitle("ASPHALT · Survey")
            .navigationBarTitleDisplayMode(.inline)
            .sheet(item: $share, onDismiss: {
                if let directory = splitDirectory {
                    try? FileManager.default.removeItem(at: directory)
                    splitDirectory = nil
                }
            }) { item in ShareSheet(urls: item.urls) }
        }
    }

    private func metric(_ title: String, _ count: Int) -> some View {
        VStack(spacing: 3) {
            Text(count.formatted()).font(.headline).monospacedDigit()
            Text(title).font(.caption).foregroundStyle(.secondary)
        }.frame(maxWidth: .infinity)
    }
}
