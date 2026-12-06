import Foundation
import HomeKit
import SwiftUI
import UIKit
import CoreFoundation

/// Match user-supplied selectors against local names, never guess a different device.
enum MuseHomeMatch {
    static func normalize(_ value: String) -> String {
        value.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: Locale(identifier: "en_US_POSIX"))
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }.joined(separator: " ")
    }

    static func matches(_ query: String?, names: [String]) -> Bool {
        guard let query else { return true }
        let normalized = normalize(query)
        guard !normalized.isEmpty else { return false }
        if names.contains(where: { name in
            let candidate = normalize(name)
            return candidate == normalized || (" " + candidate + " ").contains(" " + normalized + " ")
        }) { return true }
        // Spoken requests are inflected ("в спальне" for the room "Спальня"): every query word must
        // match a name word that differs only in its last two letters.
        let queryWords = normalized.split(separator: " ").map(String.init)
        return names.contains { name in
            let nameWords = normalize(name).split(separator: " ").map(String.init)
            return queryWords.allSatisfy { q in nameWords.contains { stemEqual(q, $0) } }
        }
    }

    static func stemEqual(_ a: String, _ b: String) -> Bool {
        if a == b { return true }
        let x = Array(a), y = Array(b)
        guard min(x.count, y.count) >= 4 else { return false }
        var common = 0
        while common < min(x.count, y.count), x[common] == y[common] { common += 1 }
        return common >= max(x.count, y.count) - 2
    }
}

final class MuseHomeKit: NSObject, ObservableObject, HMHomeManagerDelegate {
    struct Entry: Identifiable {
        let home: HMHome
        let accessory: HMAccessory
        let service: HMService
        let characteristic: HMCharacteristic
        var id: UUID { characteristic.uniqueIdentifier }
        var title: String {
            [home.name, accessory.room?.name ?? "", accessory.name, service.name,
             characteristic.localizedDescription].filter { !$0.isEmpty }.joined(separator: " · ")
        }
        var readable: Bool { characteristic.properties.contains(HMCharacteristicPropertyReadable) }
        var writable: Bool { characteristic.properties.contains(HMCharacteristicPropertyWritable) }
        var serviceNames: [String] {
            [service.name, service.serviceType, service.localizedDescription]
                + Self.serviceAliases(service.serviceType)
        }
        var propertyNames: [String] {
            [characteristic.localizedDescription, characteristic.characteristicType]
                + Self.propertyAliases(characteristic.characteristicType)
        }

        private static func serviceAliases(_ type: String) -> [String] {
            switch type {
            case HMServiceTypeLightbulb: return ["light", "lighting", "lamp", "свет", "освещение", "лампа"]
            case HMServiceTypeOutlet: return ["outlet", "plug", "socket", "розетка"]
            case HMServiceTypeSwitch: return ["switch", "выключатель"]
            case HMServiceTypeThermostat: return ["thermostat", "термостат"]
            case HMServiceTypeFan: return ["fan", "вентилятор"]
            case HMServiceTypeTemperatureSensor: return ["temperature sensor", "датчик температуры"]
            case HMServiceTypeHumiditySensor: return ["humidity sensor", "датчик влажности"]
            default: return []
            }
        }

        private static func propertyAliases(_ type: String) -> [String] {
            switch type {
            case HMCharacteristicTypePowerState: return ["power", "on", "on off", "питание", "включение"]
            case HMCharacteristicTypeBrightness: return ["brightness", "яркость"]
            case HMCharacteristicTypeHue: return ["hue", "color hue", "оттенок"]
            case HMCharacteristicTypeSaturation: return ["saturation", "насыщенность"]
            case HMCharacteristicTypeColorTemperature: return ["color temperature", "цветовая температура"]
            case HMCharacteristicTypeCurrentTemperature: return ["temperature", "current temperature", "текущая температура", "температура"]
            case HMCharacteristicTypeTargetTemperature: return ["target temperature", "setpoint", "целевая температура"]
            case HMCharacteristicTypeCurrentRelativeHumidity: return ["humidity", "current humidity", "влажность"]
            case HMCharacteristicTypeTargetRelativeHumidity: return ["target humidity", "целевая влажность"]
            case HMCharacteristicTypeRotationSpeed: return ["speed", "fan speed", "скорость"]
            case HMCharacteristicTypeActive: return ["active", "activation", "активность"]
            default: return []
            }
        }
    }

