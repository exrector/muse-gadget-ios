import Foundation
import HealthKit
import SwiftUI
import UIKit

/// Read-only Apple Health integration for Muse.
///
/// Follows Apple's HealthKit privacy model (App Review 5.1.3):
/// - Never prompts for HealthKit authorization at app launch or from a remote command.
/// - Requires explicit owner action to connect Apple Health AND an explicit opt-in toggle
///   allowing Muse to read HealthKit aggregates.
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
            .stepCount,
            .activeEnergyBurned,
            .distanceWalkingRunning,
            .appleExerciseTime,
            .heartRate,
            .restingHeartRate,
            .heartRateVariabilitySDNN
        ]
        for id in quantities {
            if let q = HKObjectType.quantityType(forIdentifier: id) {
                types.insert(q)
            }
        }
        if let sleep = HKObjectType.categoryType(forIdentifier: .sleepAnalysis) {
            types.insert(sleep)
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

    func connect() {
        dispatchPrecondition(condition: .onQueue(.main))
        guard Self.enabled, Self.isAvailable, !requesting else { return }
        let healthStore = store ?? HKHealthStore()
        self.store = healthStore
        requesting = true
        healthStore.requestAuthorization(toShare: [], read: Self.readTypes) { [weak self] success, error in
            DispatchQueue.main.async {
                guard let self else { return }
                self.requesting = false
                if success {
                    self.connected = true
                    self.remotePreference = true
                    UserDefaults.standard.set(true, forKey: Self.connectedKey)
                    UserDefaults.standard.set(true, forKey: Self.remotePreferenceKey)
                    self.remoteAllowed = true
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
        start: Date,
        end: Date,
        limit: Int = HKObjectQueryNoLimit,
        completion: @escaping ([HKQuantitySample]) -> Void
    ) {
        guard let type = HKObjectType.quantityType(forIdentifier: identifier) else {
            completion([]); return
        }
        let predicate = HKQuery.predicateForSamples(withStart: start, end: end, options: .strictStartDate)
        let sort = NSSortDescriptor(key: HKSampleSortIdentifierEndDate, ascending: false)
        let query = HKSampleQuery(sampleType: type, predicate: predicate, limit: limit, sortDescriptors: [sort]) { _, samples, _ in
            completion((samples as? [HKQuantitySample]) ?? [])
        }
        store.execute(query)
    }

    private func querySleepSamples(
        store: HKHealthStore,
        start: Date,
        end: Date,
        completion: @escaping ([HKCategorySample]) -> Void
    ) {
        guard let type = HKObjectType.categoryType(forIdentifier: .sleepAnalysis) else {
            completion([]); return
        }
        let predicate = HKQuery.predicateForSamples(withStart: start, end: end, options: [])
        let sort = NSSortDescriptor(key: HKSampleSortIdentifierStartDate, ascending: true)
        let query = HKSampleQuery(sampleType: type, predicate: predicate, limit: 500, sortDescriptors: [sort]) { _, samples, _ in
            completion((samples as? [HKCategorySample]) ?? [])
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

    private static let emptyNote = "No HealthKit samples returned for this period; either no data was recorded or read access was not enabled in Apple Health."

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

        let group = DispatchGroup()
        let lock = NSLock()

        var steps: Double?
        var energy: Double?
        var distanceKm: Double?
        var exerciseMin: Double?
        var hrSamples: [HKQuantitySample] = []
        var restingHRSamples: [HKQuantitySample] = []
        var hrvSamples: [HKQuantitySample] = []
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
        queryCumulativeSum(store: store, identifier: .distanceWalkingRunning, unit: .meterUnit(with: .kilo), start: window.start, end: window.end) { v in
            lock.withLock { distanceKm = v }; group.leave()
        }
        group.enter()
        queryCumulativeSum(store: store, identifier: .appleExerciseTime, unit: .minute(), start: window.start, end: window.end) { v in
            lock.withLock { exerciseMin = v }; group.leave()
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
        group.enter()
        querySleepSamples(store: store, start: sleepStart, end: window.end) { s in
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
            if let distanceKm { payload["distance_km"] = Self.round2(distanceKm); hasAnyData = true }
            if let exerciseMin { payload["exercise_minutes"] = Self.round1(exerciseMin); hasAnyData = true }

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
        var exerciseByDay: [String: Double] = [:]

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
        queryDailySums(store: store, identifier: .appleExerciseTime, unit: .minute(), start: window.start, end: window.end) { m in
            lock.withLock { exerciseByDay = m }; group.leave()
        }

        group.notify(queue: .main) {
            var daily: [[String: Any]] = []
            var totalSteps = 0.0
            var totalEnergy = 0.0
            var totalDistance = 0.0
            var totalExercise = 0.0
            var hasAnyData = false

            for offset in 0..<days {
                guard let date = calendar.date(byAdding: .day, value: offset, to: window.start) else { continue }
                let key = Self.dayString(date, calendar: calendar)
                let s = stepsByDay[key]
                let e = energyByDay[key]
                let d = distanceByDay[key]
                let ex = exerciseByDay[key]
                if s != nil || e != nil || d != nil || ex != nil { hasAnyData = true }
                var row: [String: Any] = ["date": key]
                if let s { row["steps"] = Int(s.rounded()); totalSteps += s }
                if let e { row["active_energy_kcal"] = Self.round1(e); totalEnergy += e }
                if let d { row["distance_km"] = Self.round2(d); totalDistance += d }
                if let ex { row["exercise_minutes"] = Self.round1(ex); totalExercise += ex }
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
                    "exercise_minutes": Self.round1(totalExercise)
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
        querySleepSamples(store: store, start: sleepStart, end: window.end) { samples in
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
            if !hrvSamples.isEmpty {
                let vals = hrvSamples.map { $0.quantity.doubleValue(for: msUnit) }
                payload["hrv_sdnn_avg_ms"] = Self.round1(vals.reduce(0, +) / Double(vals.count))
                payload["hrv_sdnn_latest_ms"] = Self.round1(vals[0])
            }
            if hrSamples.isEmpty && restingSamples.isEmpty && hrvSamples.isEmpty {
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
            summary: "Read-only Apple Health summary (steps, active energy, distance, exercise minutes, heart rate, resting HR, HRV, sleep hours, workout count) for today or the last N days. Requires owner opt-in in Settings.",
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
            summary: "Read-only daily Apple Health activity totals (steps, active kcal, walking/running km, exercise minutes) for the last N days.",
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
            summary: "Read-only Apple Health heart rate stats (min, avg, max, latest bpm), resting heart rate, and HRV (SDNN ms) for the last N days.",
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
