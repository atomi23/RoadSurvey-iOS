import Foundation
import XCTest

// Can be compiled with RoadMath.swift in a native XCTest target independently.
// The existing build script executes corresponding pure assertions in Tests/main.swift.
final class BackgroundGapXCTest: XCTestCase {
    func testNormalIntervalDoesNotCreateGap() {
        XCTAssertNil(RoadMath.gapDuration(previous: 100, current: 100.02, threshold: 0.1))
    }
    func testSuspensionIntervalUsesActualTimestamps() {
        XCTAssertEqual(RoadMath.gapDuration(previous: 100, current: 102.5, threshold: 0.1), 2.5)
    }
    func testInvalidAndReorderedTimestampsDoNotCreateGap() {
        XCTAssertNil(RoadMath.gapDuration(previous: 100, current: 99, threshold: 0.1))
        XCTAssertNil(RoadMath.gapDuration(previous: 100, current: .nan, threshold: 0.1))
    }
    func testGpsGapThreshold() {
        XCTAssertEqual(RoadMath.gapDuration(previous: 100, current: 106, threshold: 5), 6)
    }
}