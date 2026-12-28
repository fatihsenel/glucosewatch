import Foundation

/// Short "how old is this reading" text that fits under the dial on any watch:
/// "42s ago", "3m ago", "2h ago".
enum ReadingAge {
    static func short(_ seconds: TimeInterval) -> String {
        let s = max(0, Int(seconds))
        if s < 60 { return L("\(s)s ago") }
        if s < 3600 { return L("\(s / 60)m ago") }
        return L("\(s / 3600)h ago")
    }

    /// How long readings have been missing, for complications: "25m", "1h05", "2d".
    static func outage(_ seconds: TimeInterval) -> String {
        let m = max(0, Int(seconds) / 60)
        if m < 60 { return L("\(m)m") }
        if m < 24 * 60 { return L("\(m / 60)h") + String(format: "%02d", m % 60) }
        return L("\(m / (24 * 60))d")
    }
}
