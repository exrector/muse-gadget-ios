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
        return names.contains { name in
            let candidate = normalize(name)
            return candidate == normalized || (" " + candidate + " ").contains(" " + normalized + " ")
        }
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

    static var enabled: Bool {
        #if DEBUG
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
    @Published private(set) var busy = false
    @Published private(set) var status = ""
    private var manager: HMHomeManager?
    private var generation = UUID()
    private let approvals: MuseApprovalCenter

    init(approvals: MuseApprovalCenter) {
        self.approvals = approvals
        super.init()
    }

    func connect() {
        dispatchPrecondition(condition: .onQueue(.main))
        guard Self.enabled, manager == nil, UIApplication.shared.applicationState == .active else { return }
        connected = true
        let manager = HMHomeManager()
        self.manager = manager
        manager.delegate = self
        refresh()
    }

    func disconnect() {
        generation = UUID()
        manager?.delegate = nil
        manager = nil
        connected = false; authorized = false; loaded = false
        entries = []; scenes = []
        remoteAllowed = false; busy = false; status = ""
    }

    func homeManagerDidUpdateHomes(_ manager: HMHomeManager) {
        DispatchQueue.main.async { [weak self, weak manager] in
            guard let self, let manager, self.manager === manager else { return }
            self.loaded = true
            self.refresh()
        }
    }

    func homeManager(_ manager: HMHomeManager, didUpdate status: HMHomeManagerAuthorizationStatus) {
        DispatchQueue.main.async { [weak self, weak manager] in
            guard let self, let manager, self.manager === manager else { return }
            self.refresh()
        }
    }

    /// All available services/characteristics, including unknown vendor-specific types.
    /// The inventory is memory-only and is never serialized to Muse, telemetry or chat history.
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
        }.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        scenes = manager.homes.flatMap(\.actionSets)
    }

    func setRemoteAllowed(_ allowed: Bool) {
        refresh()
        remoteAllowed = allowed && authorized && loaded
    }

    private func admission() -> Bool {
        remoteAllowed && authorized && loaded && !busy &&
            UIApplication.shared.applicationState == .active
    }

    private func resolve(_ query: Query, writing: Bool) -> [Entry]? {
        let found = entries.filter { query.matches($0) && (writing ? $0.writable : $0.readable) }
        guard !found.isEmpty else {
            status = "No matching HomeKit characteristic."
            return nil
        }
        guard found.count <= 32, query.all || found.count == 1,
              Set(found.map { $0.home.uniqueIdentifier }).count == 1 else {
            status = "More than one match. Specify the room or accessory, or explicitly request all matching devices in one home."
            return nil
        }
        return found
    }

    /// HomeKit describes allowed scalar values through metadata. Never coerce an arbitrary
    /// string to a number, clamp an out-of-range request or write opaque data/TLV credentials.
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
        if format == HMCharacteristicMetadataFormatBool { return boolean ? n : nil }
        guard !boolean, [
            HMCharacteristicMetadataFormatInt, HMCharacteristicMetadataFormatFloat,
            HMCharacteristicMetadataFormatUInt8, HMCharacteristicMetadataFormatUInt16,
            HMCharacteristicMetadataFormatUInt32, HMCharacteristicMetadataFormatUInt64
        ].contains(format) else { return nil }
        let v = n.doubleValue
        if format != HMCharacteristicMetadataFormatFloat && v.rounded(.towardZero) != v { return nil }
        switch format {
        case HMCharacteristicMetadataFormatUInt8: guard (0...255).contains(v) else { return nil }
        case HMCharacteristicMetadataFormatUInt16: guard (0...65535).contains(v) else { return nil }
        case HMCharacteristicMetadataFormatUInt32: guard (0...4294967295).contains(v) else { return nil }
        case HMCharacteristicMetadataFormatUInt64: guard v >= 0, v <= 9_007_199_254_740_991 else { return nil }
        case HMCharacteristicMetadataFormatInt: guard abs(v) <= 9_007_199_254_740_991 else { return nil }
        default: break
        }
        if let min = metadata.minimumValue, v < min.doubleValue { return nil }
        if let max = metadata.maximumValue, v > max.doubleValue { return nil }
        if let step = metadata.stepValue, step.doubleValue > 0 {
            let offset = (v - (metadata.minimumValue?.doubleValue ?? 0)) / step.doubleValue
            guard abs(offset - offset.rounded()) < 0.00001 else { return nil }
        }
        if let valid = metadata.validValues, !valid.isEmpty,
           !valid.contains(where: { $0.doubleValue == v }) { return nil }
        return n
    }

    private static func routineWrite(_ entry: Entry) -> Bool {
        // Other writes (including security-sensitive accessories and vendor-specific fields)
        // need a fresh, local confirmation. They are still discovered automatically.
        entry.service.serviceType == HMServiceTypeLightbulb &&
            [HMCharacteristicTypePowerState, HMCharacteristicTypeBrightness, HMCharacteristicTypeHue,
             HMCharacteristicTypeSaturation, HMCharacteristicTypeColorTemperature]
            .contains(entry.characteristic.characteristicType)
    }

    private static func equalValue(_ a: Any?, _ b: Any) -> Bool {
        if let a = a as? NSNumber, let b = b as? NSNumber { return abs(a.doubleValue - b.doubleValue) < 0.00001 }
        if let a = a as? String, let b = b as? String { return a == b }
        return false
    }

    private func beginOperation() -> UUID {
        let id = UUID()
        generation = id; busy = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 90) { [weak self] in
            guard let self, self.generation == id, self.busy else { return }
            self.generation = UUID()
            self.busy = false; self.remoteAllowed = false
            self.status = "HomeKit timed out. Check the device locally before retrying."
        }
        return id
    }

    private func active(_ id: UUID) -> Bool {
        guard generation == id, busy else { return false }
        guard remoteAllowed, manager?.authorizationStatus.contains(.authorized) == true,
              UIApplication.shared.applicationState == .active else {
            busy = false; status = "HomeKit access ended."
            return false
        }
        return true
    }

    private func control(_ query: Query, value: Any) {
        refresh()
        guard admission(), let targets = resolve(query, writing: true) else { return }
        let writes = targets.compactMap { entry -> (Entry, Any)? in
            Self.validated(value, for: entry).map { (entry, $0) }
        }
        guard writes.count == targets.count else {
            status = "The requested value is not supported by the matching characteristics."
            return
        }
        let id = beginOperation()
        status = "HomeKit: processing local request…"
        let execute = { [weak self] in self?.writeNext(writes, index: 0, verified: 0, acknowledgedOnly: 0, id: id) }
        if writes.allSatisfy({ Self.routineWrite($0.0) }) {
            execute()
        } else {
            let names = writes.map { $0.0.title }.joined(separator: "\n")
            let display = MuseDisplayText.sanitized(names, maxLength: 500)
            let valueText = MuseDisplayText.sanitized(String(describing: value), maxLength: 120)
            approvals.ask(title: "Apple Home", message: "\(display)\nValue: \(valueText)\nApply this change?") { [weak self] decision in
                guard let self, self.active(id) else { return }
                if decision == .granted { execute() }
                else { self.busy = false; self.status = "HomeKit change was not approved." }
            }
        }
    }

    private func writeNext(_ writes: [(Entry, Any)], index: Int, verified: Int, acknowledgedOnly: Int, id: UUID) {
        guard active(id) else { return }
        guard index < writes.count else {
            busy = false
            status = "HomeKit: \(verified) verified, \(acknowledgedOnly) acknowledged without read-back."
            return
        }
        let (entry, value) = writes[index]
        let characteristic = entry.characteristic
        characteristic.writeValue(value) { [weak self] error in
            DispatchQueue.main.async {
                guard let self, self.active(id) else { return }
                guard error == nil else {
                    self.busy = false
                    self.status = "HomeKit write not confirmed. \(verified) verified before stopping."
                    return
                }
                guard entry.readable else {
                    self.writeNext(writes, index: index + 1, verified: verified, acknowledgedOnly: acknowledgedOnly + 1, id: id)
                    return
                }
                characteristic.readValue { [weak self] error in
                    DispatchQueue.main.async {
                        guard let self, self.active(id) else { return }
                        guard error == nil, Self.equalValue(characteristic.value, value) else {
                            self.busy = false
                            self.status = "HomeKit read-back did not verify the requested state. \(verified) verified before stopping."
                            return
                        }
                        self.writeNext(writes, index: index + 1, verified: verified + 1, acknowledgedOnly: acknowledgedOnly, id: id)
                    }
                }
            }
        }
    }

    private func read(_ query: Query) {
        refresh()
        guard admission(), let targets = resolve(query, writing: false) else { return }
        let id = beginOperation()
        status = "HomeKit: reading locally…"
        readNext(targets, index: 0, values: [], id: id)
    }

    private func readNext(_ targets: [Entry], index: Int, values: [String], id: UUID) {
        guard active(id) else { return }
        guard index < targets.count else { busy = false; status = values.joined(separator: "\n"); return }
        let entry = targets[index]
        entry.characteristic.readValue { [weak self] error in
            DispatchQueue.main.async {
                guard let self, self.active(id) else { return }
                // Keep opaque/sensitive string data out of the chat display as well.
                let displayed: String
                if error != nil { displayed = "Unavailable" }
                else if let number = entry.characteristic.value as? NSNumber {
                    displayed = CFGetTypeID(number) == CFBooleanGetTypeID()
                        ? (number.boolValue ? "On" : "Off") : number.stringValue
                } else { displayed = "Non-numeric value (not displayed)" }
                self.readNext(targets, index: index + 1, values: values + ["\(entry.title): \(displayed)"], id: id)
            }
        }
    }

    private func runScene(name: String, home: String?) {
        refresh()
        guard admission(), let manager else { return }
        let matches = manager.homes.filter { MuseHomeMatch.matches(home, names: [$0.name]) }.flatMap { h in
            h.actionSets.filter { MuseHomeMatch.matches(name, names: [$0.name]) }.map { (h, $0) }
        }
        guard matches.count == 1, let (targetHome, scene) = matches.first else {
            status = "Scene not found or ambiguous. Specify the home and scene name."
            return
        }
        let id = beginOperation()
        approvals.ask(title: "Apple Home", message: "Run scene \(MuseDisplayText.sanitized(scene.name))?") { [weak self] decision in
            guard let self, self.active(id) else { return }
            guard decision == .granted else { self.busy = false; self.status = "Scene not approved."; return }
            targetHome.executeActionSet(scene) { [weak self] error in
                DispatchQueue.main.async {
                    guard let self, self.active(id) else { return }
                    self.busy = false
                    self.status = error == nil ? "HomeKit accepted the scene. Individual accessory states are not verified." : "HomeKit did not confirm the scene."
                }
            }
        }
    }

    func register(in registry: IOSCommandRegistry) {
        guard Self.enabled else { return }
        let selectors: [String: Any] = [
            "home": ["type": "string", "description": "Home name if specified by the user."],
            "room": ["type": "string", "description": "Room name from the user's request."],
            "accessory": ["type": "string", "description": "Accessory name from the user's request."],
            "service": ["type": "string", "description": "Device category such as light, outlet, thermostat, fan, temperature sensor."],
            "all": ["type": "boolean", "description": "True only when the user explicitly requests a group, e.g. all lights in the kitchen."]
        ]
        let characteristic = ["type": "string", "description": "Characteristic name, e.g. power, brightness, current temperature, target temperature, humidity, or supported local characteristic name."]
        let allowed = Set(selectors.keys).union(["characteristic"])
        for writing in [false, true] {
            let name = writing ? "home.control" : "home.read"
            var required: [String: Any] = ["characteristic": characteristic]
            if writing {
                required["value"] = ["type": "object", "description": "Object with one scalar field: {boolean:true}, {number:50}, or {text:\"value\"}. Use the correct HomeKit units."]
            }
            registry.register(CommandDefinition(
                name: name,
                summary: "Apple Home request. Pass user-supplied selectors and the characteristic, without guessing HomeKit inventory. The iPhone resolves names locally. Receipt only acknowledges dispatch, not actual success or state. The result is displayed on the device. Do not claim completion from receipt.",
                parameters: required, optional: selectors, timeoutMS: 30_000
            )) { [weak self] args, completion in
                let keys = writing ? allowed.union(["value"]) : allowed
                guard Set(args.keys).isSubset(of: keys), let query = Query(args) else {
                    completion(CommandResult(success: false, value: ["error": "invalid_arguments"])); return
                }
                var value: Any?
                if writing {
                    guard let object = args["value"] as? [String: Any], object.count == 1 else {
                        completion(CommandResult(success: false, value: ["error": "invalid_arguments"])); return
                    }
                    if let n = object["boolean"] as? NSNumber, CFGetTypeID(n) == CFBooleanGetTypeID() { value = n }
                    else if let n = object["number"] as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID(), n.doubleValue.isFinite { value = n }
                    else if let s = object["text"] as? String, s.utf8.count <= 1024 { value = s }
                    guard value != nil else {
                        completion(CommandResult(success: false, value: ["error": "invalid_arguments"])); return
                    }
                }
                let requestedValue = value
                DispatchQueue.main.async {
                    guard let self, self.admission() else {
                        completion(CommandResult(success: false, value: ["error": "local_action_not_admitted"])); return
                    }
                    // No HomeKit inventory, identifiers, values or verification outcomes leave the device.
                    completion(CommandResult(success: true, value: ["requested": true]))
                    if let requestedValue { self.control(query, value: requestedValue) }
                    else { self.read(query) }
                }
            }
        }
        registry.register(CommandDefinition(
            name: "home.scene",
            summary: "Request a named Apple Home scene. The iPhone matches it locally and asks for confirmation. Receipt is not proof of execution.",
            parameters: ["name": ["type": "string", "description": "Scene name from the user's request."]],
            optional: ["home": ["type": "string", "description": "Home name if specified."]]
        )) { [weak self] args, completion in
            guard Set(args.keys).isSubset(of: ["name", "home"]),
                  let name = args["name"] as? String, name.utf8.count <= 256, !MuseHomeMatch.normalize(name).isEmpty,
                  args["home"] == nil || (args["home"] as? String).map({ $0.utf8.count <= 256 && !MuseHomeMatch.normalize($0).isEmpty }) == true else {
                completion(CommandResult(success: false, value: ["error": "invalid_arguments"])); return
            }
            DispatchQueue.main.async {
                guard let self, self.admission() else {
                    completion(CommandResult(success: false, value: ["error": "local_action_not_admitted"])); return
                }
                completion(CommandResult(success: true, value: ["requested": true]))
                self.runScene(name: name, home: args["home"] as? String)
            }
        }
    }
}

