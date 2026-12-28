import Foundation

/// User preferences shared by the app and the complications (App Group).
enum UserSettings {
    private static var defaults: UserDefaults { AppGroup.defaults }

    private static func bool(_ key: String, default value: Bool) -> Bool {
        defaults.object(forKey: key) == nil ? value : defaults.bool(forKey: key)
    }

    private static func double(_ key: String, default value: Double) -> Double {
        defaults.object(forKey: key) as? Double ?? value
    }

    static var alertsEnabled: Bool {
        get { bool("alertsEnabled", default: true) }
        set { defaults.set(newValue, forKey: "alertsEnabled") }
    }

    static var highAlertsEnabled: Bool {
        get { bool("highAlertsEnabled", default: true) }
        set { defaults.set(newValue, forKey: "highAlertsEnabled") }
    }

    static var rateAlertsEnabled: Bool {
        get { bool("rateAlertsEnabled", default: true) }
        set { defaults.set(newValue, forKey: "rateAlertsEnabled") }
    }

    /// Fast change also alerts on rises, not only falls.
    static var risingAlertsEnabled: Bool {
        get { bool("risingAlertsEnabled", default: true) }
        set { defaults.set(newValue, forKey: "risingAlertsEnabled") }
    }

    /// Fast-change alert threshold, mg/dL per minute.
    static var rateThreshold: Double {
        get { double("rateThreshold", default: 2) }
        set { defaults.set(newValue, forKey: "rateThreshold") }
    }

    /// Play a different haptic for each alert while the app is open.
    static var distinctHaptics: Bool {
        get { bool("distinctHaptics", default: true) }
        set { defaults.set(newValue, forKey: "distinctHaptics") }
    }

    /// Show insulin and carbs on board on the main page.
    static var onBoardEnabled: Bool {
        get { bool("onBoardEnabled", default: true) }
        set { defaults.set(newValue, forKey: "onBoardEnabled") }
    }

    /// Insulin action time in hours.
    static var insulinHours: Double {
        get { double("insulinHours", default: 4) }
        set { defaults.set(newValue, forKey: "insulinHours") }
    }

    /// Carb absorption time in hours.
    static var carbHours: Double {
        get { double("carbHours", default: 3) }
        set { defaults.set(newValue, forKey: "carbHours") }
    }

    /// Daily time-in-range goal, percent.
    static var rangeGoal: Int {
        get { Int(double("rangeGoal", default: 70)) }
        set { defaults.set(Double(newValue), forKey: "rangeGoal") }
    }

    /// Make low prediction more sensitive during and after logged or imported exercise.
    static var exerciseAware: Bool {
        get { bool("exerciseAware", default: true) }
        set { defaults.set(newValue, forKey: "exerciseAware") }
    }

    /// Morning notification summing up the night.
    /// Predicted low reacts earlier while logged insulin is still active.
    static var insulinAware: Bool {
        get { bool("insulinAware", default: true) }
        set { defaults.set(newValue, forKey: "insulinAware") }
    }

    /// Nudge before usual meal times learned from the log.
    static var mealReminders: Bool {
        get { bool("mealReminders", default: true) }
        set { defaults.set(newValue, forKey: "mealReminders") }
    }

    static var nightSummaryEnabled: Bool {
        get { bool("nightSummaryEnabled", default: true) }
        set { defaults.set(newValue, forKey: "nightSummaryEnabled") }
    }

    /// Fast carbs logged by "Treated", grams.
    static var treatmentCarbs: Double {
        get { double("treatmentCarbs", default: 15) }
        set { defaults.set(newValue, forKey: "treatmentCarbs") }
    }

    /// Minutes until the recheck after treating a low.
    static var recheckMinutes: Int {
        get { Int(double("recheckMinutes", default: 15)) }
        set { defaults.set(Double(newValue), forKey: "recheckMinutes") }
    }

