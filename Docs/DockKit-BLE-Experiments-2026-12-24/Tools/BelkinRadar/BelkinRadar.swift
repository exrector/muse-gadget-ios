import SwiftUI
import CoreBluetooth
import AppKit

struct BleDev: Identifiable {
    let id: UUID
    var name: String
    var rssi: Int
    var svcs: [String]
    var mfg: String
    var isBelkinCandidate: Bool
    var lastSeen: Date
    var count: Int
}

final class RadarVM: NSObject, ObservableObject, CBCentralManagerDelegate, CBPeripheralDelegate {
    @Published var devices = [BleDev]()
    @Published var log = [String]()
    @Published var stateText = "Ожидание Belkin Stand Pro..."
    @Published var autoCapture = true

    private var central: CBCentralManager!
    private var peripherals = [UUID: CBPeripheral]()
    private var map = [UUID: BleDev]()
    private var connectedPeer: CBPeripheral?
    private var pendingReads = [CBCharacteristic]()
    private var pendingSubs = [CBCharacteristic]()
    private var readingDone = false
    private let logPath = FileManager.default.temporaryDirectory.appendingPathComponent("pal-again-belkin-gatt.log").path

    func start() {
        FileManager.default.createFile(atPath: logPath, contents: nil)
        central = CBCentralManager(delegate: self, queue: .main)
    }

    func note(_ s: String) {
        let line = "\(Date().formatted(date: .omitted, time: .standard))  \(s)"
        log.append(line)
        if let h = FileHandle(forWritingAtPath: logPath) {
            h.seekToEndOfFile()
            if let d = (line + "\n").data(using: .utf8) { h.write(d) }
            try? h.close()
        }
        if log.count > 400 { log.removeFirst() }
    }

    private func isCandidate(name: String, svcs: [String], mfg: String) -> Bool {
        let lower = (name + " " + svcs.joined(separator: " ")).lowercased()
        if lower.hasPrefix("bel") || lower.contains("belkin") || lower.contains("mma008") || lower.contains("4d69736d6574") {
            return true
        }
        return false
    }

    private func refreshList() {
        devices = map.values.filter { $0.rssi >= -80 }.sorted {
            if $0.isBelkinCandidate != $1.isBelkinCandidate { return $0.isBelkinCandidate }
            return $0.rssi > $1.rssi
        }
    }

    func centralManagerDidUpdateState(_ c: CBCentralManager) {
        guard c.state == .poweredOn else {
            stateText = "Bluetooth: \(c.state.rawValue)"
            return
        }
        stateText = "Поиск Belkin в реальном времени..."
        let already = c.retrieveConnectedPeripherals(withServices: [CBUUID(string: "0000003E-0000-1000-8000-4D69736D6574")])
        if let p = already.first {
            note("Найдена уже подключённая Belkin: \(p.name ?? "?")")
            inspect(p)
            return
        }
        c.scanForPeripherals(withServices: nil, options: [CBCentralManagerScanOptionAllowDuplicatesKey: true])
    }

    func centralManager(_ c: CBCentralManager, didDiscover p: CBPeripheral, advertisementData ad: [String: Any], rssi RSSI: NSNumber) {
        let r = RSSI.intValue
        if r == 127 { return }
        peripherals[p.identifier] = p
        let name = (ad[CBAdvertisementDataLocalNameKey] as? String) ?? p.name ?? ""
        let svcs = (ad[CBAdvertisementDataServiceUUIDsKey] as? [CBUUID])?.map { $0.uuidString } ?? []
        let mfg = (ad[CBAdvertisementDataManufacturerDataKey] as? Data)?.map { String(format: "%02X", $0) }.joined(separator: " ") ?? ""
        let cand = isCandidate(name: name, svcs: svcs, mfg: mfg)

        if var existing = map[p.identifier] {
            existing.rssi = r
            if !name.isEmpty { existing.name = name }
            if !svcs.isEmpty { existing.svcs = svcs }
            if !mfg.isEmpty { existing.mfg = mfg }
            existing.isBelkinCandidate = existing.isBelkinCandidate || cand
            existing.lastSeen = Date()
            existing.count += 1
            map[p.identifier] = existing
        } else {
            let dev = BleDev(id: p.identifier, name: name, rssi: r, svcs: svcs, mfg: mfg, isBelkinCandidate: cand, lastSeen: Date(), count: 1)
            map[p.identifier] = dev
        }
        refreshList()

        if autoCapture && cand && connectedPeer == nil {
            note("🎯 Поймана \(name) (\(r) dBm) — автоподключение!")
            inspect(p)
        }
    }

    func inspect(_ p: CBPeripheral) {
        connectedPeer = p
        pendingReads.removeAll()
        pendingSubs.removeAll()
        readingDone = false
        p.delegate = self
        stateText = "Подключение к \(p.name ?? "Belkin")..."
        central.connect(p)
    }

    func centralManager(_ c: CBCentralManager, didConnect p: CBPeripheral) {
        stateText = "Подключено! Чтение сервисов..."
        note("Подключено к \(p.name ?? p.identifier.uuidString)")
        p.discoverServices(nil)
    }

