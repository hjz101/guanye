import Foundation

/// Lightweight offline NOAA solar sunrise/sunset calculator (no CoreLocation permission required).
/// Estimates solar longitude from the active system `TimeZone` offset and computes local civil
/// sunrise/sunset minutes from midnight for any date.
enum SolarTimeCalculator {

    struct SolarWindow: Sendable {
        let sunriseMinutes: Int
        let sunsetMinutes: Int

        var formattedRange: String {
            "\(format(sunriseMinutes)) – \(format(sunsetMinutes))"
        }

        private func format(_ totalMinutes: Int) -> String {
            let clamped = min(max(totalMinutes, 0), 1439)
            return String(format: "%02d:%02d", clamped / 60, clamped % 60)
        }
    }

    /// Computes approximate sunrise and sunset minutes from midnight for `date` in `timeZone`.
    /// Defaults to 31.2°N (East Asia / mid-northern latitude) with longitude derived from `timeZone.secondsFromGMT()`.
    static func solarWindow(
        for date: Date = .now,
        latitudeDegrees: Double = 31.23,
        timeZone: TimeZone = .current,
        calendar: Calendar = .current
    ) -> SolarWindow {
        var cal = calendar
        cal.timeZone = timeZone
        let dayOfYear = Double(cal.ordinality(of: .day, in: .year, for: date) ?? 172)
        let tzHours = Double(timeZone.secondsFromGMT(for: date)) / 3600.0
        let longitudeDegrees = tzHours * 15.0

        // Fractional year in radians
        let gamma = 2.0 * .pi / 365.0 * (dayOfYear - 1.0)
        // Equation of time (minutes)
        let eqTime = 229.18 * (
            0.000075
            + 0.001868 * cos(gamma)
            - 0.032077 * sin(gamma)
            - 0.014615 * cos(2 * gamma)
            - 0.040849 * sin(2 * gamma)
        )
        // Solar declination angle (radians)
        let decl = 0.006918
            - 0.399912 * cos(gamma)
            + 0.070257 * sin(gamma)
            - 0.006758 * cos(2 * gamma)
            + 0.000907 * sin(2 * gamma)
            - 0.002697 * cos(3 * gamma)
            + 0.00148 * sin(3 * gamma)

        let latRad = latitudeDegrees * .pi / 180.0
        let zenithRad = 90.833 * .pi / 180.0
        let cosHA = (cos(zenithRad) / (cos(latRad) * cos(decl))) - tan(latRad) * tan(decl)
        let clampedCosHA = min(max(cosHA, -0.999), 0.999)
        let haDeg = acos(clampedCosHA) * 180.0 / .pi

        let solarNoonMin = 720.0 - 4.0 * longitudeDegrees - eqTime + tzHours * 60.0
        let sunrise = Int((solarNoonMin - haDeg * 4.0).rounded())
        let sunset = Int((solarNoonMin + haDeg * 4.0).rounded())

        return SolarWindow(
            sunriseMinutes: min(max(sunrise, 240), 540),
            sunsetMinutes: min(max(sunset, 960), 1320)
        )
    }

    static func isNight(at date: Date = .now, timeZone: TimeZone = .current, calendar: Calendar = .current) -> Bool {
        var cal = calendar
        cal.timeZone = timeZone
        let comps = cal.dateComponents([.hour, .minute], from: date)
        let nowMin = (comps.hour ?? 12) * 60 + (comps.minute ?? 0)
        let window = solarWindow(for: date, timeZone: timeZone, calendar: cal)
        return nowMin < window.sunriseMinutes || nowMin >= window.sunsetMinutes
    }
}
