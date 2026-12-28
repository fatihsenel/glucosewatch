import SwiftUI
import Accessibility

/// Lets VoiceOver play a glucose chart as rising and falling tones (Audio Graphs),
/// with the target range as gridlines.
struct GlucoseAudioGraph: AXChartDescriptorRepresentable {
    let title: String
    let points: [GlucoseReading]
    let unit: GlucoseUnit
    /// mg/dL
    let low: Double
    let high: Double

    func makeChartDescriptor() -> AXChartDescriptor {
        let sorted = points.sorted { $0.date < $1.date }
        let start = sorted.first?.date.timeIntervalSince1970 ?? Date.now.timeIntervalSince1970
        let end = max(sorted.last?.date.timeIntervalSince1970 ?? start, start + 60)
        let values = sorted.map { unit.convert($0.mgdl) }
        let lo = min(values.min() ?? unit.convert(low), unit.convert(low))
        let hi = max(values.max() ?? unit.convert(high), unit.convert(high))
        let factor = unit.convert(1)

        let xAxis = AXNumericDataAxisDescriptor(title: L("Time"), range: start...end, gridlinePositions: []) {
            Date(timeIntervalSince1970: $0).formatted(date: .omitted, time: .shortened)
        }
        let yAxis = AXNumericDataAxisDescriptor(title: L("Glucose, \(unit.label)"), range: lo...hi,
                                                gridlinePositions: [unit.convert(low), unit.convert(high)]) {
            unit.format($0 / factor)
        }
        let series = AXDataSeriesDescriptor(name: L("Glucose"), isContinuous: true, dataPoints: sorted.map {
            AXDataPoint(x: $0.date.timeIntervalSince1970, y: unit.convert($0.mgdl))
        })
        return AXChartDescriptor(title: title, summary: summary(values), xAxis: xAxis, yAxis: yAxis,
                                 additionalAxes: [], series: [series])
    }

    private func summary(_ values: [Double]) -> String? {
        guard !points.isEmpty else { return nil }
        let inRange = points.filter { $0.mgdl >= low && $0.mgdl <= high }.count
        let share = Int((Double(inRange) / Double(points.count) * 100).rounded())
        return L("\(share) percent in range, target \(unit.format(low)) to \(unit.format(high)).")
    }
}
