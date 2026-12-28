# ASPHALT Survey 1.0 – private iPhone Messfahrt
iOS 16+, eigenständige SwiftUI App. Kein Zugriff auf Filamentlager oder auf das laufende Spiel. Keine Serververbindung, keine Analyse- oder Werbe-SDKs, kein Kamera-/Mikrofonzugriff, keine automatische Freigabe und keine private Route im Sourcecode.

## Benutzung
- Im geparkten Fahrzeug starten. Modus Mittelkonsole nur wenn das Telefon sicher **rutschfest** liegt; nicht lose/im Airbagbereich ablegen. Tasche = mehr Störbewegungen.
- Präzisen Standort beim Verwenden der App erlauben. Die erste Position kann dauern; auf GPS-Anzeige warten, bevor es losgeht.
- Die App benötigt den Vordergrund. Während der Aufnahme bleibt der Bildschirm an. Gerätesperre oder Wechsel in eine andere App beendet sie automatisch. Erst im Stand stoppen.
- CSV in „Gespeicherte Messungen“ auswählen und bewusst teilen. Die Datei enthält sensible Standortdaten; sie bleibt bis zur Freigabe ausschließlich in der App. App-Daten sind von iCloud-Backup ausgeschlossen. Keine Löschaktion oder Cloud-Konto nötig.

## Datenformat
Ein CSV pro Session, Schema 1; Dateiname enthält UTC-Start und zufällige Session-ID. Dezimalpunkt unabhängig von Systemsprache.
- start/stop: Metadaten und Endgrund. Ein Absturz kann die STOP-Zeile fehlen lassen; bereits geschriebenes CSV bleibt sichtbar.
- motion: CMMotionManager fordert 50 Hz an. Tatsächlicher monotonic sensor timestamp in uptime_s, epoch_s aus einmaligem Session-Zeitabgleich (geschätzt); userAcceleration und gravity in g, Drehgeschwindigkeit in rad/s, Quaternion der Orientierung; vertical_g = negative Projektion der User-Beschleunigung auf Gravity.
- gps: Apples tatsächlicher Standortzeitstempel als epoch_s, kein erfundener GPS-Uptime; WGS84, horizontale/vertikale Genauigkeit, Tempo, Richtung und Qualität. Unbekannte Werte leer. Keine fixe GPS-Rate versprochen.
- impact_candidate ist ein pro Sample markierter heuristischer Ausschlag (0.30 g Mittelkonsole, 0.50 g Tasche), **keine Lochgröße, kein nachgewiesener Schaden**. Anzeige zählt Kandidaten mit 0.35s Pause. Wiederholte Fahrten, Montagemodus, Fahrzeug, Tempo und Genauigkeit bei der späteren Straßen-Zuordnung berücksichtigen.
- App-Writer schreibt zeilenweise und synchronisiert ungefähr jede Sekunde; Dateigrößenlimit 128 MiB / vier Stunden, dann geordneter Stopp. Unvollständige letzte Zeile ist beim Import zu tolerieren.

## Build
Eigenständige Xcode-Projektdatei, kein XcodeGen oder externe Bibliotheken. Auf einem Mac: `bash build-ios.sh`. Apple-Swift-Tests prüfen die mathematische Auswertung und CSV-Formatierung vor xcodebuild. Das Ergebnis ist ein unsigned IPA, keine direkte Installation ohne Signierung. Der Workflow in `.github/workflows/road-survey-ios.yml` baut ausschließlich auf einem regulären macOS-Runner. Es werden nur Quellcode und Test-IPA veröffentlicht, niemals Messdaten. Keine kostenpflichtigen Runner verwenden. 

Unter Windows kann `powershell -ExecutionPolicy Bypass -File Tests/Check-Contract.ps1` die statischen Quellverträge prüfen; die tatsächliche Geräte-Kompilierung, Sensor-Aufzeichnung, Export und Installationsfähigkeit kann ausschließlich ein macOS-Build und ein echtes iPhone verifizieren. 
