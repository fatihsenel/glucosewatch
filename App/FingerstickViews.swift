import SwiftUI
import WatchKit

private let fingerTint = Color(red: 1, green: 0.42, blue: 0.45)

/// Enter a meter reading: Crown or −/+, when it was taken, and Save. Shows the
/// sensor at the same moment as you go.
struct FingerstickEntryView: View {
    @EnvironmentObject private var store: GlucoseStore
    @Environment(\.dismiss) private var dismiss
    /// In the unit shown.
    @State private var value: Double = 0
    @State private var minutesAgo = 0

    private var unit: GlucoseUnit { store.unit }
    private var step: Double { unit == .mgdl ? 1 : 0.1 }
    private var range: ClosedRange<Double> { unit == .mgdl ? 20...500 : 1.1...27.8 }
    private var meter: Double { unit == .mgdl ? value : value * 18.0182 }
    private var date: Date { .now.addingTimeInterval(-Double(minutesAgo) * 60) }

    var body: some View {
        let check = Fingersticks.make(meter: meter, date: date, readings: store.timeline)
        ScrollView {
            VStack(spacing: 10) {
                HStack(spacing: 6) {
                    stepButton("minus") { value = max(range.lowerBound, value - step) }
                    VStack(spacing: 0) {
                        Text(unit == .mgdl ? String(Int(value.rounded())) : String(format: "%.1f", locale: .current, value))
                            .scaledFont(size: 34, weight: .heavy, design: .rounded)
                            .foregroundStyle(fingerTint)
                            .monospacedDigit()
                        Text("meter, \(unit.label)")
                            .scaledFont(size: 11, weight: .medium)
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity)
                    .focusable()
                    .digitalCrownRotation($value, from: range.lowerBound, through: range.upperBound, by: step,
                                          sensitivity: .medium, isContinuous: false, isHapticFeedbackEnabled: true)
                    stepButton("plus") { value = min(range.upperBound, value + step) }
                }

                HStack(spacing: 4) {
                    ForEach([0, 5, 15, 30], id: \.self) { m in
                        Button { minutesAgo = m } label: {
                            Text(m == 0 ? "Now" : "-\(m)m")
                                .scaledFont(size: 11, weight: .bold, design: .rounded)
                                .frame(maxWidth: .infinity, minHeight: 26)
                                .background(Capsule().fill(minutesAgo == m ? fingerTint : .white.opacity(0.12)))
                                .foregroundStyle(minutesAgo == m ? .black : .white)
                        }
                        .buttonStyle(.plain)
                    }
                }

                comparison(check)

                Button {
                    Fingersticks.add(meter: meter, date: date, readings: store.timeline)
                    WKInterfaceDevice.current().play(.success)
                    dismiss()
                } label: {
                    Label("Save", systemImage: "checkmark")
                        .scaledFont(size: 15, weight: .bold)
                        .frame(maxWidth: .infinity)
                }
                .tint(fingerTint)

                Text("Best when glucose is steady: the sensor runs a few minutes behind the blood.")
                    .scaledFont(size: 9)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            .padding(.horizontal, 4)
        }
        .pageTitle(L("Fingerstick"), icon: "drop.fill", color: fingerTint, back: true)
        .onAppear {
            // Start at the sensor's reading: usually a few steps away from the meter.
            let start = store.snapshot.map { unit.convert($0.current.mgdl) } ?? unit.convert(120)
            value = (start / step).rounded() * step
        }
    }

    @ViewBuilder
    private func comparison(_ check: Fingerstick) -> some View {
        if let sensor = check.sensor, let difference = check.difference {
            VStack(spacing: 2) {
                Text("Sensor then: \(unit.format(sensor))")
                    .scaledFont(size: 12, weight: .semibold)
                Text(differenceText(difference))
                    .scaledFont(size: 11, weight: .bold, design: .rounded)
                    .foregroundStyle(check.agrees == true ? GlucoseRange.inRange.color : .orange)
                if !check.steady {
                    Label("Changing fast: left out of the averages", systemImage: "bolt.fill")
                        .scaledFont(size: 9)
                        .foregroundStyle(.orange)
                }
            }
            .frame(maxWidth: .infinity)
        } else {
            Text("No sensor reading that close in time; it's saved without a comparison.")
                .scaledFont(size: 10)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
    }

    private func differenceText(_ d: Double) -> String {
        guard unit.format(abs(d)) != unit.format(0) else { return L("Same as the meter") }
        return d > 0 ? L("Sensor \(unit.format(abs(d))) higher") : L("Sensor \(unit.format(abs(d))) lower")
    }

    private func stepButton(_ icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon).scaledFont(size: 13, weight: .bold)
        }
        .buttonStyle(.plain)
        .frame(width: 32, height: 32)
        .background(Circle().fill(.white.opacity(0.12)))
    }
}

