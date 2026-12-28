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
print("\(count) Swift pure math/CSV assertions passed")
