import SwiftUI

/// What happened while the app wasn't on screen: background checks and how
/// far apart they came, refresh errors, why alerts were or weren't sent, and
/// whether the app itself crashed or froze.
struct DiagnosticsView: View {
    @EnvironmentObject private var store: GlucoseStore
    @State private var entries: [DiagnosticEntry] = []
    @State private var health: [HealthEvent] = []
    @State private var confirmClear = false
    @State private var fetches = FetchRecord()

    var body: some View {
        let now = Date.now
        let timing = Diagnostics.timing(entries, since: now.addingTimeInterval(-86_400))
        let week = AppHealth.summary(health, since: now.addingTimeInterval(-7 * 86_400))
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                statusHeader(week: week, timing: timing)
                openCard(fetches)
                backgroundCard(timing, now: now)
                healthCard(week)
                logSection(now: now)
            }
            .padding(.horizontal, 4)
        }
        .navigationTitle("Diagnostics")
        .onAppear(perform: load)
        .confirmationDialog("Clear the diagnostics log?", isPresented: $confirmClear) {
            Button("Clear", role: .destructive) {
                Diagnostics.clear()
                AppHealth.save([])
                entries = []
                health = []
            }
        }
    }

    private func load() {
        entries = Diagnostics.load()
        fetches = FetchRecord.load()
        health = AppHealth.load()
        #if DEBUG
        if ProcessInfo.processInfo.environment["DIAG_DEMO"] == "1" { health = Self.demoHealth }
        #endif
    }

    // MARK: Status

    /// One line on top: is anything wrong?
    private func statusHeader(week: HealthSummary, timing: BackgroundTiming) -> some View {
        let problem = ConnectionHealth.state?.problem
        let failing = fetches.todayFailures > 0
            && (fetches.lastFailure ?? .distantPast) > (fetches.lastSuccess ?? .distantPast)
        let (symbol, color, title, detail): (String, Color, String, String) = {
            if let problem {
                return ("wifi.exclamationmark", .orange, problem.title, L("LibreLinkUp isn't answering normally."))
            }
            if failing {
                return ("exclamationmark.triangle.fill", .orange, L("Last fetch failed"), fetches.lastFailureReason ?? "")
            }
            if week.exits > 0 {
                return ("exclamationmark.octagon.fill", .orange, L("Closed \(week.exits)× this week"),
                        L("It crashed or watchOS closed it while open. Details under App health."))
            }
            if week.hangs > 0 {
                return ("hourglass", .yellow, L("Froze \(week.hangs)× this week"), L("Details under App health."))
            }
            return ("checkmark.seal.fill", GlucoseRange.inRange.color, L("All good"),
                    timing.runs > 0 ? L("Fetching normally, \(timing.runs) background checks in 24 h.") : L("Fetching normally."))
        }()
        return HStack(spacing: 10) {
            Image(systemName: symbol)
                .scaledFont(size: 18, weight: .semibold)
                .foregroundStyle(color)
                .frame(width: 34, height: 34)
                .background(Circle().fill(color.opacity(0.18)))
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .scaledFont(size: 15, weight: .bold, design: .rounded)
                    .lineLimit(2)
                    .minimumScaleFactor(0.8)
                if !detail.isEmpty {
                    Text(detail)
                        .scaledFont(size: 10)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(10)
        .background(
            RoundedRectangle(cornerRadius: 16)
                .fill(LinearGradient(colors: [color.opacity(0.28), color.opacity(0.08)],
                                     startPoint: .topLeading, endPoint: .bottomTrailing))
        )
        .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(color.opacity(0.35), lineWidth: 1))
        .accessibilityElement(children: .combine)
    }

    // MARK: While open

    private func openCard(_ f: FetchRecord) -> some View {
        Card(title: L("While open · today"), icon: "antenna.radiowaves.left.and.right", color: .blue) {
            HStack(spacing: 4) {
                Tile(value: "\(f.todayCount)", label: L("FETCHES"))
                Tile(value: "\(f.todayFailures)", label: L("FAILED"),
                     tint: f.todayFailures > 0 ? GlucoseRange.high.color : .white)
                Tile(value: f.lastLag.map { L("\(Int($0.rounded()))s") } ?? "–", label: L("BEHIND"),
                     tint: (f.lastLag ?? 0) > 90 ? .orange : .white)
            }
            if store.ecoPolling {
                Pill(icon: "leaf.fill",
                     text: store.ecoActive ? L("Eco: every 5 min while steady") : L("Eco on: every minute while it moves"),
                     color: .green)
                Pill(icon: "battery.100percent.bolt", text: ecoSavedText(f.todayEcoSaved ?? 0), color: .green)
            }
            Footnote(openFooter(f))
        }
    }

    /// Fetches eco checking skipped today, against what was made.
    private func ecoSavedText(_ saved: Int) -> String {
        guard saved > 0 else { return L("No fetches saved yet today") }
        let made = fetches.todayCount
        let share = made + saved > 0 ? Int((Double(saved) / Double(made + saved) * 100).rounded()) : 0
        return plural(saved, "Saved 1 fetch today (\(share)% fewer)", "Saved \(saved) fetches today (\(share)% fewer)")
    }

    private func openFooter(_ f: FetchRecord) -> String {
        var parts: [String] = []
        if let ok = f.lastSuccess {
            var s = L("Last fetch \(ok.formatted(date: .omitted, time: .standard))")
            if let d = f.lastDuration { s += LF(", took %.1f s", d) }
            parts.append(s)
        } else {
            parts.append(L("No fetch yet"))
        }
        if let failed = f.lastFailure, let why = f.lastFailureReason {
            parts.append(L("Last failure \(failed.formatted(date: .omitted, time: .shortened)): \(why)"))
        }
        if let state = ConnectionHealth.state, let next = ConnectionHealth.nextAttempt(state), next > .now {
            parts.append(L("Waiting until \(next.formatted(date: .omitted, time: .shortened)) (\(state.problem.title)) before asking again"))
        }
        parts.append(L("Asks just after each new reading is due. Behind = how old the newest reading was when it arrived."))
        return parts.joined(separator: " · ")
    }

    // MARK: Background

    private func backgroundCard(_ t: BackgroundTiming, now: Date) -> some View {
        Card(title: L("Background · 24 h"), icon: "moon.zzz.fill", color: .indigo) {
            HStack(spacing: 4) {
                Tile(value: "\(t.runs)", label: L("RUNS"))
                Tile(value: t.medianGap.map(minutes) ?? "–", label: L("TYPICAL GAP"))
                Tile(value: t.longestGap.map(minutes) ?? "–", label: L("LONGEST"),
                     tint: (t.longestGap ?? 0) > 45 * 60 ? GlucoseRange.high.color : .white)
            }
            RunStrip(runs: entries.filter { $0.kind == .backgroundStart }.flatMap(runDates), now: now)
            Footnote(backgroundFooter(t))
        }
    }

    /// A collapsed entry stands for `count` runs; spread them between first and last.
    private func runDates(_ e: DiagnosticEntry) -> [Date] {
        guard e.count > 1 else { return [e.date] }
        let step = e.last.timeIntervalSince(e.date) / Double(e.count - 1)
        return (0..<e.count).map { e.date.addingTimeInterval(Double($0) * step) }
    }

    private func backgroundFooter(_ t: BackgroundTiming) -> String {
        var parts: [String] = []
        if let last = t.lastRun {
            parts.append(L("Last run \(last.formatted(.relative(presentation: .named)))"))
        } else {
            parts.append(L("No background checks yet. They start once the app has been closed for a while."))
        }
        if t.unfinished > 0 {
            parts.append(L("\(t.unfinished) stopped early by watchOS"))
        }
        parts.append(L("Asked for every \(Int(BackgroundRefresh.interval / 60)) min; watchOS decides the real timing."))
        return parts.joined(separator: " · ")
    }

    // MARK: App health

    private func healthCard(_ s: HealthSummary) -> some View {
        Card(title: L("App health · 7 days"), icon: "heart.text.square.fill", color: .pink) {
            HStack(spacing: 4) {
                Tile(value: "\(s.exits)", label: L("CLOSED"), tint: s.exits > 0 ? .orange : .white)
                Tile(value: "\(s.hangs)", label: L("FREEZES"), tint: s.hangs > 0 ? .yellow : .white)
            }
            let recent = Array(health.suffix(5).reversed())
            if recent.isEmpty {
                Footnote(L("No unexpected closes or freezes recorded."))
            } else {
                VStack(spacing: 6) {
                    ForEach(recent) { e in
                        LogRow(symbol: e.symbol, color: healthColor(e.kind), message: e.title,
                               detail: L("\(when(e.date)) · build \(e.build)"))
                    }
                }
            }
            Footnote(L("Noticed by the app itself and kept on the watch. Closed = it crashed or watchOS shut it while open."))
        }
    }

    private func healthColor(_ kind: HealthEvent.Kind) -> Color {
        switch kind {
        case .unexpectedExit: .orange
        case .hang: .yellow
        case .safeMode: .mint
        }
    }

    // MARK: Log

    @ViewBuilder private func logSection(now: Date) -> some View {
        let days = Dictionary(grouping: entries) { Calendar.current.startOfDay(for: $0.last) }
        let order = days.keys.sorted(by: >)
        HStack(spacing: 6) {
            Image(systemName: "list.bullet.rectangle.fill")
                .scaledFont(size: 10, weight: .bold)
                .foregroundStyle(.white)
                .frame(width: 20, height: 20)
                .background(RoundedRectangle(cornerRadius: 6).fill(Color.gray.gradient))
            Text(String(localized: "Log (diagnostics)", defaultValue: "Log", bundle: Localized.bundle))
                .scaledFont(size: 12, weight: .bold, design: .rounded)
        }
        .padding(.top, 4)
        if entries.isEmpty {
            Footnote(L("Nothing logged yet. Background checks, errors and alert decisions show up here."))
        } else {
            ForEach(order, id: \.self) { day in
                Text(dayTitle(day, now: now).uppercased(with: .current))
                    .scaledFont(size: 9, weight: .semibold)
                    .foregroundStyle(.secondary)
                    .padding(.top, 2)
                    .padding(.leading, 2)
                VStack(spacing: 7) {
                    ForEach((days[day] ?? []).sorted { $0.last > $1.last }) { e in
                        LogRow(symbol: e.kind.symbol, color: color(e.kind), message: e.message, detail: when(e))
                    }
                }
                .padding(8)
                .cardSurface(cornerRadius: 14, opacity: 0.06)
            }
        }
        if !entries.isEmpty || !health.isEmpty {
            Button(role: .destructive) { confirmClear = true } label: {
                Label("Clear log", systemImage: "trash")
                    .frame(maxWidth: .infinity)
            }
            .tint(.red)
            .padding(.top, 4)
        }
    }

    private func dayTitle(_ day: Date, now: Date) -> String {
        let cal = Calendar.current
        if cal.isDate(day, inSameDayAs: now) { return L("Today") }
        if let y = cal.date(byAdding: .day, value: -1, to: now), cal.isDate(day, inSameDayAs: y) { return L("Yesterday") }
        return day.formatted(.dateTime.weekday(.wide))
    }

    private func when(_ d: Date) -> String {
        Calendar.current.isDateInToday(d)
            ? d.formatted(date: .omitted, time: .shortened)
            : d.formatted(.dateTime.weekday(.abbreviated).hour().minute())
    }

    private func when(_ e: DiagnosticEntry) -> String {
        let time = { (d: Date) in d.formatted(date: .omitted, time: .shortened) }
        guard e.count > 1 else { return time(e.date) }
        return "\(time(e.date))–\(time(e.last)) · ×\(e.count)"
    }

    private func minutes(_ seconds: TimeInterval) -> String {
        let m = Int((seconds / 60).rounded())
        return m < 60 ? L("\(m) min") : LF("%.1f h", Double(m) / 60)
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

    #if DEBUG
    /// DIAG_DEMO=1: sample app-health events, for screenshots.
    private static var demoHealth: [HealthEvent] {
        let now = Date.now
        return [
            HealthEvent(date: now.addingTimeInterval(-3 * 86_400), kind: .unexpectedExit, build: "15"),
            HealthEvent(date: now.addingTimeInterval(-26 * 3600), kind: .hang, build: "16", seconds: 2.6),
        ]
    }
    #endif
}

// MARK: - Pieces

/// A section: coloured icon, title, then its content on a soft card.
private struct Card<Content: View>: View {
    let title: String
    let icon: String
    let color: Color
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: icon)
                    .scaledFont(size: 10, weight: .bold)
                    .foregroundStyle(.white)
                    .frame(width: 20, height: 20)
                    .background(RoundedRectangle(cornerRadius: 6).fill(color.gradient))
                Text(title)
                    .scaledFont(size: 12, weight: .bold, design: .rounded)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            content
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardSurface(cornerRadius: 16, opacity: 0.08)
    }
}

