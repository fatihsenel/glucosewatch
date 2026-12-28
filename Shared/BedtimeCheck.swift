import Foundation

/// "How likely is a low tonight?": the reading now and where it's heading,
/// insulin still working, exercise today and your own last two weeks of
/// nights, added up into a plain answer with its reasons. Counts, not a
/// probability: there are only ever 14 nights to go on.
struct BedtimeCheck: Equatable {
    enum Level: Equatable { case calm, some, higher, noData }

    let level: Level
    let title: String
    let detail: String
    /// Why, one line each, most important first.
    let reasons: [String]
    let mgdl: Double?
    /// Where it's heading in 30 minutes, mg/dL.
    let in30: Double?
    /// Past nights with a real low (likely pressure lows left out), out of `nights`.
    let nightsWithLows: Int
    let nights: Int

    /// Fewer nights than this and the history isn't counted.
    static let minimumNights = 5
    /// A reading older than this doesn't say enough.
    static let maxAge: TimeInterval = 15 * 60
    /// Close to the night low (mg/dL above it) counts twice, within `roomy` once.
    static let close = 30.0
    static let roomy = 50.0
    /// Past nights with lows count from this share.
    static let nightShare = 0.3

    static func check(current: GlucoseReading?, recent: [GlucoseReading], risk: LowRisk, exercisedToday: Bool,
                      pastNights: [NightReport], nightLow: Double, alertsOn: Bool,
                      unit: GlucoseUnit, now: Date = .now) -> BedtimeCheck {
        let nights = pastNights.count
        let withLows = pastNights.filter { !$0.lowEpisodes.isEmpty }.count
        guard let current, now.timeIntervalSince(current.date) <= maxAge else {
            return BedtimeCheck(level: .noData, title: L("No recent reading"),
                                detail: L("Check with a fingerstick before bed."), reasons: [],
                                mgdl: current?.mgdl, in30: nil, nightsWithLows: withLows, nights: nights)
        }
        let value = current.mgdl
        let slope = LowPrediction.slope(current: current, recent: recent)
        let in30 = slope.map { min(max(value + $0 * 30, 40), 400) }
        let fmt = { (v: Double) in unit.format(v) }

        var score = 0
        var reasons: [String] = []
        // Room above the night low, from where it is or where it's heading, whichever is lower.
        let falling = in30.map { $0 < value - 15 } ?? false
        let lowest = falling ? min(value, in30!) : value
        let heading = falling ? L("Falling to about \(fmt(in30!)) in 30 min") : nil
        if lowest < nightLow + close {
            score += 2
            reasons.append(heading.map { $0 + L(", close to your night low of \(fmt(nightLow)).") }
                ?? L("\(fmt(value)) is close to your night low of \(fmt(nightLow))."))
        } else if lowest < nightLow + roomy {
            score += 1
            reasons.append(heading.map { $0 + "." } ?? L("\(fmt(value)) leaves less room than \(fmt(nightLow + roomy)) would."))
        } else if let heading {
            score += 1
            reasons.append(heading + ".")
        }
        if let units = risk.insulin {
            score += 1
            reasons.append(LF("%.1f u of insulin still working.", units))
        }
        if exercisedToday {
            score += 1
            reasons.append(L("Exercise today: lows can come hours later."))
        }
        if nights >= minimumNights, Double(withLows) / Double(nights) >= nightShare {
            score += 1
            reasons.append(L("Lows on \(withLows) of your last \(nights) nights."))
        }

        let level: Level = score >= 4 ? .higher : score >= 2 ? .some : .calm
        let watching = alertsOn ? L(" Low alerts stay on overnight.") : ""
        switch level {
        case .calm:
            return BedtimeCheck(level: .calm, title: L("Looks calm tonight"),
                                detail: L("Nothing here points to a low.") + watching, reasons: reasons,
                                mgdl: value, in30: in30, nightsWithLows: withLows, nights: nights)
        case .some:
            return BedtimeCheck(level: .some, title: L("Some low risk tonight"),
                                detail: L("A small snack or a check later can help.") + watching, reasons: reasons,
                                mgdl: value, in30: in30, nightsWithLows: withLows, nights: nights)
        default:
            return BedtimeCheck(level: .higher, title: L("Higher low risk tonight"),
                                detail: L("Worth a snack before sleep, or a check in the night.") + watching, reasons: reasons,
                                mgdl: value, in30: in30, nightsWithLows: withLows, nights: nights)
        }
    }

    /// The last `count` nights that have ended by `now`, each with enough data.
    static func pastNights(_ readings: [GlucoseReading], low: Double, high: Double, events: [LoggedEvent],
                           now: Date = .now, count: Int = 14) -> [NightReport] {
        var seen = Set<Date>()
        return (0..<count).compactMap { back -> NightReport? in
            guard let night = NightSummary.lastNight(before: now.addingTimeInterval(-Double(back) * 86_400)),
                  seen.insert(night.start).inserted else { return nil }
            return NightSummary.report(readings, night: night, low: low, high: high, events: events)
        }
    }

    /// The check for the app, the shortcut and the Smart Stack, from stored data.
    static func current(_ snapshot: GlucoseSnapshot?, readings: [GlucoseReading], events: [LoggedEvent],
                        now: Date = .now, calendar: Calendar = .current) -> BedtimeCheck {
        let low = snapshot.map { UserSettings.nightLimitsEnabled ? UserSettings.nightLow : $0.targetLow } ?? 70
        let high = snapshot?.targetHigh ?? 180
        let date = snapshot?.current.date ?? now
        return check(current: snapshot?.current, recent: readings,
                     risk: LowRisk.at(date, events: events),
                     exercisedToday: events.contains { $0.kind == .exercise && calendar.isDate($0.date, inSameDayAs: now) },
                     pastNights: pastNights(readings, low: low, high: high, events: events, now: now),
                     nightLow: low, alertsOn: UserSettings.alertsEnabled, unit: AppGroup.unit, now: now)
    }

    /// One sentence for Siri.
    var spoken: String {
        ([title + "."] + reasons.prefix(2)).joined(separator: " ")
    }
}
