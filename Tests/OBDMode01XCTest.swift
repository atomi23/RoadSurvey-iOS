import Foundation
import XCTest

// Native XCTest source; matching pure checks also run in Tests/main.swift.
final class OBDMode01XCTest: XCTestCase {
    func testUnverifiedTransportProducesNoRequest() {
        var planner = OBDReadPlanner()
        planner.start(verifiedTransport: false, userSessionActive: true)
        XCTAssertNil(planner.tick(monotonic: 1, epoch: 100))
    }
    func testFragmentedELMResponse() {
        var parser = ELMReplyParser()
        XCTAssertEqual(parser.push(Array("010D\r41 0".utf8), expected: .speed), .waiting)
        XCTAssertEqual(parser.push(Array("D 32\r>".utf8), expected: .speed), .payload([0x41, 0x0D, 50]))
        XCTAssertEqual(parser.push(Array("410D32\r410D33\r>".utf8), expected: .speed), .failed(.conflictingResponses))
        XCTAssertEqual(parser.push(Array("NO DATA\r>".utf8), expected: .speed), .failed(.adapterError))
    }
    func testResponseBeforeWriteAckAndError() {
        let generation = UUID()
        let reading = OBDReading(pid: .speed, requestedEpoch: 100, receivedEpoch: 100.1,
                                 receivedUptime: 1.1, raw: "410D32", value: 50, quality: "mode01_decoded")
        var gate = OBDDeliveryGate()
        XCTAssertTrue(gate.begin(generation: generation, pid: .speed, sentAt: 1))
        if case .waiting = gate.stage(generation: generation, reading: reading) {} else { XCTFail("response must be staged") }
        if case .reject = gate.ack(generation: generation, success: false, now: 1.2) {} else { XCTFail("error ACK must discard") }
        XCTAssertFalse(gate.isActive)
        XCTAssertTrue(gate.begin(generation: generation, pid: .speed, sentAt: 1))
        if case .waiting = gate.stage(generation: generation, reading: reading) {} else { XCTFail("waiting for ACK") }
        XCTAssertTrue(gate.ackExpired(now: 3))
        if case .reject = gate.ack(generation: generation, success: true, now: 3) {} else { XCTFail("late ACK must discard") }
        XCTAssertTrue(gate.begin(generation: generation, pid: .speed, sentAt: 1))
        if case .waiting = gate.stage(generation: generation, reading: reading) {} else { XCTFail("waiting for ACK") }
        if case .commit(let committed) = gate.ack(generation: generation, success: true, now: 2) {
            XCTAssertEqual(committed.receivedUptime, 1.1)
            XCTAssertEqual(committed.receivedEpoch, 100.1)
        } else { XCTFail("both gates must commit") }
        XCTAssertFalse(gate.isActive)
    }
    func testCapabilityAndTimeout() {
        var planner = OBDReadPlanner()
        planner.start(verifiedTransport: true, userSessionActive: true)
        XCTAssertEqual(planner.tick(monotonic: 1, epoch: 100), .supported)
        XCTAssertNotNil(planner.receive(payload: [0x41, 0, 0, 8, 0, 0], monotonic: 1.1, epoch: 100.1))
        XCTAssertEqual(planner.tick(monotonic: 1.5, epoch: 100.5), .speed)
        XCTAssertNil(planner.tick(monotonic: 3.5, epoch: 102.5))
        XCTAssertFalse(planner.active)
    }
    func testDocumentedHeaderOnSingleFramesAndSanitizedFailure() {
        var p = ELMReplyParser()
        XCTAssertEqual(p.push(Array("0100\rSEARCHING...\r7E8 06 41 00 BE 3F B8 13 00\r>".utf8), expected: .supported), .payload([0x41,0,0xBE,0x3F,0xB8,0x13]))
        XCTAssertEqual(p.source, .can11(0x7E8))
        XCTAssertEqual(p.push(Array("7E803410D00\r>".utf8), expected: .speed), .payload([0x41,0x0D,0]))
        XCTAssertEqual(p.push(Array("7E8 8 03 41 0D 00 00 00 00 00\r>".utf8), expected: .speed), .payload([0x41,0x0D,0]))
        XCTAssertEqual(p.push(Array("7E8 03 41 0D 00\r7E9 03 41 0D 00\r>".utf8), expected: .speed), .failed(.conflictingResponses))
        XCTAssertEqual(p.push(Array("7E8 04 41 0D 00\r>".utf8), expected: .speed), .failed(.malformed))
        XCTAssertEqual(p.lastDiagnostic?.shape, .canLengthMismatch)
        XCTAssertEqual(p.push(Array("7E8 03 41 0D 00 01 00 00 00\r>".utf8), expected: .speed), .failed(.malformed))
        XCTAssertEqual(p.lastDiagnostic?.shape, .canPadding)
        XCTAssertEqual(p.push(Array("PRIVATEPAYLOAD\r>".utf8), expected: .speed), .failed(.malformed))
        XCTAssertEqual(p.lastDiagnostic?.summary.contains("PRIVATEPAYLOAD"), false)
    }

}
