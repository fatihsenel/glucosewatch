import SwiftUI
import WidgetKit
import XCTest

/// Draws every complication at Apple's sizes for each watch, so Tools/layout-shots
/// can show them next to the app screens. Skipped unless SHOTS_DIR is set
/// (xcodebuild passes TEST_RUNNER_SHOTS_DIR through as SHOTS_DIR).
///
/// Drawn outside a watch face, so in full colour rather than the face's tint, and
/// the corner family (curved along the bezel) isn't included.
@MainActor
final class ComplicationShots: XCTestCase {
    /// Full complication areas from Apple's Human Interface Guidelines
    /// (circular; rectangular without a title). 42 mm uses the 41 mm sizes,
    /// 46 mm and 49 mm the 45 mm ones.
    private let sizes: [(mm: String, circle: CGFloat, rect: CGSize)] = [
        ("40", 42, CGSize(width: 162, height: 69)),
        ("42", 44.5, CGSize(width: 171.5, height: 73)),
        ("44", 47, CGSize(width: 184, height: 78)),
        ("46", 50, CGSize(width: 193, height: 82)),
        ("49", 50, CGSize(width: 193, height: 82)),
    ]

    func testRenderComplications() async throws {
        guard let dir = ProcessInfo.processInfo.environment["SHOTS_DIR"] else {
            throw XCTSkip("Only for Tools/layout-shots")
        }
        let base = try await MockGlucoseService().fetchSnapshot()
        let provider = GlucoseProvider()
        let range = RangeEntry(date: .now, today: 82, goal: 70, streak: 3,
                               week: [74, 81, 65, 90, 77, 71, 82], bands: [0.04, 0.82, 0.14])
        let sensor = SensorEntry(date: .now, sensor: base.sensor)
        let mosaic = MosaicEntry(date: .now, days: sampleWeek(), low: 70, high: 180)

        // stale: no reading for 25 min (the outage age counts up); night: the red look.
        for (label, value, age) in [("normal", 120.0, 0.0), ("low", 62.0, 0), ("high", 245.0, 0),
                                    ("stale", 120.0, 25 * 60), ("night", 120.0, 0), ("following", 120.0, 0)] {
            var entry = provider.entry(at: .now.addingTimeInterval(age), snapshot: pinned(base, to: value), closeWatchEndsAt: nil)
            // following: the account follows more than one person, so the face shows whose reading it is.
            if label == "following" { entry.who = "ST" }
            // The two-person complication: the reading above, and Sam low and falling.
            if let current = entry.snapshot?.current {
                entry.people = [FollowedPerson(id: "a", name: "Alex Morgan", reading: current, low: 70, high: 180),
                                FollowedPerson(id: "b", name: "Sam Taylor",
                                               reading: GlucoseReading(mgdl: 62, trend: .falling, date: current.date),
                                               low: 70, high: 180)]
            }
            let night = label == "night"
            for size in sizes {
                let out = URL(fileURLWithPath: dir).appendingPathComponent("complications/\(size.mm)")
                try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
                let circle = CGSize(width: size.circle, height: size.circle)
                let inline = CGSize(width: size.rect.width, height: 20)
                var views: [(String, CGSize, AnyView)] = [
                    ("glucose-circular", circle, AnyView(GlucoseComplicationView(familyOverride: .accessoryCircular, entry: entry))),
                    ("glucose-rectangular", size.rect, AnyView(GlucoseComplicationView(familyOverride: .accessoryRectangular, entry: entry))),
                    ("glucose-inline", inline, AnyView(GlucoseComplicationView(familyOverride: .accessoryInline, entry: entry))),
                    ("gauge-circular", circle, AnyView(GlucoseGaugeView(familyOverride: .accessoryCircular, entry: entry))),
                    ("chart-rectangular", size.rect, AnyView(GlucoseChartView(entry: entry))),
                    ("overview-rectangular", size.rect, AnyView(GlucoseOverviewView(entry: entry))),
                    ("status-rectangular", size.rect, AnyView(GlucoseStatusView(entry: entry))),
                    ("sparkline-circular", circle, AnyView(SparklineView(entry: entry))),
                    ("forecast-circular", circle, AnyView(ForecastRingView(entry: entry))),
                    ("today-clock-circular", circle, AnyView(TodayClockView(entry: entry))),
                    ("big-number-rectangular", size.rect, AnyView(BigNumberView(familyOverride: .accessoryRectangular, entry: entry))),
                    ("big-number-circular", circle, AnyView(BigNumberView(familyOverride: .accessoryCircular, entry: entry))),
                    ("following-rectangular", size.rect, AnyView(FollowingWidgetView(entry: entry))),
                ]
                if #available(watchOS 26.0, *) {
                    let treating = label == "low"
                        ? LowTreatment.Active(startedAt: .now.addingTimeInterval(-300),
                                              recheckAt: .now.addingTimeInterval(600), eventId: nil)
                        : nil
                    let moment = MomentEntry(date: entry.date, moment: treating != nil ? .treatment : nil,
                                             snapshot: entry.snapshot, unit: entry.unit, minutesToLow: nil,
                                             treatment: treating, meal: nil)
                    views.append(("moment-stack", CGSize(width: size.rect.width, height: size.rect.height + 8),
                                  AnyView(MomentView(entry: moment).padding(6)
                                    .background(LinearGradient(colors: [(entry.snapshot?.widgetColor ?? .gray).opacity(0.35), .black],
                                                               startPoint: .top, endPoint: .bottom)))))
                }
                // The reading doesn't change these; draw them once.
                if label == "normal" {
                    views += [
                        ("range-circular", circle, AnyView(RangeWidgetView(familyOverride: .accessoryCircular, entry: range))),
                        ("range-rectangular", size.rect, AnyView(RangeWidgetView(familyOverride: .accessoryRectangular, entry: range))),
                        ("sensor-circular", circle, AnyView(SensorLifeView(familyOverride: .accessoryCircular, entry: sensor))),
                        ("week-mosaic-rectangular", size.rect, AnyView(WeekMosaicWidgetView(entry: mosaic))),
                        ("weather-circular", circle, AnyView(WeatherWidgetView(familyOverride: .accessoryCircular, entry: mosaic))),
                        ("weather-rectangular", size.rect, AnyView(WeatherWidgetView(familyOverride: .accessoryRectangular, entry: mosaic))),
                    ]
                }
                for (name, frame, view) in views {
                    let view = night ? AnyView(view.modifier(NightComplication(date: .now, forcedRed: true))) : view
                    try write(view, frame: frame, to: out.appendingPathComponent("\(name)-\(label).png"))
                }
            }
        }
    }

    /// The view at its size on black, with a faint outline of the complication's
    /// edge: anything drawn past the outline wouldn't fit on the face.
    private func write(_ view: AnyView, frame: CGSize, to url: URL) throws {
        let margin: CGFloat = 10
        let canvas = ZStack {
            Color.black
            view
                .frame(width: frame.width, height: frame.height)
                .overlay(Rectangle().stroke(.white.opacity(0.25), lineWidth: 0.5))
        }
        .frame(width: frame.width + margin * 2, height: frame.height + margin * 2)
        .environment(\.colorScheme, .dark)
        let renderer = ImageRenderer(content: canvas)
        renderer.scale = 2
        guard let image = renderer.uiImage, let png = image.pngData() else {
            throw XCTSkip("Couldn't draw \(url.lastPathComponent)")
        }
        try png.write(to: url)
    }

    /// The same curve, shifted so the current reading is `value`.
    private func pinned(_ s: GlucoseSnapshot, to value: Double) -> GlucoseSnapshot {
        var out = s
        let shift = value - s.current.mgdl
        func move(_ r: GlucoseReading) -> GlucoseReading {
            GlucoseReading(mgdl: max(40, r.mgdl + shift), trend: r.trend, date: r.date,
                           isHigh: r.mgdl + shift > 180, isLow: r.mgdl + shift < 70)
        }
        out.current = move(s.current)
        out.history = s.history.map(move)
        return out
    }

    private func sampleWeek() -> [WeekMosaic.Day] {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: .now)
        return (0..<7).reversed().map { back in
            let start = calendar.date(byAdding: .day, value: -back, to: today)!
            let slots = (0..<96).map { i -> GlucoseReading in
                let t = Double(i) / 96
                let v = 130 + 45 * sin(t * 2 * .pi * 3 + Double(back)) + Double(back * 4)
                return GlucoseReading(mgdl: v, trend: .unknown, date: start.addingTimeInterval(Double(i) * 900))
            }
            return WeekMosaic.Day(start: start, slots: slots, inRange: [0.82, 0.64, 0.91, 0.48, 0.77, 0.86, 0.72][back])
        }
    }
}
