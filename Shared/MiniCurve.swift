import SwiftUI

/// A day's 15-minute curve over the full 24 hours, so tiles line up by time of day.
/// Gaps break the line.
struct MiniCurve: Shape {
    let slots: [GlucoseReading]
    let start: Date
    let low: Double
    let high: Double

    static let floor = 40.0
    static let ceiling = 300.0

    static func y(_ mgdl: Double, low: Double, high: Double, in height: CGFloat) -> CGFloat {
        let v = min(max(mgdl, floor), ceiling)
        return height * (1 - (v - floor) / (ceiling - floor))
    }

    func path(in rect: CGRect) -> Path {
        var path = Path()
        for segment in ReadingGaps.segments(slots) {
            for (i, r) in segment.enumerated() {
                let x = rect.minX + rect.width * min(max(r.date.timeIntervalSince(start) / 86_400, 0), 1)
                let p = CGPoint(x: x, y: rect.minY + Self.y(r.mgdl, low: low, high: high, in: rect.height))
                if i == 0 { path.move(to: p) } else { path.addLine(to: p) }
            }
        }
        return path
    }
}

extension WeekMosaic.Grade {
    var color: Color {
        let theme = ColorTheme.current
        switch self {
        case .good: return theme.inRange
        case .fair: return theme.high
        case .poor: return theme.low
        case .none: return .gray
        }
    }
}
