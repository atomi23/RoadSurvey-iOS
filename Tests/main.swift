import Foundation

var count = 0
func assertThat(_ ok: Bool, _ label: String) {
    guard ok else { fatalError("FAIL: " + label) }
    count += 1
}
func near(_ lhs: Double?, _ rhs: Double) -> Bool {
    guard let lhs = lhs else { return false }
    return abs(lhs - rhs) <= 0.0000001
}
assertThat(near(RoadMath.vertical(ax: 0, ay: 0, az: 0.42, gx: 0, gy: 0, gz: -1), 0.42), "z-up positive acceleration")
assertThat(near(RoadMath.vertical(ax: -0.5, ay: 0, az: 0, gx: -0.8, gy: 0, gz: 0), -0.5), "rotated phone projection")
assertThat(near(RoadMath.vertical(ax: 0.7, ay: 0, az: 0, gx: 0, gy: 0, gz: -1), 0), "horizontal acceleration excluded")
assertThat(RoadMath.vertical(ax: 1, ay: 2, az: 3, gx: 0, gy: 0, gz: 0) == nil, "invalid gravity")
assertThat(RoadMath.vertical(ax: .nan, ay: 0, az: 0, gx: 0, gy: 0, gz: -1) == nil, "nonfinite rejected")
assertThat(near(RoadMath.approximateEpoch(sensorUptime: 100.25, startUptime: 100, startEpoch: 12345), 12345.25), "actual motion time")
assertThat(RoadMath.validPosition(latitude: 52.5, longitude: 13.4, accuracy: 10), "valid GPS")
assertThat(!RoadMath.validPosition(latitude: 95, longitude: 13.4, accuracy: 10), "invalid latitude")
assertThat(!RoadMath.validPosition(latitude: 52.5, longitude: 13.4, accuracy: -1), "negative accuracy")
assertThat(RoadMath.locationQuality(accuracy: 10) == "good", "good accuracy")
assertThat(RoadMath.locationQuality(accuracy: 20) == "coarse", "coarse accuracy")
assertThat(RoadMath.locationQuality(accuracy: 50) == "poor", "poor accuracy")
assertThat(RoadMath.candidate(verticalG: 0.35, mode: .console), "console candidate")
assertThat(!RoadMath.candidate(verticalG: 0.35, mode: .pocket), "pocket higher threshold")
assertThat(RoadMath.candidate(verticalG: -0.65, mode: .pocket), "negative impact candidate")
assertThat(SurveyCSV.number(.nan) == "", "invalid numeric blank")
assertThat(SurveyCSV.nonnegative(-1) == "", "unavailable GPS field blank")
assertThat(SurveyCSV.number(1.25) == "1.2500000", "invariant decimal")
assertThat(SurveyCSV.quote("a,b") == "\"a,b\"", "CSV comma quoting")
assertThat(SurveyCSV.quote("a\"b") == "\"a\"\"b\"", "CSV quote escaping")
let id = UUID(uuidString: "00000000-0000-0000-0000-000000000001")!
let csv = SurveyCSV.row(kind: "gps", session: id, mode: .pocket, epoch: 12345,
                        uptime: nil, values: ["latitude_deg": "52.5", "kind": "spoof"])
let columns = csv.components(separatedBy: ",")
assertThat(columns.count == SurveyCSV.columns.count, "stable row width")
assertThat(columns[1] == "gps" && columns[3] == "pocket" && columns[5] == "", "metadata and GPS uptime blank")
assertThat(columns[22] == "52.5", "GPS column alignment")
assertThat(RoadMath.gapDuration(previous: 100, current: 100.02, threshold: 0.1) == nil, "normal 50Hz interval")
assertThat(near(RoadMath.gapDuration(previous: 100, current: 102.5, threshold: 0.1), 2.5), "motion suspension gap")
assertThat(RoadMath.gapDuration(previous: 100, current: 99, threshold: 0.1) == nil, "out-of-order sample not gap")
assertThat(RoadMath.gapDuration(previous: 100, current: .nan, threshold: 0.1) == nil, "invalid sample not gap")
assertThat(near(RoadMath.gapDuration(previous: 100, current: 106, threshold: 5), 6), "GPS gap")
assertThat(OBDPID.allCases.count == 6 && OBDPID.allCases.allSatisfy { $0.request.hasPrefix("01") }, "immutable Mode 01 request allowlist")
assertThat(OBDPID.rpm.request == "010C\r", "read-only RPM command")
assertThat(near(OBDMode01.decode(pid: .rpm, payload: [0x41, 0x0C, 0x1F, 0x40]), 2000), "RPM formula")
assertThat(near(OBDMode01.decode(pid: .speed, payload: [0x41, 0x0D, 50]), 50), "speed kmh")
assertThat(near(OBDMode01.decode(pid: .coolant, payload: [0x41, 0x05, 120]), 80), "coolant formula")
assertThat(near(OBDMode01.decode(pid: .engineLoad, payload: [0x41, 0x04, 255]), 100), "load formula")
assertThat(near(OBDMode01.decode(pid: .throttle, payload: [0x41, 0x11, 0]), 0), "throttle formula")
assertThat(OBDMode01.decode(pid: .speed, payload: [0x41, 0x0C, 50]) == nil, "wrong PID rejected")
assertThat(OBDMode01.decode(pid: .speed, payload: [0x7F, 0x0D, 50]) == nil, "negative response rejected")
assertThat(OBDMode01.decode(pid: .rpm, payload: [0x41, 0x0C, 50]) == nil, "truncated rejected")
assertThat(OBDMode01.decode(pid: .speed, payload: [0x41, 0x0D, 50, 42]) == nil, "unexpected bytes rejected")
assertThat(OBDMode01.supported([0x41, 0, 0x18, 0x18, 0x80, 0])?.count == 5, "capability bitmap")
assertThat(OBDMode01.supported([0x41, 0, 0, 0x08, 0, 0]) == [.speed], "only supported speed")
assertThat(OBDMode01.supported([0x41, 0, 0, 0]) == nil, "bad capability rejected")
var planner = OBDReadPlanner()
planner.start(verifiedTransport: false, userSessionActive: true)
assertThat(planner.tick(monotonic: 1, epoch: 100) == nil, "unknown GATT profile never transmits")
planner.start(verifiedTransport: true, userSessionActive: false)
assertThat(planner.tick(monotonic: 1, epoch: 100) == nil, "no user session never transmits")
planner.start(verifiedTransport: true, userSessionActive: true)
assertThat(planner.tick(monotonic: 1, epoch: 100) == .supported, "capability request first")
assertThat(planner.tick(monotonic: 1.5, epoch: 100.5) == nil, "one outstanding request")
let supported = planner.receive(payload: [0x41, 0, 0, 0x08, 0, 0], monotonic: 1.1, epoch: 100.1)
assertThat(supported?.quality == "capability_bitmap" && supported?.value == nil, "capability not fake numeric")
assertThat(planner.tick(monotonic: 1.2, epoch: 100.2) == nil, "minimum spacing")
assertThat(planner.tick(monotonic: 1.5, epoch: 100.5) == .speed, "only supported PID requested")
let speed = planner.receive(payload: [0x41, 0x0D, 50], monotonic: 1.6, epoch: 100.6)
assertThat(speed?.raw == "410D32" && speed?.requestedEpoch == 100.5 && speed?.receivedEpoch == 100.6, "real timestamp and raw response")
assertThat(speed?.csvValues["obd_value"] == "50.0000000", "OBD decoded CSV")
assertThat(planner.tick(monotonic: 2, epoch: 101) == .speed, "next serial request")
assertThat(planner.tick(monotonic: 4, epoch: 103) == nil && !planner.active, "timeout stops planner")
planner.stop()
assertThat(planner.tick(monotonic: 5, epoch: 104) == nil, "explicit stop prevents polling")
assertThat(SurveyCSV.header.hasSuffix("obd_quality") && columns[0] == "2" && columns[22] == "52.5", "schema2 append-only legacy columns")
var elm = ELMReplyParser()
assertThat(elm.push(Array("010D\r41 0".utf8), expected: .speed) == .waiting, "fragmented echo and payload")
assertThat(elm.push(Array("D 32\r".utf8), expected: .speed) == .waiting, "response without prompt waits")
assertThat(elm.push(Array(">".utf8), expected: .speed) == .payload([0x41, 0x0D, 50]), "prompt completes fragmented response")
assertThat(elm.push(Array("0100\rSEARCHING...\r41 00 18 18 80 00\r>".utf8), expected: .supported) == .payload([0x41, 0, 0x18, 0x18, 0x80, 0]), "ELM search and capability")
assertThat(elm.push(Array("410D32\r410D32\r>".utf8), expected: .speed) == .payload([0x41, 0x0D, 50]), "identical responders accepted")
assertThat(elm.push(Array("410D32\r410D33\r>".utf8), expected: .speed) == .failed(.conflictingResponses), "different responses not attributed")
assertThat(elm.push(Array("410018188000\r410000080000\r>".utf8), expected: .supported) == .failed(.conflictingResponses), "different capability maps fail closed")
assertThat(elm.push(Array("NO DATA\r>".utf8), expected: .speed) == .failed(.adapterError), "no data not numeric")
assertThat(elm.push(Array("7F0112\r>".utf8), expected: .speed) == .failed(.negativeResponse), "negative response not numeric")
assertThat(elm.push(Array("410DZZ\r>".utf8), expected: .speed) == .failed(.malformed), "nonhex rejected")
assertThat(elm.push(Array("410D3\r>".utf8), expected: .speed) == .failed(.malformed), "odd hex rejected")
assertThat(elm.push(Array("7E8 03 41 0D 32\r>".utf8), expected: .speed) == .payload([0x41, 0x0D, 50]), "documented standard single-frame header")
assertThat(elm.push(Array("410D32\r>410D33".utf8), expected: .speed) == .failed(.malformed), "multiple prompt framing rejected")
assertThat(elm.push(Array("010D\r>".utf8), expected: .speed) == .failed(.empty), "echo without payload rejected")
assertThat(elm.push([255, 62], expected: .speed) == .failed(.malformed), "non ASCII rejected")
assertThat(elm.push(Array(repeating: 65, count: 513), expected: .speed) == .failed(.malformed), "bounded buffer")
assertThat(elm.push(Array("410D21\r>".utf8), expected: .speed) == .payload([0x41, 0x0D, 33]), "reset after invalid reply")