    struct Query {
        let home: String?
        let room: String?
        let accessory: String?
        let service: String?
        let characteristic: String
        let all: Bool

        init?(_ args: [String: Any]) {
            func string(_ key: String) -> String? {
                guard let raw = args[key] as? String, raw.utf8.count <= 256,
                      !MuseHomeMatch.normalize(raw).isEmpty else { return nil }
                return raw
            }
            for key in ["home", "room", "accessory", "service"] where args[key] != nil {
                guard string(key) != nil else { return nil }
            }
            guard let characteristic = string("characteristic"),
                  string("accessory") != nil || string("service") != nil || string("room") != nil else { return nil }
            if let raw = args["all"] {
                guard let n = raw as? NSNumber, CFGetTypeID(n) == CFBooleanGetTypeID() else { return nil }
            }
            self.home = string("home"); self.room = string("room")
            self.accessory = string("accessory"); self.service = string("service")
            self.characteristic = characteristic
            self.all = (args["all"] as? NSNumber)?.boolValue ?? false
        }

        func matches(_ entry: Entry) -> Bool {
            MuseHomeMatch.matches(home, names: [entry.home.name]) &&
            MuseHomeMatch.matches(room, names: [entry.accessory.room?.name ?? ""]) &&
            MuseHomeMatch.matches(accessory, names: [entry.accessory.name, entry.service.name]) &&
            MuseHomeMatch.matches(service, names: entry.serviceNames) &&
            MuseHomeMatch.matches(characteristic, names: entry.propertyNames)
        }
    }

    /// Apple discontinued the legacy HomeKit architecture on February 10, 2026;
    /// accessing Apple Home requires iOS 16.2 / iPadOS 16.2 or later.
    static var isOSSupported: Bool {
        if #available(iOS 16.2, *) { return true }
        return false
    }

    static var enabled: Bool {
        #if PAL_DEVICE_TEST
        return true
        #elseif DEBUG
        return ProcessInfo.processInfo.arguments.contains("--pal-homekit")
        #else
        return false
        #endif
    }

    @Published private(set) var entries: [Entry] = []
    @Published private(set) var scenes: [HMActionSet] = []
    @Published private(set) var connected = false
    @Published private(set) var authorized = false
    @Published private(set) var loaded = false
    @Published private(set) var remoteAllowed = false
    @Published private(set) var status = ""
    @Published private(set) var homeCount = 0
    @Published private(set) var roomCount = 0
    @Published private(set) var accessoryCount = 0
    @Published private(set) var automationCount = 0
    private var manager: HMHomeManager?
    private let approvals: MuseApprovalCenter
    private var remotePreference: Bool
    private var foregroundObserver: NSObjectProtocol?
    private var statusClear: DispatchWorkItem?
    private static let remotePreferenceKey = "MuseHomeKit.remoteAllowed"
    private static let connectedKey = "MuseHomeKit.connected"

    init(approvals: MuseApprovalCenter) {
        self.approvals = approvals
        // Full Home control is the point of connecting Apple Home. The owner can still turn it off.
        remotePreference = UserDefaults.standard.object(forKey: Self.remotePreferenceKey) as? Bool ?? true
        super.init()
        foregroundObserver = NotificationCenter.default.addObserver(
            forName: UIApplication.didBecomeActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.reconnectIfPreviouslyConnected()
        }
        DispatchQueue.main.async { [weak self] in self?.reconnectIfPreviouslyConnected() }
    }

    deinit {
        if let foregroundObserver { NotificationCenter.default.removeObserver(foregroundObserver) }
    }

    /// HomeKit access is a system permission; once the owner connected Apple Home it must come
    /// back by itself after every launch instead of asking to "connect" again.
    private func reconnectIfPreviouslyConnected() {
        guard UserDefaults.standard.bool(forKey: Self.connectedKey) else { return }
        connect()
    }

