import Foundation

/// Short "how old is this reading" text that fits under the dial on any watch:
/// "42s ago", "3m ago", "2h ago".
enum ReadingAge {
    static func short(_ seconds: TimeInterval) -> String {
        let s = max(0, Int(seconds))
        if s < 60 { return "\(s)s ago" }
        if s < 3600 { return "\(s / 60)m ago" }
        return "\(s / 3600)h ago"
    }
}