// 1.5: documented ELM header-on CAN single-frame replies only; no raw CAN export.
assertThat(elm.push(Array("0100\rSEARCHING...\r7E8 06 41 00 BE 3F B8 13 00\r>".utf8), expected: .supported) == .payload([0x41,0,0xBE,0x3F,0xB8,0x13]), "standard ELM CAN header and zero padding")
assertThat(elm.source == .can11(0x7E8), "responder identity stays local")
assertThat(elm.push(Array("7E803410D32\r>".utf8), expected: .speed) == .payload([0x41,0x0D,50]), "documented spacing off")
assertThat(elm.push(Array("7E8 8 03 41 0D 00 00 00 00 00\r>".utf8), expected: .speed) == .payload([0x41,0x0D,0]), "optional DLC exact, stationary zero")
assertThat(elm.push(Array("7E8 04 41 0D 32\r>".utf8), expected: .speed) == .failed(.malformed), "PCI length mismatch held")
assertThat(elm.lastDiagnostic?.shape == .canLengthMismatch, "sanitized length reason")
assertThat(elm.push(Array("7E8 03 41 05 32\r>".utf8), expected: .speed) == .failed(.malformed) && elm.lastDiagnostic?.shape == .unexpectedPID, "wrong requested PID held with shape-only diagnostic")
assertThat(elm.push(Array("7E8 03 41 0D 32 01 00 00 00\r>".utf8), expected: .speed) == .failed(.malformed), "nonzero unknown padding rejected")
assertThat(elm.push(Array("7E8 8 03 41 0D 32\r>".utf8), expected: .speed) == .failed(.malformed), "DLC mismatch rejected")
assertThat(elm.push(Array("7E8 10 14 49 02 01 53 42 31\r>".utf8), expected: .speed) == .failed(.malformed), "multi-frame unrelated service rejected")
assertThat(elm.push(Array("18DAF110 03 41 0D 32\r>".utf8), expected: .speed) == .failed(.malformed), "unqualified extended header held")
assertThat(elm.push(Array("7 E8 03 41 0D 00\r>".utf8), expected: .speed) == .failed(.malformed), "nonstandard split header held")
assertThat(elm.push(Array("7E8 03 41 0D 32\r7E9 03 41 0D 32\r>".utf8), expected: .speed) == .failed(.conflictingResponses), "different responder held even identical payload")
assertThat(elm.push(Array("7E8 03 41 0D 32\r7E8 03 41 0D 32\r>".utf8), expected: .speed) == .payload([0x41,0x0D,50]), "same responder identical reply deduplicated")
assertThat(elm.push(Array("410D32\r7E8 03 41 0D 32\r>".utf8), expected: .speed) == .failed(.conflictingResponses), "mixed framing held")
assertThat(elm.push(Array("7E8 03 7F 01 11 00 00 00 00\r>".utf8), expected: .supported) == .failed(.negativeResponse), "headered negative response held")
assertThat(elm.push(Array("PRIVATEPAYLOAD\r>".utf8), expected: .supported) == .failed(.malformed), "unknown text held")
assertThat(!(elm.lastDiagnostic?.summary.contains("PRIVATEPAYLOAD") ?? true), "diagnostic never exposes arbitrary payload")
assertThat(elm.lastDiagnostic?.byteCount == 16 && elm.lastDiagnostic?.lineCount == 1, "bounded diagnostic counts")
assertThat(elm.push(Array("7E8 03 41 ".utf8), expected: .speed) == .waiting, "fragmented CAN reply waits")
assertThat(elm.pendingDiagnostic.shape == .noPrompt && elm.pendingDiagnostic.byteCount == 10, "timeout diagnostic has bounded partial shape")
assertThat(elm.push(Array("0D 00\r>".utf8), expected: .speed) == .payload([0x41,0x0D,0]), "fragmented CAN reply exact")
assertThat(elm.push(Array(repeating:65,count:513),expected:.speed) == .failed(.malformed) && elm.lastDiagnostic?.byteCount == 513, "overflow diagnostic bounded")

planner.start(verifiedTransport: true, userSessionActive: true)
assertThat(planner.tick(monotonic: 1, epoch: 100) == .supported, "single initial capability")
assertThat(planner.tick(monotonic: 11, epoch: 110) == nil && planner.active, "initial protocol search no retries")
assertThat(planner.tick(monotonic: 13, epoch: 112) == nil && !planner.active, "initial search timeout")
planner.start(verifiedTransport: true, userSessionActive: true)
_ = planner.tick(monotonic: 1, epoch: 100)
_ = planner.receive(payload: [0x41, 0, 0x18, 0x18, 0x80, 0], monotonic: 1.1, epoch: 100.1)
assertThat(planner.allowed == [.rpm, .speed], "live release allows speed RPM only")
assertThat(planner.tick(monotonic: 1.5, epoch: 100.5) == .rpm, "supported RPM polling")
planner.stop()
assertThat(planner.pendingPID == nil && planner.tick(monotonic: 100, epoch: 200) == nil, "stop clears transport scheduling")
func deliveryWaiting(_ result: OBDDeliveryResult) -> Bool {
    if case .waiting = result { return true }
    return false
}
func deliveryRejected(_ result: OBDDeliveryResult) -> Bool {
    if case .reject = result { return true }
    return false
}
func deliveredReading(_ result: OBDDeliveryResult) -> OBDReading? {
    if case .commit(let result) = result { return result }
    return nil
}
let generation = UUID()
let otherGeneration = UUID()
let syntheticReading = OBDReading(pid: .speed, requestedEpoch: 100, receivedEpoch: 100.1,
                                  receivedUptime: 1.1, raw: "410D32", value: 50, quality: "mode01_decoded")
