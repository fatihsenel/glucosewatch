import SwiftUI
import WatchKit

extension SensorSite {
    var color: Color { self == .left ? .cyan : .purple }
}

/// Which arm the sensor in use is on: one tap to note it, and which arm the
/// one before was on.
struct SensorSiteCard: View {
    let current: SensorLog.Bar
    let previous: SensorSite?
    let choose: (SensorSite?) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 5) {
                Image(systemName: "figure.arms.open").foregroundStyle(.teal)
                Text(current.site == nil ? "Which arm is it on?" : "This sensor")
                    .scaledFont(size: 13, weight: .bold, design: .rounded)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            HStack(spacing: 6) {
                ForEach(SensorSite.allCases, id: \.self) { site in
                    let on = current.site == site
                    Button {
                        WKInterfaceDevice.current().play(.click)
                        withAnimation(.snappy) { choose(on ? nil : site) }
                    } label: {
                        Text(site.name)
                            .scaledFont(size: 13, weight: .bold, design: .rounded)
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                            .frame(maxWidth: .infinity, minHeight: 40)
                            .foregroundStyle(on ? .black : site.color)
                            .background(RoundedRectangle(cornerRadius: 12)
                                .fill(on ? AnyShapeStyle(site.color.gradient) : AnyShapeStyle(site.color.opacity(0.2))))
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(on ? .isSelected : [])
                }
            }
            if let previous {
                Text(previous == .left ? "The one before was on your left arm." : "The one before was on your right arm.")
                    .scaledFont(size: 10)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(8)
        .cardSurface(cornerRadius: 14, opacity: 0.08)
    }
}

/// How long sensors last on each arm.
struct SensorSiteSummaryCard: View {
    let summaries: [SensorSite.Summary]

    var body: some View {
        let longest = summaries.compactMap(\.averageDays).max() ?? 0
        if longest > 0 {
            VStack(alignment: .leading, spacing: 6) {
                Text("By arm").scaledFont(size: 13, weight: .bold, design: .rounded)
                ForEach(summaries) { s in
                    VStack(alignment: .leading, spacing: 3) {
                        HStack {
                            Text(s.site.name).foregroundStyle(s.site.color)
                            Spacer(minLength: 0)
                            Text(s.averageDays.map { LF("%.1f days", $0) } ?? L("in use"))
                                .monospacedDigit()
                        }
                        .scaledFont(size: 12, weight: .semibold, design: .rounded)
                        GeometryReader { geo in
                            ZStack(alignment: .leading) {
                                Capsule().fill(.white.opacity(0.1))
                                Capsule().fill(s.site.color.gradient)
                                    .frame(width: geo.size.width * (s.averageDays ?? 0) / longest)
                            }
                        }
                        .frame(height: 5)
                        .accessibilityHidden(true)
                        Text(plural(s.count, "1 sensor", "\(s.count) sensors")
                             + (s.endedEarly > 0 ? L(" · \(s.endedEarly) ended early") : ""))
                            .scaledFont(size: 10)
                            .foregroundStyle(.secondary)
                    }
                    .accessibilityElement(children: .combine)
                }
            }
            .padding(8)
            .cardSurface(cornerRadius: 14, opacity: 0.08)
        }
    }
}

/// The arm on a past sensor's row; tap to set or correct it.
struct SensorSiteChip: View {
    let site: SensorSite?
    let choose: (SensorSite?) -> Void
    @State private var asking = false

    var body: some View {
        Button { asking = true } label: {
            HStack(spacing: 3) {
                Image(systemName: site == nil ? "plus" : "figure.arms.open")
                Text(site?.name ?? L("Add arm"))
            }
            .scaledFont(size: 11, weight: .semibold, design: .rounded)
            .foregroundStyle(site?.color ?? .secondary)
            .frame(maxWidth: .infinity, minHeight: 28, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .confirmationDialog("Which arm was it on?", isPresented: $asking) {
            ForEach(SensorSite.allCases, id: \.self) { s in Button(s.name) { choose(s) } }
            if site != nil { Button("Clear", role: .destructive) { choose(nil) } }
        }
    }
}

#if DEBUG
extension SensorSite {
    /// SITE_DEMO=1: four finished sensors, three with an arm, before the one in use.
    static func seedDemo() {
        guard ProcessInfo.processInfo.environment["SITE_DEMO"] == "1" else { return }
        let now = Date.now
        func sensor(_ from: Double, _ site: SensorSite?) -> SensorRecord {
            SensorRecord(serial: "SITE\(Int(from))", activated: now - from * 86_400, lifetimeDays: 14, lastSeen: now, site: site)
        }
        let log = [sensor(58, .left), sensor(44, .right), sensor(33.5, .left), sensor(19.5, nil), sensor(5.5, nil)]
        if let data = try? JSONEncoder().encode(log) { AppGroup.defaults.set(data, forKey: SensorLog.key) }
    }
}
#endif
