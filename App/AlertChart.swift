import SwiftUI
import Charts
import WatchKit
import UserNotifications

/// Long look for glucose alerts: the alert text over the last two hours and
/// where it's heading. The actions (snooze, treated) stay below it.
final class GlucoseNotificationController: WKUserNotificationHostingController<AlertChartView> {
    private var title = ""
    private var message = ""
    private var kind: GlucoseAlert?

    override var body: AlertChartView {
        AlertChartView(title: title, message: message,
                       snapshot: ReadingCache.load()?.applyingUserTargets(),
                       history: HistoryStore.load(), unit: AppGroup.unit, kind: kind)
    }

    override func didReceive(_ notification: UNNotification) {
        title = notification.request.content.title
        message = notification.request.content.body
        // Glucose alerts carry their kind; recheck reminders don't and stay plain.
        kind = (notification.request.content.userInfo["alert"] as? String).flatMap(GlucoseAlert.init(rawValue:))
    }
}

struct AlertChartView: View {
    let title: String
    let message: String
    let snapshot: GlucoseSnapshot?
    let history: [GlucoseReading]
    let unit: GlucoseUnit
    var kind: GlucoseAlert? = nil
    var now: Date = .now
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    static let window: TimeInterval = 2 * 3600

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            if let kind, let snapshot {
                header(kind, snapshot)
            } else {
                Text(title)
                    .font(.system(size: 15, weight: .bold, design: .rounded))
                    .foregroundStyle(snapshot.map { GlucoseRange($0.current.mgdl, low: $0.targetLow, high: $0.targetHigh).color } ?? .white)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let snapshot {
                chart(snapshot)
            }
            if !message.isEmpty {
                Text(message)
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(kind == nil ? 0 : 8)
        .background {
            if let kind {
                AlertGlow(color: kind.color, breathing: !reduceMotion)
            }
        }
    }

    /// What kind of alert, then the value large, so it reads at a glance.
    private func header(_ kind: GlucoseAlert, _ s: GlucoseSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Label(kind.name.uppercased(with: .current), systemImage: kind.symbol)
                .font(.system(size: 12, weight: .black, design: .rounded))
                .foregroundStyle(.white)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(unit.format(s.current.mgdl))
                    .font(.system(size: 44, weight: .black, design: .rounded))
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
                Image(systemName: "arrow.right")
                    .font(.system(size: 22, weight: .black))
                    .rotationEffect(s.current.trend.angle)
                Text(unit.label)
                    .font(.system(size: 11, weight: .semibold, design: .rounded))
                    .foregroundStyle(.white.opacity(0.75))
                    .lineLimit(1)
                    .fixedSize()
            }
            .foregroundStyle(.white)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
    }