var delivery = OBDDeliveryGate()
assertThat(delivery.begin(generation: generation, pid: .speed, sentAt: 1), "begin a single current write")
assertThat(deliveryWaiting(delivery.stage(generation: generation, reading: syntheticReading)), "response before ACK is staged")
assertThat(delivery.awaitingACK && delivery.isActive, "response alone does not close gate")
assertThat(deliveryRejected(delivery.ack(generation: generation, success: false, now: 1.2)), "error ACK discards staged reading")
assertThat(!delivery.isActive, "error ACK clears state")
assertThat(delivery.begin(generation: generation, pid: .speed, sentAt: 1), "next test begin")
assertThat(deliveryWaiting(delivery.stage(generation: generation, reading: syntheticReading)), "stage for timeout")
assertThat(delivery.ackExpired(now: 3), "missing ACK timed out")
assertThat(deliveryRejected(delivery.ack(generation: generation, success: true, now: 3)), "late success cannot publish staged reading")
assertThat(delivery.begin(generation: generation, pid: .speed, sentAt: 1), "next test begin")
assertThat(deliveryWaiting(delivery.stage(generation: generation, reading: syntheticReading)), "response before timely ACK")
let confirmed = deliveredReading(delivery.ack(generation: generation, success: true, now: 2))
assertThat(confirmed?.receivedUptime == 1.1 && confirmed?.receivedEpoch == 100.1, "preserve real receive timestamps even after delayed ACK")
assertThat(confirmed?.value == 50 && !delivery.isActive, "both gates commit exactly one measurement")
assertThat(deliveryRejected(delivery.ack(generation: generation, success: true, now: 2.1)), "duplicate ACK rejected")
assertThat(delivery.begin(generation: generation, pid: .speed, sentAt: 1), "next test begin")
assertThat(deliveryWaiting(delivery.ack(generation: generation, success: true, now: 1.05)), "ACK alone does not publish")
assertThat(deliveredReading(delivery.stage(generation: generation, reading: syntheticReading))?.value == 50, "ACK before response commits when response valid")
assertThat(delivery.begin(generation: generation, pid: .speed, sentAt: 1), "next test begin")
assertThat(deliveryWaiting(delivery.stage(generation: generation, reading: syntheticReading)), "stage before stop")
delivery.stop()
assertThat(deliveryRejected(delivery.ack(generation: generation, success: true, now: 1.2)), "stopped cannot accept delayed callback")
assertThat(delivery.begin(generation: generation, pid: .speed, sentAt: 1), "next test begin")
assertThat(deliveryRejected(delivery.ack(generation: otherGeneration, success: true, now: 1.2)), "wrong connection generation rejected")
assertThat(delivery.begin(generation: generation, pid: .speed, sentAt: 1), "next test begin")
assertThat(!delivery.begin(generation: generation, pid: .rpm, sentAt: 1.1) && !delivery.isActive, "overlapping request fails closed")
// Native ZIP contract uses only a generated synthetic recording, never a user session.
func expectZipFailure(_ label: String, _ work: () throws -> URL) {
    do { _ = try work(); assertThat(false, label) }
    catch { assertThat(true, label) }
}
if let testDirPath = ProcessInfo.processInfo.environment["ROAD_SURVEY_ZIP_TEST_DIR"] {
    do {
        let testDir = URL(fileURLWithPath: testDirPath, isDirectory: true)
        let fm = FileManager.default
        let source = testDir.appendingPathComponent("RoadSurvey-synthetic.csv")
        var data = Data("schema,kind,note\r\n".utf8)
        for i in 0..<90_000 {
            data.append(Data("2,sample,synthetic-\(i % 23)-ä\r\n".utf8))
        }
        try data.write(to: source, options: .withoutOverwriting)
        let archive = try ZipExport.makeArchive(source: source, stagingRoot: testDir)
        let archiveSize = try archive.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? Int.max
        assertThat(archiveSize > 0 && archiveSize < data.count, "ZIP compressed multi-chunk fixture")
        assertThat(try Data(contentsOf: source) == data, "original byte-identical after ZIP")
        let fixture = testDir.appendingPathComponent("fixture.zip")
        try fm.copyItem(at: archive, to: fixture)
        let repeated = try ZipExport.makeArchive(source: source, stagingRoot: testDir)
        assertThat(repeated != archive, "repeat export uses fresh directory")
        assertThat(try Data(contentsOf: source) == data, "repeat original unchanged")
        expectZipFailure("source limit failure") {
            try ZipExport.makeArchive(source: source, stagingRoot: testDir, maxSourceBytes: 32)
        }
        let foldersBefore = try fm.contentsOfDirectory(atPath: testDir.path).filter { $0.hasPrefix("RoadSurveyZip-") }.count
        expectZipFailure("archive size cap failure") {
            try ZipExport.makeArchive(source: source, stagingRoot: testDir, maxArchiveBytes: 32)
        }
        let foldersAfter = try fm.contentsOfDirectory(atPath: testDir.path).filter { $0.hasPrefix("RoadSurveyZip-") }.count
        assertThat(foldersBefore == foldersAfter, "failed archive cleaned, no stale partial")
        let fake = testDir.appendingPathComponent("other.csv")
        try Data("test".utf8).write(to: fake, options: .withoutOverwriting)
        expectZipFailure("reject unrelated file name") { try ZipExport.makeArchive(source: fake, stagingRoot: testDir) }
        let empty = testDir.appendingPathComponent("RoadSurvey-empty.csv")
        try Data().write(to: empty, options: .withoutOverwriting)
        expectZipFailure("reject empty recording") { try ZipExport.makeArchive(source: empty, stagingRoot: testDir) }
        let directory = testDir.appendingPathComponent("RoadSurvey-folder.csv", isDirectory: true)
        try fm.createDirectory(at: directory, withIntermediateDirectories: false)
        expectZipFailure("reject directory") { try ZipExport.makeArchive(source: directory, stagingRoot: testDir) }
        let link = testDir.appendingPathComponent("RoadSurvey-link.csv")
        try fm.createSymbolicLink(at: link, withDestinationURL: source)
        expectZipFailure("reject symlink") { try ZipExport.makeArchive(source: link, stagingRoot: testDir) }
        expectZipFailure("missing source") {
            try ZipExport.makeArchive(source: testDir.appendingPathComponent("RoadSurvey-absent.csv"), stagingRoot: testDir)
        }
        expectZipFailure("invalid destination") { try ZipExport.makeArchive(source: source, stagingRoot: fake) }
        let restricted = testDir.appendingPathComponent("RoadSurvey-restricted.csv")
        try Data("test".utf8).write(to: restricted, options: .withoutOverwriting)
        try fm.setAttributes([.posixPermissions: 0o000], ofItemAtPath: restricted.path)
        if !fm.isReadableFile(atPath: restricted.path) {
            expectZipFailure("unreadable source") { try ZipExport.makeArchive(source: restricted, stagingRoot: testDir) }
        } else {
            print("SKIP unreadable-source test: runner can read mode 000")
        }
        try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: restricted.path)
        assertThat(try Data(contentsOf: source) == data, "all failure paths leave original byte-identical")
    } catch { fatalError("ZIP contract fixture failed: \(error)") }
} else {
    fatalError("ROAD_SURVEY_ZIP_TEST_DIR missing; build-ios.sh supplies isolated native fixture path")
}

