import SwiftUI
import WatchKit

/// "How likely is a low tonight?": the answer, the reading and its reasons.
/// From the Control Center button, the Smart Stack at bedtime, the night card
/// or glucosewatch://bedtime.
struct BedtimeCheckView: View {
    @EnvironmentObject private var store: GlucoseStore
    @State private var check: BedtimeCheck?
    @State private var refreshing = false

    var body: some View {
        ScrollView {
            if let check {
                content(check)
            } else {
                ProgressView().padding(.top, 30)
            }
        }
        .pageTitle(L("Bedtime check"), icon: "moon.zzz.fill", color: check.map { color($0.level) } ?? .indigo, back: true)
        .task(id: store.snapshot?.current.date) { await load() }
    }

    private func load() async {
        let snapshot = store.snapshot, events = store.events
        let result = await Task.detached {
            BedtimeCheck.current(snapshot, readings: HistoryStore.load(), events: events)
        }.value
        let first = check == nil
        check = result
        if first { WKInterfaceDevice.current().play(result.level == .calm ? .success : .directionDown) }
    }

    @ViewBuilder
    private func content(_ check: BedtimeCheck) -> some View {
        let tint = color(check.level)
        VStack(spacing: 8) {
            Image(systemName: symbol(check.level))
                .scaledFont(size: 32, weight: .bold)
                .foregroundStyle(tint.gradient)
                .symbolEffect(.bounce, value: check.level)
            Text(check.title)
                .scaledFont(size: 18, weight: .heavy, design: .rounded)
                .foregroundStyle(tint)
                .multilineTextAlignment(.center)
            if let mgdl = check.mgdl {
                HStack(spacing: 6) {
                    Text(store.unit.format(mgdl))
                        .scaledFont(size: 16, weight: .bold, design: .rounded)
                    if let in30 = check.in30 {
                        Image(systemName: "arrow.right").scaledFont(size: 10, weight: .bold).foregroundStyle(.secondary)
                        Text("~\(store.unit.format(in30)) in 30 min")
                            .scaledFont(size: 12, weight: .semibold)
                            .foregroundStyle(.secondary)
                    }
                }
                .monospacedDigit()
            }
            Text(check.detail)
                .scaledFont(size: 12)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)

            if !check.reasons.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(check.reasons, id: \.self) { reason in
                        HStack(alignment: .firstTextBaseline, spacing: 5) {
                            Circle().fill(tint).frame(width: 5, height: 5)
                            Text(reason)
                                .scaledFont(size: 11)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(8)
                .cardSurface(cornerRadius: 12, opacity: 0.08)
            }

            nights(check)

            Button {
                refreshing = true
                Task {
                    await store.refresh(force: true)
                    await load()
                    refreshing = false
                    WKInterfaceDevice.current().play(.click)
                }
            } label: {
                Label(refreshing ? "Checking…" : "Check again", systemImage: "arrow.clockwise")
                    .scaledFont(size: 13, weight: .semibold)
                    .frame(maxWidth: .infinity)
            }
            .disabled(refreshing)
            Text("Based on your readings, what you've logged and your recent nights. Your own plan and how you feel come first.")
                .scaledFont(size: 9)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .padding(.horizontal, 4)
        .accessibilityElement(children: .combine)
    }

    /// The last two weeks as a row of nights: a dot each, red with a low.
    @ViewBuilder
    private func nights(_ check: BedtimeCheck) -> some View {
        if check.nights >= BedtimeCheck.minimumNights {
            VStack(spacing: 3) {
                Text(check.nightsWithLows == 0 ? "No lows in your last \(check.nights) nights"
                     : "Lows on \(check.nightsWithLows) of your last \(check.nights) nights")
                    .scaledFont(size: 10, weight: .semibold)
                    .foregroundStyle(.secondary)
                HStack(spacing: 3) {
                    ForEach(0..<check.nights, id: \.self) { i in
                        Circle()
                            .fill(i < check.nightsWithLows ? GlucoseRange.low.color : GlucoseRange.inRange.color.opacity(0.5))
                            .frame(width: 6, height: 6)
                    }
                }
                .accessibilityHidden(true)
            }
        } else {
            Text("Not enough nights yet to count lows (\(check.nights) of \(BedtimeCheck.minimumNights)).")
                .scaledFont(size: 9)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
    }

    private func color(_ level: BedtimeCheck.Level) -> Color {
        switch level {
        case .calm: return GlucoseRange.inRange.color
        case .some: return .yellow
        case .higher: return GlucoseRange.low.color
        case .noData: return .gray
        }
    }

    private func symbol(_ level: BedtimeCheck.Level) -> String {
        switch level {
        case .calm: return "moon.stars.fill"
        case .some: return "moon.haze.fill"
        case .higher: return "exclamationmark.triangle.fill"
        case .noData: return "antenna.radiowaves.left.and.right.slash"
        }
    }
}