struct MuseHomeKitPanel: View {
    @ObservedObject var service: MuseHomeKit

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Apple Home").font(.headline)
            Text("HomeKit discovers homes, accessories, services and characteristics automatically. Device names and results stay on this iPhone or iPad.")
                .font(.caption)
            if !service.connected {
                Button("Connect Apple Home") { service.connect() }
            } else {
                if service.authorized && service.loaded {
                    Toggle("Allow Muse Home commands", isOn: Binding(
                        get: { service.remoteAllowed }, set: { service.setRemoteAllowed($0) }
                    ))
                    Text("\(service.entries.count) characteristics · \(service.scenes.count) scenes").font(.caption)
                    DisclosureGroup("Available characteristics (local)") {
                        ForEach(service.entries) { entry in
                            VStack(alignment: .leading, spacing: 2) {
                                Text(entry.title).font(.caption)
                                Text([entry.readable ? "Read" : nil, entry.writable ? "Write" : nil]
                                    .compactMap { $0 }.joined(separator: " · "))
                                    .font(.caption2).foregroundColor(.secondary)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                    if !service.scenes.isEmpty {
                        DisclosureGroup("Scenes (local)") {
                            ForEach(service.scenes, id: \.uniqueIdentifier) { scene in
                                Text(scene.name).font(.caption)
                            }
                        }
                    }
                } else {
                    Text("Waiting for Apple Home access. Check permissions in iOS Settings.").font(.caption)
                }
                Button("Refresh") { service.refresh() }
                Button("Disconnect Apple Home", role: .destructive) { service.disconnect() }
            }
            if !service.status.isEmpty { Text(service.status).font(.caption) }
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
