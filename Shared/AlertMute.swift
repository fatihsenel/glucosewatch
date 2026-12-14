import AppIntents
import Foundation
import WidgetKit

/// "Mute alerts for an hour" from Control Center. Only alerts that already
/// wait during quiet hours wait here too: lows, low soon, a fast fall and
/// no-data alerts still come through. Always ends on its own.
enum AlertMute {
    static let key = "alerts.muteUntil"
    static let length: TimeInterval = 3600

    /// When the mute ends, or nil when alerts aren't muted.
    static func until(now: Date = .now, defaults: UserDefaults = AppGroup.defaults) -> Date? {
        (defaults.object(forKey: key) as? Date).flatMap { $0 > now ? $0 : nil }
    }

    static func mute(now: Date = .now, defaults: UserDefaults = AppGroup.defaults) {
        defaults.set(now.addingTimeInterval(length), forKey: key)
        Diagnostics.log(.info, "Alerts muted for an hour (lows still alert)")
    }

    static func unmute(defaults: UserDefaults = AppGroup.defaults) {
        guard defaults.object(forKey: key) != nil else { return }
        defaults.removeObject(forKey: key)
        Diagnostics.log(.info, "Alerts unmuted")
    }
}

/// Turns the hour-long mute on or off (the Control Center toggle).
@available(watchOS 26.0, *)
struct MuteAlertsIntent: SetValueIntent {
    static let title: LocalizedStringResource = "Mute Glucose Alerts"
    static let description = IntentDescription("Mutes high and rising alerts for an hour. Lows still alert.")

    @Parameter(title: "Muted")
    var value: Bool

    func perform() async throws -> some IntentResult {
        if value { AlertMute.mute() } else { AlertMute.unmute() }
        ControlCenter.shared.reloadAllControls()
        return .result()
    }
}
