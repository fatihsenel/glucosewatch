import SwiftUI

/// Shown on the main page while below range: logs the fast carbs and starts the recheck.
struct TreatButton: View {
    /// Dark button, for the glance style's solid low-colour page.
    var inverted = false
    @EnvironmentObject private var store: GlucoseStore
    @State private var working = false

    var body: some View {
        Button {
            working = true
            Task {
                await store.treatLow()
                working = false
            }
        } label: {
            HStack(spacing: 4) {
                Image(systemName: "cube.fill")
                Text("Treated · \(Int(store.treatmentCarbs)) g")
            }
            // Slimmer on small watches, where every point of height goes to the dial.
            .scaledFont(size: RingsCard.narrow ? 11 : 12, weight: .bold, design: .rounded)
            // Hugs its label rather than spanning the row: full width ran into
            // the rounded bottom corners on the Ultra's screen.
            .lineLimit(1)
            .padding(.horizontal, 14)
            .frame(minHeight: RingsCard.narrow ? 21 : 26)
            .background(Capsule().fill(inverted ? Color.black.opacity(0.85) : GlucoseRange.low.color))
            .foregroundStyle(inverted ? GlucoseRange.low.color : .black)
        }
        .buttonStyle(.plain)
        .disabled(working)
        .accessibilityHint("Logs \(Int(store.treatmentCarbs)) grams of fast carbs and reminds you to recheck in \(store.recheckMinutes) minutes")
    }
}

/// Countdown to the recheck after treating a low. Tap to undo a mis-tap.
struct TreatmentPill: View {
    let recheckAt: Date
    let now: Date
    @EnvironmentObject private var store: GlucoseStore
    @State private var confirmUndo = false

    var body: some View {
        Button { confirmUndo = true } label: {
            HStack(spacing: 4) {
                Image(systemName: "timer")
                if recheckAt > now {
                    Text("Recheck")
                    Text(timerInterval: now...recheckAt, countsDown: true)
                        .monospacedDigit()
                } else {
                    Text("Recheck now")
                }
            }
            .scaledFont(size: 12, weight: .semibold, design: .rounded)
            .lineLimit(1)
            .padding(.horizontal, 8)
            .frame(minHeight: 22)
            .background(Capsule().fill(GlucoseRange.low.color.opacity(0.22)))
            .foregroundStyle(GlucoseRange.low.color)
        }
        .buttonStyle(.plain)
        .confirmationDialog("Undo the low treatment?", isPresented: $confirmUndo) {
            Button("Undo", role: .destructive) { store.cancelTreatment() }
        } message: {
            Text("Removes the \(Int(store.treatmentCarbs)) g and the recheck reminder.")
        }
    }
}

/// The recheck countdown drawn on the dial: a ring around it that runs down,
/// and the time left under the number. Tap the time to undo.
struct RecheckRing: View {
    let treatment: LowTreatment.Active
    let now: Date

    var body: some View {
        let total = max(treatment.recheckAt.timeIntervalSince(treatment.startedAt), 1)
        let left = min(max(treatment.recheckAt.timeIntervalSince(now) / total, 0), 1)
        let color = GlucoseRange.low.color
        ZStack {
            Circle().stroke(color.opacity(0.18), lineWidth: 3)
            Circle()
                .trim(from: 0, to: left)
                .stroke(color, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                .rotationEffect(.degrees(-90))
                // A short step at each of the page's 15-second updates. A 15-second
                // linear animation looked smoother but kept the watch redrawing the
                // ring 60 times a second for the whole recheck wait.
                .animation(.easeInOut(duration: 0.6), value: left)
        }
        .padding(-9)
        .accessibilityHidden(true)
    }
}

struct RecheckBadge: View {
    let recheckAt: Date
    let now: Date
    @EnvironmentObject private var store: GlucoseStore
    @State private var confirmUndo = false

    var body: some View {
        Button { confirmUndo = true } label: {
            HStack(spacing: 2) {
                Image(systemName: "timer")
                if recheckAt > now {
                    Text(timerInterval: now...recheckAt, countsDown: true)
                        .monospacedDigit()
                } else {
                    Text("Recheck")
                }
            }
            .scaledFont(size: 11, weight: .bold, design: .rounded)
            .lineLimit(1)
            .fixedSize()
            .foregroundStyle(GlucoseRange.low.color)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(recheckAt > now ? "Recheck in \(max(1, Int(recheckAt.timeIntervalSince(now) / 60))) minutes" : "Recheck now")
        .accessibilityHint("Double tap to undo the low treatment")
        .confirmationDialog("Undo the low treatment?", isPresented: $confirmUndo) {
            Button("Undo", role: .destructive) { store.cancelTreatment() }
        } message: {
            Text("Removes the \(Int(store.treatmentCarbs)) g and the recheck reminder.")
        }
    }
}
