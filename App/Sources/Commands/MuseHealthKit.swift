import Foundation
import HealthKit
import SwiftUI
import UIKit

/// Read-only Apple Health integration for Muse.
///
/// Follows Apple's HealthKit privacy model (App Review 5.1.3):
/// - Never prompts for HealthKit authorization at app launch or from a remote command.
/// - Requires explicit owner action in Settings to connect Apple Health and approve categories.
/// - Never treats empty HealthKit query results as a permission denial (iOS intentionally
///   hides read authorization state from apps).
final class MuseHealthKit: ObservableObject {
    static var isAvailable: Bool {
        HKHealthStore.isHealthDataAvailable()
    }

    static var enabled: Bool {
        #if PAL_DEVICE_TEST
        return true
        #elseif DEBUG
        return ProcessInfo.processInfo.arguments.contains("--pal-healthkit")
        #else
        return false
        #endif
    }

    @Published private(set) var connected: Bool
    @Published private(set) var remoteAllowed: Bool
    @Published private(set) var requesting = false
    @Published private(set) var status = ""

    private var store: HKHealthStore?
    private var remotePreference: Bool
    private var statusClear: DispatchWorkItem?
    private static let connectedKey = "MuseHealthKit.connected"
    private static let remotePreferenceKey = "MuseHealthKit.remoteAllowed"

    static var readTypes: Set<HKObjectType> {
        var types = Set<HKObjectType>()
        let quantities: [HKQuantityTypeIdentifier] = [
            // Activity & fitness
            .stepCount,
            .activeEnergyBurned,
            .basalEnergyBurned,
            .distanceWalkingRunning,
            .distanceCycling,
            .flightsClimbed,
            .appleExerciseTime,
            .appleStandTime,
            .vo2Max,
            // Body measurements
            .bodyMass,
            .height,
            .bodyMassIndex,
            .bodyFatPercentage,
            .leanBodyMass,
            .waistCircumference,
            // Heart & vitals
            .heartRate,
            .restingHeartRate,
            .walkingHeartRateAverage,
            .heartRateVariabilitySDNN,
            .bloodPressureSystolic,
            .bloodPressureDiastolic,
            .oxygenSaturation,
            .respiratoryRate,
            .bodyTemperature,
            .bloodGlucose,
            // Nutrition & hydration
            .dietaryWater,
            .dietaryEnergyConsumed,
            .dietaryProtein,
            .dietaryCarbohydrates,
            .dietaryFatTotal,
            .dietaryCaffeine
        ]
        for id in quantities {
            if let q = HKObjectType.quantityType(forIdentifier: id) {
                types.insert(q)
            }
        }
        let categories: [HKCategoryTypeIdentifier] = [
            .sleepAnalysis,
            .mindfulSession
        ]
        for id in categories {
            if let c = HKObjectType.categoryType(forIdentifier: id) {
                types.insert(c)
            }
        }
        types.insert(HKObjectType.workoutType())
        return types
    }

    init() {
        let wasConnected = UserDefaults.standard.bool(forKey: Self.connectedKey)
        // Explicit opt-in happens when the owner taps Connect and approves the HealthKit sheet.
        // Once connected, Muse access is on by default and can be toggled off anytime in Settings.
        let pref = UserDefaults.standard.object(forKey: Self.remotePreferenceKey) as? Bool ?? true
        self.connected = Self.isAvailable && wasConnected
        self.remotePreference = pref
        self.remoteAllowed = Self.isAvailable && wasConnected && pref
        if Self.isAvailable && wasConnected {
            self.store = HKHealthStore()
        }
    }

    /// Requests HealthKit read authorization. Also safe to call when already connected so iOS
    /// prompts for any newly added read categories (e.g., weight, blood pressure, hydration).
    func connect() {
        dispatchPrecondition(condition: .onQueue(.main))
        guard Self.enabled, Self.isAvailable, !requesting else { return }
        let healthStore = store ?? HKHealthStore()
        self.store = healthStore
        let wasConnected = connected
        requesting = true
        healthStore.requestAuthorization(toShare: [], read: Self.readTypes) { [weak self] success, error in
            DispatchQueue.main.async {
                guard let self else { return }
                self.requesting = false
                if success {
                    self.connected = true
                    if !wasConnected {
                        self.remotePreference = true
                        UserDefaults.standard.set(true, forKey: Self.remotePreferenceKey)
                    }
                    UserDefaults.standard.set(true, forKey: Self.connectedKey)
                    self.remoteAllowed = self.remotePreference
                    self.show(PalL10n.text("Apple Health: подключено"))
                } else if let error {
                    self.show(error.localizedDescription)
                }
            }
        }
    }

    func disconnect() {
        dispatchPrecondition(condition: .onQueue(.main))
        store = nil
        connected = false
        remotePreference = false
        remoteAllowed = false
        requesting = false
        status = ""
        UserDefaults.standard.set(false, forKey: Self.connectedKey)
        UserDefaults.standard.set(false, forKey: Self.remotePreferenceKey)
    }

    func setRemoteAllowed(_ allowed: Bool) {
        dispatchPrecondition(condition: .onQueue(.main))
        remotePreference = allowed
        UserDefaults.standard.set(allowed, forKey: Self.remotePreferenceKey)
        remoteAllowed = connected && remotePreference
    }