// Read-only DPN, fragmented, ACK gated, no raw adapter payload.
var adapterProbe = ELMAdapterProbe()
assertThat(!adapterProbe.begin(parked: false, now: 0), "adapter command requires parked action")
assertThat(adapterProbe.begin(parked: true, now: 1), "explicit adapter probe")
assertThat(adapterProbe.push(Array("AT DPN\rA0\r".utf8), now: 1.1) == .waiting, "fragmented adapter reply")
assertThat(adapterProbe.push(Array(">".utf8), now: 1.2) == .waiting, "adapter prompt alone does not pass")
assertThat(adapterProbe.ack(success: true, now: 1.3) == .ready(.automaticUnresolved), "A0 is pending not ECU ready")
assertThat(adapterProbe.begin(parked: true, now: 2), "fresh probe after capability")
assertThat(adapterProbe.ack(success: true, now: 2.1) == .waiting, "ACK alone does not pass")
assertThat(adapterProbe.push(Array("6\r>".utf8), now: 2.2) == .ready(.fixedCAN11), "fixed protocol6 verified")
assertThat(adapterProbe.begin(parked: true, now: 3), "new action")
assertThat(adapterProbe.ack(success: true, now: 3.1) == .waiting, "ACK only")
assertThat(adapterProbe.push(Array("A6\r>".utf8), now: 3.2) == .ready(.automaticCAN11), "A6 existing automatic protocol6")
assertThat(adapterProbe.begin(parked: true, now: 4), "new action")
assertThat(adapterProbe.push(Array("VINPRIVATE\r>".utf8), now: 4.1) == .failed, "arbitrary adapter data rejected")
assertThat(adapterProbe.begin(parked: true, now: 5), "new action")
assertThat(adapterProbe.push(Array("A6\r7\r>".utf8), now: 5.1) == .failed, "ambiguous protocol rejected")
assertThat(adapterProbe.begin(parked: true, now: 6), "new action")
assertThat(adapterProbe.push(Array("A6\r>".utf8), now: 6.1) == .waiting, "positive prompt staged")
assertThat(adapterProbe.ack(success: false, now: 6.2) == .failed, "negative ACK never ready")
assertThat(adapterProbe.begin(parked: true, now: 7), "fresh action")
assertThat(adapterProbe.push(Array("A6\r>extra".utf8), now: 7.1) == .failed, "trailing bytes rejected")
assertThat(adapterProbe.begin(parked: true, now: 8), "new action")
assertThat(adapterProbe.expired(now: 10), "adapter timeout")


let fixtureRoot = FileManager.default.temporaryDirectory.appendingPathComponent("RoadSurveyCatalogFixture-" + UUID().uuidString)
let fixtureSessions = fixtureRoot.appendingPathComponent("sessions", isDirectory: true)
let fixtureTemp = fixtureRoot.appendingPathComponent("temp", isDirectory: true)
try FileManager.default.createDirectory(at: fixtureSessions, withIntermediateDirectories: true)
try FileManager.default.createDirectory(at: fixtureTemp, withIntermediateDirectories: true)
defer { try? FileManager.default.removeItem(at: fixtureRoot) }
let a = fixtureSessions.appendingPathComponent("RoadSurvey-20261228-230001-12345678.csv")
let b = fixtureSessions.appendingPathComponent("RoadSurvey-20261229-000002-12345679.csv")
let c = fixtureSessions.appendingPathComponent("RoadSurvey-20261229-000002-12345680.csv")
let d = fixtureSessions.appendingPathComponent("RoadSurvey-20261228-220001-12345681.csv")
let catalogFiles = [a,b,c,d]
for file in catalogFiles { try Data("synthetic".utf8).write(to: file) }
var berlin = Calendar(identifier: .gregorian)
berlin.timeZone = TimeZone(identifier: "Europe/Berlin")!
let grouped = SessionCatalog.days([a,d,b,c], calendar: berlin)
assertThat(grouped.count == 2, "local midnight grouping")
assertThat(grouped[0].trips.map(\.url) == [c,b,a], "newest first with stable filename tie")
assertThat(grouped[1].trips.map(\.url) == [d], "UTC prior day groups by local calendar")
assertThat(SessionCatalog.startDate("RoadSurvey-20260230-123456-12345678.csv") == nil, "invalid calendar date rejected")
assertThat(SessionCatalog.startDate("RoadSurvey-20261229-000002-../../x.csv") == nil, "invalid filename rejected")
let derived = fixtureTemp.appendingPathComponent("RoadSurveyZip-" + UUID().uuidString, isDirectory: true)
try FileManager.default.createDirectory(at: derived, withIntermediateDirectories: false)
let z = derived.appendingPathComponent(a.deletingPathExtension().lastPathComponent + ".zip")
let otherZip = derived.appendingPathComponent(b.deletingPathExtension().lastPathComponent + ".zip")
try Data("a archive".utf8).write(to: z)
try Data("b archive".utf8).write(to: otherZip)
let unrelated = fixtureTemp.appendingPathComponent(a.deletingPathExtension().lastPathComponent + ".zip")
try Data("not owned".utf8).write(to: unrelated)
func catalogDelete(_ file: URL, known: [URL], busy: Bool = false) -> Bool {
    do { try SessionCatalog.delete(file, known: known, sessionsRoot: fixtureSessions, stagingRoot: fixtureTemp, busy: busy); return true }
    catch { return false }
}
assertThat(!catalogDelete(a, known: catalogFiles, busy: true), "busy blocks deletion")
assertThat(FileManager.default.fileExists(atPath: a.path) && FileManager.default.fileExists(atPath: z.path), "busy retains source and ZIP")
assertThat(!catalogDelete(a, known: [b]), "unknown selection blocked")
let outside = fixtureRoot.appendingPathComponent(a.lastPathComponent)
try Data("outside".utf8).write(to: outside)
assertThat(!catalogDelete(outside, known: [outside]), "outside selection blocked")
let link = fixtureSessions.appendingPathComponent("RoadSurvey-20261229-000003-12345682.csv")
try FileManager.default.createSymbolicLink(at: link, withDestinationURL: outside)
assertThat(!catalogDelete(link, known: [link]), "symlink selection blocked")
assertThat(FileManager.default.fileExists(atPath: outside.path), "outside source untouched")
assertThat(catalogDelete(a, known: catalogFiles), "selected CSV deleted")
assertThat(!FileManager.default.fileExists(atPath: a.path) && !FileManager.default.fileExists(atPath: z.path), "selected source and derived ZIP removed")
assertThat(FileManager.default.fileExists(atPath: b.path) && FileManager.default.fileExists(atPath: otherZip.path), "other recordings and ZIP retained")
assertThat(FileManager.default.fileExists(atPath: unrelated.path), "unowned same-name ZIP retained")
assertThat(!catalogDelete(a, known: catalogFiles), "repeated deletion safely blocked")


