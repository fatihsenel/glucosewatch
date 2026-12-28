import Foundation
import WatchKit
import UserNotifications
import WidgetKit

/// "Watch closely": an extended runtime session (physical-therapy type) keeps
/// the app running in the background for up to an hour, checking every
/// 2 minutes instead of the ~15 minutes background refresh allows.
@MainActor
final class CloseWatch: NSObject, ObservableObject {
    static let checkInterval: UInt64 = 120

    @Published private(set) var endsAt: Date?
    @Published private(set) var isStarting = false
    var isActive: Bool { endsAt != nil }

    private var session: WKExtendedRuntimeSession?

    override init() {
        super.init()
        // A session doesn't survive the app being killed or reinstalled; clear the
        // shared end time so the widgets stop counting down for nothing.
        if CloseWatchState.endsAt != nil {
            CloseWatchState.endsAt = nil
            WidgetCenter.shared.reloadAllTimelines()
        }
        #if DEBUG
        // Screenshots: CLOSE_WATCH_DEMO=1 shows close watch running (no real session).
        if ProcessInfo.processInfo.environment["CLOSE_WATCH_DEMO"] == "1" {
            endsAt = .now.addingTimeInterval(53 * 60 + 28)
        }
        #endif
    }
    private var loop: Task<Void, Never>?
    private weak var store: GlucoseStore?

    func start(store: GlucoseStore) {
        guard session == nil else { return }
        self.store = store
        let session = WKExtendedRuntimeSession()
        session.delegate = self
        self.session = session
        isStarting = true
        session.start()
    }

    func stop() {
        session?.invalidate()
        finish()
    }

    private func finish() {
        loop?.cancel()
        loop = nil
        session = nil
        isStarting = false
        if endsAt != nil {
            endsAt = nil
            CloseWatchState.endsAt = nil
            WidgetCenter.shared.reloadAllTimelines()
            RelevanceUpdate.refresh(ReadingCache.load())
        }
    }

    private func startLoop() {
        loop?.cancel()
        loop = Task { [weak self] in
            while !Task.isCancelled {
                await self?.store?.refresh()
                try? await Task.sleep(nanoseconds: CloseWatch.checkInterval * 1_000_000_000)
            }
        }
    }

    private func notifyEnded() {
        let content = UNMutableNotificationContent()
        content.title = L("Close watch ended")
        content.body = L("Back to normal checks (about every 15 min). Open the app to start again.")
        content.threadIdentifier = "close-watch"
        let request = UNNotificationRequest(identifier: "close-watch-ended", content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request)
    }
}

extension CloseWatch: WKExtendedRuntimeSessionDelegate {
    nonisolated func extendedRuntimeSessionDidStart(_ session: WKExtendedRuntimeSession) {
        Task { @MainActor in
            self.isStarting = false
            let endsAt = session.expirationDate ?? .now.addingTimeInterval(3600)
            self.endsAt = endsAt
            // Lets the Smart Stack widget show the countdown and move to the top.
            CloseWatchState.endsAt = endsAt
            WidgetCenter.shared.reloadAllTimelines()
            RelevanceUpdate.refresh(ReadingCache.load())
            self.startLoop()
        }
    }

    nonisolated func extendedRuntimeSessionWillExpire(_ session: WKExtendedRuntimeSession) {}

    nonisolated func extendedRuntimeSession(
        _ session: WKExtendedRuntimeSession,
        didInvalidateWith reason: WKExtendedRuntimeSessionInvalidationReason,
        error: Error?
    ) {
        Task { @MainActor in
            let wasRunning = self.endsAt != nil
            self.finish()
            if wasRunning, reason != .none { self.notifyEnded() }
        }
    }
}
