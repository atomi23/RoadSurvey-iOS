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
    let url: URL
    var id: URL { url }
}
private struct ShareSheet: UIViewControllerRepresentable {
    let url: URL
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: [url], applicationActivities: nil)
    }
    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

struct SurveyView: View {
    @ObservedObject var recorder: RoadRecorder
    @State private var share: ExportItem?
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
                        Text("Alle Daten bleiben lokal. Nur „Teilen“ exportiert die gewählte CSV mit Standortdaten.")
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
                            Button {
                                share = ExportItem(url: url)
                            } label: {
                                Label("Teilen", systemImage: "square.and.arrow.up").font(.subheadline)
                            }.buttonStyle(.bordered)
                        }
                    }
                    .disabled(recorder.isRecording || recorder.requestingPermission)
                }.padding(20)
            }
            .navigationTitle("ASPHALT · Survey")
            .navigationBarTitleDisplayMode(.inline)
            .sheet(item: $share) { item in ShareSheet(url: item.url) }
        }
    }

    private func metric(_ title: String, _ count: Int) -> some View {
        VStack(spacing: 3) {
            Text(count.formatted()).font(.headline).monospacedDigit()
            Text(title).font(.caption).foregroundStyle(.secondary)
        }.frame(maxWidth: .infinity)
    }
}
