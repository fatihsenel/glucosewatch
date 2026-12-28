import Foundation
import UserNotifications

/// Which arm a sensor is on. Kept with the sensor in `SensorLog`.
enum SensorSite: String, Codable, CaseIterable, Sendable {
    case left, right

    var name: String { self == .left ? L("Left arm") : L("Right arm") }
    var short: String { self == .left ? String(localized: "L (left arm)", defaultValue: "L", bundle: Localized.bundle)
        : String(localized: "R (right arm)", defaultValue: "R", bundle: Localized.bundle) }
    var other: SensorSite { self == .left ? .right : .left }

    // MARK: Per arm

    struct Summary: Equatable, Identifiable {
        let site: SensorSite
        let count: Int
        /// Average days worn, of the finished ones; nil without any.
        let averageDays: Double?
        let endedEarly: Int
        var id: String { site.rawValue }
    }

    /// One per arm with a sensor logged, left first.
    static func summaries(_ bars: [SensorLog.Bar]) -> [Summary] {
        allCases.compactMap { site in
            let worn = bars.filter { $0.site == site }
            guard !worn.isEmpty else { return nil }
            let finished = worn.filter { !$0.isCurrent }
            return Summary(site: site, count: worn.count,
                           averageDays: finished.isEmpty ? nil : finished.map(\.days).reduce(0, +) / Double(finished.count),
                           endedEarly: finished.filter(\.endedEarly).count)
        }
    }

    // MARK: The buttons on "New sensor started"

    static let categoryId = "sensor-new"
    static let userInfoKey = "sensorActivated"
    private static let actionPrefix = "site-"

    static func category() -> UNNotificationCategory {
        UNNotificationCategory(identifier: categoryId, actions: allCases.map {
            UNNotificationAction(identifier: actionPrefix + $0.rawValue, title: $0.name)
        }, intentIdentifiers: [])
    }

    /// The arm and the sensor's start from a tapped button, or nil for anything else.
    static func choice(action: String, userInfo: [AnyHashable: Any]) -> (site: SensorSite, activated: Date)? {
        guard action.hasPrefix(actionPrefix), let site = SensorSite(rawValue: String(action.dropFirst(actionPrefix.count))),
              let stamp = userInfo[userInfoKey] as? Double else { return nil }
        return (site, Date(timeIntervalSince1970: stamp))
    }
}