var trace17 = ECUProbeTrace()
trace17.mark(.adapterReady)
trace17.beginECU()
assertThat(trace17.phase == .capability && trace17.failure == nil, "explicit ECU tap starts trace")
trace17.mark(.protocolRecheck)
trace17.end(code: "ecu_protocol_hold", link: .applicationDisconnect)
assertThat(trace17.summary.contains("failedPhase=protocolRecheck") && trace17.linkEnd == .applicationDisconnect, "failed ECU intentionally disconnect distinguished")
trace17.mark(.adapterReady)
assertThat(trace17.failure == "ecu_protocol_hold", "reconnect retains last ECU failure")
trace17.end(code: "disconnected", link: .transportDisconnect)
assertThat(trace17.linkEnd == .applicationDisconnect, "subsequent callback does not erase original cause")
trace17.beginECU()
assertThat(trace17.failure == nil && trace17.phase == .capability, "explicit retry clears prior failure")
trace17.mark(.stationaryReadings)
trace17.end(code: "probe_interrupted", link: .applicationDisconnect)
assertThat(trace17.failure == "probe_interrupted", "background pause remains visible")
trace17.beginECU()
trace17.end(code: "VINPRIVATE", link: .noConnection)
assertThat(!trace17.summary.contains("VINPRIVATE") && trace17.failure == "other", "unexpected diagnostic content redacted")
trace17.beginECU()
trace17.mark(.verified)
assertThat(trace17.phase == .verified && trace17.failure == nil, "verified phase requires explicit success marker")
trace17.end(code: "disconnected", link: .transportDisconnect)
assertThat(trace17.linkEnd == .transportDisconnect, "actual transport disconnect distinguished")
var trailing17 = ELMTrailingWhitespaceGate()
assertThat(!trailing17.consume([13], now: 1), "unframed whitespace rejected")
trailing17.completed(now: 1)
assertThat(trailing17.consume([13,10], now: 1.1), "post-prompt separate newline accepted")
assertThat(!trailing17.consume([62], now: 1.2), "second prompt not ignored")
assertThat(!trailing17.consume([65], now: 1.2), "unexpected data not ignored")
assertThat(!trailing17.consume([13], now: 1.6), "late whitespace rejected")
trailing17.completed(now: 2)
assertThat(trailing17.consume(Array(repeating: 32, count: 64), now: 2.1), "bounded 64 bytes accepted")
assertThat(!trailing17.consume([10], now: 2.2), "trailing byte limit")
trailing17.completed(now: 3)
for _ in 0..<4 { assertThat(trailing17.consume([13], now: 3.1), "bounded fragment accepted") }
assertThat(!trailing17.consume([10], now: 3.2), "trailing fragment limit")
var adapter17 = ELMAdapterProbe()
assertThat(adapter17.begin(parked: true, now: 1), "parked DPN probe begins")
assertThat(adapter17.push(Array("A6\r>".utf8), now: 1.1) == .waiting, "prompt staged before ACK")
assertThat(adapter17.push([13,10], now: 1.2) == .waiting, "separate whitespace after prompt before ACK")
assertThat(adapter17.ack(success: true, now: 1.3) == .ready(.automaticCAN11), "still requires ACK after trailing whitespace")
assertThat(adapter17.begin(parked: true, now: 2), "new explicit probe")
assertThat(adapter17.push(Array("A6\r>".utf8), now: 2.1) == .waiting, "stage again")
assertThat(adapter17.push([65], now: 2.2) == .failed, "non-whitespace after staged prompt still rejected")


var selection18 = OBDTargetSelection()
assertThat(selection18.selected == .singleResponder && selection18.active == nil, "public default generic with no active target")
assertThat(!selection18.choose(.verifiedPriusECM, parked: false), "moving selection rejected")
assertThat(selection18.choose(.verifiedPriusECM, parked: true), "manual parked selection")
assertThat(!selection18.lock(parked: false), "moving lock rejected")
assertThat(selection18.lock(parked: true) && selection18.active == .verifiedPriusECM, "explicit parked lock")
assertThat(!selection18.choose(.singleResponder, parked: true) && selection18.active == .verifiedPriusECM, "active target immutable")
assertThat(!selection18.lock(parked: true), "no second active attempt")
selection18.release()
assertThat(selection18.active == nil && selection18.selected == .verifiedPriusECM, "release does not auto reconnect or change choice")
assertThat(selection18.choose(.singleResponder, parked: true), "manual generic selection restored after release")
var multi18 = ELMReplyParser()
let knownECM18: ELMResponsePolicy = .verifiedPriusECM
assertThat(multi18.push(Array("7E8 06 41 00 00 18 08 00\r7E9 06 41 00 FF FF FF FF\r>".utf8), expected: .supported) == .failed(.conflictingResponses) && multi18.lastDiagnostic?.shape == .headeredMultiResponder && multi18.lastDiagnostic?.validatedCANCount == 2, "generic headered multi responder classified without source ID")
assertThat(multi18.push(Array("410000180800\r4100FFFFFFFF\r>".utf8), expected: .supported) == .failed(.conflictingResponses) && multi18.lastDiagnostic?.shape == .headerFreeConflict && multi18.lastDiagnostic?.validatedCANCount == 0, "generic headerless conflict classified")
assertThat(multi18.push(Array("410000180800\r7E8 06 41 00 00 18 08 00\r>".utf8), expected: .supported) == .failed(.conflictingResponses) && multi18.lastDiagnostic?.shape == .mixedFraming && multi18.lastDiagnostic?.sawHeaderless == true, "generic mixed framing classified")
assertThat(multi18.push(Array("410000180800\r>".utf8), expected: .supported, policy: knownECM18) == .failed(.conflictingResponses) && multi18.lastDiagnostic?.shape == .primaryHeaderRequired, "explicit header requirement distinguished")
assertThat(multi18.push(Array("7E9 06 41 00 00 00 00 00\r7E8 06 41 00 00 18 08 00\r>".utf8), expected: .supported, policy: knownECM18) == .payload([0x41,0,0,0x18,8,0]), "valid multi responder capability selects only confirmed primary")
assertThat(multi18.source == .can11(0x7E8) && multi18.lastDiagnostic?.shape == .can11PrimarySelected && multi18.lastDiagnostic?.lineCount == 2, "primary shape sanitized with two lines")
assertThat(multi18.lastDiagnostic?.summary.contains("7E8") == false && multi18.lastDiagnostic?.summary.contains("4100") == false, "primary diagnostic never exposes source IDs or bytes")
assertThat(multi18.push(Array("7E8 06 41 00 00 18 08 00\r7E9 06 41 00 FF FF FF FF\r>".utf8), expected: .supported, policy: knownECM18) == .payload([0x41,0,0,0x18,8,0]), "primary response order independent without bitmap union")
assertThat(multi18.push(Array("7E8 06 41 00 00 18 08 00\r7E8 06 41 00 00 18 08 00\r7E9 06 41 00 FF FF FF FF\r>".utf8), expected: .supported, policy: knownECM18) == .payload([0x41,0,0,0x18,8,0]), "same-source exact duplicate remains safe")
assertThat(multi18.push(Array("7E8 06 41 00 00 18 08 00\r7E8 06 41 00 00 18 09 00\r7E9 06 41 00 FF FF FF FF\r>".utf8), expected: .supported, policy: knownECM18) == .failed(.conflictingResponses), "conflicting primary duplicate fails closed")
assertThat(multi18.push(Array("7E8 06 41 00 00 18 08 00\r7E9 06 41 00 FF FF FF FF\r7E9 06 41 00 FF FF FF FE\r>".utf8), expected: .supported, policy: knownECM18) == .failed(.conflictingResponses), "conflicting secondary duplicate fails closed")
assertThat(multi18.push(Array("7E9 06 41 00 FF FF FF FF\r7EA 06 41 00 00 00 00 00\r>".utf8), expected: .supported, policy: knownECM18) == .failed(.conflictingResponses) && multi18.lastDiagnostic?.shape == .primaryResponderMissing, "other-only responders never replace primary")
assertThat(multi18.push(Array("7E9 06 41 00 FF FF FF FF\r>".utf8), expected: .supported, policy: knownECM18) == .failed(.conflictingResponses), "single other-only responder also rejected")
assertThat(multi18.push(Array("7E8 06 41 00 00 18 08 00\r410000180800\r>".utf8), expected: .supported, policy: knownECM18) == .failed(.conflictingResponses), "headered and unaddressed mixture rejected")
assertThat(multi18.push(Array("410000180800\r7E8 06 41 00 00 18 08 00\r>".utf8), expected: .supported, policy: knownECM18) == .failed(.conflictingResponses), "mixed framing order independent")
assertThat(multi18.push(Array("7E8 06 41 00 00 18 08 00\r7E9 05 41 00 FF FF FF FF\r>".utf8), expected: .supported, policy: knownECM18) == .failed(.malformed), "malformed secondary fails even with valid primary")
assertThat(multi18.push(Array("7E8 06 41 00 00 18 08 00\r7E9 03 7F 01 11\r>".utf8), expected: .supported, policy: knownECM18) == .failed(.negativeResponse), "negative secondary does not bypass hold")
assertThat(multi18.push(Array("7E8 06 41 00 00 18 08 00\r7F0 06 41 00 FF FF FF FF\r>".utf8), expected: .supported, policy: knownECM18) == .failed(.malformed), "non-standard source rejected")
assertThat(multi18.push(Array("7E8 03 41 0D 00\r7E9 03 41 0D 65\r>".utf8), expected: .speed, policy: knownECM18, requiredSource: .can11(0x7E8)) == .payload([0x41,0x0D,0]), "stationary speed from primary only")
assertThat(multi18.push(Array("7E8 04 41 0C 0C 80\r7E9 04 41 0C FF FF\r>".utf8), expected: .rpm, policy: knownECM18, requiredSource: .can11(0x7E8)) == .payload([0x41,0x0C,0x0C,0x80]), "RPM from same confirmed source only")
assertThat(multi18.push(Array("7E9 03 41 0D 00\r>".utf8), expected: .speed, policy: knownECM18, requiredSource: .can11(0x7E8)) == .failed(.conflictingResponses), "missing primary on later request rejected")
assertThat(multi18.push(Array("410D00\r>".utf8), expected: .speed, policy: knownECM18, requiredSource: .can11(0x7E8)) == .failed(.conflictingResponses), "verified header source never downgrades to headerless")
assertThat(multi18.push(Array("410000180800\r>".utf8), expected: .supported, policy: knownECM18) == .failed(.conflictingResponses), "explicit Prius mode requires CAN header even on first request")
assertThat(multi18.push(Array("410000180800\r>".utf8), expected: .supported) == .payload([0x41,0,0,0x18,8,0]) && multi18.source == .headerFree, "generic single headerless path remains distinct and unknown")
assertThat(multi18.push(Array("7E8 03 41 0D 00\r>".utf8), expected: .speed, policy: knownECM18, requiredSource: .headerFree) == .failed(.conflictingResponses), "headerless start cannot silently promote to verified primary")
assertThat(multi18.push(Array("7E8 06 41 00 00 ".utf8), expected: .supported, policy: knownECM18) == .waiting, "fragmented primary/secondary waits for entire prompt")
assertThat(multi18.push(Array("18 08 00\r7E9 06 41 ".utf8), expected: .supported, policy: knownECM18) == .waiting, "second fragment no prompt")
assertThat(multi18.push(Array("00 FF FF FF FF\r>".utf8), expected: .supported, policy: knownECM18) == .payload([0x41,0,0,0x18,8,0]) && multi18.lastDiagnostic?.fragmentCount == 3, "three fragmented two-responder capture with coherent primary selected")