    /// Notifications the day before and 2 h before the sensor ends, and when a new one starts.
    static var sensorReminders: Bool {
        get { bool("sensorReminders", default: true) }
        set { defaults.set(newValue, forKey: "sensorReminders") }
    }

    /// Sensor lifetime in days: 14 for most Libre sensors, 15 for Libre 3 Plus.
    static var sensorDays: Int {
        get { Int(double("sensorDays", default: 14)) }
        set { defaults.set(Double(newValue), forKey: "sensorDays") }
    }

    static var predictiveAlertsEnabled: Bool {
        get { bool("predictiveAlertsEnabled", default: true) }
        set { defaults.set(newValue, forKey: "predictiveAlertsEnabled") }
    }

    /// Repeats of a high alert wait while glucose is coming down (`HighHold`).
    static var holdFallingHighs: Bool {
        get { bool("holdFallingHighs", default: true) }
        set { defaults.set(newValue, forKey: "holdFallingHighs") }
    }

    /// A heads-up before a time lows keep coming back to (`RepeatLow`).
    static var repeatLowEnabled: Bool {
        get { bool("repeatLowEnabled", default: true) }
        set { defaults.set(newValue, forKey: "repeatLowEnabled") }
    }

    /// Off by default: a rise toward high is rarely urgent, and high alerts already cover it.
    static var predictedHighAlertsEnabled: Bool {
        get { bool("predictedHighAlertsEnabled", default: false) }
        set { defaults.set(newValue, forKey: "predictedHighAlertsEnabled") }
    }

    /// Low alerts for the other people the account follows.
    static var othersAlertsEnabled: Bool {
        get { bool("othersAlertsEnabled", default: true) }
        set { defaults.set(newValue, forKey: "othersAlertsEnabled") }
    }

    static var quietHoursEnabled: Bool {
        get { bool("quietHoursEnabled", default: false) }
        set { defaults.set(newValue, forKey: "quietHoursEnabled") }
    }

    /// Hour of day, 0–23.
    static var quietStart: Int {
        get { Int(double("quietStart", default: 22)) }
        set { defaults.set(Double(newValue), forKey: "quietStart") }
    }

    /// Hour of day, 0–23.
    static var quietEnd: Int {
        get { Int(double("quietEnd", default: 7)) }
        set { defaults.set(Double(newValue), forKey: "quietEnd") }
    }

    static func isQuietTime(_ date: Date = .now) -> Bool {
        guard quietHoursEnabled, quietStart != quietEnd else { return false }
        let hour = Calendar.current.component(.hour, from: date)
        return quietStart < quietEnd
            ? (quietStart..<quietEnd).contains(hour)
            : hour >= quietStart || hour < quietEnd
    }

    static var summaryEnabled: Bool {
        get { bool("summaryEnabled", default: true) }
        set { defaults.set(newValue, forKey: "summaryEnabled") }
    }

    /// Hour of day the evening summary is sent.
    static var summaryHour: Int {
        get { Int(double("summaryHour", default: 21)) }
        set { defaults.set(Double(newValue), forKey: "summaryHour") }
    }

    /// Weekly report: weekday (1 = Sunday … 7 = Saturday), sent at `summaryHour`.
    static var weeklyEnabled: Bool {
        get { bool("weeklyEnabled", default: true) }
        set { defaults.set(newValue, forKey: "weeklyEnabled") }
    }

    static var weeklyDay: Int {
        get { Int(double("weeklyDay", default: 1)) }
        set { defaults.set(Double(newValue), forKey: "weeklyDay") }
    }

    /// Alert when no new reading arrives for `StaleAlert.after`.
    static var staleAlertEnabled: Bool {
        get { bool("staleAlertEnabled", default: true) }
        set { defaults.set(newValue, forKey: "staleAlertEnabled") }
    }

    static var theme: ColorTheme {
        get { ColorTheme(rawValue: defaults.string(forKey: "theme") ?? "") ?? .classic }
        set { defaults.set(newValue.rawValue, forKey: "theme") }
    }