    private func show(_ text: String) {
        status = text
        statusClear?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.status = "" }
        statusClear = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 8, execute: work)
    }

    // MARK: - Admission & Argument Parsing

    static func evaluateBlocker(
        enabled: Bool,
        available: Bool,
        foreground: Bool,
        connected: Bool,
        remoteAllowed: Bool
    ) -> String? {
        guard enabled else { return "healthkit_unavailable_in_this_build" }
        guard available else { return "healthkit_unavailable_on_device" }
        guard foreground else { return "foreground_required" }
        guard connected else { return "healthkit_not_connected" }
        guard remoteAllowed else { return "muse_health_turned_off_by_owner" }
        return nil
    }

    private func blocker() -> String? {
        Self.evaluateBlocker(
            enabled: Self.enabled,
            available: Self.isAvailable,
            foreground: UIApplication.shared.applicationState == .active,
            connected: connected,
            remoteAllowed: remotePreference
        )
    }

    /// Parses a positive integer parameter in `1...maxValue`, returning `defaultValue` when omitted
    /// and `nil` when present with an invalid type or out-of-range value. Unknown keys are ignored.
    static func parseIntParam(
        _ args: [String: Any],
        key: String,
        defaultValue: Int,
        max maxValue: Int
    ) -> Int? {
        guard let raw = args[key] else { return defaultValue }
        guard let n = raw as? NSNumber,
              CFGetTypeID(n) != CFBooleanGetTypeID(),
              n.doubleValue.isFinite,
              n.doubleValue.rounded(.towardZero) == n.doubleValue else {
            return nil
        }
        let value = n.intValue
        guard value >= 1 && value <= maxValue else { return nil }
        return value
    }

    private static func once(
        _ seconds: TimeInterval,
        _ completion: @escaping (CommandResult) -> Void
    ) -> (CommandResult) -> Void {
        var done = false
        let finish: (CommandResult) -> Void = { result in
            DispatchQueue.main.async {
                guard !done else { return }
                done = true
                completion(result)
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) {
            finish(CommandResult(success: false, value: [
                "error": "healthkit_timeout",
                "detail": "HealthKit query did not finish in time."
            ]))
        }
        return finish
    }

    private static func isoString(_ date: Date) -> String {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f.string(from: date)
    }

    private static func dayString(_ date: Date, calendar: Calendar = .current) -> String {
        let comps = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", comps.year ?? 0, comps.month ?? 0, comps.day ?? 0)
    }

    private static func round1(_ value: Double) -> Double {
        (value * 10).rounded() / 10
    }

    private static func round2(_ value: Double) -> Double {
        (value * 100).rounded() / 100
    }

    private static func periodWindow(days: Int, now: Date = Date(), calendar: Calendar = .current) -> (start: Date, end: Date) {
        let startOfToday = calendar.startOfDay(for: now)
        let start = calendar.date(byAdding: .day, value: -(days - 1), to: startOfToday) ?? startOfToday
        return (start, now)
    }

    // MARK: - Queries

    private func queryCumulativeSum(
        store: HKHealthStore,
        identifier: HKQuantityTypeIdentifier,
        unit: HKUnit,
        start: Date,
        end: Date,
        completion: @escaping (Double?) -> Void
    ) {
        guard let type = HKObjectType.quantityType(forIdentifier: identifier) else {
            completion(nil); return
        }
        let predicate = HKQuery.predicateForSamples(withStart: start, end: end, options: .strictStartDate)
        let query = HKStatisticsQuery(quantityType: type, quantitySamplePredicate: predicate, options: .cumulativeSum) { _, stats, _ in
            completion(stats?.sumQuantity()?.doubleValue(for: unit))
        }
        store.execute(query)
    }

    private func queryDailySums(
        store: HKHealthStore,
        identifier: HKQuantityTypeIdentifier,
        unit: HKUnit,
        start: Date,
        end: Date,
        completion: @escaping ([String: Double]) -> Void
    ) {
        guard let type = HKObjectType.quantityType(forIdentifier: identifier) else {
            completion([:]); return
        }
        let calendar = Calendar.current
        let anchor = calendar.startOfDay(for: start)
        var interval = DateComponents()
        interval.day = 1
        let predicate = HKQuery.predicateForSamples(withStart: start, end: end, options: .strictStartDate)
        let query = HKStatisticsCollectionQuery(
            quantityType: type,
            quantitySamplePredicate: predicate,
            options: .cumulativeSum,
            anchorDate: anchor,
            intervalComponents: interval
        )
        query.initialResultsHandler = { _, collection, _ in
            var map: [String: Double] = [:]
            collection?.enumerateStatistics(from: start, to: end) { stats, _ in
                if let sum = stats.sumQuantity()?.doubleValue(for: unit) {
                    map[Self.dayString(stats.startDate, calendar: calendar)] = sum
                }
            }
            completion(map)
        }
        store.execute(query)
    }

    private func queryQuantitySamples(
        store: HKHealthStore,
        identifier: HKQuantityTypeIdentifier,
        start: Date?,
        end: Date?,
        limit: Int = HKObjectQueryNoLimit,
        completion: @escaping ([HKQuantitySample]) -> Void
    ) {
        guard let type = HKObjectType.quantityType(forIdentifier: identifier) else {
            completion([]); return
        }
        let predicate: NSPredicate? = (start != nil || end != nil)
            ? HKQuery.predicateForSamples(withStart: start, end: end, options: .strictStartDate)
            : nil
        let sort = NSSortDescriptor(key: HKSampleSortIdentifierEndDate, ascending: false)
        let query = HKSampleQuery(sampleType: type, predicate: predicate, limit: limit, sortDescriptors: [sort]) { _, samples, _ in
            completion((samples as? [HKQuantitySample]) ?? [])
        }
        store.execute(query)
    }

    private func queryCategorySamples(
        store: HKHealthStore,
        identifier: HKCategoryTypeIdentifier,
        start: Date,
        end: Date,
        limit: Int = 500,
        ascending: Bool = true,
        completion: @escaping ([HKCategorySample]) -> Void
    ) {
        guard let type = HKObjectType.categoryType(forIdentifier: identifier) else {
            completion([]); return
        }
        let predicate = HKQuery.predicateForSamples(withStart: start, end: end, options: [])
        let sort = NSSortDescriptor(key: HKSampleSortIdentifierStartDate, ascending: ascending)
        let query = HKSampleQuery(sampleType: type, predicate: predicate, limit: limit, sortDescriptors: [sort]) { _, samples, _ in
            completion((samples as? [HKCategorySample]) ?? [])
        }
        store.execute(query)
    }

    private func queryBloodPressure(
        store: HKHealthStore,
        start: Date,
        end: Date,
        limit: Int,
        completion: @escaping ([HKCorrelation]) -> Void
    ) {
        guard let type = HKObjectType.correlationType(forIdentifier: .bloodPressure) else {
            completion([]); return
        }
        let predicate = HKQuery.predicateForSamples(withStart: start, end: end, options: .strictStartDate)
        let sort = NSSortDescriptor(key: HKSampleSortIdentifierEndDate, ascending: false)
        let query = HKSampleQuery(sampleType: type, predicate: predicate, limit: limit, sortDescriptors: [sort]) { _, samples, _ in
            completion((samples as? [HKCorrelation]) ?? [])
        }
        store.execute(query)
    }

    private func queryWorkouts(
        store: HKHealthStore,
        start: Date,
        end: Date,
        limit: Int,
        completion: @escaping ([HKWorkout]) -> Void
    ) {
        let predicate = HKQuery.predicateForSamples(withStart: start, end: end, options: .strictStartDate)
        let sort = NSSortDescriptor(key: HKSampleSortIdentifierEndDate, ascending: false)
        let query = HKSampleQuery(
            sampleType: HKObjectType.workoutType(),
            predicate: predicate,
            limit: limit,
            sortDescriptors: [sort]
        ) { _, samples, _ in
            completion((samples as? [HKWorkout]) ?? [])
        }
        store.execute(query)
    }

    static func sleepStageName(for value: Int) -> String {
        if #available(iOS 16.0, *) {
            switch HKCategoryValueSleepAnalysis(rawValue: value) {
            case .inBed: return "in_bed"
            case .awake: return "awake"
            case .asleepCore: return "core"
            case .asleepDeep: return "deep"
            case .asleepREM: return "rem"
            case .asleepUnspecified: return "asleep"
            default: return "other"
            }
        } else {
            switch HKCategoryValueSleepAnalysis(rawValue: value) {
            case .inBed: return "in_bed"
            case .awake: return "awake"
            case .asleep: return "asleep"
            default: return "other"
            }
        }
    }

    static func isAsleepStage(_ stage: String) -> Bool {
        stage == "asleep" || stage == "core" || stage == "deep" || stage == "rem"
    }

    static func workoutActivityName(_ type: HKWorkoutActivityType) -> String {
        switch type {
        case .running: return "running"
        case .walking: return "walking"
        case .cycling: return "cycling"
        case .swimming: return "swimming"
        case .hiking: return "hiking"
        case .yoga: return "yoga"
        case .functionalStrengthTraining: return "functional_strength_training"
        case .traditionalStrengthTraining: return "traditional_strength_training"
        case .highIntensityIntervalTraining: return "hiit"
        case .coreTraining: return "core_training"
        case .elliptical: return "elliptical"
        case .rowing: return "rowing"
        case .stairClimbing: return "stair_climbing"
        case .pilates: return "pilates"
        case .tennis: return "tennis"
        case .basketball: return "basketball"
        case .soccer: return "soccer"
        case .cooldown: return "cooldown"
        case .mindAndBody: return "mind_and_body"
        case .flexibility: return "flexibility"
        default: return "workout_\(type.rawValue)"
        }
    }

    private static let emptyNote = "No HealthKit samples returned for this period; either no data is synced to this device (check iCloud Health sync), nothing was recorded, or read access for these categories was not enabled in Apple Health."

    // MARK: - Command Implementations

    private func fetchSummary(days: Int, completion: @escaping (CommandResult) -> Void) {
        guard let store else {
            completion(CommandResult(success: false, value: ["error": "healthkit_not_connected"]))
            return
        }
        let window = Self.periodWindow(days: days)
        // Sleep for "today" starts the evening before, so extend sleep lookback by 12 hours.
        let sleepStart = window.start.addingTimeInterval(-12 * 3600)
        let bpmUnit = HKUnit.count().unitDivided(by: .minute())
        let msUnit = HKUnit.secondUnit(with: .milli)
        let kgUnit = HKUnit.gramUnit(with: .kilo)

        let group = DispatchGroup()
        let lock = NSLock()

        var steps: Double?
        var energy: Double?
        var basalEnergy: Double?
        var distanceKm: Double?
        var flights: Double?
        var exerciseMin: Double?
        var standMin: Double?
        var waterMl: Double?
        var hrSamples: [HKQuantitySample] = []
        var restingHRSamples: [HKQuantitySample] = []
        var hrvSamples: [HKQuantitySample] = []
        var weightSamples: [HKQuantitySample] = []
        var sleepSamples: [HKCategorySample] = []
        var workouts: [HKWorkout] = []

        group.enter()
        queryCumulativeSum(store: store, identifier: .stepCount, unit: .count(), start: window.start, end: window.end) { v in
            lock.withLock { steps = v }; group.leave()
        }
        group.enter()
        queryCumulativeSum(store: store, identifier: .activeEnergyBurned, unit: .kilocalorie(), start: window.start, end: window.end) { v in
            lock.withLock { energy = v }; group.leave()
        }
        group.enter()
        queryCumulativeSum(store: store, identifier: .basalEnergyBurned, unit: .kilocalorie(), start: window.start, end: window.end) { v in
            lock.withLock { basalEnergy = v }; group.leave()
        }
        group.enter()
        queryCumulativeSum(store: store, identifier: .distanceWalkingRunning, unit: .meterUnit(with: .kilo), start: window.start, end: window.end) { v in
            lock.withLock { distanceKm = v }; group.leave()
        }
        group.enter()
        queryCumulativeSum(store: store, identifier: .flightsClimbed, unit: .count(), start: window.start, end: window.end) { v in
            lock.withLock { flights = v }; group.leave()
        }
        group.enter()
        queryCumulativeSum(store: store, identifier: .appleExerciseTime, unit: .minute(), start: window.start, end: window.end) { v in
            lock.withLock { exerciseMin = v }; group.leave()
        }
        group.enter()
        queryCumulativeSum(store: store, identifier: .appleStandTime, unit: .minute(), start: window.start, end: window.end) { v in
            lock.withLock { standMin = v }; group.leave()
        }
        group.enter()
        queryCumulativeSum(store: store, identifier: .dietaryWater, unit: .literUnit(with: .milli), start: window.start, end: window.end) { v in
            lock.withLock { waterMl = v }; group.leave()
        }
        group.enter()
        queryQuantitySamples(store: store, identifier: .heartRate, start: window.start, end: window.end, limit: 500) { s in
            lock.withLock { hrSamples = s }; group.leave()
        }
        group.enter()
        queryQuantitySamples(store: store, identifier: .restingHeartRate, start: window.start, end: window.end, limit: 50) { s in
            lock.withLock { restingHRSamples = s }; group.leave()
        }
        group.enter()
        queryQuantitySamples(store: store, identifier: .heartRateVariabilitySDNN, start: window.start, end: window.end, limit: 50) { s in
            lock.withLock { hrvSamples = s }; group.leave()
        }
        // Latest weight even if logged before the requested window
        group.enter()
        queryQuantitySamples(store: store, identifier: .bodyMass, start: nil, end: window.end, limit: 1) { s in
            lock.withLock { weightSamples = s }; group.leave()
        }
        group.enter()
        queryCategorySamples(store: store, identifier: .sleepAnalysis, start: sleepStart, end: window.end) { s in
            lock.withLock { sleepSamples = s }; group.leave()
        }
        group.enter()
        queryWorkouts(store: store, start: window.start, end: window.end, limit: 50) { w in
            lock.withLock { workouts = w }; group.leave()
        }

        group.notify(queue: .main) {
            var payload: [String: Any] = [
                "days": days,
                "period_start": Self.isoString(window.start),
                "period_end": Self.isoString(window.end),
                "workout_count": workouts.count
            ]
            var hasAnyData = !workouts.isEmpty
            if let steps { payload["steps"] = Int(steps.rounded()); hasAnyData = true }
            if let energy { payload["active_energy_kcal"] = Self.round1(energy); hasAnyData = true }
            if let basalEnergy { payload["basal_energy_kcal"] = Self.round1(basalEnergy); hasAnyData = true }
            if let distanceKm { payload["distance_km"] = Self.round2(distanceKm); hasAnyData = true }
            if let flights { payload["flights_climbed"] = Int(flights.rounded()); hasAnyData = true }
            if let exerciseMin { payload["exercise_minutes"] = Self.round1(exerciseMin); hasAnyData = true }
            if let standMin { payload["stand_minutes"] = Self.round1(standMin); hasAnyData = true }
            if let waterMl { payload["water_ml"] = Int(waterMl.rounded()); hasAnyData = true }

            if !hrSamples.isEmpty {
                hasAnyData = true
                let values = hrSamples.map { $0.quantity.doubleValue(for: bpmUnit) }
                payload["heart_rate_avg_bpm"] = Self.round1(values.reduce(0, +) / Double(values.count))
                payload["heart_rate_latest_bpm"] = Self.round1(values[0])
                payload["heart_rate_latest_at"] = Self.isoString(hrSamples[0].endDate)
            }
            if let resting = restingHRSamples.first {
                hasAnyData = true
                payload["resting_heart_rate_bpm"] = Self.round1(resting.quantity.doubleValue(for: bpmUnit))
            }
            if let hrv = hrvSamples.first {
                hasAnyData = true
                payload["hrv_sdnn_ms"] = Self.round1(hrv.quantity.doubleValue(for: msUnit))
            }
            if let weight = weightSamples.first {
                hasAnyData = true
                payload["latest_weight_kg"] = Self.round2(weight.quantity.doubleValue(for: kgUnit))
                payload["latest_weight_at"] = Self.isoString(weight.endDate)
            }
            let asleepSeconds = sleepSamples.reduce(0.0) { acc, sample in
                let stage = Self.sleepStageName(for: sample.value)
                guard Self.isAsleepStage(stage) else { return acc }
                return acc + max(0, sample.endDate.timeIntervalSince(sample.startDate))
            }
            if !sleepSamples.isEmpty {
                hasAnyData = true
                payload["sleep_asleep_hours"] = Self.round2(asleepSeconds / 3600.0)
            }
            if !hasAnyData {
                payload["note"] = Self.emptyNote
            }
            completion(CommandResult(success: true, value: payload))
        }
    }

    private func fetchActivity(days: Int, completion: @escaping (CommandResult) -> Void) {
        guard let store else {
            completion(CommandResult(success: false, value: ["error": "healthkit_not_connected"]))
            return
        }
        let calendar = Calendar.current
        let window = Self.periodWindow(days: days, calendar: calendar)
        let group = DispatchGroup()
        let lock = NSLock()

        var stepsByDay: [String: Double] = [:]
        var energyByDay: [String: Double] = [:]
        var distanceByDay: [String: Double] = [:]
        var cyclingByDay: [String: Double] = [:]
        var flightsByDay: [String: Double] = [:]
        var exerciseByDay: [String: Double] = [:]
        var standByDay: [String: Double] = [:]

        group.enter()
        queryDailySums(store: store, identifier: .stepCount, unit: .count(), start: window.start, end: window.end) { m in
            lock.withLock { stepsByDay = m }; group.leave()
        }
        group.enter()
        queryDailySums(store: store, identifier: .activeEnergyBurned, unit: .kilocalorie(), start: window.start, end: window.end) { m in
            lock.withLock { energyByDay = m }; group.leave()
        }
        group.enter()
        queryDailySums(store: store, identifier: .distanceWalkingRunning, unit: .meterUnit(with: .kilo), start: window.start, end: window.end) { m in
            lock.withLock { distanceByDay = m }; group.leave()
        }
        group.enter()
        queryDailySums(store: store, identifier: .distanceCycling, unit: .meterUnit(with: .kilo), start: window.start, end: window.end) { m in
            lock.withLock { cyclingByDay = m }; group.leave()
        }
        group.enter()
        queryDailySums(store: store, identifier: .flightsClimbed, unit: .count(), start: window.start, end: window.end) { m in
            lock.withLock { flightsByDay = m }; group.leave()
        }
        group.enter()
        queryDailySums(store: store, identifier: .appleExerciseTime, unit: .minute(), start: window.start, end: window.end) { m in
            lock.withLock { exerciseByDay = m }; group.leave()
        }
        group.enter()
        queryDailySums(store: store, identifier: .appleStandTime, unit: .minute(), start: window.start, end: window.end) { m in
            lock.withLock { standByDay = m }; group.leave()
        }

        group.notify(queue: .main) {
            var daily: [[String: Any]] = []
            var totalSteps = 0.0
            var totalEnergy = 0.0
            var totalDistance = 0.0
            var totalCycling = 0.0
            var totalFlights = 0.0
            var totalExercise = 0.0
            var totalStand = 0.0
            var hasAnyData = false

            for offset in 0..<days {
                guard let date = calendar.date(byAdding: .day, value: offset, to: window.start) else { continue }
                let key = Self.dayString(date, calendar: calendar)
                let s = stepsByDay[key]
                let e = energyByDay[key]
                let d = distanceByDay[key]
                let cyc = cyclingByDay[key]
                let fl = flightsByDay[key]
                let ex = exerciseByDay[key]
                let st = standByDay[key]
                if s != nil || e != nil || d != nil || cyc != nil || fl != nil || ex != nil || st != nil { hasAnyData = true }
                var row: [String: Any] = ["date": key]
                if let s { row["steps"] = Int(s.rounded()); totalSteps += s }
                if let e { row["active_energy_kcal"] = Self.round1(e); totalEnergy += e }
                if let d { row["distance_km"] = Self.round2(d); totalDistance += d }
                if let cyc { row["cycling_km"] = Self.round2(cyc); totalCycling += cyc }
                if let fl { row["flights_climbed"] = Int(fl.rounded()); totalFlights += fl }
                if let ex { row["exercise_minutes"] = Self.round1(ex); totalExercise += ex }
                if let st { row["stand_minutes"] = Self.round1(st); totalStand += st }
                daily.append(row)
            }

            var payload: [String: Any] = [
                "days": days,
                "period_start": Self.isoString(window.start),
                "period_end": Self.isoString(window.end),
                "daily": daily,
                "totals": [
                    "steps": Int(totalSteps.rounded()),
                    "active_energy_kcal": Self.round1(totalEnergy),
                    "distance_km": Self.round2(totalDistance),
                    "cycling_km": Self.round2(totalCycling),
                    "flights_climbed": Int(totalFlights.rounded()),
                    "exercise_minutes": Self.round1(totalExercise),
                    "stand_minutes": Self.round1(totalStand)
                ]
            ]
            if !hasAnyData {
                payload["note"] = Self.emptyNote
            }
            completion(CommandResult(success: true, value: payload))
        }
    }

    private func fetchSleep(days: Int, completion: @escaping (CommandResult) -> Void) {
        guard let store else {
            completion(CommandResult(success: false, value: ["error": "healthkit_not_connected"]))
            return
        }
        let window = Self.periodWindow(days: days)
        let sleepStart = window.start.addingTimeInterval(-12 * 3600)
        queryCategorySamples(store: store, identifier: .sleepAnalysis, start: sleepStart, end: window.end) { samples in
            DispatchQueue.main.async {
                var stageSeconds: [String: Double] = [:]
                var asleepTotal = 0.0
                let segments: [[String: Any]] = samples.suffix(200).map { sample in
                    let stage = Self.sleepStageName(for: sample.value)
                    let duration = max(0, sample.endDate.timeIntervalSince(sample.startDate))
                    stageSeconds[stage, default: 0] += duration
                    if Self.isAsleepStage(stage) {
                        asleepTotal += duration
                    }
                    return [
                        "start": Self.isoString(sample.startDate),
                        "end": Self.isoString(sample.endDate),
                        "stage": stage,
                        "duration_minutes": Self.round1(duration / 60.0)
                    ]
                }
                var totalsHours: [String: Any] = [
                    "asleep_total": Self.round2(asleepTotal / 3600.0)
                ]
                for (stage, secs) in stageSeconds {
                    totalsHours[stage] = Self.round2(secs / 3600.0)
                }
                var payload: [String: Any] = [
                    "days": days,
                    "period_start": Self.isoString(sleepStart),
                    "period_end": Self.isoString(window.end),
                    "sample_count": samples.count,
                    "totals_hours": totalsHours,
                    "segments": segments
                ]
                if samples.isEmpty {
                    payload["note"] = Self.emptyNote
                }
                completion(CommandResult(success: true, value: payload))
            }
        }
    }

    private func fetchHeartRate(days: Int, completion: @escaping (CommandResult) -> Void) {
        guard let store else {
            completion(CommandResult(success: false, value: ["error": "healthkit_not_connected"]))
            return
        }
        let window = Self.periodWindow(days: days)
        let bpmUnit = HKUnit.count().unitDivided(by: .minute())
        let msUnit = HKUnit.secondUnit(with: .milli)
        let group = DispatchGroup()
        let lock = NSLock()

        var hrSamples: [HKQuantitySample] = []
        var restingSamples: [HKQuantitySample] = []
        var walkingSamples: [HKQuantitySample] = []
        var hrvSamples: [HKQuantitySample] = []

        group.enter()
        queryQuantitySamples(store: store, identifier: .heartRate, start: window.start, end: window.end, limit: 1000) { s in
            lock.withLock { hrSamples = s }; group.leave()
        }
        group.enter()
        queryQuantitySamples(store: store, identifier: .restingHeartRate, start: window.start, end: window.end, limit: 100) { s in
            lock.withLock { restingSamples = s }; group.leave()
        }
        group.enter()
        queryQuantitySamples(store: store, identifier: .walkingHeartRateAverage, start: window.start, end: window.end, limit: 100) { s in
            lock.withLock { walkingSamples = s }; group.leave()
        }
        group.enter()
        queryQuantitySamples(store: store, identifier: .heartRateVariabilitySDNN, start: window.start, end: window.end, limit: 100) { s in
            lock.withLock { hrvSamples = s }; group.leave()
        }

        group.notify(queue: .main) {
            var payload: [String: Any] = [
                "days": days,
                "period_start": Self.isoString(window.start),
                "period_end": Self.isoString(window.end),
                "sample_count": hrSamples.count
            ]
            if !hrSamples.isEmpty {
                let values = hrSamples.map { $0.quantity.doubleValue(for: bpmUnit) }
                if let minV = values.min(), let maxV = values.max() {
                    payload["min_bpm"] = Self.round1(minV)
                    payload["max_bpm"] = Self.round1(maxV)
                    payload["avg_bpm"] = Self.round1(values.reduce(0, +) / Double(values.count))
                }
                payload["latest"] = [
                    "bpm": Self.round1(values[0]),
                    "timestamp": Self.isoString(hrSamples[0].endDate)
                ]
            }
            if !restingSamples.isEmpty {
                let vals = restingSamples.map { $0.quantity.doubleValue(for: bpmUnit) }
                payload["resting_heart_rate_avg_bpm"] = Self.round1(vals.reduce(0, +) / Double(vals.count))
                payload["resting_heart_rate_latest_bpm"] = Self.round1(vals[0])
            }
            if !walkingSamples.isEmpty {
                let vals = walkingSamples.map { $0.quantity.doubleValue(for: bpmUnit) }
                payload["walking_heart_rate_avg_bpm"] = Self.round1(vals.reduce(0, +) / Double(vals.count))
            }
            if !hrvSamples.isEmpty {
                let vals = hrvSamples.map { $0.quantity.doubleValue(for: msUnit) }
                payload["hrv_sdnn_avg_ms"] = Self.round1(vals.reduce(0, +) / Double(vals.count))
                payload["hrv_sdnn_latest_ms"] = Self.round1(vals[0])
            }
            if hrSamples.isEmpty && restingSamples.isEmpty && walkingSamples.isEmpty && hrvSamples.isEmpty {
                payload["note"] = Self.emptyNote
            }
            completion(CommandResult(success: true, value: payload))
        }
    }

    private func fetchBody(days: Int, limit: Int, completion: @escaping (CommandResult) -> Void) {
        guard let store else {
            completion(CommandResult(success: false, value: ["error": "healthkit_not_connected"]))
            return
        }
        let window = Self.periodWindow(days: days)
        let kgUnit = HKUnit.gramUnit(with: .kilo)
        let cmUnit = HKUnit.meterUnit(with: .centi)
        let pctUnit = HKUnit.percent()
        let group = DispatchGroup()
        let lock = NSLock()

        var weightHistory: [HKQuantitySample] = []
        var latestWeight: [HKQuantitySample] = []
        var latestHeight: [HKQuantitySample] = []
        var latestBMI: [HKQuantitySample] = []
        var latestBodyFat: [HKQuantitySample] = []
        var latestLeanMass: [HKQuantitySample] = []
        var latestWaist: [HKQuantitySample] = []

        group.enter()
        queryQuantitySamples(store: store, identifier: .bodyMass, start: window.start, end: window.end, limit: limit) { s in
            lock.withLock { weightHistory = s }; group.leave()
        }
        group.enter()
        queryQuantitySamples(store: store, identifier: .bodyMass, start: nil, end: window.end, limit: 1) { s in
            lock.withLock { latestWeight = s }; group.leave()
        }
        group.enter()
        queryQuantitySamples(store: store, identifier: .height, start: nil, end: window.end, limit: 1) { s in
            lock.withLock { latestHeight = s }; group.leave()
        }
        group.enter()
        queryQuantitySamples(store: store, identifier: .bodyMassIndex, start: nil, end: window.end, limit: 1) { s in
            lock.withLock { latestBMI = s }; group.leave()
        }
        group.enter()
        queryQuantitySamples(store: store, identifier: .bodyFatPercentage, start: nil, end: window.end, limit: 1) { s in
            lock.withLock { latestBodyFat = s }; group.leave()
        }
        group.enter()
        queryQuantitySamples(store: store, identifier: .leanBodyMass, start: nil, end: window.end, limit: 1) { s in
            lock.withLock { latestLeanMass = s }; group.leave()
        }
        group.enter()
        queryQuantitySamples(store: store, identifier: .waistCircumference, start: nil, end: window.end, limit: 1) { s in
            lock.withLock { latestWaist = s }; group.leave()
        }

        group.notify(queue: .main) {
            var payload: [String: Any] = [
                "days": days,
                "period_start": Self.isoString(window.start),
                "period_end": Self.isoString(window.end)
            ]
            var hasAnyData = false
            if let w = latestWeight.first {
                hasAnyData = true
                payload["latest_weight_kg"] = Self.round2(w.quantity.doubleValue(for: kgUnit))
                payload["latest_weight_at"] = Self.isoString(w.endDate)
            }
            if !weightHistory.isEmpty {
                hasAnyData = true
                payload["weight_history"] = weightHistory.map { sample in
                    [
                        "weight_kg": Self.round2(sample.quantity.doubleValue(for: kgUnit)),
                        "timestamp": Self.isoString(sample.endDate)
                    ]
                }
            }
            if let h = latestHeight.first {
                hasAnyData = true
                payload["height_cm"] = Self.round1(h.quantity.doubleValue(for: cmUnit))
                payload["height_at"] = Self.isoString(h.endDate)
            }
            if let bmi = latestBMI.first {
                hasAnyData = true
                payload["bmi"] = Self.round1(bmi.quantity.doubleValue(for: .count()))
                payload["bmi_at"] = Self.isoString(bmi.endDate)
            }
            if let fat = latestBodyFat.first {
                hasAnyData = true
                payload["body_fat_percent"] = Self.round1(fat.quantity.doubleValue(for: pctUnit) * 100.0)
                payload["body_fat_at"] = Self.isoString(fat.endDate)
            }
            if let lean = latestLeanMass.first {
                hasAnyData = true
                payload["lean_body_mass_kg"] = Self.round2(lean.quantity.doubleValue(for: kgUnit))
                payload["lean_body_mass_at"] = Self.isoString(lean.endDate)
            }
            if let waist = latestWaist.first {
                hasAnyData = true
                payload["waist_cm"] = Self.round1(waist.quantity.doubleValue(for: cmUnit))
                payload["waist_at"] = Self.isoString(waist.endDate)
            }
            if !hasAnyData {
                payload["note"] = Self.emptyNote
            }
            completion(CommandResult(success: true, value: payload))
        }
    }

    private func fetchVitals(days: Int, completion: @escaping (CommandResult) -> Void) {
        guard let store else {
            completion(CommandResult(success: false, value: ["error": "healthkit_not_connected"]))
            return
        }
        let window = Self.periodWindow(days: days)
        let mmHg = HKUnit.millimeterOfMercury()
        let pctUnit = HKUnit.percent()
        let respUnit = HKUnit.count().unitDivided(by: .minute())
        let cUnit = HKUnit.degreeCelsius()
        let mmolL = HKUnit.moleUnit(with: .milli, molarMass: HKUnitMolarMassBloodGlucose).unitDivided(by: .liter())
        let vo2Unit = HKUnit.literUnit(with: .milli).unitDivided(by: HKUnit.gramUnit(with: .kilo).unitMultiplied(by: .minute()))

        let group = DispatchGroup()
        let lock = NSLock()

        var bpSamples: [HKCorrelation] = []
        var spo2Samples: [HKQuantitySample] = []
        var respSamples: [HKQuantitySample] = []
        var tempSamples: [HKQuantitySample] = []
        var glucoseSamples: [HKQuantitySample] = []
        var vo2Samples: [HKQuantitySample] = []
        var waterMl: Double?
        var dietaryKcal: Double?
        var proteinG: Double?
        var carbsG: Double?
        var fatG: Double?
        var caffeineMg: Double?
        var mindfulSamples: [HKCategorySample] = []

        group.enter()
        queryBloodPressure(store: store, start: window.start, end: window.end, limit: 20) { c in
            lock.withLock { bpSamples = c }; group.leave()
        }
        group.enter()
        queryQuantitySamples(store: store, identifier: .oxygenSaturation, start: window.start, end: window.end, limit: 100) { s in
            lock.withLock { spo2Samples = s }; group.leave()
        }
        group.enter()
        queryQuantitySamples(store: store, identifier: .respiratoryRate, start: window.start, end: window.end, limit: 100) { s in
            lock.withLock { respSamples = s }; group.leave()
        }
        group.enter()
        queryQuantitySamples(store: store, identifier: .bodyTemperature, start: window.start, end: window.end, limit: 50) { s in
            lock.withLock { tempSamples = s }; group.leave()
        }
        group.enter()
        queryQuantitySamples(store: store, identifier: .bloodGlucose, start: window.start, end: window.end, limit: 50) { s in
            lock.withLock { glucoseSamples = s }; group.leave()
        }
        group.enter()
        queryQuantitySamples(store: store, identifier: .vo2Max, start: nil, end: window.end, limit: 1) { s in
            lock.withLock { vo2Samples = s }; group.leave()
        }
        group.enter()
        queryCumulativeSum(store: store, identifier: .dietaryWater, unit: .literUnit(with: .milli), start: window.start, end: window.end) { v in
            lock.withLock { waterMl = v }; group.leave()
        }
        group.enter()
        queryCumulativeSum(store: store, identifier: .dietaryEnergyConsumed, unit: .kilocalorie(), start: window.start, end: window.end) { v in
            lock.withLock { dietaryKcal = v }; group.leave()
        }
        group.enter()
        queryCumulativeSum(store: store, identifier: .dietaryProtein, unit: .gram(), start: window.start, end: window.end) { v in
            lock.withLock { proteinG = v }; group.leave()
        }
        group.enter()
        queryCumulativeSum(store: store, identifier: .dietaryCarbohydrates, unit: .gram(), start: window.start, end: window.end) { v in
            lock.withLock { carbsG = v }; group.leave()
        }
        group.enter()
        queryCumulativeSum(store: store, identifier: .dietaryFatTotal, unit: .gram(), start: window.start, end: window.end) { v in
            lock.withLock { fatG = v }; group.leave()
        }
        group.enter()
        queryCumulativeSum(store: store, identifier: .dietaryCaffeine, unit: .gramUnit(with: .milli), start: window.start, end: window.end) { v in
            lock.withLock { caffeineMg = v }; group.leave()
        }
        group.enter()
        queryCategorySamples(store: store, identifier: .mindfulSession, start: window.start, end: window.end) { s in
            lock.withLock { mindfulSamples = s }; group.leave()
        }

        group.notify(queue: .main) {
            var payload: [String: Any] = [
                "days": days,
                "period_start": Self.isoString(window.start),
                "period_end": Self.isoString(window.end)
            ]
            var hasAnyData = false

            if let sysType = HKObjectType.quantityType(forIdentifier: .bloodPressureSystolic),
               let diaType = HKObjectType.quantityType(forIdentifier: .bloodPressureDiastolic) {
                let readings: [[String: Any]] = bpSamples.compactMap { corr in
                    guard let sys = (corr.objects(for: sysType).first as? HKQuantitySample)?.quantity.doubleValue(for: mmHg),
                          let dia = (corr.objects(for: diaType).first as? HKQuantitySample)?.quantity.doubleValue(for: mmHg) else {
                        return nil
                    }
                    return [
                        "systolic_mmhg": Int(sys.rounded()),
                        "diastolic_mmhg": Int(dia.rounded()),
                        "timestamp": Self.isoString(corr.endDate)
                    ]
                }
                if !readings.isEmpty {
                    hasAnyData = true
                    payload["blood_pressure_latest"] = readings[0]
                    payload["blood_pressure_readings"] = readings
                }
            }
            if !spo2Samples.isEmpty {
                hasAnyData = true
                let vals = spo2Samples.map { $0.quantity.doubleValue(for: pctUnit) * 100.0 }
                payload["oxygen_saturation_avg_percent"] = Self.round1(vals.reduce(0, +) / Double(vals.count))
                payload["oxygen_saturation_latest_percent"] = Self.round1(vals[0])
                payload["oxygen_saturation_latest_at"] = Self.isoString(spo2Samples[0].endDate)
            }
            if !respSamples.isEmpty {
                hasAnyData = true
                let vals = respSamples.map { $0.quantity.doubleValue(for: respUnit) }
                payload["respiratory_rate_avg_bpm"] = Self.round1(vals.reduce(0, +) / Double(vals.count))
                payload["respiratory_rate_latest_bpm"] = Self.round1(vals[0])
            }
            if let temp = tempSamples.first {
                hasAnyData = true
                payload["body_temperature_latest_c"] = Self.round2(temp.quantity.doubleValue(for: cUnit))
                payload["body_temperature_latest_at"] = Self.isoString(temp.endDate)
            }
            if let gluc = glucoseSamples.first {
                hasAnyData = true
                payload["blood_glucose_latest_mmol_l"] = Self.round2(gluc.quantity.doubleValue(for: mmolL))
                payload["blood_glucose_latest_at"] = Self.isoString(gluc.endDate)
            }
            if let vo2 = vo2Samples.first {
                hasAnyData = true
                payload["vo2_max"] = Self.round1(vo2.quantity.doubleValue(for: vo2Unit))
                payload["vo2_max_at"] = Self.isoString(vo2.endDate)
            }
            if let waterMl { payload["water_ml"] = Int(waterMl.rounded()); hasAnyData = true }
            if let dietaryKcal { payload["dietary_energy_kcal"] = Self.round1(dietaryKcal); hasAnyData = true }
            if let proteinG { payload["dietary_protein_g"] = Self.round1(proteinG); hasAnyData = true }
            if let carbsG { payload["dietary_carbs_g"] = Self.round1(carbsG); hasAnyData = true }
            if let fatG { payload["dietary_fat_g"] = Self.round1(fatG); hasAnyData = true }
            if let caffeineMg { payload["caffeine_mg"] = Self.round1(caffeineMg); hasAnyData = true }
            if !mindfulSamples.isEmpty {
                hasAnyData = true
                let mins = mindfulSamples.reduce(0.0) { $0 + max(0, $1.endDate.timeIntervalSince($1.startDate)) } / 60.0
                payload["mindful_minutes"] = Self.round1(mins)
            }
            if !hasAnyData {
                payload["note"] = Self.emptyNote
            }
            completion(CommandResult(success: true, value: payload))
        }
    }

    private func fetchWorkouts(days: Int, limit: Int, completion: @escaping (CommandResult) -> Void) {
        guard let store else {
            completion(CommandResult(success: false, value: ["error": "healthkit_not_connected"]))
            return
        }
        let window = Self.periodWindow(days: days)
        queryWorkouts(store: store, start: window.start, end: window.end, limit: limit) { workouts in
            DispatchQueue.main.async {
                let items: [[String: Any]] = workouts.map { workout in
                    var item: [String: Any] = [
                        "activity_type": Self.workoutActivityName(workout.workoutActivityType),
                        "start": Self.isoString(workout.startDate),
                        "end": Self.isoString(workout.endDate),
                        "duration_minutes": Self.round1(workout.duration / 60.0)
                    ]
                    if let kcal = workout.totalEnergyBurned?.doubleValue(for: .kilocalorie()) {
                        item["active_energy_kcal"] = Self.round1(kcal)
                    }
                    if let km = workout.totalDistance?.doubleValue(for: .meterUnit(with: .kilo)) {
                        item["distance_km"] = Self.round2(km)
                    }
                    return item
                }
                var payload: [String: Any] = [
                    "days": days,
                    "period_start": Self.isoString(window.start),
                    "period_end": Self.isoString(window.end),
                    "count": items.count,
                    "workouts": items
                ]
                if items.isEmpty {
                    payload["note"] = Self.emptyNote
                }
                completion(CommandResult(success: true, value: payload))
            }
        }
    }

    // MARK: - Registration

    func register(in registry: IOSCommandRegistry, force: Bool = false) {
        guard force || (Self.enabled && Self.isAvailable) else { return }

        let run: (@escaping (CommandResult) -> Void, @escaping (MuseHealthKit, @escaping (CommandResult) -> Void) -> Void) -> Void = { [weak self] completion, body in
            DispatchQueue.main.async {
                guard let self else {
                    completion(CommandResult(success: false, value: ["error": "service_unavailable"]))
                    return
                }
                let finish = Self.once(20, completion)
                if let reason = self.blocker() {
                    finish(CommandResult(success: false, value: ["error": reason]))
                    return
                }
                body(self, finish)
            }
        }

        registry.register(CommandDefinition(
            name: "health.summary",
            summary: "Read-only Apple Health summary (steps, active/basal energy, distance, flights, exercise/stand minutes, heart rate, resting HR, HRV, latest weight, water, sleep hours, workout count) for today or the last N days.",
            parameters: [:],
            optional: [
                "days": ["type": "integer", "description": "Number of calendar days ending today (1 to 30, default 1 = today)."]
            ]
        )) { args, completion in
            guard let days = Self.parseIntParam(args, key: "days", defaultValue: 1, max: 30) else {
                completion(CommandResult(success: false, value: ["error": "invalid_arguments"]))
                return
            }
            run(completion) { service, finish in
                service.fetchSummary(days: days, completion: finish)
            }
        }

        registry.register(CommandDefinition(
            name: "health.activity",
            summary: "Read-only daily Apple Health activity totals (steps, active kcal, walking/running/cycling km, flights climbed, exercise/stand minutes) for the last N days.",
            parameters: [:],
            optional: [
                "days": ["type": "integer", "description": "Number of calendar days ending today (1 to 30, default 7)."]
            ]
        )) { args, completion in
            guard let days = Self.parseIntParam(args, key: "days", defaultValue: 7, max: 30) else {
                completion(CommandResult(success: false, value: ["error": "invalid_arguments"]))
                return
            }
            run(completion) { service, finish in
                service.fetchActivity(days: days, completion: finish)
            }
        }

        registry.register(CommandDefinition(
            name: "health.sleep",
            summary: "Read-only Apple Health sleep intervals and stage totals (asleep, core, deep, REM, awake, in_bed) for the last N days.",
            parameters: [:],
            optional: [
                "days": ["type": "integer", "description": "Number of calendar days ending today (1 to 30, default 7)."]
            ]
        )) { args, completion in
            guard let days = Self.parseIntParam(args, key: "days", defaultValue: 7, max: 30) else {
                completion(CommandResult(success: false, value: ["error": "invalid_arguments"]))
                return
            }
            run(completion) { service, finish in
                service.fetchSleep(days: days, completion: finish)
            }
        }

        registry.register(CommandDefinition(
            name: "health.heart_rate",
            summary: "Read-only Apple Health heart rate stats (min, avg, max, latest bpm), resting HR, walking HR average, and HRV (SDNN ms) for the last N days.",
            parameters: [:],
            optional: [
                "days": ["type": "integer", "description": "Number of calendar days ending today (1 to 30, default 7)."]
            ]
        )) { args, completion in
            guard let days = Self.parseIntParam(args, key: "days", defaultValue: 7, max: 30) else {
                completion(CommandResult(success: false, value: ["error": "invalid_arguments"]))
                return
            }
            run(completion) { service, finish in
                service.fetchHeartRate(days: days, completion: finish)
            }
        }

        registry.register(CommandDefinition(
            name: "health.body",
            summary: "Read-only Apple Health body measurements: latest weight (kg) and weight history, height (cm), BMI, body fat %, lean body mass, and waist circumference.",
            parameters: [:],
            optional: [
                "days": ["type": "integer", "description": "Weight history lookback in days (1 to 365, default 90)."],
                "limit": ["type": "integer", "description": "Maximum weight history samples (1 to 100, default 30)."]
            ]
        )) { args, completion in
            guard let days = Self.parseIntParam(args, key: "days", defaultValue: 90, max: 365),
                  let limit = Self.parseIntParam(args, key: "limit", defaultValue: 30, max: 100) else {
                completion(CommandResult(success: false, value: ["error": "invalid_arguments"]))
                return
            }
            run(completion) { service, finish in
                service.fetchBody(days: days, limit: limit, completion: finish)
            }
        }

        registry.register(CommandDefinition(
            name: "health.vitals",
            summary: "Read-only Apple Health vitals, hydration, nutrition, and mindfulness: blood pressure, SpO2, respiratory rate, body temperature, blood glucose, VO2 Max, water, dietary calories/macros/caffeine, mindful minutes.",
            parameters: [:],
            optional: [
                "days": ["type": "integer", "description": "Lookback window in days (1 to 90, default 14)."]
            ]
        )) { args, completion in
            guard let days = Self.parseIntParam(args, key: "days", defaultValue: 14, max: 90) else {
                completion(CommandResult(success: false, value: ["error": "invalid_arguments"]))
                return
            }
            run(completion) { service, finish in
                service.fetchVitals(days: days, completion: finish)
            }
        }

        registry.register(CommandDefinition(
            name: "health.workouts",
            summary: "Read-only list of recent Apple Health workouts (activity type, start/end, duration, active kcal, distance).",
            parameters: [:],
            optional: [
                "days": ["type": "integer", "description": "Lookback window in days (1 to 90, default 30)."],
                "limit": ["type": "integer", "description": "Maximum workouts to return (1 to 50, default 20)."]
            ]
        )) { args, completion in
            guard let days = Self.parseIntParam(args, key: "days", defaultValue: 30, max: 90),
                  let limit = Self.parseIntParam(args, key: "limit", defaultValue: 20, max: 50) else {
                completion(CommandResult(success: false, value: ["error": "invalid_arguments"]))
                return
            }
            run(completion) { service, finish in
                service.fetchWorkouts(days: days, limit: limit, completion: finish)
            }
        }
    }
}