var hold19 = OBDParkedHold()
assertThat(!hold19.begin(verifiedECM: false, parked: true, now: 1), "hold requires verified ECM")
assertThat(!hold19.begin(verifiedECM: true, parked: false, now: 1), "hold requires parked action")
assertThat(hold19.begin(verifiedECM: true, parked: true, now: 1), "explicit verified parked hold starts")
assertThat(!hold19.begin(verifiedECM: true, parked: true, now: 2), "hold cannot extend itself")
assertThat(!hold19.registerRequest(now: 1), "first request waits for settled prior prompt")
assertThat(hold19.registerRequest(now: 1.5), "first bounded request")
assertThat(!hold19.registerRequest(now: 2), "hold independently enforces slow spacing")
assertThat(!hold19.expired(now: 120.9) && hold19.expired(now: 121), "hold expires after exactly 120 seconds")
hold19.requestSurvey()
assertThat(!hold19.registerRequest(now: 2), "no new hold request once survey requested")
assertThat(!hold19.readyForSurvey(pendingPID: true, pendingACK: false), "pending reply fences survey transition")
assertThat(!hold19.readyForSurvey(pendingPID: false, pendingACK: true), "pending ACK fences survey transition")
assertThat(hold19.readyForSurvey(pendingPID: false, pendingACK: false), "survey transition only after reply and ACK cleared")
hold19.stop()
assertThat(!hold19.active && !hold19.readyForSurvey(pendingPID: false, pendingACK: false), "stop is terminal without new explicit action")
assertThat(hold19.begin(verifiedECM: true, parked: true, now: 5), "separate explicit test hold")
for i in 0..<24 { assertThat(hold19.registerRequest(now: 5.5 + Double(i) * 5), "bounded request registration") }
assertThat(!hold19.registerRequest(now: 125), "absolute duration and count bound")
var planner19 = OBDReadPlanner()
planner19.startParkedHold(verifiedTransport: false, verifiedSpeed: true)
assertThat(!planner19.active, "invalid transport cannot start hold")
planner19.startParkedHold(verifiedTransport: true, verifiedSpeed: false)
assertThat(!planner19.active, "unsupported speed cannot start hold")
planner19.startParkedHold(verifiedTransport: true, verifiedSpeed: true)
assertThat(planner19.tick(monotonic: 1, epoch: 100) == .speed, "hold only sends known speed, no new capability or adapter command")
assertThat(planner19.tick(monotonic: 1.5, epoch: 100.5) == nil, "single outstanding hold request")
assertThat(planner19.receive(payload: [0x41,0x0D,0], monotonic: 1.5, epoch: 100.5)?.value == 0, "parked zero speed confirmed")
assertThat(planner19.tick(monotonic: 5.9, epoch: 104.9) == nil, "hold spacing at least five seconds")
assertThat(planner19.tick(monotonic: 6, epoch: 105) == .speed, "next slow known speed request")
assertThat(planner19.tick(monotonic: 8, epoch: 107) == nil && !planner19.active, "hold timeout fail closed without retries")
planner19.start(verifiedTransport: true, userSessionActive: true)
assertThat(planner19.tick(monotonic: 10, epoch: 109) == .supported, "survey restores capability-first planner")
assertThat(OBDParkedHold.sampleAge(now: 100, last: 95) == 5, "fresh sample age from monotonic timestamp")
assertThat(OBDParkedHold.sampleAge(now: 100, last: 101) == nil, "invalid future sample age rejected")
assertThat(OBDParkedHold.sampleAge(now: 100, last: nil) == nil, "no sample never advertised fresh")


