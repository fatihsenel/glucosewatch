import SwiftUI
import WatchKit
import WidgetKit
import UserNotifications

@main
struct GlucoseWatchApp: App {
    @StateObject private var store = GlucoseStore()
    @StateObject private var closeWatch = CloseWatch()
    @Environment(\.scenePhase) private var scenePhase

    init() {
        CrashWatch.start()
        UNUserNotificationCenter.current().delegate = NotificationDelegate.shared
        AlertManager.registerCategories()
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(store)
                .environmentObject(closeWatch)
                .onAppear {
                    NotificationDelegate.shared.store = store
                    NotificationDelegate.shared.followPending()
                }
        }
        .onChange(of: scenePhase) { _, phase in
            switch phase {
            case .active:
                CrashWatch.setOpen(true)
                store.reloadEvents()
                store.startPolling()
            case .background:
                CrashWatch.setOpen(false)
                // Close watch keeps its own 2-minute loop running.
                store.stopPolling()
                BackgroundRefresh.schedule()
            default: store.stopPolling()
            }
        }
        .backgroundTask(.appRefresh(BackgroundRefresh.identifier)) { _ in
            await BackgroundRefresh.run()
        }

        // Alerts show the last two hours and the forecast when you look at them.
        WKNotificationScene(controller: GlucoseNotificationController.self, category: "glucose-alert")
        WKNotificationScene(controller: GlucoseNotificationController.self, category: "glucose-low")
        WKNotificationScene(controller: GlucoseNotificationController.self, category: "glucose-urgent")
    }
}

/// watchOS grants background refresh a few times an hour at best, so this is
/// a "keep the complication roughly current" mechanism, not real-time.
enum BackgroundRefresh {
    static let identifier = "glucose-refresh"
    static let interval: TimeInterval = 15 * 60

    static func schedule() {
        let date = Date.now.addingTimeInterval(interval)
        WKApplication.shared().scheduleBackgroundRefresh(
            withPreferredDate: date,
            userInfo: identifier as NSString
        ) { error in
            if let error {
                Diagnostics.log(.schedule, L("Couldn't schedule background refresh: \(Diagnostics.describe(error))"))
            } else {
                Diagnostics.backgroundRequested(for: date)
            }
        }
    }

    static func run() async {
        Diagnostics.log(.backgroundStart, Diagnostics.startMessage(requested: Diagnostics.backgroundRequestedFor, now: .now))
        // Ask for the next run first: if the system stops this one partway, the
        // chain of background refreshes still continues.
        schedule()
        TimeZoneLog.record()
        let previous = ReadingCache.load()?.current.date
        var offline = false
        var alertSent = false
        var outcome: String
        do {
            let snapshot = try await GlucoseService.refreshCache(timeout: 15)
            if snapshot.current.date != previous {
                WidgetCenter.shared.reloadAllTimelines()
            }
            outcome = snapshot.current.date != previous
                ? L("New reading \(AppGroup.unit.format(snapshot.current.mgdl)) from \(snapshot.current.date.formatted(date: .omitted, time: .shortened))")
                : L("No new reading")
            await importWorkouts()
            alertSent = await AlertManager.evaluate(snapshot) != nil
            await FollowAlert.check()
            await LowTreatment.check(snapshot)
            RelevanceUpdate.refresh(snapshot)
            await MealReminder.sync()
            await RepeatLow.sync(snapshot)
            await SensorReminder.sync(snapshot)
            let history = HistoryStore.load()
            await HealthSync.saveGlucose(history)
            await HealthSync.loadSleep()
            RangeGoal.record(history, low: snapshot.targetLow, high: snapshot.targetHigh)
        } catch {
            offline = error is URLError
            outcome = L("Failed: \(Diagnostics.describe(error))")
            Diagnostics.log(.refreshError, L("Background: \(Diagnostics.describe(error))"))
        }
        await StaleAlert.check(ReadingCache.load(), watchOffline: offline, alertSent: alertSent)
        await DailySummary.postIfDue()
        await NightSummary.postIfDue()
        await WeeklyReport.postIfDue()
        await AlertReview.postIfDue()
        schedule()
        Diagnostics.log(.backgroundEnd, outcome)
    }

    /// Workouts recorded since the last check, so exercise-aware low
    /// prediction works without opening the app. The store reloads events
    /// from disk when the app comes back, so these aren't overwritten.
    static func importWorkouts() async {
        let workouts = await HealthSync.newWorkouts()
        guard !workouts.isEmpty else { return }
        var events = EventStore.load()
        let known = Set(events.map(\.id))
        events.append(contentsOf: workouts.filter { !known.contains($0.id) })
        EventStore.save(events)
        Diagnostics.log(.info, plural(workouts.count, "Imported 1 workout from Health", "Imported \(workouts.count) workouts from Health"))
    }
}

/// While the app is open the store already plays a haptic for alerts, so the
/// notification goes straight to Notification Center without a second banner.
final class NotificationDelegate: NSObject, UNUserNotificationCenterDelegate {
    static let shared = NotificationDelegate()
    /// Set once the UI is up, so "Treated" from a notification shows right away.
    @MainActor weak var store: GlucoseStore?

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        // No sound: the store already played a haptic for this alert.
        [.banner, .list]
    }

    /// Taps and buttons on notifications. Not the async variant: that one
    /// reports back off the main thread, where UIKit asserts and the app crashes.
    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        Task { @MainActor in
            await handle(response)
            completionHandler()
        }
    }

    /// Snooze and "Treated" buttons on alert notifications, and the others' taps.
    @MainActor private func handle(_ response: UNNotificationResponse) async {
        let info = response.notification.request.content.userInfo
        if info[A1cReminder.userInfoKey] != nil {
            // Picked up by the dashboard, which may not exist yet on a cold launch.
            AppGroup.defaults.set(true, forKey: A1cReminder.pendingKey)
            return
        }
        if info[WeeklyReport.userInfoKey] != nil {
            if response.actionIdentifier == UNNotificationDefaultActionIdentifier {
                AppGroup.defaults.set(true, forKey: WeeklyReport.pendingKey)
            }
            return
        }
        if let choice = SensorSite.choice(action: response.actionIdentifier, userInfo: info) {
            SensorLog.setSite(choice.site, activated: choice.activated)
            await SensorReminder.siteChanged(ReadingCache.load())
            return
        }
        if info[FollowAlert.userInfoKey] != nil {
            // Someone else followed: show them, unless it was a snooze.
            if let id = FollowAlert.handle(action: response.actionIdentifier, userInfo: info) {
                AppGroup.defaults.set(id, forKey: Self.pendingKey)
                followPending()
            }
            return
        }
        let event = await AlertManager.handle(
            action: response.actionIdentifier,
            userInfo: response.notification.request.content.userInfo
        )
        if let event {
            if let store { store.treatmentLoggedElsewhere(event) }
            else { await HealthSync.save(event) }
        }
    }

    private static let pendingKey = "follow.pending"

    /// Switches to the person from a tapped alert. The tap can launch the app
    /// before the store exists, so the id waits in defaults until it does.
    @MainActor func followPending() {
        guard let store, let id = AppGroup.defaults.string(forKey: Self.pendingKey) else { return }
        AppGroup.defaults.removeObject(forKey: Self.pendingKey)
        Task { await store.follow(id) }
    }
}
