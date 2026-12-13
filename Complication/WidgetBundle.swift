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
        TodayClockWidget()
        BigNumberWidget()
        WeatherWidget()
        if #available(watchOS 26.0, *) {
            GlucoseMomentWidget()
            CloseWatchControl()
            LogCarbsControl()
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