    func connect() {
        dispatchPrecondition(condition: .onQueue(.main))
        guard Self.enabled, Self.isOSSupported, manager == nil, UIApplication.shared.applicationState == .active else { return }
        UserDefaults.standard.set(true, forKey: Self.connectedKey)
        connected = true
        let manager = HMHomeManager()
        self.manager = manager
        manager.delegate = self
        refresh()
    }

    func disconnect() {
        manager?.delegate = nil
        manager = nil
        connected = false; authorized = false; loaded = false
        entries = []; scenes = []
        homeCount = 0; roomCount = 0; accessoryCount = 0; automationCount = 0
        UserDefaults.standard.set(false, forKey: Self.connectedKey)
        remoteAllowed = false; status = ""
    }

    private var readyWaiters: [(String?) -> Void] = []

    func homeManagerDidUpdateHomes(_ manager: HMHomeManager) {
        DispatchQueue.main.async { [weak self, weak manager] in
            guard let self, let manager, self.manager === manager else { return }
            self.loaded = true
            self.refresh()
            self.flushReadyWaiters()
        }
    }

    func homeManager(_ manager: HMHomeManager, didUpdate status: HMHomeManagerAuthorizationStatus) {
        DispatchQueue.main.async { [weak self, weak manager] in
            guard let self, let manager, self.manager === manager else { return }
            self.refresh()
            if self.loaded || !self.authorized {
                self.flushReadyWaiters()
            }
        }
    }

    private func flushReadyWaiters() {
        guard !readyWaiters.isEmpty else { return }
        let waiters = readyWaiters
        readyWaiters.removeAll()
        let reason = blocker()
        for waiter in waiters { waiter(reason) }
    }

    /// Every home, accessory, service and characteristic, including vendor-specific ones.
    func refresh() {
        dispatchPrecondition(condition: .onQueue(.main))
        guard let manager else { return }
        authorized = manager.authorizationStatus.contains(.authorized)
        guard authorized else {
            entries = []; scenes = []; remoteAllowed = false
            return
        }
        entries = manager.homes.flatMap { home in
            home.accessories.flatMap { accessory in
                accessory.services.flatMap { service in
                    service.characteristics.map { characteristic in
                        Entry(home: home, accessory: accessory, service: service, characteristic: characteristic)
                    }
                }
            }
        }
        scenes = manager.homes.flatMap(\.actionSets)
        homeCount = manager.homes.count
        roomCount = manager.homes.reduce(0) { $0 + $1.rooms.count }
        accessoryCount = manager.homes.reduce(0) { $0 + $1.accessories.count }
        automationCount = manager.homes.reduce(0) { $0 + $1.triggers.count }
        remoteAllowed = remotePreference && loaded
    }

    func setRemoteAllowed(_ allowed: Bool) {
        remotePreference = allowed
        UserDefaults.standard.set(allowed, forKey: Self.remotePreferenceKey)
        refresh()
        remoteAllowed = remotePreference && authorized && loaded
    }

