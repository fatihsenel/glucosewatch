import Foundation

/// LibreLinkUp only returns the last ~12 hours, so every refresh merges its
/// readings into the App Group. Two files:
/// - `history.json`: every reading for the last 14 days, for charts, alerts and
///   the complications.
/// - `archive.bin`: 15-minute averages for the last 90 days (6 bytes each,
///   about 50 KB when full), for patterns, period comparisons and reports.
enum HistoryStore {
    static let keepDays = 14
    static let archiveDays = 90
    static let slot: TimeInterval = 15 * 60

    private static var folder: URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: AppGroup.id)
    }
    private static var url: URL? { folder?.appendingPathComponent("history.json") }
    /// Overridable for tests.
    static var archiveURL: URL? = nil
    private static var archiveFile: URL? { archiveURL ?? folder?.appendingPathComponent("archive.bin") }

    static func load() -> [GlucoseReading] {
        guard let url, let data = try? Data(contentsOf: url) else { return [] }
        return (try? JSONDecoder().decode([GlucoseReading].self, from: data)) ?? []
    }

    /// Merges a snapshot's readings, dedupes by minute, drops anything older than `keepDays`.
    @discardableResult
    static func merge(_ snapshot: GlucoseSnapshot) -> [GlucoseReading] {
        let cutoff = Date.now.addingTimeInterval(-Double(keepDays) * 86_400)
        var byMinute: [Int: GlucoseReading] = [:]
        for r in load() + snapshot.history + [snapshot.current] where r.date >= cutoff {
            byMinute[Int(r.date.timeIntervalSince1970 / 60)] = r
        }
        let merged = byMinute.values.sorted { $0.date < $1.date }
        if let url, let data = try? JSONEncoder().encode(merged) {
            try? data.write(to: url, options: .atomic)
        }
        let from = (snapshot.history + [snapshot.current]).map(\.date).min()
        updateArchive(with: merged, from: from)
        // The first time, the daily log takes the whole archive.
        let daily = DailyLog.load().isEmpty ? slots(days: archiveDays, recent: merged) : GlucoseStats.bucketed(merged, slot: slot)
        DailyLog.update(with: daily, from: from)
        return merged
    }

    static func clear() {
        if let url { try? FileManager.default.removeItem(at: url) }
        if let archiveFile { try? FileManager.default.removeItem(at: archiveFile) }
        DailyLog.clear()
    }

    // MARK: Long-term archive

    /// 15-minute slots over the last `days` (at most 90), oldest first. Slots
    /// the detailed history still covers come from it, the rest from the archive.
    static func slots(days: Int, now: Date = .now, recent: [GlucoseReading]? = nil) -> [GlucoseReading] {
        let since = now.addingTimeInterval(-Double(min(days, archiveDays)) * 86_400)
        var bySlot = loadArchive()
        for r in GlucoseStats.bucketed(recent ?? load(), slot: slot) {
            bySlot[Int(r.date.timeIntervalSince1970 / slot)] = r.mgdl
        }
        return bySlot.compactMap { key, value -> GlucoseReading? in
            let date = Date(timeIntervalSince1970: Double(key) * slot)
            guard date > since, date <= now else { return nil }
            return GlucoseReading(mgdl: value, trend: .unknown, date: date)
        }
        .sorted { $0.date < $1.date }
    }

    /// Writes slot averages from `from` on (the span the snapshot touched).
    /// The first time, when there's no archive yet, it takes everything.
    static func updateArchive(with readings: [GlucoseReading], from: Date?, now: Date = .now) {
        var archive = loadArchive()
        let start: Date = archive.isEmpty ? .distantPast
            : Date(timeIntervalSince1970: ((from ?? now).timeIntervalSince1970 / slot).rounded(.down) * slot)
        for r in GlucoseStats.bucketed(readings.filter { $0.date >= start }, slot: slot) {
            archive[Int(r.date.timeIntervalSince1970 / slot)] = r.mgdl
        }
        let oldest = Int(now.addingTimeInterval(-Double(archiveDays) * 86_400).timeIntervalSince1970 / slot)
        archive = archive.filter { $0.key >= oldest }
        saveArchive(archive)
    }

    private static let magic: [UInt8] = Array("GWA1".utf8)

    /// Slot index (seconds since 1970 / 900) → mg/dL.
    static func loadArchive() -> [Int: Double] {
        guard let archiveFile, let data = try? Data(contentsOf: archiveFile),
              data.count >= 4, Array(data.prefix(4)) == magic else { return [:] }
        var result: [Int: Double] = [:]
        let bytes = [UInt8](data.dropFirst(4))
        var i = 0
        while i + 6 <= bytes.count {
            let key = Int(UInt32(bytes[i]) | UInt32(bytes[i + 1]) << 8 | UInt32(bytes[i + 2]) << 16 | UInt32(bytes[i + 3]) << 24)
            let value = UInt16(bytes[i + 4]) | UInt16(bytes[i + 5]) << 8
            result[key] = Double(value) / 10
            i += 6
        }
        return result
    }

    private static func saveArchive(_ archive: [Int: Double]) {
        guard let archiveFile else { return }
        var bytes = magic
        bytes.reserveCapacity(4 + archive.count * 6)
        for key in archive.keys.sorted() {
            let k = UInt32(clamping: key)
            // Tenths of mg/dL, so slot averages keep a decimal.
            let v = UInt16(clamping: Int((archive[key]! * 10).rounded()))
            bytes += [UInt8(k & 0xff), UInt8(k >> 8 & 0xff), UInt8(k >> 16 & 0xff), UInt8(k >> 24 & 0xff),
                      UInt8(v & 0xff), UInt8(v >> 8)]
        }
        try? Data(bytes).write(to: archiveFile, options: .atomic)
    }
}
