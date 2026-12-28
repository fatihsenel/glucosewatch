import Foundation

/// Something logged from the watch: a meal, insulin, exercise or a note.
struct LoggedEvent: Codable, Identifiable, Hashable, Sendable {
    enum Kind: String, Codable, CaseIterable, Sendable {
        case meal, insulin, exercise, note

        var name: String {
            switch self {
            case .meal: return L("Meal")
            case .insulin: return L("Insulin")
            case .exercise: return L("Exercise")
            case .note: return L("Note")
            }
        }

        var symbol: String {
            switch self {
            case .meal: return "fork.knife"
            case .insulin: return "syringe.fill"
            case .exercise: return "figure.run"
            case .note: return "note.text"
            }
        }

        /// Unit of `amount`, or nil when the kind has no amount.
        var unitLabel: String? {
            switch self {
            case .meal: return L("g carbs")
            case .insulin: return L("units")
            case .exercise: return L("min")
            case .note: return nil
            }
        }

        var defaultAmount: Double {
            switch self {
            case .meal: return 30
            case .insulin: return 4
            case .exercise: return 30
            case .note: return 0
            }
        }

        var step: Double { self == .insulin ? 0.5 : 5 }

        var range: ClosedRange<Double> {
            switch self {
            case .meal: return 0...250
            case .insulin: return 0...40
            case .exercise: return 5...240
            case .note: return 0...0
            }
        }
    }

    var id = UUID()
    var date: Date
    var kind: Kind
    var amount: Double?
    var text: String?

    /// "45 g carbs", "4.5 units", "30 min", or the note text.
    var detail: String {
        if kind == .note { return text?.isEmpty == false ? text! : L("Note") }
        guard let amount, let unit = kind.unitLabel else { return kind.name }
        let number = amount.rounded() == amount ? String(Int(amount)) : String(format: "%.1f", locale: .current, amount)
        return "\(number) \(unit)"
    }
}

enum EventStore {
    static let keepDays = 90

    private static var url: URL? {
        FileManager.default
            .containerURL(forSecurityApplicationGroupIdentifier: AppGroup.id)?
            .appendingPathComponent("events.json")
    }

    static func load() -> [LoggedEvent] {
        guard let url, let data = try? Data(contentsOf: url) else { return [] }
        return (try? JSONDecoder().decode([LoggedEvent].self, from: data)) ?? []
    }

    static func save(_ events: [LoggedEvent]) {
        let cutoff = Date.now.addingTimeInterval(-Double(keepDays) * 86_400)
        let kept = events.filter { $0.date >= cutoff }.sorted { $0.date < $1.date }
        if let url, let data = try? JSONEncoder().encode(kept) {
            try? data.write(to: url, options: .atomic)
        }
    }

    static func clear() {
        if let url { try? FileManager.default.removeItem(at: url) }
    }
}