    /// Dim deep-red pages during the night hours (quiet hours, or 23–7).
    static var nightLook: Bool {
        get { bool("nightLook", default: true) }
        set { defaults.set(newValue, forKey: "nightLook") }
    }

    /// Eco: while glucose is steady and in range, the open app checks every
    /// 5 minutes instead of every minute.
    static var ecoPolling: Bool {
        get { bool("ecoPolling", default: false) }
        set { defaults.set(newValue, forKey: "ecoPolling") }
    }

    /// Night look in red only: everything on screen in dim red, for a dark room.
    static var nightRed: Bool {
        get { bool("nightRed", default: false) }
        set { defaults.set(newValue, forKey: "nightRed") }
    }

    static var dialStyle: DialStyle {
        get { DialStyle(rawValue: defaults.string(forKey: "dialStyle") ?? "") ?? .ring }
        set { defaults.set(newValue.rawValue, forKey: "dialStyle") }
    }

    // Apple Health. All off by default: a follower account may be someone
    // else's glucose, and the Libre app may already write to Health.
    static var healthGlucose: Bool {
        get { bool("healthGlucose", default: false) }
        set { defaults.set(newValue, forKey: "healthGlucose") }
    }

    static var healthEvents: Bool {
        get { bool("healthEvents", default: false) }
        set { defaults.set(newValue, forKey: "healthEvents") }
    }

    static var healthWorkouts: Bool {
        get { bool("healthWorkouts", default: false) }
        set { defaults.set(newValue, forKey: "healthWorkouts") }
    }

    /// Nights follow the sleep recorded in Health instead of fixed hours.
    static var healthSleep: Bool {
        get { bool("healthSleep", default: false) }
        set { defaults.set(newValue, forKey: "healthSleep") }
    }

    /// Read heart rate from Health, to show it during lows.
    static var healthHeartRate: Bool {
        get { bool("healthHeartRate", default: false) }
        set { defaults.set(newValue, forKey: "healthHeartRate") }
    }

    /// Separate low/high alert limits during the night hours.
    static var nightLimitsEnabled: Bool {
        get { bool("nightLimitsEnabled", default: false) }
        set { defaults.set(newValue, forKey: "nightLimitsEnabled") }
    }

    /// Stored in mg/dL.
    static var nightLow: Double {
        get { double("nightLow", default: 80) }
        set { defaults.set(newValue, forKey: "nightLow") }
    }

    /// Stored in mg/dL.
    static var nightHigh: Double {
        get { double("nightHigh", default: 250) }
        set { defaults.set(newValue, forKey: "nightHigh") }
    }

    static var customRangeEnabled: Bool {
        get { bool("customRangeEnabled", default: false) }
        set { defaults.set(newValue, forKey: "customRangeEnabled") }
    }

    /// Stored in mg/dL.
    static var customLow: Double {
        get { double("customLow", default: 70) }
        set { defaults.set(newValue, forKey: "customLow") }
    }

    /// Stored in mg/dL.
    static var customHigh: Double {
        get { double("customHigh", default: 180) }
        set { defaults.set(newValue, forKey: "customHigh") }
    }
}

extension GlucoseSnapshot {
    /// Applies the custom target range from Settings, or restores the account's.
    func applyingUserTargets() -> GlucoseSnapshot {
        var copy = self
        let accountLow = accountTargetLow ?? targetLow
        let accountHigh = accountTargetHigh ?? targetHigh
        copy.accountTargetLow = accountLow
        copy.accountTargetHigh = accountHigh
        if UserSettings.customRangeEnabled {
            copy.targetLow = UserSettings.customLow
            copy.targetHigh = UserSettings.customHigh
        } else {
            copy.targetLow = accountLow
            copy.targetHigh = accountHigh
        }
        return copy
    }
}
