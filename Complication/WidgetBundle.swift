import SwiftUI
import WidgetKit

// On its own so the tests can compile the widget views (without a second @main).
@main
struct GlucoseWidgets: WidgetBundle {
    var body: some Widget {
        GlucoseComplication()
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
        if #available(watchOS 26.0, *) {
            GlucoseMomentWidget()
        }
    }
}
