import WatchKit

/// Plays an alert's haptic pattern (see `GlucoseAlert.haptic`). Only possible
/// while the app is running; whether it plays wrist-down during close watch is
/// unverified. Notifications delivered in the background use the system haptic.
enum Haptics {
    private static var playing: Task<Void, Never>?

    static func play(_ alert: GlucoseAlert) {
        guard UserSettings.distinctHaptics else {
            WKInterfaceDevice.current().play(alert.isUrgent ? .failure : .notification)
            return
        }
        play(alert.haptic, gap: alert.hapticGap)
    }

    /// Back in range: its own pattern, but never on top of an alert's.
    static func playBackInRange() {
        guard UserSettings.distinctHaptics else {
            WKInterfaceDevice.current().play(.success)
            return
        }
        guard playing == nil else { return }
        play(BackInRange.haptic, gap: BackInRange.hapticGap)
    }

    static func play(_ steps: [HapticStep], gap: Double) {
        playing?.cancel()
        playing = Task { @MainActor in
            for (i, step) in steps.enumerated() {
                if i > 0 { try? await Task.sleep(nanoseconds: UInt64(gap * 1_000_000_000)) }
                if Task.isCancelled { return }
                WKInterfaceDevice.current().play(step.type)
            }
            playing = nil
        }
    }
}

private extension HapticStep {
    var type: WKHapticType {
        switch self {
        case .notification: return .notification
        case .directionUp: return .directionUp
        case .directionDown: return .directionDown
        case .failure: return .failure
        case .success: return .success
        case .retry: return .retry
        case .click: return .click
        }
    }
}
