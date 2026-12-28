import Foundation

/// Links from complications into a page of the app: glucosewatch://page/<n>.
enum DeepLink {
    static let scheme = "glucosewatch"
    static let pages = 0...3

    static let hero = page(0)
    static let history = page(1)
    static let stats = page(2)

    /// Opens the app and starts close watch (from the Control Center button).
    static let closeWatch = URL(string: "\(scheme)://closewatch")!
    /// Opens the app on the meal entry (from the Control Center button).
    static let logMeal = URL(string: "\(scheme)://log/meal")!
    /// Opens the app and logs a low treatment (from the Control Center button).
    static let treatLow = URL(string: "\(scheme)://treat/low")!

    /// Opens the app on the lab A1c entry (from the result reminder).
    static let addA1cLab = URL(string: "\(scheme)://a1c/lab")!

    /// Opens the app on "Safe to drive?" (from the Control Center button).
    static let driveCheck = URL(string: "\(scheme)://drive")!

    /// Opens the app on the bedtime check (Control Center button, Smart Stack).
    static let bedtimeCheck = URL(string: "\(scheme)://bedtime")!

    /// Opens the app on what's wrong with the readings (Reading Time complication).
    static let signal = URL(string: "\(scheme)://signal")!

    /// Opens the app on the speed dial (Speed complication).
    static let speed = URL(string: "\(scheme)://speed")!

    /// Opens the app on "Your week" (from the weekly notification).
    static let week = URL(string: "\(scheme)://week")!
    /// Opens the app on the sensor history.
    static let sensors = URL(string: "\(scheme)://sensors")!

    enum Action: Equatable { case closeWatch, logMeal, treatLow, addA1cLab, driveCheck, bedtimeCheck, signal, speed, week, sensors }

    /// The action a link asks for, or nil for page links and anything that isn't ours.
    static func action(from url: URL) -> Action? {
        guard url.scheme?.lowercased() == scheme else { return nil }
        switch url.host?.lowercased() {
        case "closewatch": return .closeWatch
        case "drive": return .driveCheck
        case "bedtime": return .bedtimeCheck
        case "signal": return .signal
        case "speed": return .speed
        case "week": return .week
        case "sensors": return .sensors
        case "log" where url.lastPathComponent.lowercased() == "meal": return .logMeal
        case "treat" where url.lastPathComponent.lowercased() == "low": return .treatLow
        case "a1c" where url.lastPathComponent.lowercased() == "lab": return .addA1cLab
        default: return nil
        }
    }

    static func page(_ n: Int) -> URL {
        URL(string: "\(scheme)://page/\(n)")!
    }

    /// The page a link asks for, or nil for anything that isn't ours.
    static func page(from url: URL) -> Int? {
        guard url.scheme?.lowercased() == scheme, url.host?.lowercased() == "page",
              let n = Int(url.lastPathComponent), pages.contains(n) else { return nil }
        return n
    }
}