/// How the sensor compares with the meter: this sensor's checks and what they
/// add up to, and the last sensor's for comparison. On the Stats page once
/// this sensor has a check (`always` on the Sensors page).
struct FingerstickCard: View {
    @EnvironmentObject private var store: GlucoseStore
    var always = false
    /// Watched so the card updates when a check is added or deleted.
    @AppStorage(Fingersticks.key, store: AppGroup.defaults) private var stored: Data?
    @State private var deleting: Fingerstick?

    var body: some View {
        let checks = Fingersticks.load()
        let log = SensorComparison.log.sorted { $0.activated < $1.activated }
        let groups = Fingersticks.bySensor(checks, log: log)
        let current = log.last
        let currentChecks = current.map { c in checks.filter { $0.date >= c.activated } } ?? []
        if always || !currentChecks.isEmpty {
            card(current: current, checks: currentChecks,
                 accuracy: groups.last { $0.sensor == current }?.accuracy,
                 previous: groups.last { $0.sensor != current })
                .confirmationDialog("Delete this check?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
                                    presenting: deleting) { check in
                    Button("Delete", role: .destructive) { Fingersticks.remove(check) }
                }
        }
    }

    private func card(current: SensorRecord?, checks: [Fingerstick], accuracy: SensorAccuracy?,
                      previous: (sensor: SensorRecord, accuracy: SensorAccuracy)?) -> some View {
        let unit = store.unit
        return VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 5) {
                Image(systemName: "drop.fill").foregroundStyle(fingerTint)
                Text("Fingerstick checks")
                    .scaledFont(size: 13, weight: .bold, design: .rounded)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
            }
            if let accuracy {
                Text(accuracy.verdict(unit: unit))
                    .scaledFont(size: 12, weight: .semibold)
                    .foregroundStyle(accuracy.leaning == 0 ? GlucoseRange.inRange.color : .orange)
                    .fixedSize(horizontal: false, vertical: true)
                Text(plural(accuracy.used, "1 check", "\(accuracy.used) checks") + L(" · \(Int((accuracy.agreement * 100).rounded()))% within 15/15 · MARD \(Int((accuracy.mard * 100).rounded()))%"))
                    .scaledFont(size: 9)
                    .foregroundStyle(.secondary)
            } else if checks.isEmpty {
                Text("None for this sensor yet. A check or two in the first days shows whether it reads high or low.")
                    .scaledFont(size: 10)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            ForEach(checks.suffix(3).reversed()) { check in
                Button { deleting = check } label: { row(check, unit: unit) }
                    .buttonStyle(.plain)
            }
            if let previous {
                let bias = previous.accuracy.bias
                Text("Sensor from \(previous.sensor.activated.formatted(.dateTime.month(.abbreviated).day())): \(previous.accuracy.leaning == 0 ? L("close to the meter") : bias > 0 ? L("\(unit.format(abs(bias))) high") : L("\(unit.format(abs(bias))) low")) (\(previous.accuracy.used))")
                    .scaledFont(size: 9)
                    .foregroundStyle(.secondary)
            }
            NavigationLink(destination: FingerstickEntryView()) {
                Label("Add check", systemImage: "plus")
                    .scaledFont(size: 13, weight: .semibold)
                    .frame(maxWidth: .infinity)
            }
            .tint(fingerTint)
            .padding(.top, 2)
        }
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardSurface()
    }

    private func row(_ check: Fingerstick, unit: GlucoseUnit) -> some View {
        HStack(spacing: 6) {
            Text(check.date, format: .dateTime.weekday(.abbreviated).hour().minute())
                .scaledFont(size: 10)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            Spacer(minLength: 2)
            Text(unit.format(check.meter))
                .scaledFont(size: 12, weight: .bold, design: .rounded)
            if let difference = check.difference {
                Text((difference >= 0 ? "+" : "−") + unit.format(abs(difference)))
                    .scaledFont(size: 11, weight: .bold, design: .rounded)
                    .foregroundStyle(!check.steady ? .secondary : check.agrees == true ? GlucoseRange.inRange.color : .orange)
            }
            if !check.steady {
                Image(systemName: "bolt.fill").scaledFont(size: 8).foregroundStyle(.secondary)
            }
        }
        .monospacedDigit()
        .accessibilityElement(children: .combine)
        .accessibilityHint("Tap to delete")
    }
}
