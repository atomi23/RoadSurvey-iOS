import SwiftUI
import PhotosUI
import UIKit
import CoreLocation
import ImageIO
import UniformTypeIdentifiers
import Security

// Only explicit PhotosPicker or camera selection is read. ImageIO creates a new JPEG
// from pixels; no source metadata dictionary or EXIF/GPS is copied.
enum PhotoPixels {
    static func sanitize(_ data: Data) throws -> Data {
        guard !data.isEmpty, data.count <= 30 * 1024 * 1024,
              let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
              let initial = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let w = initial[kCGImagePropertyPixelWidth] as? Int, let h = initial[kCGImagePropertyPixelHeight] as? Int,
              w > 0, h > 0, w <= 16000, h <= 16000, w * h <= 100_000_000,
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: 2048,
                kCGImageSourceShouldCacheImmediately: true
              ] as CFDictionary),
              image.width <= 2048, image.height <= 2048 else { throw PhotoSurveyError.invalidPhoto }
        for quality in [0.85, 0.70, 0.55, 0.40, 0.25] {
            let buffer = NSMutableData()
            guard let dest = CGImageDestinationCreateWithData(buffer as CFMutableData, UTType.jpeg.identifier as CFString, 1, nil) else { continue }
            CGImageDestinationAddImage(dest, image, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
            guard CGImageDestinationFinalize(dest) else { continue }
            guard let jpeg = try? PhotoJPEG.withoutMetadata(buffer as Data) else { continue }
            if jpeg.count <= PhotoSubmission.maxPhoto, let check = CGImageSourceCreateWithData(jpeg as CFData, nil),
               let props = CGImageSourceCopyPropertiesAtIndex(check, 0, nil) as? [CFString: Any],
               props[kCGImagePropertyGPSDictionary] == nil, props[kCGImagePropertyExifDictionary] == nil,
               props[kCGImagePropertyIPTCDictionary] == nil, props[kCGImagePropertyTIFFDictionary] == nil {
                return jpeg
            }
        }
        throw PhotoSurveyError.invalidPhoto
    }
}
enum PhotoTokenStore {
    private static let service = "com.asphaltpakt.roadsurvey.private-photo-invite"
    private static func query(_ endpoint: URL) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
         kSecAttrAccount as String: endpoint.absoluteString]
    }
    static func save(_ token: String, endpoint: URL) throws {
        guard PhotoSubmission.tokenValid(token) else { throw PhotoSurveyError.invalidToken }
        let q = query(endpoint)
        let attrs: [String: Any] = [kSecValueData as String: Data(token.utf8),
                                   kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly]
        let update = SecItemUpdate(q as CFDictionary, attrs as CFDictionary)
        if update == errSecItemNotFound {
            let status = SecItemAdd(q.merging(attrs) { $1 } as CFDictionary, nil)
            guard status == errSecSuccess else { throw PhotoSurveyError.invalidToken }
        } else if update != errSecSuccess { throw PhotoSurveyError.invalidToken }
    }
    static func get(_ endpoint: URL) -> String? {
        var q = query(endpoint)
        q[kSecReturnData as String] = true; q[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &item) == errSecSuccess, let d = item as? Data else { return nil }
        return String(data: d, encoding: .utf8)
    }
    static func remove(_ endpoint: URL) { SecItemDelete(query(endpoint) as CFDictionary) }
}

