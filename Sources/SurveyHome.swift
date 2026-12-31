import SwiftUI
import UIKit

struct RoadMark: View {
    private let cyan = Color(red: 0.02, green: 0.83, blue: 0.82)
    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width, h = geo.size.height
            ZStack {
                RoundedRectangle(cornerRadius: w * 0.22, style: .continuous)
                    .fill(Color(red: 0.055, green: 0.09, blue: 0.12))
                Path { p in
                    p.move(to: CGPoint(x: w*0.17, y: h*0.80)); p.addLine(to: CGPoint(x: w*0.40, y: h*0.19))
                    p.addLine(to: CGPoint(x: w*0.47, y: h*0.19)); p.addLine(to: CGPoint(x: w*0.29, y: h*0.80)); p.closeSubpath()
                    p.move(to: CGPoint(x: w*0.83, y: h*0.80)); p.addLine(to: CGPoint(x: w*0.60, y: h*0.19))
                    p.addLine(to: CGPoint(x: w*0.53, y: h*0.19)); p.addLine(to: CGPoint(x: w*0.71, y: h*0.80)); p.closeSubpath()
                    p.move(to: CGPoint(x: w*0.46, y: h*0.46)); p.addLine(to: CGPoint(x: w*0.54, y: h*0.46))
                    p.addLine(to: CGPoint(x: w*0.55, y: h*0.54)); p.addLine(to: CGPoint(x: w*0.45, y: h*0.54)); p.closeSubpath()
                    p.move(to: CGPoint(x: w*0.45, y: h*0.65)); p.addLine(to: CGPoint(x: w*0.55, y: h*0.65))
                    p.addLine(to: CGPoint(x: w*0.57, y: h*0.80)); p.addLine(to: CGPoint(x: w*0.43, y: h*0.80)); p.closeSubpath()
                }.fill(cyan)
            }
        }.aspectRatio(1, contentMode: .fit).accessibilityHidden(true)
    }
}
struct SurveyHome: View {
    @ObservedObject var recorder: RoadRecorder
    @AppStorage("photoSurveyHTTPSHost") private var savedHost = ""
    @AppStorage("deleteConfirmedUploads") private var deleteConfirmedUploads = true
    @State private var showDrive = false
    @State private var showPhoto = false
    @State private var showSettings = false
    @State private var pendingEnrollment: PhotoEnrollment?
    @State private var enrollmentPrompt = false
    @State private var enrollmentMessage = ""
    @State private var messagePrompt = false
    @State private var resetPrompt = false
    @State private var configurationVersion = 0
    private let cyan = Color(red: 0.0, green: 0.70, blue: 0.72)
    private var endpoint: URL? { try? PhotoSubmission.endpoint(savedHost) }
    private var configured: Bool { endpoint.flatMap { PhotoTokenStore.get($0) } != nil }
    private var version: String {
        let v = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
        let b = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "?"
        return "Version " + v + " · Build " + b
    }
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                HStack(spacing: 14) {
                    RoadMark().frame(width: 64, height: 64)
                    VStack(alignment: .leading, spacing: 4) {
                        Text("ASPHALTPAKT").font(.system(.title2, design: .rounded).weight(.heavy)).minimumScaleFactor(0.65).lineLimit(1)
                        Text("BERLIN · SURVEY").font(.caption.weight(.semibold)).tracking(2).foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                    Button { showSettings = true } label: {
                        Image(systemName: "gearshape").font(.title2).frame(width: 44, height: 44)
                    }.buttonStyle(.bordered).accessibilityLabel("Einstellungen")
                }
                VStack(alignment: .leading, spacing: 6) {
                    Text("Berlin erfassen").font(.largeTitle.bold())
                    Text("Straßen messen. Details verbessern.").foregroundStyle(.secondary)
                }
                HStack(spacing: 9) {
                    badge(recorder.isRecording ? "Aufnahme läuft" : "Messfahrt bereit", symbol: recorder.isRecording ? "record.circle" : "checkmark.circle", color: recorder.isRecording ? .red : cyan)
                    badge(configured ? "Projektzugang bereit" : "Einladung fehlt", symbol: configured ? "lock.shield" : "lock", color: configured ? cyan : .orange)
                        .id(configurationVersion)
                }
                mainCard(title: "Messfahrt", subtitle: "GPS · Bewegung · OBD", detail: "Straßenoberflächen und Fahrverlauf erfassen", icon: "road.lanes", tint: cyan) { showDrive = true }
                mainCard(title: "Foto & Details", subtitle: "Geführte Aufnahme", detail: "Fassaden, Schilder und Umgebung melden", icon: "camera.viewfinder", tint: .blue) { showPhoto = true }
                    .disabled(recorder.isRecording || recorder.requestingPermission)
                Text("Nur im Stand bedienen. Messdaten bleiben lokal; Fotos werden erst nach ausdrücklicher Freigabe übertragen.")
                    .font(.footnote).foregroundStyle(.secondary)
                Text(version).font(.caption2.monospaced()).foregroundStyle(.secondary)
            }.padding(20)
        }
        .background(Color(uiColor: .systemGroupedBackground))
        .sheet(isPresented: $showDrive) { SurveyView(recorder: recorder) }
        .sheet(isPresented: $showPhoto) { PhotoSurveyView() }
        .sheet(isPresented: $showSettings) { settings }
        .onOpenURL { url in receiveEnrollment(url) }
        .alert("Privaten Projektzugang einrichten?", isPresented: $enrollmentPrompt, presenting: pendingEnrollment) { candidate in
            Button("Einrichten") {
                defer { pendingEnrollment = nil }
                do {
                    try PhotoTokenStore.save(candidate.token, endpoint: candidate.endpoint)
                    savedHost = candidate.base; configurationVersion += 1
                    enrollmentMessage = "Projektzugang eingerichtet. Fotos werden nur nach deiner Freigabe gesendet."
                } catch { enrollmentMessage = "Einladung konnte nicht sicher gespeichert werden." }
                messagePrompt = true
            }
            Button("Abbrechen", role: .cancel) { pendingEnrollment = nil }
        } message: { candidate in
            Text("Vertrauenswürdiger Projektserver: " + (candidate.endpoint.host ?? "") + ". Der Einladungsschlüssel bleibt im iOS-Schlüsselbund.")
        }
        .alert("Projektzugang", isPresented: $messagePrompt) { Button("OK", role: .cancel) {} } message: { Text(enrollmentMessage) }
    }
    private func receiveEnrollment(_ url: URL) {
            guard !recorder.isRecording, !recorder.requestingPermission, !showDrive, !showPhoto, !showSettings else {
                enrollmentMessage = "Bitte die Einladung nach der Messfahrt im Stand erneut öffnen."; messagePrompt = true; return
            }
            do {
                let candidate = try PhotoEnrollment.parse(url)
                if let current = endpoint, current != candidate.endpoint {
                    enrollmentMessage = "Ein anderer Projektzugang ist eingerichtet. Bitte zuerst in den Einstellungen zurücksetzen."; messagePrompt = true; return
                }
                pendingEnrollment = candidate; enrollmentPrompt = true
            } catch {
                enrollmentMessage = "Dieser Einladungslink ist ungültig. Es wurde nichts gespeichert."; messagePrompt = true
            }
    }
    private func badge(_ title: String, symbol: String, color: Color) -> some View {
        Label(title, systemImage: symbol).font(.caption2.weight(.semibold)).padding(.horizontal, 10).padding(.vertical, 7)
            .background(color.opacity(0.13), in: Capsule()).foregroundStyle(color)
            .lineLimit(2)
    }
    private func mainCard(title: String, subtitle: String, detail: String, icon: String, tint: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(alignment: .center, spacing: 16) {
                Image(systemName: icon).font(.system(size: 28, weight: .semibold)).frame(width: 56, height: 56)
                    .background(tint.opacity(0.18), in: RoundedRectangle(cornerRadius: 16)).foregroundStyle(tint)
                VStack(alignment: .leading, spacing: 5) {
                    Text(title).font(.title2.bold()).foregroundStyle(.primary)
                    Text(subtitle).font(.caption.weight(.semibold)).foregroundStyle(tint)
                    Text(detail).font(.subheadline).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.footnote.weight(.bold)).foregroundStyle(.secondary)
            }.padding(18).frame(maxWidth: .infinity, alignment: .leading)
                .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 22))
                .overlay(RoundedRectangle(cornerRadius: 22).strokeBorder(tint.opacity(0.26), lineWidth: 1))
        }.buttonStyle(.plain)
    }
    private var settings: some View {
        NavigationStack {
            List {
                Section("Privater Projektzugang") {
                    Label(configured ? "Eingerichtet" : "Nicht eingerichtet", systemImage: configured ? "lock.shield" : "lock")
                    Text("Öffne deinen persönlichen Einladungslink einmalig. Server und Schlüssel werden automatisch eingerichtet. Teile den Link nicht weiter.").font(.footnote)
                    Button("Kopierten Einladungslink übernehmen") {
                        // Explicit user action only; no automatic clipboard access.
                        guard let raw = UIPasteboard.general.string, let url = URL(string: raw.trimmingCharacters(in: .whitespacesAndNewlines)) else { return }
                        showSettings = false
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { receiveEnrollment(url) }
                    }
                    if configured {
                        Button("Projektzugang zurücksetzen", role: .destructive) { resetPrompt = true }
                    }
                }
                Section("Datenschutz") {
                    Text("Messfahrten bleiben lokal. Fotos werden erst nach Vorschau und Zustimmung übertragen. Der Einladungsschlüssel liegt nur im gerätegebundenen Schlüsselbund.").font(.footnote)
                }
                Section("ASPHALTPAKT") { Text(version).font(.caption.monospaced()) }
            }
            .navigationTitle("Einstellungen")
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Fertig") { showSettings = false } } }
            .confirmationDialog("Projektzugang wirklich zurücksetzen?", isPresented: $resetPrompt, titleVisibility: .visible) {
                Button("Zurücksetzen", role: .destructive) {
                    if let ep = endpoint { PhotoTokenStore.remove(ep) }
                    savedHost = ""; configurationVersion += 1
                }
                Button("Abbrechen", role: .cancel) {}
            } message: { Text("Lokale Messungen und ausstehende Fotos bleiben erhalten. Für erneute Uploads ist eine neue Einladung nötig.") }
        }
    }
}
