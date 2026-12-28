import Foundation

enum SurveyMode: String, CaseIterable, Identifiable {
    case console, pocket
    var id: String { rawValue }
    var title: String { self == .console ? "Mittelkonsole (fest)" : "Tasche" }
    var detail: String {
        self == .console
        ? "Telefon sicher, rutschfest und mit freier Sicht auf den Innenraum ablegen."
        : "Bewegungen des Körpers können die Messung verfälschen; geringere Aussagekraft."
    }
}

// Measured acceleration is in units of g; vertical is projected against gravity.
enum RoadMath {
    static func vertical(ax: Double, ay: Double, az: Double,
                         gx: Double, gy: Double, gz: Double) -> Double? {
        let n = sqrt(gx * gx + gy * gy + gz * gz)
        guard n.isFinite, n > 0.1, ax.isFinite, ay.isFinite, az.isFinite else { return nil }
        return -(ax * gx + ay * gy + az * gz) / n
    }

    static func gapDuration(previous: Double, current: Double, threshold: Double) -> Double? {
        guard previous.isFinite, current.isFinite, threshold.isFinite, threshold > 0 else { return nil }
        let interval = current - previous
        return interval.isFinite && interval > threshold ? interval : nil
    }
    static func approximateEpoch(sensorUptime: Double, startUptime: Double,
                                 startEpoch: Double) -> Double {
        startEpoch + sensorUptime - startUptime
    }

    static func validPosition(latitude: Double, longitude: Double, accuracy: Double) -> Bool {
        latitude.isFinite && longitude.isFinite && accuracy.isFinite &&
        (-90.0...90.0).contains(latitude) && (-180.0...180.0).contains(longitude) && accuracy >= 0
    }

    static func locationQuality(accuracy: Double) -> String {
        guard accuracy.isFinite, accuracy >= 0 else { return "invalid" }
        if accuracy <= 10 { return "good" }
        if accuracy <= 30 { return "coarse" }
        return "poor"
    }

    static func candidate(verticalG: Double, mode: SurveyMode) -> Bool {
        // Candidate only; vehicle mount, suspension and speed influence measurement.
        guard verticalG.isFinite else { return false }
        let threshold = mode == .console ? 0.30 : 0.50
        return abs(verticalG) >= threshold
    }
}

enum SurveyCSV {
    static let columns = [
        "schema", "kind", "session_id", "mode", "epoch_s", "uptime_s", "note",
        "ax_g", "ay_g", "az_g", "gravity_x_g", "gravity_y_g", "gravity_z_g",
        "rot_x_rad_s", "rot_y_rad_s", "rot_z_rad_s",
        "quat_x", "quat_y", "quat_z", "quat_w", "vertical_g", "impact_candidate",
        "latitude_deg", "longitude_deg", "altitude_m", "h_accuracy_m", "v_accuracy_m",
        "speed_m_s", "course_deg", "speed_accuracy_m_s", "course_accuracy_deg", "gps_quality",
        "obd_pid", "obd_requested_epoch_s", "obd_received_epoch_s", "obd_raw", "obd_value", "obd_unit", "obd_quality"
    ]
    static func number(_ value: Double?) -> String {
        guard let value = value, value.isFinite else { return "" }
        return String(format: "%.7f", locale: Locale(identifier: "en_US_POSIX"), value)
    }
    static func nonnegative(_ value: Double) -> String {
        value >= 0 ? number(value) : ""
    }
    static func quote(_ value: String) -> String {
        if value.contains(",") || value.contains("\n") || value.contains("\r") || value.contains("\"") {
            return "\"" + value.replacingOccurrences(of: "\"", with: "\"\"") + "\""
        }
        return value
    }
    static var header: String { columns.joined(separator: ",") }
    static func row(kind: String, session: UUID, mode: SurveyMode,
                    epoch: Double, uptime: Double?, values: [String: String] = [:]) -> String {
        var fields = values
        fields["schema"] = "2"
        fields["kind"] = kind
        fields["session_id"] = session.uuidString
        fields["mode"] = mode.rawValue
        fields["epoch_s"] = number(epoch)
        fields["uptime_s"] = number(uptime)
        return columns.map { quote(fields[$0] ?? "") }.joined(separator: ",")
    }
}