// v1.9 explicit header-display experiment: independent, no payload selection or union.
let gen23 = UUID(), stale23 = UUID()
var gate23 = ELMHeaderGate()
func bytes23(_ s: String) -> [UInt8] { Array(s.utf8) }
assertThat(!gate23.begin(.baseline, parked: false, generation: gen23, now: 0), "headers experiment not admitted while unconfirmed parked")
assertThat(gate23.begin(.baseline, parked: true, generation: gen23, now: 1), "explicit baseline")
assertThat(!gate23.begin(.enable, parked: true, generation: gen23, now: 1.1), "one outstanding header command")
assertThat(gate23.push(bytes23("0100\r41 00 BE 1F A8 13\r"), generation: gen23, now: 1.1) == .waiting, "fragmented conflict baseline")
assertThat(gate23.push(bytes23("41 00 18 08 00 00\r>"), generation: gen23, now: 1.2) == .waiting, "baseline prompt alone insufficient")
assertThat(gate23.ack(generation: gen23, success: true, now: 1.3) == .accepted(.baseline), "pure conflicting headerless baseline acknowledged, no bitmap returned")
assertThat(gate23.begin(.enable, parked: true, generation: gen23, now: 2), "H1 gate")
assertThat(gate23.ack(generation: gen23, success: true, now: 2.1) == .waiting, "H1 ACK alone insufficient")
assertThat(gate23.push(bytes23("AT H1\rO"), generation: gen23, now: 2.2) == .waiting, "fragmented H1")
assertThat(gate23.push(bytes23("K\r>"), generation: gen23, now: 2.3) == .accepted(.enable), "exact H1 prompt and ACK")
assertThat(gate23.begin(.restore, parked: true, generation: gen23, now: 3), "H0 separate parked command")
assertThat(gate23.push(bytes23("OK\r>"), generation: gen23, now: 3.1) == .waiting, "H0 reply staged until ACK")
assertThat(gate23.push(bytes23(" \r"), generation: gen23, now: 3.2) == .waiting, "bounded trailing whitespace")
assertThat(gate23.ack(generation: gen23, success: true, now: 3.3) == .accepted(.restore), "H0 ACK precisely confirmed")
for bad in ["41 00 BE 1F A8 13\r>", "41 00 BE 1F A8 13\r41 00 BE 1F A8 13\r>",
            "4100BE1FA813\r7E906410018080000\r>", "4100BE1FA813\r410018080000\r7E8064100BE1FA813\r>",
            "4100BE1FA813\r410018080000\rNO DATA\r>", "4100BE1FA813\r410D18080000\r>",
            "4100BE1FA813\r41001808000\r>", "4100BE1FA813\r410018080000\r>>",
            "4100BE1FA813\r410018080000\r>noise", "4100BE1FA813\r410018080000\r0100\r>"] {
    assertThat(gate23.begin(.baseline, parked: true, generation: gen23, now: 4), "baseline negative begin")
    assertThat(gate23.push(bytes23(bad), generation: gen23, now: 4.1) == .failed && !gate23.active, "bad baseline fails closed")
}
for bad in ["?\r>", "ERROR\r>", "OK\rOK\r>", "OK\r>>", "AT H0\rOK\r>", "OK\r>reply", "OK\rNO DATA\r>", "7E8 03 41 0D 00\r>"] {
    assertThat(gate23.begin(.enable, parked: true, generation: gen23, now: 5), "H1 negative begin")
    assertThat(gate23.push(bytes23(bad), generation: gen23, now: 5.2) == .failed && !gate23.active, "not exact H1 OK prompt")
}
assertThat(gate23.begin(.enable, parked: true, generation: gen23, now: 6), "enable stale generation begin")
assertThat(gate23.ack(generation: stale23, success: true, now: 6.1) == .failed, "stale ACK rejected")
assertThat(gate23.begin(.restore, parked: true, generation: gen23, now: 7), "restore timeout begin")
assertThat(gate23.ack(generation: gen23, success: true, now: 9) == .failed, "H0 late ACK not restoration proof")
assertThat(gate23.begin(.enable, parked: true, generation: gen23, now: 10), "negative ACK begin")
assertThat(gate23.push(bytes23("OK\r>"), generation: gen23, now: 10.1) == .waiting, "staged OK")
assertThat(gate23.ack(generation: gen23, success: false, now: 10.2) == .failed, "negative ACK no setting proof")
assertThat(gate23.begin(.restore, parked: true, generation: gen23, now: 11), "duplicate prompt test")
assertThat(gate23.push(bytes23("OK\r>"), generation: gen23, now: 11.1) == .waiting, "H0 awaiting ACK")
assertThat(gate23.push(bytes23(">"), generation: gen23, now: 11.2) == .failed, "second prompt rejected")
assertThat(gate23.begin(.baseline, parked: true, generation: gen23, now: 12), "bounded baseline")
assertThat(gate23.push([UInt8](repeating: 65, count: 257), generation: gen23, now: 12.1) == .failed, "overflow rejected")
assertThat(gate23.begin(.baseline, parked: true, generation: gen23, now: 13), "no retry after disconnect")
gate23.stop()
assertThat(gate23.ack(generation: gen23, success: true, now: 13.1) == .failed, "disconnect cannot confirm")
assertThat(ELMHeaderRequest.enable.rawValue == "AT H1\r" && ELMHeaderRequest.restore.rawValue == "AT H0\r" && ELMHeaderRequest.baseline.rawValue == "0100\r", "only three experimental typed commands")


// Synthetic private-photo contract fixtures; never contact a server or read photos.
func photoFails(_ block: () throws -> Void) -> Bool { do { try block(); return false } catch { return true } }
let photoEndpoint20 = try! PhotoSubmission.endpoint("https://example.invalid/asphalt-survey/")
assertThat(photoEndpoint20.absoluteString == "https://example.invalid/asphalt-survey/v1/photos", "HTTPS prefix preserved")
for bad in ["http://example.invalid", "https://user:pass@example.invalid", "https://example.invalid/?x=secret", "https://example.invalid/#f", "https://example.invalid/a/../b", "https://example.invalid/a%2Fb"] {
    assertThat(photoFails { _ = try PhotoSubmission.endpoint(bad) }, "invalid endpoint rejected")
}
assertThat(PhotoSubmission.validCell("cell-001") && PhotoSubmission.validCell("cell-375"), "known cell range")
assertThat(!PhotoSubmission.validCell("cell-000") && !PhotoSubmission.validCell("cell-376") && !PhotoSubmission.validCell("cell-1"), "invalid tile rejected")
assertThat(PhotoPoint(lat: 50, lon: 12, accuracy_m: nil).valid, "manual position has no fake accuracy")
assertThat(!PhotoPoint(lat: 91, lon: 12, accuracy_m: nil).valid && !PhotoPoint(lat: 50, lon: 12, accuracy_m: -1).valid, "invalid position rejected")
assertThat(PhotoSubmission.tokenValid(String(repeating: "a", count: 32)) && !PhotoSubmission.tokenValid("bad\nheader"), "bounded bearer tokens")
let jpeg20 = Data([0xff,0xd8,0xff,0xe1,0x00,0x05,1,2,3,0xff,0xe2,0x00,0x04,8,9,0xff,0xfe,0x00,0x04,10,11,0xff,0xda,0x00,0x02,0x11,0xff,0x00,0x22,0xff,0xd0,0x33,0xff,0xd9])
let clean20 = try! PhotoJPEG.withoutMetadata(jpeg20)
assertThat(clean20 == Data([0xff,0xd8,0xff,0xda,0x00,0x02,0x11,0xff,0x00,0x22,0xff,0xd0,0x33,0xff,0xd9]), "strip metadata, preserve stuffed and restart scan data")
assertThat(photoFails { _ = try PhotoJPEG.withoutMetadata(jpeg20 + Data([1])) }, "reject trailing data")
assertThat(photoFails { _ = try PhotoJPEG.withoutMetadata(Data([0xff,0xd8,0xff,0xd9])) }, "reject missing scan")
assertThat(photoFails { _ = try PhotoJPEG.withoutMetadata(Data([0xff,0xd8,0xff,0xe1,0xff,0xff,0xff,0xd9])) }, "reject malformed segment")
let photoUUID20 = UUID(uuidString: "01234567-89ab-cdef-0123-456789abcdef")!
assertThat(photoFails { _ = try PhotoSubmission.make(jpeg: clean20, category: .facade, comment: "", point: nil, cell: nil, building: nil, consent: false, privacyConfirmed: true) }, "explicit consent required")
assertThat(photoFails { _ = try PhotoSubmission.make(jpeg: clean20, category: .facade, comment: "", point: nil, cell: nil, building: nil, consent: true, privacyConfirmed: false) }, "privacy confirmation required")
let submission20 = try! PhotoSubmission.make(jpeg: clean20, category: .facade, comment: "synthetic", point: nil, cell: "cell-267", building: nil, consent: true, privacyConfirmed: true, id: photoUUID20)
let shot20 = try! PhotoSubmission.make(jpeg: clean20, category: .facade, comment: "", point: nil, cell: nil, building: nil, consent: true, privacyConfirmed: true, shot: .front, bearing: 90)
assertThat(shot20.shot_type == .front && shot20.view_direction_deg == 90, "explicit guided shot and direction")
assertThat(photoFails { _ = try PhotoSubmission.make(jpeg: clean20, category: .facade, comment: "", point: nil, cell: nil, building: nil, consent: true, privacyConfirmed: true, shot: .front, bearing: 360) }, "invalid bearing rejected")
let pending20 = try! PendingPhoto.make(submission20, endpoint: photoEndpoint20)
let replay20 = try! JSONDecoder().decode(PendingPhoto.self, from: JSONEncoder().encode(pending20))
assertThat(replay20.body == pending20.body && replay20.id == pending20.id && replay20.photoSHA == pending20.photoSHA, "offline retries preserve exact body/UUID/hash")
let body20 = try! JSONSerialization.jsonObject(with: pending20.body) as! [String: Any]
assertThat(Set(body20.keys) == Set(["submission_id","jpeg_b64","sha256","category","comment","cell_id"]), "optional location omitted without consent")
assertThat((body20["submission_id"] as? String) == photoUUID20.uuidString.lowercased(), "canonical lowercase UUID")
assertThat((body20["sha256"] as? String) == PhotoSubmission.digest(clean20), "hash exact JPEG bytes")
let request20 = try! pending20.request(token: String(repeating: "a", count: 32))
assertThat(request20.httpMethod == "POST" && request20.httpBody == pending20.body && request20.value(forHTTPHeaderField: "Content-Type") == "application/json", "exact JSON POST body")
let ack20 = try! JSONSerialization.data(withJSONObject: ["submission_id": pending20.id, "status": "quarantined", "sha256": pending20.photoSHA])
assertThat(!photoFails { try PhotoAcknowledgement.verify(ack20, httpStatus: 201, expectedID: pending20.id, expectedSHA: pending20.photoSHA) }, "new quarantine ACK")
assertThat(!photoFails { try PhotoAcknowledgement.verify(ack20, httpStatus: 200, expectedID: pending20.id, expectedSHA: pending20.photoSHA) }, "idempotent quarantine ACK")
for code in [202,301,401,403,409,410,500] {
    assertThat(photoFails { try PhotoAcknowledgement.verify(ack20, httpStatus: code, expectedID: pending20.id, expectedSHA: pending20.photoSHA) }, "nonaccepted response retains queue")
}
assertThat(photoFails { try PhotoAcknowledgement.verify(ack20, httpStatus: 201, expectedID: "different", expectedSHA: pending20.photoSHA) }, "foreign UUID rejected")
assertThat(photoFails { try PhotoAcknowledgement.verify(ack20, httpStatus: 201, expectedID: pending20.id, expectedSHA: "different") }, "foreign JPEG hash rejected")
assertThat(photoFails { try PhotoAcknowledgement.verify(Data("{}".utf8), httpStatus: 201, expectedID: pending20.id, expectedSHA: pending20.photoSHA) }, "malformed ACK rejected")