/// A number with a small caption under it, on its own dim cell.
private struct Tile: View {
    let value: String
    let label: String
    var tint: Color = .white

    var body: some View {
        VStack(spacing: 1) {
            Text(value)
                .scaledFont(size: 15, weight: .bold, design: .rounded)
                .monospacedDigit()
                .foregroundStyle(tint)
                .minimumScaleFactor(0.6)
                .lineLimit(1)
            Text(label)
                .scaledFont(size: 7, weight: .semibold)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .padding(.vertical, 5)
        .frame(maxWidth: .infinity)
        .cardSurface(cornerRadius: 9, opacity: 0.07)
        .accessibilityElement(children: .combine)
    }
}

private struct Pill: View {
    let icon: String
    let text: String
    let color: Color

    var body: some View {
        Label(text, systemImage: icon)
            .scaledFont(size: 10, weight: .semibold)
            .foregroundStyle(color)
            .lineLimit(2)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(Capsule().fill(color.opacity(0.15)))
    }
}

private struct Footnote: View {
    let text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text)
            .scaledFont(size: 9)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }
}

private struct LogRow: View {
    let symbol: String
    let color: Color
    let message: String
    let detail: String

    var body: some View {
        HStack(alignment: .top, spacing: 7) {
            Image(systemName: symbol)
                .scaledFont(size: 9, weight: .bold)
                .foregroundStyle(color)
                .frame(width: 18, height: 18)
                .background(Circle().fill(color.opacity(0.18)))
            VStack(alignment: .leading, spacing: 1) {
                Text(message)
                    .scaledFont(size: 11)
                    .fixedSize(horizontal: false, vertical: true)
                Text(detail)
                    .scaledFont(size: 9)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .combine)
    }
}

/// The last 24 hours as a line, with a tick for each background run, so
/// long gaps stand out at a glance.
private struct RunStrip: View {
    let runs: [Date]
    let now: Date

    var body: some View {
        let start = now.addingTimeInterval(-86_400)
        let shown = runs.filter { $0 >= start && $0 <= now }
        VStack(spacing: 2) {
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(.white.opacity(0.1)).frame(height: 4)
                    ForEach(Array(shown.enumerated()), id: \.offset) { _, d in
                        Capsule()
                            .fill(Color.indigo.gradient)
                            .frame(width: 3, height: 12)
                            .offset(x: geo.size.width * (d.timeIntervalSince(start) / 86_400) - 1.5)
                    }
                }
                .frame(maxHeight: .infinity)
            }
            .frame(height: 14)
            HStack {
                Text("24 h ago")
                Spacer()
                Text("now")
            }
            .scaledFont(size: 8)
            .foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(shown.count) background checks in the last 24 hours")
    }
}