final class PhotoNoRedirect: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) { completionHandler(nil) }
}
enum PhotoUpload {
    static func send(_ pending: PendingPhoto, token: String) async throws {
        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = false; config.httpCookieStorage = nil
        config.urlCredentialStorage = nil; config.urlCache = nil
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.timeoutIntervalForRequest = 45; config.timeoutIntervalForResource = 60
        let session = URLSession(configuration: config, delegate: PhotoNoRedirect(), delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        let (bytes, response) = try await session.bytes(for: pending.request(token: token))
        guard let http = response as? HTTPURLResponse, http.url == pending.endpoint else { throw PhotoSurveyError.invalidAck }
        var data = Data()
        for try await byte in bytes {
            guard data.count < 65536 else { throw PhotoSurveyError.invalidAck }
            data.append(byte)
        }
        try PhotoAcknowledgement.verify(data, httpStatus: http.statusCode, expectedID: pending.id, expectedSHA: pending.photoSHA)
    }
}
final class PhotoQueue: ObservableObject {
    @Published private(set) var pending: [PendingPhoto] = []
    @Published private(set) var loadFailed = false
    private let file: URL
    init() {
        let fm = FileManager.default
        let base = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        var dir = base.appendingPathComponent("PrivatePhotoPending", isDirectory: true)
        file = dir.appendingPathComponent("pending.json")
        do {
            try fm.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.protectionKey: FileProtectionType.complete])
            var values = URLResourceValues(); values.isExcludedFromBackup = true
            try dir.setResourceValues(values)
            if fm.fileExists(atPath: file.path) {
                let info = try file.resourceValues(forKeys: [.fileSizeKey])
                guard (info.fileSize ?? Int.max) <= 42 * 1024 * 1024 else { throw PhotoSurveyError.queueFull }
                let loaded = try JSONDecoder().decode([PendingPhoto].self, from: Data(contentsOf: file))
                guard loaded.count <= 10, Set(loaded.map(\.id)).count == loaded.count else { throw PhotoSurveyError.queueFull }
                pending = loaded
            }
        } catch { loadFailed = true }
    }
    private func persist(_ list: [PendingPhoto]) throws {
        guard !loadFailed, list.count <= 10 else { throw PhotoSurveyError.queueFull }
        let bytes = try JSONEncoder().encode(list)
        try bytes.write(to: file, options: [.atomic, .completeFileProtection])
        pending = list
    }
    func enqueue(_ item: PendingPhoto) throws {
        guard pending.count < 10, !pending.contains(where: { $0.id == item.id }) else { throw PhotoSurveyError.queueFull }
        try persist(pending + [item])
    }
    func remove(_ id: String) throws { try persist(pending.filter { $0.id != id }) }
}
final class OnePhotoPosition: NSObject, ObservableObject, CLLocationManagerDelegate {
    @Published var point: PhotoPoint?
    @Published var message = ""
    private let manager = CLLocationManager()
    private var requested = false
    private var started = false
    private var attempt = UUID()
    override init() {
        super.init(); manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyBest
    }
    func request() {
        requested = true; started = false; point = nil; attempt = UUID()
        let marker = attempt
        DispatchQueue.main.asyncAfter(deadline: .now() + 25) { [weak self] in
            guard let self = self, self.requested, self.attempt == marker else { return }
            self.cancel(); self.message = "GPS-Zeitlimit. Manuelle Eingabe moeglich."
        }
        message = "Einmaliger Standort wird ermittelt."
        if manager.authorizationStatus == .notDetermined { manager.requestWhenInUseAuthorization() }
        else { proceed() }
    }
    private func proceed() {
        guard requested else { return }
        switch manager.authorizationStatus {
        case .authorizedWhenInUse, .authorizedAlways:
            if !started { started = true; manager.requestLocation() }
        case .denied, .restricted: requested = false; message = "Standort nicht erlaubt. Manuelle Eingabe moeglich."
        default: break
        }
    }
    func cancel() { requested = false; started = false; attempt = UUID(); manager.stopUpdatingLocation() }
    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) { proceed() }
    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard requested else { return }
        cancel()
        guard let loc = locations.last, loc.horizontalAccuracy >= 0, abs(loc.timestamp.timeIntervalSinceNow) <= 30 else {
            message = "Kein aktueller Standort. Manuelle Eingabe moeglich."; return
        }
        let value = PhotoPoint(lat: loc.coordinate.latitude, lon: loc.coordinate.longitude, accuracy_m: loc.horizontalAccuracy)
        guard value.valid else { message = "Standort ungueltig."; return }
        point = value; message = "Einmaliger Standort erfasst, noch nicht uebertragen."
    }
    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        cancel(); message = "Standort nicht verfuegbar. Manuelle Eingabe moeglich."
    }
}
private struct PhotoCamera: UIViewControllerRepresentable {
    let onPhoto: (Data?) -> Void
    func makeCoordinator() -> Coordinator { Coordinator(onPhoto: onPhoto) }
    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        picker.sourceType = .camera; picker.mediaTypes = [UTType.image.identifier]
        picker.delegate = context.coordinator; picker.allowsEditing = false
        return picker
    }
    func updateUIViewController(_ uiViewController: UIImagePickerController, context: Context) {}
    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let onPhoto: (Data?) -> Void
        init(onPhoto: @escaping (Data?) -> Void) { self.onPhoto = onPhoto }
        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) { onPhoto(nil) }
        func imagePickerController(_ picker: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            onPhoto((info[.originalImage] as? UIImage)?.jpegData(compressionQuality: 0.95))
        }
    }
}
@MainActor struct PhotoSurveyView: View {
    @Environment(\.dismiss) private var dismiss
    @StateObject private var queue = PhotoQueue()
    @StateObject private var position = OnePhotoPosition()
    @AppStorage("photoSurveyHTTPSHost") private var savedHost = ""
    @State private var host = ""
    @State private var token = ""
    @State private var selection: PhotosPickerItem?
    @State private var camera = false
    @State private var photo: Data?
    @State private var category: PhotoCategory = .facade
    @State private var shot: PhotoShot = .overview
    @State private var bearing = ""
    @State private var comment = ""
    @State private var cell = ""
    @State private var building = ""
    @State private var locationConsent = false
    @State private var latitude = ""
    @State private var longitude = ""
    @State private var accuracy: Double?
    @State private var consent = false
    @State private var privacyConfirmed = false
    @State private var uploading = false
    @State private var status = ""
    @State private var generation = UUID()
    @State private var step = 0
    private var endpoint: URL? { try? PhotoSubmission.endpoint(host) }
    var body: some View {
        NavigationStack {
            Form {
                if step == 0 {
                Section("Privater Einladungszugang") {
                    TextField("https://server.example/asphalt-survey/", text: $host).keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled(true)
                    Button("HTTPS-Serveradresse lokal merken") {
                        guard endpoint != nil else { status = PhotoSurveyError.invalidEndpoint.localizedDescription; return }
                        savedHost = host.trimmingCharacters(in: .whitespacesAndNewlines); status = "Serveradresse gemerkt."
                    }
                    SecureField("Einladungsschluessel", text: $token).textInputAutocapitalization(.never).autocorrectionDisabled(true)
                    Button("Schluessel lokal speichern") {
                        do {
                            guard let ep = endpoint else { throw PhotoSurveyError.invalidEndpoint }
                            try PhotoTokenStore.save(token, endpoint: ep); savedHost = host.trimmingCharacters(in: .whitespacesAndNewlines); token = ""; status = "Einladung lokal im Schluesselbund gespeichert."
                        } catch { status = error.localizedDescription }
                    }
                    Button("Schluessel fuer diesen Server entfernen", role: .destructive) {
                        if let ep = endpoint { PhotoTokenStore.remove(ep) }; token = ""; status = "Einladung entfernt."
                    }
                }
                Section("Gefuehrte Fotomeldung") {
                    Text("Der Assistent erfasst auf Wunsch einmalig GPS, dann Kategorie, Foto und genaue Angaben. Die Messfahrt bleibt unabhaengig.")
                    Button("Neue Fotomeldung starten (einmaliges GPS)") {
                        step = 1; locationConsent = true; position.request()
                    }
                    Button("Neue Fotomeldung ohne GPS starten") { step = 1; locationConsent = false }
                }
                }
                if step > 0 { Section { Text("Schritt " + String(step) + " von 3").font(.headline) } }
                if step == 1 {
                Section("1. Motiv und Foto") {
                    PhotosPicker(selection: $selection, matching: .images) { Label("Foto auswaehlen", systemImage: "photo") }
                    if UIImagePickerController.isSourceTypeAvailable(.camera) { Button("Foto aufnehmen") { camera = true } }
                    if let data = photo, let image = UIImage(data: data) {
                        Image(uiImage: image).resizable().scaledToFit()
                        Text("Vorschau des tatsaechlich zu sendenden JPEG. EXIF/GPS des Originals wird nicht uebernommen.").font(.caption)
                        Button("Foto entfernen", role: .destructive) { photo = nil; consent = false; privacyConfirmed = false }
                    }
                    Text("Empfohlen: eine Uebersicht / Front, danach Seitenansicht oder ein sichtbares Detail. Nur oeffentlich sichtbare Motive ohne Personen und Kennzeichen.")
                        .font(.caption)
                    Picker("Kategorie", selection: $category) { ForEach(PhotoCategory.allCases) { Text($0.title).tag($0) } }
                    Picker("Aufnahmeart", selection: $shot) { ForEach(PhotoShot.allCases) { Text($0.title).tag($0) } }
                    Button("Weiter: Position und Details") { step = 2 }.disabled(photo == nil)
                }
                }
                if step == 2 {
                Section("2. Position und Details") {
                    TextField("Kachel-ID (optional, z.B. cell-267)", text: $cell).textInputAutocapitalization(.never).autocorrectionDisabled(true)
                    TextField("Gebaeude-ID (optional, nur bestaetigte ID)", text: $building).textInputAutocapitalization(.never).autocorrectionDisabled(true)
                    TextField("Kommentar (optional, max. 500 Zeichen)", text: $comment, axis: .vertical)
                    TextField("Blickrichtung Grad (optional, 0=N, 90=O)", text: $bearing).keyboardType(.numbersAndPunctuation)
                    Toggle("Position bewusst mitsenden", isOn: $locationConsent)
                    if locationConsent {
                        Button("Einmaligen aktuellen Standort ermitteln") { position.request() }
                        if !position.message.isEmpty { Text(position.message).font(.caption) }
                        TextField("Breitengrad", text: $latitude).keyboardType(.numbersAndPunctuation)
                        TextField("Laengengrad", text: $longitude).keyboardType(.numbersAndPunctuation)
                        if let accuracy = accuracy { Text("GPS-Genauigkeit: " + accuracy.formatted(.number.precision(.fractionLength(1))) + " m").font(.caption) }
                    }
                    if locationConsent, let a = accuracy, a > 25 { Text("GPS ist ungenau. Position bitte anhand der tatsaechlichen Stelle bestaetigen oder manuell korrigieren.").foregroundStyle(.orange) }
                    Button("Weiter: Vorschau und Freigabe") { position.cancel(); consent = false; step = 3 }
                    Button("Zurueck zum Foto") { step = 1 }
                }
                }
                if step == 3 {
                Section("3. Vorschau und Freigabe") {
                    if let data = photo, let image = UIImage(data: data) { Image(uiImage: image).resizable().scaledToFit() }
                    Text(category.title + " / " + shot.title)
                    if !bearing.isEmpty { Text("Blickrichtung: " + bearing + " Grad") }
                    if !cell.isEmpty { Text("Kachel: " + cell) }; if !building.isEmpty { Text("Gebaeude: " + building) }
                    if !comment.isEmpty { Text(comment) }
                    Text(locationConsent ? "Position: " + latitude + ", " + longitude : "Keine Position im Upload")
                    if locationConsent, let a = accuracy { Text("GPS-Genauigkeit: " + a.formatted(.number.precision(.fractionLength(1))) + " m") }
                    Text("Ziel: " + (endpoint?.absoluteString ?? "Kein gueltiger HTTPS-Server"))
                    Text("Neue JPEG-Pixel ohne Original-Metadaten. Keine automatische Uebertragung.") .font(.caption)
                    Toggle("Keine erkennbaren Personen, Kennzeichen oder privaten Innenraeume sichtbar.", isOn: $privacyConfirmed)
                    Toggle("Ich bestaetige dieses Foto und die gezeigten Angaben fuer den privaten Projektserver.", isOn: $consent)
                    Button("Bestaetigte Einreichung lokal vormerken") { enqueue(sendNow: false) }
                        .disabled(photo == nil || !consent || !privacyConfirmed || uploading || queue.loadFailed)
                    Button("Bestaetigtes Foto jetzt direkt hochladen") { enqueue(sendNow: true) }
                        .disabled(photo == nil || !consent || !privacyConfirmed || uploading || queue.loadFailed)
                }
                    if step == 3 { Button("Zurueck zu Position und Details") { consent = false; step = 2 } }
                }
                if step == 0 {
                Section("Lokale Warteschlange (kein automatischer Upload)") {
                    if queue.loadFailed { Text("Lokale Warteschlange nicht lesbar. Keine automatische Ueberschreibung.").foregroundStyle(.red) }
                    if queue.pending.isEmpty { Text("Keine ausstehenden Fotos.") }
                    ForEach(queue.pending) { item in
                        VStack(alignment: .leading) {
                            Text(item.category.title + " ÃƒÆ’Ã†â€™ÃƒÂ¢Ã¢â€šÂ¬Ã…Â¡ÃƒÆ’Ã¢â‚¬Å¡Ãƒâ€šÃ‚Â· " + item.created.formatted(date: .abbreviated, time: .shortened))
                            Text(item.endpoint.host ?? "").font(.caption)
                            Button("Jetzt bewusst hochladen / erneut versuchen") { send(item) }.disabled(uploading || queue.loadFailed)
                            Button("Lokale Einreichung verwerfen", role: .destructive) {
                                do { try queue.remove(item.id); status = "Lokale Einreichung entfernt." }
                                catch { status = error.localizedDescription }
                            }.disabled(uploading || queue.loadFailed)
                        }
                    }
                }
                }
                if step > 0 { Button("Meldung abbrechen", role: .destructive) { resetDraft(); step = 0 } }
                if !status.isEmpty { Section("Status") { Text(status) } }
            }
            .disabled(uploading)
            .navigationTitle("Foto- & Detailmeldungen")
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Schliessen") { dismiss() }.disabled(uploading) } }
            .interactiveDismissDisabled(uploading)
            .sheet(isPresented: $camera) { PhotoCamera { data in camera = false; if let data = data { installPhoto(data) } } }
            .onChange(of: selection) { item in
                generation = UUID(); let marker = generation
                photo = nil; consent = false; privacyConfirmed = false
                guard let item = item else { return }
                Task {
                    do {
                        guard let data = try await item.loadTransferable(type: Data.self), marker == generation else { return }
                        installPhoto(data)
                    } catch { if marker == generation { status = "Foto konnte nicht gelesen werden." } }
                }
            }
            .onChange(of: position.point) { point in
                guard locationConsent, let point = point else { return }
                latitude = String(point.lat); longitude = String(point.lon); accuracy = point.accuracy_m; consent = false
            }
            .onChange(of: latitude) { value in if Double(value) != position.point?.lat { accuracy = nil }; consent = false }
            .onChange(of: longitude) { value in if Double(value) != position.point?.lon { accuracy = nil }; consent = false }
            .onChange(of: locationConsent) { enabled in consent = false; if !enabled { position.cancel() } }
            .onAppear { if host.isEmpty { host = savedHost } }
            .onDisappear { position.cancel() }
            .onChange(of: category) { _ in consent = false }
            .onChange(of: shot) { _ in consent = false }
            .onChange(of: bearing) { _ in consent = false }
            .onChange(of: cell) { _ in consent = false }
            .onChange(of: building) { _ in consent = false }
            .onChange(of: comment) { _ in consent = false }
            .onChange(of: host) { _ in consent = false }
        }
    }
    private func installPhoto(_ data: Data) {
        generation = UUID(); consent = false; privacyConfirmed = false; photo = nil
        do { photo = try PhotoPixels.sanitize(data); status = "JPEG-Vorschau bereit. Noch nichts hochgeladen." }
        catch { status = error.localizedDescription }
    }
    private func resetDraft() {
        position.cancel(); generation = UUID(); photo = nil; consent = false; privacyConfirmed = false; locationConsent = false
        latitude = ""; longitude = ""; accuracy = nil; cell = ""; building = ""; comment = ""; bearing = ""; shot = .overview; selection = nil
    }
    private func enqueue(sendNow: Bool) {
        do {
            guard let ep = endpoint, let jpeg = photo else { throw PhotoSurveyError.invalidEndpoint }
            let point: PhotoPoint?
            if locationConsent {
                guard let lat = Double(latitude.replacingOccurrences(of: ",", with: ".")), let lon = Double(longitude.replacingOccurrences(of: ",", with: ".")) else { throw PhotoSurveyError.invalidMetadata }
                point = PhotoPoint(lat: lat, lon: lon, accuracy_m: accuracy)
            } else { point = nil }
            let direction: Double?
            if bearing.isEmpty { direction = nil }
            else { guard let number = Double(bearing.replacingOccurrences(of: ",", with: ".")) else { throw PhotoSurveyError.invalidMetadata }; direction = number }
            let submission = try PhotoSubmission.make(jpeg: jpeg, category: category, comment: comment, point: point,
                cell: cell.isEmpty ? nil : cell, building: building.isEmpty ? nil : building, consent: consent, privacyConfirmed: privacyConfirmed, shot: shot, bearing: direction)
            let pending = try PendingPhoto.make(submission, endpoint: ep)
            try queue.enqueue(pending)
            resetDraft(); step = 0
            status = "Einreichung lokal gespeichert. Zum direkten Upload den Eintrag bewusst auswaehlen."
            if sendNow { send(pending) }
        } catch { status = error.localizedDescription }
    }
    private func send(_ item: PendingPhoto) {
        guard !uploading, let token = PhotoTokenStore.get(item.endpoint) else { status = "Einladung fuer diesen Server fehlt."; return }
        uploading = true
        Task {
            defer { uploading = false }
            do {
                try await PhotoUpload.send(item, token: token)
                do { try queue.remove(item.id); status = "Server hat die Einreichung eindeutig bestaetigt (Quarantaene zur Pruefung)." }
                catch { status = "Serverbestaetigung erhalten; lokale Warteschlange konnte nicht aktualisiert werden. Wiederholung nutzt dieselbe ID." }
            } catch { status = "Upload nicht bestaetigt. Einreichung bleibt lokal. " + (error as? PhotoSurveyError ?? .transport).localizedDescription }
        }
    }
}