    private func show(_ text: String) {
        status = text
        statusClear?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.status = "" }
        statusClear = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 8, execute: work)
    }

    // MARK: - Admission

    /// Why a command cannot run right now, or nil when it can. Commands are independent: two
    /// requests at once (e.g. two lamps) must both run, so there is no global "busy" lock.
    private func blocker() -> String? {
        guard Self.enabled else { return "homekit_unavailable_in_this_build" }
        guard UIApplication.shared.applicationState == .active else { return "app_not_in_foreground" }
        guard manager != nil else { return "homekit_not_connected" }
        guard authorized else { return "homekit_access_denied_in_ios_settings" }
        guard loaded else { return "homekit_still_loading" }
        guard remotePreference else { return "muse_home_control_turned_off_by_owner" }
        return nil
    }

    /// Connects on demand and waits for `homeManagerDidUpdateHomes` delegate callback (with a 5 s safety cap).
    private func whenReady(_ body: @escaping (String?) -> Void) {
        dispatchPrecondition(condition: .onQueue(.main))
        if manager == nil, UIApplication.shared.applicationState == .active,
           UserDefaults.standard.bool(forKey: Self.connectedKey) {
            connect()
        }
        refresh()
        let reason = blocker()
        let waitingForLoad = (reason == "homekit_still_loading" || (reason == "homekit_access_denied_in_ios_settings" && !loaded))
        if waitingForLoad, manager != nil {
            let wasEmpty = readyWaiters.isEmpty
            readyWaiters.append(body)
            if wasEmpty {
                DispatchQueue.main.asyncAfter(deadline: .now() + 5.0) { [weak self] in
                    self?.flushReadyWaiters()
                }
            }
            return
        }
        body(reason)
    }

    private func resolve(_ query: Query, writing: Bool) -> Result<[Entry], CommandFailure> {
        let found = entries.filter { query.matches($0) && (writing ? $0.writable : $0.readable) }
        guard !found.isEmpty else {
            return .failure(CommandFailure("homekit_no_match",
                "No \(writing ? "writable" : "readable") characteristic matches. Call home.inventory for exact names."))
        }
        guard Set(found.map { $0.home.uniqueIdentifier }).count == 1 else {
            return .failure(CommandFailure("homekit_several_homes", "Matches in more than one home. Pass the home name."))
        }
        // "Turn off the bedroom light" means every matching light in that room.
        guard found.count <= 64 else {
            return .failure(CommandFailure("homekit_too_many_matches", "More than 64 matches. Narrow the room or accessory."))
        }
        return .success(found)
    }

    struct CommandFailure: Error {
        let code: String
        let detail: String
        init(_ code: String, _ detail: String) { self.code = code; self.detail = detail }
        var result: CommandResult { CommandResult(success: false, value: ["error": code, "detail": detail]) }
    }

    /// HomeKit describes allowed scalar values through metadata. A number 0/1 is accepted for a
    /// boolean characteristic; out-of-range values are rejected rather than clamped.
    private static func validated(_ raw: Any, for entry: Entry) -> Any? {
        guard entry.writable, let metadata = entry.characteristic.metadata,
              let format = metadata.format else { return nil }
        if format == HMCharacteristicMetadataFormatString {
            guard let text = raw as? String, text.utf8.count <= 1024,
                  text.utf8.count <= (metadata.maxLength?.intValue ?? 1024) else { return nil }
            return text
        }
        guard let n = raw as? NSNumber, n.doubleValue.isFinite else { return nil }
        let boolean = CFGetTypeID(n) == CFBooleanGetTypeID()
        if format == HMCharacteristicMetadataFormatBool {
            if boolean { return n }
            return n.doubleValue == 0 || n.doubleValue == 1 ? NSNumber(value: n.doubleValue == 1) : nil
        }
        guard [
            HMCharacteristicMetadataFormatInt, HMCharacteristicMetadataFormatFloat,
            HMCharacteristicMetadataFormatUInt8, HMCharacteristicMetadataFormatUInt16,
            HMCharacteristicMetadataFormatUInt32, HMCharacteristicMetadataFormatUInt64
        ].contains(format) else { return nil }
        let v = boolean ? (n.boolValue ? 1.0 : 0.0) : n.doubleValue
        if format != HMCharacteristicMetadataFormatFloat && v.rounded(.towardZero) != v { return nil }
        if let min = metadata.minimumValue, v < min.doubleValue { return nil }
        if let max = metadata.maximumValue, v > max.doubleValue { return nil }
        if let valid = metadata.validValues, !valid.isEmpty,
           !valid.contains(where: { $0.doubleValue == v }) { return nil }
        return NSNumber(value: v)
    }

    /// Only physical-security accessories ask the person at the device first.
    private static func needsConfirmation(_ entry: Entry) -> Bool {
        [HMServiceTypeLockMechanism, HMServiceTypeGarageDoorOpener, HMServiceTypeSecuritySystem]
            .contains(entry.service.serviceType)
    }

    private static func json(_ value: Any?) -> Any {
        switch value {
        case let n as NSNumber:
            return CFGetTypeID(n) == CFBooleanGetTypeID() ? n.boolValue : n.doubleValue
        case let s as String: return s
        default: return NSNull()
        }
    }

    /// Calls `completion` exactly once: with the result, or with a timeout.
    private static func once(_ seconds: TimeInterval, _ completion: @escaping (CommandResult) -> Void) -> (CommandResult) -> Void {
        var done = false
        let finish: (CommandResult) -> Void = { result in
            DispatchQueue.main.async {
                guard !done else { return }
                done = true
                completion(result)
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) {
            finish(CommandResult(success: false, value: ["error": "homekit_timeout",
                                                         "detail": "The accessory did not answer in time."]))
        }
        return finish
    }

    // MARK: - Control

    private func control(_ query: Query, value: Any, completion: @escaping (CommandResult) -> Void) {
        let targets: [Entry]
        switch resolve(query, writing: true) {
        case .failure(let failure): completion(failure.result); return
        case .success(let found): targets = found
        }
        var writes: [(Entry, Any)] = []
        for entry in targets {
            guard let v = Self.validated(value, for: entry) else {
                completion(CommandFailure("unsupported_value",
                    "\(entry.title) does not accept \(value).").result)
                return
            }
            writes.append((entry, v))
        }
        let execute = { [weak self] in
            guard let self else { return }
            self.show(PalL10n.text("Apple Home: выполняю команду…"))
            self.write(writes, completion: completion)
        }
        guard writes.contains(where: { Self.needsConfirmation($0.0) }) else { execute(); return }
        let names = MuseDisplayText.sanitized(writes.map { $0.0.title }.joined(separator: "\n"), maxLength: 500)
        let valueText = MuseDisplayText.sanitized(String(describing: value), maxLength: 120)
        approvals.ask(title: "Apple Home", message: "\(names)\n→ \(valueText)") { decision in
            if decision == .granted { execute() }
            else { completion(CommandFailure("user_declined", decision.errorCode).result) }
        }
    }

    /// Writes all targets in parallel. A write is successful when HomeKit reports no error; the
    /// state read afterwards is returned as information and never turns a success into a failure
    /// (many accessories report the old value for a moment after a write).
    private func write(_ writes: [(Entry, Any)], completion: @escaping (CommandResult) -> Void) {
        let group = DispatchGroup()
        var results = [[String: Any]](repeating: [:], count: writes.count)
        for (index, (entry, value)) in writes.enumerated() {
            group.enter()
            entry.characteristic.writeValue(value) { error in
                DispatchQueue.main.async {
                    var item: [String: Any] = ["target": entry.title, "requested": Self.json(value)]
                    if let error {
                        item["ok"] = false
                        item["error"] = error.localizedDescription
                        results[index] = item
                        group.leave()
                        return
                    }
                    item["ok"] = true
                    guard entry.readable else { results[index] = item; group.leave(); return }
                    entry.characteristic.readValue { _ in
                        DispatchQueue.main.async {
                            item["state_after"] = Self.json(entry.characteristic.value)
                            results[index] = item
                            group.leave()
                        }
                    }
                }
            }
        }
        group.notify(queue: .main) { [weak self] in
            let ok = results.filter { $0["ok"] as? Bool == true }.count
            self?.show(ok == results.count
                ? PalL10n.text("Apple Home: готово")
                : PalL10n.text("Apple Home: команда не выполнена"))
            completion(CommandResult(success: ok == results.count && ok > 0, value: [
                "changed": ok, "failed": results.count - ok, "results": results
            ]))
        }
    }

    private func read(_ query: Query, completion: @escaping (CommandResult) -> Void) {
        let targets: [Entry]
        switch resolve(query, writing: false) {
        case .failure(let failure): completion(failure.result); return
        case .success(let found): targets = found
        }
        let group = DispatchGroup()
        var results = [[String: Any]](repeating: [:], count: targets.count)
        for (index, entry) in targets.enumerated() {
            group.enter()
            entry.characteristic.readValue { error in
                DispatchQueue.main.async {
                    var item: [String: Any] = ["target": entry.title, "value": Self.json(entry.characteristic.value)]
                    if let unit = entry.characteristic.metadata?.units { item["unit"] = unit }
                    if let error { item["error"] = error.localizedDescription }
                    results[index] = item
                    group.leave()
                }
            }
        }
        group.notify(queue: .main) {
            let anySucceeded = results.contains { $0["error"] == nil }
            completion(CommandResult(success: anySucceeded, value: ["results": results]))
        }
    }

    private func runScene(name: String, home: String?, completion: @escaping (CommandResult) -> Void) {
        guard let manager else { completion(CommandFailure("homekit_not_connected", "").result); return }
        let matches = manager.homes.filter { MuseHomeMatch.matches(home, names: [$0.name]) }.flatMap { h in
            h.actionSets.filter { MuseHomeMatch.matches(name, names: [$0.name]) }.map { (h, $0) }
        }
        guard matches.count == 1, let (targetHome, scene) = matches.first else {
            completion(CommandFailure(matches.isEmpty ? "scene_not_found" : "scene_ambiguous",
                "Use an exact scene name from home.inventory.").result)
            return
        }
        targetHome.executeActionSet(scene) { [weak self] error in
            DispatchQueue.main.async {
                self?.show(error == nil ? PalL10n.text("Apple Home: сцена запущена") : PalL10n.text("Apple Home: сцена не запущена"))
                completion(error == nil
                    ? CommandResult(success: true, value: ["scene": scene.name, "home": targetHome.name])
                    : CommandFailure("homekit_scene_failed", error?.localizedDescription ?? "").result)
            }
        }
    }

    // MARK: - Automations

    private func triggerValue(_ trigger: HMTrigger, home: HMHome) -> [String: Any] {
        var item: [String: Any] = [
            "home": home.name,
            "name": trigger.name,
            "enabled": trigger.isEnabled,
            "scenes": trigger.actionSets.map(\.name)
        ]
        if let timer = trigger as? HMTimerTrigger {
            item["kind"] = "time"
            item["fire_date"] = ISO8601DateFormatter().string(from: timer.fireDate)
        } else if trigger is HMEventTrigger {
            item["kind"] = "event"
        }
        if let last = trigger.lastFireDate { item["last_fired"] = ISO8601DateFormatter().string(from: last) }
        return item
    }

    private func automation(_ args: [String: Any], completion: @escaping (CommandResult) -> Void) {
        guard let manager, let action = args["action"] as? String else {
            completion(CommandFailure("invalid_arguments", "action is required").result); return
        }
        let all = manager.homes.flatMap { h in h.triggers.map { (h, $0) } }
        if action == "list" {
            completion(CommandResult(success: true, value: ["automations": all.map { triggerValue($0.1, home: $0.0) }]))
            return
        }
        guard let name = args["name"] as? String else {
            completion(CommandFailure("invalid_arguments", "name is required").result); return
        }
        let matches = all.filter {
            MuseHomeMatch.matches(args["home"] as? String, names: [$0.0.name]) &&
                MuseHomeMatch.matches(name, names: [$0.1.name])
        }
        guard matches.count == 1, let (home, trigger) = matches.first else {
            completion(CommandFailure(matches.isEmpty ? "automation_not_found" : "automation_ambiguous",
                "Use an exact automation name from home.automation action=list.").result)
            return
        }
        switch action {
        case "enable", "disable":
            trigger.enable(action == "enable") { [weak self] error in
                DispatchQueue.main.async {
                    guard let self else { return }
                    completion(error == nil
                        ? CommandResult(success: true, value: self.triggerValue(trigger, home: home))
                        : CommandFailure("homekit_automation_failed", error?.localizedDescription ?? "").result)
                }
            }
        case "run":
            let sets = trigger.actionSets
            guard !sets.isEmpty else {
                completion(CommandFailure("automation_has_no_scenes", "This automation has no actions HomeKit can run directly.").result)
                return
            }
            let group = DispatchGroup()
            var errors: [String] = []
            for set in sets {
                group.enter()
                home.executeActionSet(set) { error in
                    DispatchQueue.main.async {
                        if let error { errors.append(error.localizedDescription) }
                        group.leave()
                    }
                }
            }
            group.notify(queue: .main) {
                completion(errors.isEmpty
                    ? CommandResult(success: true, value: ["automation": trigger.name, "ran_actions": sets.count])
                    : CommandFailure("homekit_automation_failed", errors.joined(separator: "; ")).result)
            }
        default:
            completion(CommandFailure("invalid_arguments", "action must be list, enable, disable or run").result)
        }
    }

    // MARK: - Inventory

    private static let hiddenCharacteristics: Set<String> = [
        HMCharacteristicTypeName, HMCharacteristicTypeIdentify, HMCharacteristicTypeManufacturer,
        HMCharacteristicTypeModel, HMCharacteristicTypeSerialNumber, HMCharacteristicTypeFirmwareVersion,
        HMCharacteristicTypeHardwareVersion, HMCharacteristicTypeSoftwareVersion
    ]

    /// The whole home as Muse needs it: rooms, accessories with their current values and what
    /// each one can do, scenes and automations.
    private func inventoryValue() -> [String: Any] {
        guard let manager else { return [:] }
        let homes: [[String: Any]] = manager.homes.map { home in
            let accessories: [[String: Any]] = home.accessories.prefix(200).map { accessory in
                let services: [[String: Any]] = accessory.services
                    .filter { $0.serviceType != HMServiceTypeAccessoryInformation }
                    .map { service in
                        let characteristics: [[String: Any]] = service.characteristics
                            .filter { !Self.hiddenCharacteristics.contains($0.characteristicType) }
                            .map { c in
                                var item: [String: Any] = [
                                    "name": c.localizedDescription,
                                    "value": Self.json(c.value),
                                    "read": c.properties.contains(HMCharacteristicPropertyReadable),
                                    "write": c.properties.contains(HMCharacteristicPropertyWritable)
                                ]
                                if let m = c.metadata {
                                    if let f = m.format { item["format"] = f }
                                    if let u = m.units { item["unit"] = u }
                                    if let lo = m.minimumValue { item["min"] = lo }
                                    if let hi = m.maximumValue { item["max"] = hi }
                                }
                                return item
                            }
                        return ["name": service.name, "type": service.localizedDescription,
                                "characteristics": characteristics]
                    }
                return [
                    "name": accessory.name,
                    "room": accessory.room?.name ?? "",
                    "reachable": accessory.isReachable,
                    "services": services
                ]
            }
            return [
                "name": home.name,
                "primary": home.isPrimary,
                "rooms": home.rooms.map(\.name),
                "accessories": accessories,
                "scenes": home.actionSets.map(\.name),
                "automations": home.triggers.map { triggerValue($0, home: home) }
            ]
        }
        return ["homes": homes]
    }

    // MARK: - Commands

    func register(in registry: IOSCommandRegistry) {
        guard Self.enabled else { return }
        let run: (TimeInterval, @escaping (CommandResult) -> Void, @escaping (MuseHomeKit, @escaping (CommandResult) -> Void) -> Void) -> Void = { [weak self] seconds, completion, body in
            DispatchQueue.main.async {
                guard let self else {
                    completion(CommandResult(success: false, value: ["error": "service_unavailable"])); return
                }
                let finish = Self.once(seconds, completion)
                self.whenReady { reason in
                    if let reason {
                        finish(CommandResult(success: false, value: ["error": reason]))
                    } else {
                        body(self, finish)
                    }
                }
            }
        }

        registry.register(CommandDefinition(
            name: "home.inventory",
            summary: "The whole Apple Home: homes, rooms, accessories with every service and current characteristic value, scenes and automations. Call it to learn exact names and current states.",
            parameters: [:]
        )) { _, completion in
            run(15, completion) { service, finish in
                finish(CommandResult(success: true, value: service.inventoryValue()))
            }
        }

        let selectors: [String: Any] = [
            "home": ["type": "string", "description": "Home name, only if there is more than one home."],
            "room": ["type": "string", "description": "Room name, e.g. Спальня."],
            "accessory": ["type": "string", "description": "Accessory name. Omit to act on every matching accessory in the room."],
            "service": ["type": "string", "description": "Device category: light, outlet, switch, thermostat, fan, sensor, or the service name."],
            "all": ["type": "boolean", "description": "Accepted for compatibility; every match in one home is used anyway."]
        ]
        let characteristic = ["type": "string", "description": "Characteristic, e.g. power, brightness, hue, color temperature, target temperature, current temperature, humidity, or any name from home.inventory."]
        for writing in [false, true] {
            let name = writing ? "home.control" : "home.read"
            var required: [String: Any] = ["characteristic": characteristic]
            if writing {
                required["value"] = ["type": "object", "description": "Object with one field: {boolean:true}, {number:50}, or {text:\"value\"}. Power on/off is boolean."]
            }
            registry.register(CommandDefinition(
                name: name,
                summary: writing
                    ? "Change an Apple Home device: turn on/off, brightness, color, temperature, fan speed, etc. Acts on every matching accessory in the room unless an accessory is named. success=true means HomeKit applied the write."
                    : "Read current values of Apple Home devices or sensors.",
                parameters: required, optional: selectors, timeoutMS: 30_000
            )) { args, completion in
                guard let query = Query(args) else {
                    completion(CommandResult(success: false, value: ["error": "invalid_arguments"])); return
                }
                var value: Any?
                if writing {
                    if let object = args["value"] as? [String: Any], object.count == 1 {
                        if let n = object["boolean"] as? NSNumber { value = NSNumber(value: n.boolValue) }
                        else if let n = object["number"] as? NSNumber, n.doubleValue.isFinite { value = n }
                        else if let s = object["text"] as? String, s.utf8.count <= 1024 { value = s }
                    } else if let n = args["value"] as? NSNumber, n.doubleValue.isFinite {
                        value = n
                    } else if let s = args["value"] as? String, s.utf8.count <= 1024 {
                        value = s
                    }
                    guard value != nil else {
                        completion(CommandResult(success: false, value: ["error": "invalid_arguments"])); return
                    }
                }
                let requestedValue = value
                run(25, completion) { service, finish in
                    if let requestedValue { service.control(query, value: requestedValue, completion: finish) }
                    else { service.read(query, completion: finish) }
                }
            }
        }

        registry.register(CommandDefinition(
            name: "home.scene",
            summary: "Run an Apple Home scene by name.",
            parameters: ["name": ["type": "string", "description": "Scene name."]],
            optional: ["home": ["type": "string", "description": "Home name if there is more than one."]]
        )) { args, completion in
            guard let name = args["name"] as? String, !MuseHomeMatch.normalize(name).isEmpty else {
                completion(CommandResult(success: false, value: ["error": "invalid_arguments"])); return
            }
            run(25, completion) { service, finish in
                service.runScene(name: name, home: args["home"] as? String, completion: finish)
            }
        }

        registry.register(CommandDefinition(
            name: "home.automation",
            summary: "Apple Home automations: action=list returns every automation with its state; enable or disable one by name; run executes its scenes now.",
            parameters: ["action": ["type": "string", "description": "list, enable, disable or run."]],
            optional: [
                "name": ["type": "string", "description": "Automation name (not needed for list)."],
                "home": ["type": "string", "description": "Home name if there is more than one."]
            ]
        )) { args, completion in
            run(25, completion) { service, finish in
                service.automation(args, completion: finish)
            }
        }
    }
}

