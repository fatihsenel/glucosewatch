import Foundation

/// A meter reading next to what the sensor said at that moment.
struct Fingerstick: Codable, Equatable, Identifiable, Sendable {
    var id = UUID()
    let date: Date
    /// The meter, mg/dL.
    let meter: Double
    /// The sensor at the same moment, mg/dL; nil when there was no reading close enough.
    let sensor: Double?
    /// How fast glucose was moving then, mg/dL per minute. The sensor lags
    /// the blood by several minutes, so checks taken while it moves fast
    /// say more about the lag than about the sensor.
    let rate: Double?

    /// Sensor minus meter: positive when the sensor reads high.
    var difference: Double? { sensor.map { $0 - meter } }

    /// Within 15 mg/dL under 100, or 15% from 100 up (the usual agreement band).
    var agrees: Bool? {
        guard let difference else { return nil }
        return meter < 100 ? abs(difference) <= 15 : abs(difference) / meter <= 0.15
    }

    /// Glucose was steady enough for the check to say something about the sensor.
    var steady: Bool { abs(rate ?? 0) <= Fingersticks.steadyRate }
}

/// The checks for one sensor, and what they add up to.
struct SensorAccuracy: Equatable {
    let checks: [Fingerstick]
    /// Average of sensor minus meter over the steady checks, mg/dL.
    let bias: Double
    /// Average absolute difference as a share of the meter (MARD).
    let mard: Double
    /// Share of the steady checks within the agreement band.
    let agreement: Double
    /// Steady checks with a sensor reading: the ones the numbers come from.
    let used: Int

    /// A bias this big (and this big a share) is worth pointing out.
    static let notableBias = 10.0, notableShare = 0.08

    init?(_ checks: [Fingerstick]) {
        let used = checks.filter { $0.sensor != nil && $0.steady }
        guard !used.isEmpty else { return nil }
        let n = Double(used.count)
        self.checks = checks
        self.used = used.count
        bias = used.compactMap(\.difference).reduce(0, +) / n
        mard = used.map { abs($0.difference ?? 0) / $0.meter }.reduce(0, +) / n
        agreement = Double(used.filter { $0.agrees == true }.count) / n
    }

    /// Reads high or low on the whole, once two checks agree on it.
    var leaning: Int {
        guard used >= 2, abs(bias) >= Self.notableBias,
              abs(bias) / max(1, meanMeter) >= Self.notableShare else { return 0 }
        return bias > 0 ? 1 : -1
    }

    private var meanMeter: Double {
        let steady = checks.filter { $0.sensor != nil && $0.steady }
        return steady.map(\.meter).reduce(0, +) / Double(max(1, steady.count))
    }

    func verdict(unit: GlucoseUnit) -> String {
        let amount = "\(unit.format(abs(bias))) \(unit.label)"
        switch leaning {
        case 1: return L("Reads about \(amount) high against your meter.")
        case -1: return L("Reads about \(amount) low against your meter.")
        default:
            if used == 1 { return abs(bias) < 1 ? L("One check: spot on.") : bias > 0 ? L("One check: \(amount) high.") : L("One check: \(amount) low.") }
            return L("Close to your meter.")
        }
    }
}

enum Fingersticks {
    static let key = "fingersticks"
    /// Kept for a year: long enough to compare a few sensors.
    static let keepDays = 365.0
    /// Faster than this (mg/dL per minute) and the check is left out of the numbers.
    static let steadyRate = 2.0
    /// How far from the check a sensor reading may be.
    static let maxGap: TimeInterval = 10 * 60

    static func load(_ defaults: UserDefaults = AppGroup.defaults) -> [Fingerstick] {
        #if DEBUG
        if let demo = demo { return demo }
        #endif
        guard let data = defaults.data(forKey: key) else { return [] }
        return ((try? JSONDecoder().decode([Fingerstick].self, from: data)) ?? []).sorted { $0.date < $1.date }
    }

    static func save(_ checks: [Fingerstick], now: Date = .now, defaults: UserDefaults = AppGroup.defaults) {
        let cutoff = now.addingTimeInterval(-keepDays * 86_400)
        let kept = checks.filter { $0.date >= cutoff }.sorted { $0.date < $1.date }
        defaults.set(try? JSONEncoder().encode(kept), forKey: key)
    }

