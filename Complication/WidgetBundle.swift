import AppIntents
import SwiftUI
import WidgetKit

// On its own so the tests can compile the widget views (without a second @main).
@main
struct GlucoseWidgets: WidgetBundle {
    var body: some Widget {
        GlucoseComplication()
        FollowingWidget()
        GlucoseGaugeWidget()
        GlucoseChartWidget()
        GlucoseOverviewWidget()
        ForecastRingWidget()
        GlucoseStatusWidget()
        RangeWidget()
        WeekMosaicWidget()
        SparklineWidget()
        SensorLifeWidget()
        A1cWidget()
        TodayClockWidget()
        BigNumberWidget()
        WeatherWidget()
        ReadingTimeWidget()
        SpeedWidget()
        if #available(watchOS 26.0, *) {
            GlucoseMomentWidget()
            A1cMomentWidget()
            CloseWatchControl()
            LogCarbsControl()
            TreatLowControl()
            DriveCheckControl()
            BedtimeCheckControl()
            MuteAlertsControl()
        }
    }
}

// MARK: - Controls (Control Center, Action button)

/// Opens the app and starts close watch: checks every 2 minutes for an hour.
@available(watchOS 26.0, *)
struct CloseWatchControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "GlucoseCloseWatchControl") {
            ControlWidgetButton(action: OpenURLIntent(DeepLink.closeWatch)) {
                Label("Close Watch", systemImage: "eye.fill")
            }
        }
        .displayName("Close Watch")
        .description("Opens Glucose and checks your readings every 2 minutes for an hour.")
    }
}

/// Opens the app on the meal entry.
@available(watchOS 26.0, *)
struct LogCarbsControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "GlucoseLogCarbsControl") {
            ControlWidgetButton(action: OpenURLIntent(DeepLink.logMeal)) {
                Label("Log Carbs", systemImage: "fork.knife")
            }
        }
        .displayName("Log Carbs")
        .description("Opens Glucose on the meal entry.")
    }
}

/// Opens the app and logs a low treatment with your usual fast carbs.
@available(watchOS 26.0, *)
struct TreatLowControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "GlucoseTreatLowControl") {
            ControlWidgetButton(action: OpenURLIntent(DeepLink.treatLow)) {
                Label("Treat Low", systemImage: "cross.case.fill")
            }
        }
        .displayName("Treat Low")
        .description("Logs your fast carbs and reminds you to recheck.")
    }
}

/// Opens the app on "Safe to drive?".
@available(watchOS 26.0, *)
struct DriveCheckControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "GlucoseDriveCheckControl") {
            ControlWidgetButton(action: OpenURLIntent(DeepLink.driveCheck)) {
                Label("Drive Check", systemImage: "car.fill")
            }
        }
        .displayName("Drive Check")
        .description("Opens Glucose on whether your glucose looks OK for driving.")
    }
}

/// Opens the app on the bedtime check.
@available(watchOS 26.0, *)
struct BedtimeCheckControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "GlucoseBedtimeCheckControl") {
            ControlWidgetButton(action: OpenURLIntent(DeepLink.bedtimeCheck)) {
                Label("Bedtime Check", systemImage: "moon.zzz.fill")
            }
        }
        .displayName("Bedtime Check")
        .description("Opens Glucose on how likely a low looks tonight.")
    }
}

/// Mutes high and rising alerts for an hour. Lows still alert.
@available(watchOS 26.0, *)
struct MuteAlertsControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "GlucoseMuteAlertsControl", provider: Provider()) { muted in
            ControlWidgetToggle(isOn: muted, action: MuteAlertsIntent()) {
                Label(muted ? "Muted 1 h" : "Mute Alerts", systemImage: muted ? "bell.slash.fill" : "bell.fill")
            }
            .tint(.orange)
        }
        .displayName("Mute Alerts")
        .description("Mutes high and rising alerts for an hour. Lows still alert.")
    }

    struct Provider: ControlValueProvider {
        var previewValue: Bool { false }
        func currentValue() async throws -> Bool { AlertMute.until() != nil }
    }
}