    @ViewBuilder
    private func chart(_ s: GlucoseSnapshot) -> some View {
        let since = s.current.date.addingTimeInterval(-Self.window)
        var byMinute: [Int: GlucoseReading] = [:]
        let _ = (history + s.allReadings).filter { $0.date >= since }.forEach { byMinute[Int($0.date.timeIntervalSince1970 / 60)] = $0 }
        let points = byMinute.values.sorted { $0.date < $1.date }
        let forecast = Forecast.path(current: s.current, recent: Array(points.suffix(30)), now: now) ?? []
        let low = unit.convert(s.targetLow), high = unit.convert(s.targetHigh)
        let values = (points.map(\.mgdl) + forecast.map(\.mgdl)).map { unit.convert($0) }
        let pad = unit == .mgdl ? 12.0 : 0.7
        let floor = min(values.min() ?? low, low) - pad
        let ceiling = max(values.max() ?? high, high) + pad
        let ahead = forecast.last.map { GlucoseRange($0.mgdl, low: s.targetLow, high: s.targetHigh).color } ?? .white
        let tint = GlucoseRange(s.current.mgdl, low: s.targetLow, high: s.targetHigh).color

        Chart {
            RectangleMark(yStart: .value("Low", low), yEnd: .value("High", high))
                .foregroundStyle(GlucoseRange.inRange.color.opacity(0.14))
            RuleMark(y: .value("Low", low))
                .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3]))
                .foregroundStyle(GlucoseRange.low.color.opacity(0.7))
            ForEach(Array(ReadingGaps.segments(points).enumerated()), id: \.offset) { i, segment in
                let gradient = rangeGradient(segment.map { unit.convert($0.mgdl) }, low: low, high: high)
                ForEach(segment, id: \.date) { r in
                    LineMark(x: .value("Time", r.date), y: .value("Glucose", unit.convert(r.mgdl)),
                             series: .value("Series", "line \(i)"))
                        .interpolationMethod(.catmullRom)
                        .lineStyle(StrokeStyle(lineWidth: 2.5, lineCap: .round))
                        .foregroundStyle(gradient)
                }
            }
            ForEach(forecast, id: \.date) { p in
                AreaMark(x: .value("Time", p.date),
                         yStart: .value("Forecast low", max(unit.convert(p.low), floor)),
                         yEnd: .value("Forecast high", min(unit.convert(p.high), ceiling)),
                         series: .value("Series", "band"))
                    .foregroundStyle(ahead.opacity(0.25))
                LineMark(x: .value("Time", p.date), y: .value("Glucose", unit.convert(p.mgdl)),
                         series: .value("Series", "forecast"))
                    .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round, dash: [2, 4]))
                    .foregroundStyle(ahead)
            }
            PointMark(x: .value("Time", s.current.date), y: .value("Glucose", unit.convert(s.current.mgdl)))
                .symbolSize(60)
                .foregroundStyle(.white)
                .annotation(position: .top, spacing: 2) {
                    Text(unit.format(s.current.mgdl))
                        .font(.system(size: 11, weight: .bold, design: .rounded))
                        .foregroundStyle(tint)
                }
        }
        .chartXScale(domain: since...(forecast.last?.date ?? s.current.date).addingTimeInterval(60))
        .chartYScale(domain: floor...ceiling)
        .chartXAxis {
            AxisMarks(values: .stride(by: .hour)) { _ in
                AxisGridLine().foregroundStyle(.white.opacity(0.08))
                AxisValueLabel(format: .dateTime.hour()).font(.system(size: 9))
            }
        }
        .chartYAxis {
            AxisMarks(position: .trailing, values: .automatic(desiredCount: 3)) { _ in
                AxisValueLabel().font(.system(size: 9))
            }
        }
        .frame(height: 90)
        .accessibilityHidden(true) // The title already says the reading and trend.
    }
}

extension GlucoseAlert {
    /// Lows and falls in the low colour, rises and highs in the high colour.
    var color: Color {
        switch self {
        case .urgentLow: return Color(red: 1.0, green: 0.18, blue: 0.22)
        case .low, .predictedLow, .fallingFast: return GlucoseRange.low.color
        case .high, .predictedHigh, .risingFast: return GlucoseRange.high.color
        }
    }

    var symbol: String {
        switch self {
        case .urgentLow: return "exclamationmark.triangle.fill"
        case .low: return "arrow.down.circle.fill"
        case .predictedLow: return "clock.fill"
        case .high: return "arrow.up.circle.fill"
        case .predictedHigh: return "clock.fill"
        case .fallingFast: return "arrow.down.right"
        case .risingFast: return "arrow.up.right"
        }
    }
}

/// The alert's colour washing down from the top, breathing slowly.
private struct AlertGlow: View {
    let color: Color
    let breathing: Bool

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 16)
        let fill = shape.fill(LinearGradient(colors: [color.opacity(0.75), color.opacity(0.12)],
                                             startPoint: .top, endPoint: .bottom))
        if breathing {
            fill.phaseAnimator([0.7, 1.0]) { view, phase in
                view.opacity(phase)
            } animation: { _ in .easeInOut(duration: 1.4) }
        } else {
            fill
        }
    }
}