// v2.1 private enrollment and completed drive contract, synthetic only.
let linkToken21 = String(repeating: "a", count: 32)
let link21 = URL(string: "asphalt-survey://enroll#endpoint=https%3A%2F%2Fexample.invalid%2Fasphalt-survey%2F&token=" + linkToken21)!
let enrollment21 = try! PhotoEnrollment.parse(link21)
assertThat(enrollment21.endpoint.absoluteString == "https://example.invalid/asphalt-survey/v1/photos" && enrollment21.token == linkToken21, "local fragment enrollment exact")
for bad in [
    "https://example.invalid/enroll#endpoint=https%3A%2F%2Fexample.invalid&token="+linkToken21,
    "asphalt-survey://enroll?endpoint=https%3A%2F%2Fexample.invalid&token="+linkToken21,
    "asphalt-survey://enroll#endpoint=http%3A%2F%2Fexample.invalid&token="+linkToken21,
    "asphalt-survey://enroll#endpoint=https%3A%2F%2Fexample.invalid&token="+linkToken21+"&token="+linkToken21,
    "asphalt-survey://other#endpoint=https%3A%2F%2Fexample.invalid&token="+linkToken21,
    "asphalt-survey://enroll#endpoint=https%3A%2F%2Fexample.invalid&token=short",
    "asphalt-survey://enroll#endpoint=https%3A%2F%2Fexample.invalid&token="+linkToken21+"&extra=x"
] { assertThat(photoFails { _ = try PhotoEnrollment.parse(URL(string: bad)!) }, "bad enrollment rejected") }
let csvHash21 = String(repeating: "b", count: 64)
let zipHash21 = String(repeating: "c", count: 64)
let csvName21 = "RoadSurvey-20260101-010101-abcdef12.csv"
let id21 = DriveContract.recordingID(filename: csvName21, originalSHA: csvHash21)
assertThat(UUID(uuidString: id21)?.uuidString.lowercased() == id21, "canonical stable recording ID")
assertThat(id21 == DriveContract.recordingID(filename: csvName21, originalSHA: csvHash21), "same recording ID retry")
assertThat(id21 != DriveContract.recordingID(filename: csvName21, originalSHA: zipHash21), "different source hash changes recording ID")
let driveReq21 = try! DriveContract.request(base: enrollment21.base, token: linkToken21, id: id21, sha: zipHash21, bytes: 1024)
assertThat(driveReq21.url?.absoluteString == "https://example.invalid/asphalt-survey/v1/drives", "drive route preserves prefix")
assertThat(driveReq21.httpMethod == "POST" && driveReq21.value(forHTTPHeaderField: "Content-Type") == "application/zip", "raw ZIP upload contract")
assertThat(driveReq21.value(forHTTPHeaderField: "X-Survey-Recording-Id") == id21 && driveReq21.value(forHTTPHeaderField: "X-Survey-SHA256") == zipHash21, "exact id and ZIP hash headers")
assertThat(photoFails { _ = try DriveContract.request(base: enrollment21.base, token: linkToken21, id: id21, sha: zipHash21, bytes: DriveContract.maxZIP+1) }, "oversized ZIP rejected")
let driveAck21 = try! JSONSerialization.data(withJSONObject: ["recording_id":id21, "sha256":zipHash21, "status":"quarantined"])
let archiveAck21 = try! JSONSerialization.data(withJSONObject: ["recording_id":id21, "sha256":zipHash21, "status":"archived"])
assertThat(!photoFails { try DriveContract.verify(driveAck21, httpStatus: 201, id: id21, sha: zipHash21) }, "exact new drive ACK")
assertThat(!photoFails { try DriveContract.verify(driveAck21, httpStatus: 200, id: id21, sha: zipHash21) }, "exact duplicate drive ACK")
assertThat(!photoFails { try DriveContract.verify(archiveAck21, httpStatus: 200, id: id21, sha: zipHash21) }, "exact already archived drive ACK")
assertThat(photoFails { try DriveContract.verify(archiveAck21, httpStatus: 201, id: id21, sha: zipHash21) }, "new archived ACK rejected")
for code in [202,301,401,409,410,413,429,500] {
    assertThat(photoFails { try DriveContract.verify(driveAck21, httpStatus: code, id: id21, sha: zipHash21) }, "failed drive ACK cannot trigger cleanup")
}
assertThat(photoFails { try DriveContract.verify(driveAck21, httpStatus: 200, id: id21, sha: csvHash21) }, "wrong ZIP hash rejected")
assertThat(photoFails { try DriveContract.verify(driveAck21, httpStatus: 200, id: "different", sha: zipHash21) }, "wrong recording ID rejected")

assertThat(DriveContract.canCleanup(durableReceipt: true, requested: true, appOwned: true, id: id21, filename: csvName21, expectedSHA: csvHash21, actualSHA: csvHash21), "exact durable accepted source eligible for cleanup")
assertThat(!DriveContract.canCleanup(durableReceipt: false, requested: true, appOwned: true, id: id21, filename: csvName21, expectedSHA: csvHash21, actualSHA: csvHash21), "no cleanup without durable receipt")
assertThat(!DriveContract.canCleanup(durableReceipt: true, requested: false, appOwned: true, id: id21, filename: csvName21, expectedSHA: csvHash21, actualSHA: csvHash21), "retention choice holds source")
assertThat(!DriveContract.canCleanup(durableReceipt: true, requested: true, appOwned: false, id: id21, filename: csvName21, expectedSHA: csvHash21, actualSHA: csvHash21), "arbitrary file excluded")
assertThat(!DriveContract.canCleanup(durableReceipt: true, requested: true, appOwned: true, id: id21, filename: csvName21, expectedSHA: csvHash21, actualSHA: zipHash21), "changed source cannot be deleted")
assertThat(!DriveContract.canCleanup(durableReceipt: true, requested: true, appOwned: true, id: "different", filename: csvName21, expectedSHA: csvHash21, actualSHA: csvHash21), "foreign recording ID cannot be deleted")

print("\(count) Swift math/CSV/OBD/ZIP/catalog/ECU/ECM/parked hold assertions passed (including header experiment and private photo, enrollment and completed drive contracts)")
