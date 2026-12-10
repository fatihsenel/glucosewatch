import Foundation

/// Whether new readings are arriving, and if not, which side the problem is on.
///
/// LibreLinkUp gets a reading about every minute from the Libre app on the phone.
/// When the watch reached the server recently but the newest reading there is
/// old, the server isn't the problem: the sensor isn't reaching the phone, or the
/// phone isn't uploading. That is worth saying early instead of only counting minutes.
enum SignalCheck {
    /// No new reading for this long counts as late (normally one a minute).
    static let lateAfter: TimeInterval = 5 * 60
    /// The server answered within this long, so its data is current.
    static let serverFresh: TimeInterval = 4 * 60

    enum State: Equatable, Sendable {
        case ok
        /// Late, not yet stale (`GlucoseSnapshot.staleAfter`).
        case late(minutes: Int, phoneSide: Bool)
        case lost(minutes: Int, phoneSide: Bool)

        var phoneSide: Bool {
            switch self {
            case .ok: false
            case .late(_, let side), .lost(_, let side): side
            }
        }
    }

    static func state(_ snapshot: GlucoseSnapshot, now: Date) -> State {
        let age = now.timeIntervalSince(snapshot.current.date)
        guard age > lateAfter else { return .ok }
        let minutes = Int(age / 60)
        // The server answered recently, and even then the reading was already late.
        let phoneSide = now.timeIntervalSince(snapshot.fetchedAt) <= serverFresh
            && snapshot.fetchedAt.timeIntervalSince(snapshot.current.date) > lateAfter
        return snapshot.isStale(at: now) ? .lost(minutes: minutes, phoneSide: phoneSide)
            : .late(minutes: minutes, phoneSide: phoneSide)
    }
}