    func centralManager(_ c: CBCentralManager, didFailToConnect p: CBPeripheral, error: Error?) {
        note("Ошибка подключения: \(error?.localizedDescription ?? "?")")
        connectedPeer = nil
        stateText = "Поиск Belkin..."
    }

    func centralManager(_ c: CBCentralManager, didDisconnectPeripheral p: CBPeripheral, error: Error?) {
        note("Отключено: \(error?.localizedDescription ?? "ok")")
        connectedPeer = nil
        stateText = "Поиск Belkin..."
    }

    func peripheral(_ p: CBPeripheral, didDiscoverServices error: Error?) {
        for s in p.services ?? [] {
            p.discoverCharacteristics(nil, for: s)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
            self.processNext()
        }
    }

    func peripheral(_ p: CBPeripheral, didDiscoverCharacteristicsFor s: CBService, error: Error?) {
        let sShort = s.uuid.uuidString.prefix(8)
        for ch in s.characteristics ?? [] {
            // Skip direct GATT read on non-InstanceID characteristics to test if readValue(0x20) triggers disconnect
            if ch.uuid.uuidString.uppercased().hasPrefix("E604E95D") {
                pendingReads.append(ch)
            }
            if ch.properties.contains(.notify) || ch.properties.contains(.indicate) { pendingSubs.append(ch) }
        }
        note("Сервис \(sShort): \(s.characteristics?.count ?? 0) хар.")
    }

    func processNext() {
        guard let p = connectedPeer else { return }
        if !pendingReads.isEmpty {
            p.readValue(for: pendingReads.removeFirst())
            return
        }
        if !pendingSubs.isEmpty {
            p.setNotifyValue(true, for: pendingSubs.removeFirst())
            return
        }
        if !readingDone {
            readingDone = true
            stateText = "Подключено! Слушаю уведомления (покрути/нажми кнопку)..."
            note("=== ЧТЕНИЕ И ПОДПИСКИ ЗАВЕРШЕНЫ. Слушаю уведомления! ===")
        }
    }

    func peripheral(_ p: CBPeripheral, didUpdateValueFor ch: CBCharacteristic, error: Error?) {
        let sShort = ch.service?.uuid.uuidString.prefix(8) ?? "?"
        let cShort = ch.uuid.uuidString.prefix(8)
        if let error = error {
            note("READ \(sShort)/\(cShort) -> ERR: \(error.localizedDescription)")
        } else if let d = ch.value {
            let hex = d.map { String(format: "%02X", $0) }.joined(separator: " ")
            let ascii = String(bytes: d.map { ($0 >= 32 && $0 < 127) ? $0 : 46 }, encoding: .ascii) ?? ""
            note("VAL  \(sShort)/\(cShort) (\(d.count)B) -> [\(hex)]  \"\(ascii)\"")
        }
        if !readingDone { processNext() }
    }

    func peripheral(_ p: CBPeripheral, didUpdateNotificationStateFor ch: CBCharacteristic, error: Error?) {
        let sShort = ch.service?.uuid.uuidString.prefix(8) ?? "?"
        let cShort = ch.uuid.uuidString.prefix(8)
        if let error = error {
            note("SUB  \(sShort)/\(cShort) -> ERR: \(error.localizedDescription)")
        } else {
            note("SUB  \(sShort)/\(cShort) -> notifying=\(ch.isNotifying)")
        }
        if !readingDone { processNext() }
    }
}

struct RadarView: View {
    @StateObject private var vm = RadarVM()
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Belkin BLE Radar").font(.title2.bold())
                Text(vm.stateText).foregroundColor(.secondary)
                Spacer()
                Toggle("Авто-перехват Belkin", isOn: $vm.autoCapture)
            }
            List(vm.devices) { d in
                HStack {
                    Text("\(d.rssi) dBm").monospacedDigit().bold()
                        .foregroundColor(d.isBelkinCandidate ? .orange : .secondary)
                        .frame(width: 65, alignment: .leading)
                    Text((d.isBelkinCandidate ? "🎯 " : "") + (d.name.isEmpty ? "— без имени — (\(d.id.uuidString.prefix(8)))" : d.name)).bold()
                    Spacer()
                    Button("GATT") {
                        if let p = vm.devices.first(where: { $0.id == d.id }) {
                            _ = p
                        }
                    }.hidden()
                }
            }.frame(height: 150)
            Text("GATT-значения и уведомления (в реальном времени)").font(.headline)
            ScrollView {
                Text(vm.log.reversed().joined(separator: "\n")).font(.system(.caption, design: .monospaced))
                    .textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
            }.frame(minHeight: 260)
        }
        .padding(16).frame(minWidth: 780, minHeight: 540)
        .onAppear { vm.start() }
    }
}

@main
struct BelkinRadarApp: App {
    var body: some Scene {
        Window("Belkin BLE Radar", id: "radar") { RadarView() }
    }
}
