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

print("\(count) Swift math/CSV/OBD/ZIP/catalog assertions passed")
