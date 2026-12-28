import SwiftUI
import WatchKit

extension LoggedEvent.Kind {
    var color: Color {
        switch self {
        case .meal: return .orange
        case .insulin: return .cyan
        case .exercise: return .mint
        case .note: return Color(white: 0.75)
        }
    }
}

/// Sheet for logging a meal, insulin, exercise or a note, with the last day's entries below.
struct LogEventView: View {
    @EnvironmentObject private var store: GlucoseStore
    @State private var pendingDelete: LoggedEvent?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 6) {
                        ForEach(LoggedEvent.Kind.allCases, id: \.self) { kind in
                            NavigationLink(value: kind) {
                                VStack(spacing: 4) {
                                    Image(systemName: kind.symbol)
                                        .scaledFont(size: 18, weight: .bold)
                                        .foregroundStyle(.black)
                                        .frame(width: 34, height: 34)
                                        .background(Circle().fill(kind.color.gradient))
                                    Text(kind.name)
                                        .scaledFont(size: 12, weight: .semibold)
                                }
                                .frame(maxWidth: .infinity, minHeight: 64)
                                .cardSurface()
                            }
                            .buttonStyle(.plain)
                        }
                        NavigationLink(destination: FingerstickEntryView()) {
                            VStack(spacing: 4) {
                                Image(systemName: "drop.fill")
                                    .scaledFont(size: 18, weight: .bold)
                                    .foregroundStyle(.black)
                                    .frame(width: 34, height: 34)
                                    .background(Circle().fill(Color(red: 1, green: 0.42, blue: 0.45).gradient))
                                Text("Fingerstick")
                                    .scaledFont(size: 12, weight: .semibold)
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.8)
                            }
                            .frame(maxWidth: .infinity, minHeight: 64)
                            .cardSurface()
                        }
                        .buttonStyle(.plain)
                    }

                    let recent = store.events
                        .filter { $0.date > .now.addingTimeInterval(-86_400) }
                        .sorted { $0.date > $1.date }
                    if !recent.isEmpty {
                        Text("LAST 24 HOURS")
                            .scaledFont(size: 10, weight: .semibold)
                            .foregroundStyle(.secondary)
                            .padding(.top, 4)
                        ForEach(recent) { event in
                            Button { pendingDelete = event } label: {
                                EventRow(event: event)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .padding(8)
                                    .cardSurface()
                            }
                            .buttonStyle(.plain)
                        }
                        Text("Tap an entry to delete it.")
                            .scaledFont(size: 10)
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(.horizontal, 4)
            }
            .pageTitle(L("Log"), icon: "plus", color: .white, back: true)
            .navigationDestination(for: LoggedEvent.Kind.self) { kind in
                EventEntryView(kind: kind)
            }
            .confirmationDialog(
                pendingDelete.map { "Delete \($0.detail)?" } ?? "",
                isPresented: Binding(get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } })
            ) {
                Button("Delete", role: .destructive) {
                    if let pendingDelete { store.delete(pendingDelete) }
                    pendingDelete = nil
                }
            }
        }
    }
}

struct EventRow: View {
    let event: LoggedEvent

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: event.kind.symbol)
                .scaledFont(size: 11, weight: .bold)
                .foregroundStyle(.black)
                .frame(width: 24, height: 24)
                .background(Circle().fill(event.kind.color))
            VStack(alignment: .leading, spacing: 0) {
                Text(event.detail)
                    .scaledFont(size: 14, weight: .semibold)
                    .lineLimit(1)
                Text(event.date, format: .dateTime.hour().minute())
                    .scaledFont(size: 11)
                    .foregroundStyle(.secondary)
            }
        }
    }
}

/// Amount (Crown or −/+), time, and Save.
struct EventEntryView: View {
    let kind: LoggedEvent.Kind
    @EnvironmentObject private var store: GlucoseStore
    @Environment(\.dismiss) private var dismiss
    @State private var amount: Double
    @State private var minutesAgo = 0
    @State private var text = ""

    init(kind: LoggedEvent.Kind, amount: Double? = nil) {
        self.kind = kind
        _amount = State(initialValue: amount ?? kind.defaultAmount)
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 10) {
                if kind == .note {
                    TextField("What happened?", text: $text)
                } else {
                    amountPicker
                    EntryFillView(kind: kind, amount: amount)
                }

                HStack(spacing: 4) {
                    ForEach([0, 15, 30, 60], id: \.self) { m in
                        Button { minutesAgo = m } label: {
                            Text(m == 0 ? "Now" : "-\(m)m")
                                .scaledFont(size: 11, weight: .bold, design: .rounded)
                                .frame(maxWidth: .infinity, minHeight: 26)
                                .background(Capsule().fill(minutesAgo == m ? kind.color : .white.opacity(0.12)))
                                .foregroundStyle(minutesAgo == m ? .black : .white)
                        }
                        .buttonStyle(.plain)
                    }
                }

                Button {
                    store.log(LoggedEvent(
                        date: .now.addingTimeInterval(-Double(minutesAgo) * 60),
                        kind: kind,
                        amount: kind == .note ? nil : amount,
                        text: kind == .note ? text : nil
                    ))
                    WKInterfaceDevice.current().play(.success)
                    dismiss()
                } label: {
                    Label("Save", systemImage: "checkmark")
                        .scaledFont(size: 15, weight: .bold)
                        .frame(maxWidth: .infinity)
                }
                .tint(kind.color)
                .disabled(kind == .note && text.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            .padding(.horizontal, 4)
        }
        .pageTitle(kind.name, icon: kind.symbol, color: kind.color, back: true)
    }

    private var amountPicker: some View {
        HStack(spacing: 6) {
            stepButton("minus") { amount = max(kind.range.lowerBound, amount - kind.step) }
            VStack(spacing: 0) {
                Text(formatted)
                    .scaledFont(size: 34, weight: .heavy, design: .rounded)
                    .foregroundStyle(kind.color)
                    .contentTransition(.numericText(value: amount))
                    .animation(.snappy, value: amount)
                Text(kind.unitLabel ?? "")
                    .scaledFont(size: 11, weight: .medium)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity)
            .focusable()
            .digitalCrownRotation(
                $amount,
                from: kind.range.lowerBound,
                through: kind.range.upperBound,
                by: kind.step,
                sensitivity: .medium,
                isContinuous: false,
                isHapticFeedbackEnabled: true
            )
            stepButton("plus") { amount = min(kind.range.upperBound, amount + kind.step) }
        }
    }

    private var formatted: String {
        amount.rounded() == amount ? String(Int(amount)) : String(format: "%.1f", locale: .current, amount)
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