    /// Adds a check, reading the sensor at the same moment from `readings`.
    @discardableResult
    static func add(meter: Double, date: Date, readings: [GlucoseReading],
                    defaults: UserDefaults = AppGroup.defaults) -> Fingerstick {
        let check = make(meter: meter, date: date, readings: readings)
        save(load(defaults) + [check], defaults: defaults)
        return check
    }

    static func remove(_ check: Fingerstick, defaults: UserDefaults = AppGroup.defaults) {
        save(load(defaults).filter { $0.id != check.id }, defaults: defaults)
    }

    static func clear(_ defaults: UserDefaults = AppGroup.defaults) { defaults.removeObject(forKey: key) }

    static func make(meter: Double, date: Date, readings: [GlucoseReading]) -> Fingerstick {
        Fingerstick(date: date, meter: meter, sensor: sensorValue(at: date, readings: readings),
                    rate: rate(at: date, readings: readings))
    }

    /// The sensor at `date`: between the readings either side when both are
    /// close, else the nearest one within `maxGap`.
    static func sensorValue(at date: Date, readings: [GlucoseReading]) -> Double? {
        let sorted = readings.sorted { $0.date < $1.date }
        let before = sorted.last { $0.date <= date }, after = sorted.first { $0.date > date }
        if let b = before, let a = after, date.timeIntervalSince(b.date) <= maxGap, a.date.timeIntervalSince(date) <= maxGap {
            let span = a.date.timeIntervalSince(b.date)
            return b.mgdl + (a.mgdl - b.mgdl) * date.timeIntervalSince(b.date) / span
        }
        let nearest = [before, after].compactMap { $0 }.min { abs($0.date.timeIntervalSince(date)) < abs($1.date.timeIntervalSince(date)) }
        guard let nearest, abs(nearest.date.timeIntervalSince(date)) <= maxGap else { return nil }
        return nearest.mgdl
    }

    /// mg/dL per minute over the 15 minutes before `date`.
    static func rate(at date: Date, readings: [GlucoseReading]) -> Double? {
        let window = readings.filter { $0.date <= date.addingTimeInterval(maxGap) && $0.date >= date.addingTimeInterval(-15 * 60) }
            .sorted { $0.date < $1.date }
        guard let first = window.first, let last = window.last else { return nil }
        let minutes = last.date.timeIntervalSince(first.date) / 60
        guard minutes >= 5 else { return nil }
        return (last.mgdl - first.mgdl) / minutes
    }

    /// The checks taken during each sensor, newest sensor last. A sensor ends
    /// where the next one starts, or at its planned end.
    static func bySensor(_ checks: [Fingerstick], log: [SensorRecord]) -> [(sensor: SensorRecord, accuracy: SensorAccuracy)] {
        let sorted = log.sorted { $0.activated < $1.activated }
        return sorted.enumerated().compactMap { i, record in
            let end = i + 1 < sorted.count ? min(record.expires, sorted[i + 1].activated) : record.expires
            let inside = checks.filter { $0.date >= record.activated && $0.date < end }
            return SensorAccuracy(inside).map { (record, $0) }
        }
    }

    #if DEBUG
    /// FINGER_DEMO=1: checks on the demo sensors (SENSOR_DEMO=1); the last one read low, this one reads high.
    static var demo: [Fingerstick]? {
        guard ProcessInfo.processInfo.environment["FINGER_DEMO"] == "1" else { return nil }
        let now = Date.now
        func check(_ hoursAgo: Double, _ meter: Double, _ sensor: Double, _ rate: Double = 0.3) -> Fingerstick {
            Fingerstick(date: now.addingTimeInterval(-hoursAgo * 3600), meter: meter, sensor: sensor, rate: rate)
        }
        return [check(200, 142, 128), check(150, 118, 104), check(110, 96, 90),
                check(52, 131, 147), check(30, 104, 118), check(20, 176, 152, 2.6), check(3, 122, 136)]
    }
    #endif
}