struct MuseHomeKitPanel: View {
    @ObservedObject var service: MuseHomeKit

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(PalL10n.text("Apple Home")).font(.headline)
            if !service.connected {
                Text(PalL10n.text("Подключите Apple Home, и Muse сможет управлять домом: светом, розетками, климатом, сценами и автоматизациями."))
                    .font(.caption)
                    .foregroundColor(.secondary)
                Button(PalL10n.text("Подключить Apple Home")) { service.connect() }
            } else if !service.authorized {
                Text(PalL10n.text("Нет доступа к Apple Home. Разрешите «Дом» для приложения в настройках iOS."))
                    .font(.caption)
                Button(PalL10n.text("Отключить Apple Home"), role: .destructive) { service.disconnect() }
            } else {
                Toggle(PalL10n.text("Muse управляет домом"), isOn: Binding(
                    get: { service.remoteAllowed }, set: { service.setRemoteAllowed($0) }
                ))
                Text(service.loaded
                    ? PalL10n.format("homekit.summary_format", service.roomCount, service.accessoryCount, service.scenes.count, service.automationCount)
                    : PalL10n.text("Загружаю дом…"))
                    .font(.caption)
                    .foregroundColor(.secondary)
                Button(PalL10n.text("Отключить Apple Home"), role: .destructive) { service.disconnect() }
            }
        }
        .onAppear { if service.connected { service.refresh() } }
    }
}

struct MuseHomeKitStatus: View {
    @ObservedObject var service: MuseHomeKit
    var body: some View {
        if !service.status.isEmpty {
            Label(service.status, systemImage: "house")
                .font(.caption)
                .padding(8)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}
