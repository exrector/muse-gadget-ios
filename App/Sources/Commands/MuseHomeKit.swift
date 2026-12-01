import Foundation
import HomeKit
import SwiftUI
import UIKit
import CoreFoundation

final class MuseHomeKit: NSObject, ObservableObject, HMHomeManagerDelegate {
    struct Light: Identifiable {
        let id: UUID
        let title: String
    }

    static var enabled: Bool {
        #if DEBUG
        return ProcessInfo.processInfo.arguments.contains("--pal-homekit")
        #else
        return false
        #endif
    }

    @Published private(set) var lights: [Light] = []
    @Published private(set) var connected = false
    @Published private(set) var authorized = false
    @Published private(set) var loaded = false
    @Published private(set) var aliases: [String: UUID] = [:]
    @Published private(set) var remoteAllowed = false
    @Published private(set) var busy = false
    @Published private(set) var status = ""
    private var manager: HMHomeManager?
    private var generation = UUID()

    func connect() {
        dispatchPrecondition(condition: .onQueue(.main))
        guard Self.enabled, manager == nil,
              UIApplication.shared.applicationState == .active else { return }
        connected = true
        let manager = HMHomeManager()
        self.manager = manager
        manager.delegate = self
        refresh()
    }

    func disconnect() {
        dispatchPrecondition(condition: .onQueue(.main))
        generation = UUID()
        manager?.delegate = nil
        manager = nil
        connected = false
        authorized = false
        loaded = false
        lights = []
        aliases = [:]
        remoteAllowed = false
        busy = false
        status = ""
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

    func refresh() {
        dispatchPrecondition(condition: .onQueue(.main))
        guard let manager else { return }
        authorized = manager.authorizationStatus.contains(.authorized)
        guard authorized else {
            lights = []
            aliases = [:]
            remoteAllowed = false
            return
        }
        lights = manager.homes.flatMap { home in
            home.accessories.flatMap { accessory in
                accessory.services.compactMap { service -> Light? in
                    guard Self.power(service) != nil else { return nil }
                    let title = [home.name, accessory.room?.name ?? "", accessory.name, service.name]
                        .filter { !$0.isEmpty }.joined(separator: " · ")
                    return Light(id: service.uniqueIdentifier, title: title)
                }
            }
        }.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        if loaded {
            let ids = Set(lights.map(\.id))
            let valid = aliases.filter { ids.contains($0.value) }
            if valid != aliases { remoteAllowed = false; aliases = valid }
        }
    }

    static func normalizedAlias(_ input: String) -> String? {
        let alias = input.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !alias.isEmpty, alias.utf8.count <= 64,
              alias.unicodeScalars.allSatisfy({
                  CharacterSet.alphanumerics.contains($0) || $0 == "-" || $0 == "_" || $0 == " "
              }) else { return nil }
        return alias
    }

    func bind(alias: String, id: UUID) {
        guard let alias = Self.normalizedAlias(alias),
              authorized, loaded, lights.contains(where: { $0.id == id }),
              aliases.count < 32 || aliases[alias] != nil else { return }
        remoteAllowed = false
        aliases[alias] = id
    }

    func unbind(_ alias: String) {
        remoteAllowed = false
        aliases.removeValue(forKey: alias)
    }

    func setRemoteAllowed(_ value: Bool) {
        refresh()
        remoteAllowed = value && authorized && loaded && !aliases.isEmpty
    }

    private static func power(_ service: HMService) -> HMCharacteristic? {
        guard service.serviceType == HMServiceTypeLightbulb else { return nil }
        return service.characteristics.first {
            $0.characteristicType == HMCharacteristicTypePowerState &&
            $0.properties.contains(HMCharacteristicPropertyWritable) &&
            $0.properties.contains(HMCharacteristicPropertyReadable)
        }
    }

    private func characteristic(_ id: UUID) -> HMCharacteristic? {
        guard let manager, manager.authorizationStatus.contains(.authorized) else { return nil }
        for home in manager.homes {
            for accessory in home.accessories {
                for service in accessory.services where service.uniqueIdentifier == id {
                    return Self.power(service)
                }
            }
        }
        return nil
    }

    func setLight(id: UUID, on: Bool) {
        dispatchPrecondition(condition: .onQueue(.main))
        guard UIApplication.shared.applicationState == .active, !busy,
              let characteristic = characteristic(id) else {
            status = "Light unavailable."
            return
        }
        let operation = UUID()
        generation = operation
        busy = true
        status = "Changing light…"
        characteristic.writeValue(NSNumber(value: on)) { [weak self] error in
            DispatchQueue.main.async {
                guard let self, self.generation == operation else { return }
                guard error == nil else {
                    self.busy = false
                    self.status = "HomeKit did not confirm the write."
                    return
                }
                characteristic.readValue { [weak self] error in
                    DispatchQueue.main.async {
                        guard let self, self.generation == operation else { return }
                        self.busy = false
                        let confirmed = (characteristic.value as? NSNumber)?.boolValue
                        if error == nil, confirmed == on {
                            self.status = on ? "Light is on (verified)." : "Light is off (verified)."
                        } else {
                            self.status = "Light state could not be verified."
                        }
                    }
                }
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 12) { [weak self] in
            guard let self, self.generation == operation, self.busy else { return }
            self.generation = UUID()
            self.busy = false
            self.remoteAllowed = false
            self.status = "HomeKit timed out; check the light locally before retrying."
        }
    }

    func register(in registry: IOSCommandRegistry) {
        guard Self.enabled else { return }
        registry.register(CommandDefinition(
            name: "home.light",
            summary: "Request on/off for a locally pre-approved light alias. Use only on an explicit user request. Use the alias the user supplies, or 'light' for the default. Receipt means requested, not verified; the actual state is displayed only on the device. Never ask for or infer HomeKit inventory.",
            parameters: ["on": ["type": "boolean", "description": "True turns on; false turns off."]],
            optional: ["alias": ["type": "string", "description": "User-chosen local alias; defaults to light."]],
            timeoutMS: 30_000
        )) { [weak self] args, completion in
            guard let raw = args["on"] as? NSNumber,
                  CFGetTypeID(raw) == CFBooleanGetTypeID(),
                  let alias = Self.normalizedAlias(args["alias"] as? String ?? "light"),
                  Set(args.keys).isSubset(of: ["on", "alias"]),
                  args["alias"] == nil || args["alias"] is String else {
                completion(CommandResult(success: false, value: ["error": "invalid_arguments"]))
                return
            }
            DispatchQueue.main.async {
                guard let self, UIApplication.shared.applicationState == .active,
                      self.remoteAllowed, !self.busy, let id = self.aliases[alias] else {
                    completion(CommandResult(success: false, value: ["error": "local_action_not_admitted"]))
                    return
                }
                completion(CommandResult(success: true, value: ["requested": true]))
                self.setLight(id: id, on: raw.boolValue)
            }
        }
    }
}

struct MuseHomeKitPanel: View {
    @ObservedObject var service: MuseHomeKit
    @State private var selected: UUID?
    @State private var alias = "light"

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Apple Home").font(.headline)
            Text("Choose lights locally. Only user-defined aliases can receive Muse commands. Actual results stay on this device.")
                .font(.caption)
            if !service.connected {
                Button("Connect Apple Home") { service.connect() }
            } else {
                if service.authorized && service.loaded {
                    Picker("Light", selection: $selected) {
                        Text("Select a light").tag(UUID?.none)
                        ForEach(service.lights) { light in
                            Text(light.title).tag(Optional(light.id))
                        }
                    }
                    TextField("Command alias", text: $alias)
                        .autocapitalization(.none)
                        .disableAutocorrection(true)
                    Button("Approve alias for this session") {
                        if let selected { service.bind(alias: alias, id: selected) }
                    }
                    .disabled(selected == nil || MuseHomeKit.normalizedAlias(alias) == nil)
                    ForEach(service.aliases.keys.sorted(), id: \.self) { key in
                        HStack {
                            Text(key)
                            Spacer()
                            Button("Remove", role: .destructive) { service.unbind(key) }
                        }
                    }
                    Toggle("Allow Muse to control approved lights", isOn: Binding(
                        get: { service.remoteAllowed },
                        set: { service.setRemoteAllowed($0) }
                    ))
                    .disabled(service.aliases.isEmpty)
                    HStack {
                        Button("On") { if let selected { service.setLight(id: selected, on: true) } }
                        Button("Off") { if let selected { service.setLight(id: selected, on: false) } }
                    }
                    .buttonStyle(.bordered)
                    .disabled(selected == nil || service.busy)
                    if service.lights.isEmpty { Text("No controllable lights found.").font(.caption) }
                } else {
                    Text("Waiting for Apple Home access. Check permissions in iOS Settings.").font(.caption)
                }
                Button("Refresh") { service.refresh() }
                Button("Disconnect Apple Home", role: .destructive) { service.disconnect(); selected = nil }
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
            Label(service.status, systemImage: "lightbulb")
                .font(.caption)
                .padding(8)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}
