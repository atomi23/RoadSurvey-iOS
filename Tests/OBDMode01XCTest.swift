import XCTest

// Native XCTest source; matching pure checks also run in Tests/main.swift.
final class OBDMode01XCTest: XCTestCase {
    func testUnverifiedTransportProducesNoRequest() {
        var planner = OBDReadPlanner()
        planner.start(verifiedTransport: false, userSessionActive: true)
        XCTAssertNil(planner.tick(monotonic: 1, epoch: 100))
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
}
