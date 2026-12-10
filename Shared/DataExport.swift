import Foundation

/// Raw data for a clinic or a spreadsheet. Fixed format regardless of the
/// watch's language: ISO 8601 times with the UTC offset, "." decimals, the
/// unit in the column name.
enum DataExport {
    static let header = "type,time,value,unit,note"

    static func csv(readings: [GlucoseReading], events: [LoggedEvent], from start: Date, to end: Date,
                    timeZone: TimeZone = .current) -> String {
        let time = ISO8601DateFormatter()
        time.formatOptions = [.withInternetDateTime]
        time.timeZone = timeZone

        struct Row { let date: Date; let line: String }
        var rows: [Row] = []
        var seen = Set<Int>()
        for r in readings where r.date >= start && r.date <= end {
            // One row per minute: history and the live snapshot can overlap.
            guard seen.insert(Int(r.date.timeIntervalSince1970 / 60)).inserted else { continue }
            rows.append(Row(date: r.date, line: "glucose,\(time.string(from: r.date)),\(number(r.mgdl)),mg/dL,\(r.trend.csvName)"))
        }
        for e in events where e.date >= start && e.date <= end {
            let (type, unit): (String, String) = {
                switch e.kind {
                case .meal: return (e.text == LowTreatment.eventText ? "low_treatment" : "carbs", "g")
                case .insulin: return ("insulin", "U")
                case .exercise: return ("exercise", "min")
                case .note: return ("note", "")
                }
            }()
            let note = e.text ?? ""
            rows.append(Row(date: e.date, line: "\(type),\(time.string(from: e.date)),\(e.amount.map(number) ?? ""),\(unit),\(escape(note))"))
        }
        return ([header] + rows.sorted { $0.date < $1.date }.map(\.line)).joined(separator: "\n") + "\n"
    }

    /// "glucose-2026-12-09.csv"
    static func fileName(_ kind: String, ext: String, date: Date, timeZone: TimeZone = .current) -> String {
        let day = Date.ISO8601FormatStyle(timeZone: timeZone).year().month().day()
        return "\(kind)-\(date.formatted(day)).\(ext)"
    }

    private static func number(_ v: Double) -> String {
        v.rounded() == v ? String(Int(v)) : String(format: "%.1f", locale: Locale(identifier: "en_US_POSIX"), v)
    }

    /// Quotes a field when it holds a comma, quote or line break.
    /// A leading = + - @ is prefixed with ' so spreadsheets don't run it as a formula.
    static func escape(_ s: String) -> String {
        var s = s
        if let first = s.first, "=+-@".contains(first) { s = "'" + s }
        guard s.contains(where: { $0 == "," || $0 == "\"" || $0 == "\n" || $0 == "\r" }) else { return s }
        return "\"" + s.replacingOccurrences(of: "\"", with: "\"\"") + "\""
    }
}

extension Trend {
    var csvName: String {
        switch self {
        case .fallingFast: return "falling_fast"
        case .falling: return "falling"
        case .stable: return "stable"
        case .rising: return "rising"
        case .risingFast: return "rising_fast"
        case .unknown: return ""
        }
    }
}
