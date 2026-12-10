import SwiftUI

/// What happened while the app wasn't on screen: background checks and how
/// far apart they came, refresh errors, and why alerts were or weren't sent.
struct DiagnosticsView: View {
    @State private var entries: [DiagnosticEntry] = []
    @State private var confirmClear = false
    @State private var fetches = FetchRecord()

    var body: some View {
        let timing = Diagnostics.timing(entries, since: .now.addingTimeInterval(-86_400))
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                openSummary(fetches)
                summary(timing)

                if entries.isEmpty {
                    Text("Nothing logged yet. Background checks, errors and alert decisions show up here.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(entries.reversed()) { entry in
                        row(entry)
                    }
                    Button(role: .destructive) { confirmClear = true } label: {
                        Label("Clear log", systemImage: "trash")
                            .frame(maxWidth: .infinity)
                    }
                    .tint(.red)
                    .padding(.top, 4)
                }
            }
            .padding(.horizontal, 4)
        }
        .navigationTitle("Diagnostics")
        .onAppear {
            entries = Diagnostics.load()
            fetches = FetchRecord.load()
        }
        .confirmationDialog("Clear the diagnostics log?", isPresented: $confirmClear) {
            Button("Clear", role: .destructive) {
                Diagnostics.clear()
                entries = []
            }
        }
    }

    /// Fetches while the app is on screen: how fresh, how fast, what failed.
    private func openSummary(_ f: FetchRecord) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("While open · today")
                .scaledFont(size: 12, weight: .bold, design: .rounded)
            HStack(spacing: 6) {
                tile("FETCHES", "\(f.todayCount)")
                tile("FAILED", "\(f.todayFailures)",
                     tint: f.todayFailures > 0 ? GlucoseRange.high.color : .white)
                tile("BEHIND", f.lastLag.map { "\(Int($0.rounded()))s" } ?? "–")
            }
            Text(openFooter(f))
                .scaledFont(size: 9)
                .foregroundStyle(.secondary)
        }
        .padding(8)
        .background(RoundedRectangle(cornerRadius: 14).fill(.white.opacity(0.08)))
    }

    private func openFooter(_ f: FetchRecord) -> String {
        var parts: [String] = []
        if let ok = f.lastSuccess {
            var s = "Last fetch \(ok.formatted(date: .omitted, time: .standard))"
            if let d = f.lastDuration { s += String(format: ", took %.1f s", d) }
            parts.append(s)
        } else {
            parts.append("No fetch yet")
        }
        if let failed = f.lastFailure, let why = f.lastFailureReason {
            parts.append("Last failure \(failed.formatted(date: .omitted, time: .shortened)): \(why)")
        }
        if let state = ConnectionHealth.state, let next = ConnectionHealth.nextAttempt(state), next > .now {
            parts.append("Waiting until \(next.formatted(date: .omitted, time: .shortened)) (\(state.problem.title.lowercased())) before asking again")
        }
        parts.append("Asks just after each new reading is due, about once a minute. Behind = how old the newest reading was when it arrived.")
        return parts.joined(separator: " · ")
    }

    private func summary(_ t: BackgroundTiming) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Background checks · 24 h")
                .scaledFont(size: 12, weight: .bold, design: .rounded)
            HStack(spacing: 6) {
                tile("RUNS", "\(t.runs)")
                tile("TYPICAL GAP", t.medianGap.map(minutes) ?? "–")
                tile("LONGEST", t.longestGap.map(minutes) ?? "–",
                     tint: (t.longestGap ?? 0) > 45 * 60 ? GlucoseRange.high.color : .white)
            }
            Text(footer(t))
                .scaledFont(size: 9)
                .foregroundStyle(.secondary)
        }
        .padding(8)
        .background(RoundedRectangle(cornerRadius: 14).fill(.white.opacity(0.08)))
    }

    private func footer(_ t: BackgroundTiming) -> String {
        var parts: [String] = []
        if let last = t.lastRun {
            parts.append("Last \(last.formatted(.relative(presentation: .named)))")
        } else {
            parts.append("No background checks yet. They start once the app has been closed for a while.")
        }
        if t.unfinished > 0 {
            parts.append("\(t.unfinished) stopped early by watchOS")
        }
        parts.append("Asked for every \(Int(BackgroundRefresh.interval / 60)) min; watchOS decides the real timing.")
        return parts.joined(separator: " · ")
    }

    private func tile(_ title: String, _ value: String, tint: Color = .white) -> some View {
        VStack(spacing: 0) {
            Text(value)
                .scaledFont(size: 14, weight: .bold, design: .rounded)
                .foregroundStyle(tint)
                .minimumScaleFactor(0.6)
                .lineLimit(1)
            Text(title)
                .scaledFont(size: 7, weight: .semibold)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity)
    }

    private func row(_ e: DiagnosticEntry) -> some View {
        HStack(alignment: .top, spacing: 6) {
            Image(systemName: e.kind.symbol)
                .scaledFont(size: 11)
                .foregroundStyle(color(e.kind))
                .frame(width: 14)
            VStack(alignment: .leading, spacing: 1) {
                Text(e.message)
                    .scaledFont(size: 11)
                    .fixedSize(horizontal: false, vertical: true)
                Text(when(e))
                    .scaledFont(size: 9)
                    .foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func when(_ e: DiagnosticEntry) -> String {
        let format = { (d: Date) in
            Calendar.current.isDateInToday(d)
                ? d.formatted(date: .omitted, time: .shortened)
                : d.formatted(.dateTime.weekday(.abbreviated).hour().minute())
        }
        guard e.count > 1 else { return format(e.date) }
        return "\(format(e.date))–\(format(e.last)) · ×\(e.count)"
    }

    private func minutes(_ seconds: TimeInterval) -> String {
        let m = Int((seconds / 60).rounded())
        return m < 60 ? "\(m) min" : String(format: "%.1f h", Double(m) / 60)
    }

    private func color(_ kind: DiagnosticEntry.Kind) -> Color {
        switch kind {
        case .backgroundStart: return .indigo
        case .backgroundEnd: return GlucoseRange.inRange.color
        case .schedule: return .gray
        case .refreshError: return .orange
        case .alert: return .pink
        case .alertSkipped: return .secondary
        case .info: return .teal
        }
    }
}
