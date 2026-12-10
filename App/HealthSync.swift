import Foundation
import HealthKit

/// Apple Health: saves glucose, carbs and insulin, and imports workouts as
/// exercise entries. Every part is opt-in from Settings.
enum HealthSync {
    static let store = HKHealthStore()
    static var isAvailable: Bool { HKHealthStore.isHealthDataAvailable() }

    private static let glucoseType = HKQuantityType(.bloodGlucose)
    private static let carbsType = HKQuantityType(.dietaryCarbohydrates)
    private static let insulinType = HKQuantityType(.insulinDelivery)
    private static let mgdl = HKUnit.gramUnit(with: .milli).unitDivided(by: .literUnit(with: .deci))

    private static let glucoseWatermarkKey = "health.glucoseWatermark"
    private static let workoutWatermarkKey = "health.workoutWatermark"
    private static let importedKey = "health.importedWorkouts"

    static func requestAuthorization() async {
        guard isAvailable else { return }
        try? await store.requestAuthorization(
            toShare: [glucoseType, carbsType, insulinType],
            read: [glucoseType, HKObjectType.workoutType()]
        )
    }

    /// False until glucose writing is allowed in the Health permission sheet.
    static var canWriteGlucose: Bool { canWrite(glucoseType) }

    private static func canWrite(_ type: HKObjectType) -> Bool {
        isAvailable && store.authorizationStatus(for: type) == .sharingAuthorized
    }

    private static func syncMetadata(_ id: String) -> [String: Any] {
        [HKMetadataKeySyncIdentifier: id, HKMetadataKeySyncVersion: 1]
    }

    // MARK: Glucose

    /// Saves readings newer than the last saved one. The watermark only moves
    /// after a successful save (Health is unavailable while the watch is locked),
    /// and sync identifiers stop duplicates if a save is retried.
    static func saveGlucose(_ readings: [GlucoseReading]) async {
        guard UserSettings.healthGlucose, canWrite(glucoseType) else { return }
        let defaults = AppGroup.defaults
        // First run: back-fill the last day.
        let watermark = defaults.object(forKey: glucoseWatermarkKey) as? Date ?? .now.addingTimeInterval(-86_400)
        let fresh = readings.filter { $0.date > watermark }
        guard let newest = fresh.map(\.date).max() else { return }
        let samples = fresh.map { r in
            HKQuantitySample(
                type: glucoseType,
                quantity: HKQuantity(unit: mgdl, doubleValue: r.mgdl),
                start: r.date, end: r.date,
                metadata: syncMetadata("llu-glucose-\(Int(r.date.timeIntervalSince1970 / 60))")
            )
        }
        do {
            try await store.save(samples)
            defaults.set(newest, forKey: glucoseWatermarkKey)
        } catch {}
    }

    /// Glucose samples in Health since midnight (all sources), shown in Settings.
    static func glucoseCountToday() async -> Int? {
        guard isAvailable else { return nil }
        let predicate = HKQuery.predicateForSamples(withStart: Calendar.current.startOfDay(for: .now), end: nil)
        let descriptor = HKSampleQueryDescriptor(
            predicates: [.quantitySample(type: glucoseType, predicate: predicate)],
            sortDescriptors: []
        )
        return try? await descriptor.result(for: store).count
    }

    // MARK: Meals and insulin

    static func save(_ event: LoggedEvent) async {
        guard UserSettings.healthEvents, let amount = event.amount, amount > 0 else { return }
        let sample: HKQuantitySample
        switch event.kind {
        case .meal:
            guard canWrite(carbsType) else { return }
            sample = HKQuantitySample(type: carbsType, quantity: HKQuantity(unit: .gram(), doubleValue: amount),
                                      start: event.date, end: event.date,
                                      metadata: syncMetadata("event-\(event.id.uuidString)"))
        case .insulin:
            guard canWrite(insulinType) else { return }
            var metadata = syncMetadata("event-\(event.id.uuidString)")
            metadata[HKMetadataKeyInsulinDeliveryReason] = HKInsulinDeliveryReason.bolus.rawValue
            sample = HKQuantitySample(type: insulinType, quantity: HKQuantity(unit: .internationalUnit(), doubleValue: amount),
                                      start: event.date, end: event.date, metadata: metadata)
        case .exercise, .note:
            return
        }
        try? await store.save(sample)
    }

    /// Removes the Health sample saved for a deleted entry, if any.
    static func delete(_ event: LoggedEvent) async {
        let type: HKQuantityType
        switch event.kind {
        case .meal: type = carbsType
        case .insulin: type = insulinType
        default: return
        }
        guard canWrite(type) else { return }
        let predicate = HKQuery.predicateForObjects(withMetadataKey: HKMetadataKeySyncIdentifier,
                                                    allowedValues: ["event-\(event.id.uuidString)"])
        _ = try? await store.deleteObjects(of: type, predicate: predicate)
    }

    // MARK: Workouts

    /// Workouts recorded since the last import, as exercise entries. Each workout
    /// is imported once (by its UUID), so a deleted entry doesn't come back.
    static func newWorkouts() async -> [LoggedEvent] {
        guard UserSettings.healthWorkouts, isAvailable else { return [] }
        let defaults = AppGroup.defaults
        let since = defaults.object(forKey: workoutWatermarkKey) as? Date ?? .now.addingTimeInterval(-86_400)
        let descriptor = HKSampleQueryDescriptor(
            predicates: [.workout(HKQuery.predicateForSamples(withStart: since.addingTimeInterval(-3600), end: nil))],
            sortDescriptors: [SortDescriptor(\.endDate)]
        )
        guard let workouts = try? await descriptor.result(for: store) else { return [] }
        var imported = Set(defaults.stringArray(forKey: importedKey) ?? [])
        let fresh = workouts.filter { !imported.contains($0.uuid.uuidString) }
        imported.formUnion(fresh.map(\.uuid.uuidString))
        defaults.set(Array(imported.suffix(200)), forKey: importedKey)
        if let last = workouts.last?.endDate { defaults.set(max(last, since), forKey: workoutWatermarkKey) }
        return fresh.map {
            LoggedEvent(id: $0.uuid, date: $0.startDate, kind: .exercise,
                        amount: max(1, ($0.duration / 60).rounded()), text: name($0.workoutActivityType))
        }
    }

    /// Short names for the exercise insight's groups; anything else is "Workout".
    static func name(_ type: HKWorkoutActivityType) -> String {
        switch type {
        case .walking: return "Walking"
        case .running: return "Running"
        case .cycling: return "Cycling"
        case .swimming: return "Swimming"
        case .hiking: return "Hiking"
        case .yoga: return "Yoga"
        case .pilates: return "Pilates"
        case .functionalStrengthTraining, .traditionalStrengthTraining: return "Strength"
        case .highIntensityIntervalTraining: return "HIIT"
        case .elliptical: return "Elliptical"
        case .rowing: return "Rowing"
        case .stairClimbing, .stairs, .stepTraining: return "Stairs"
        case .dance, .cardioDance, .socialDance: return "Dance"
        case .soccer: return "Football"
        case .basketball: return "Basketball"
        case .tennis: return "Tennis"
        case .coreTraining: return "Core"
        case .mixedCardio: return "Cardio"
        default: return "Workout"
        }
    }

    static func reset() {
        [glucoseWatermarkKey, workoutWatermarkKey, importedKey].forEach { AppGroup.defaults.removeObject(forKey: $0) }
    }
}
