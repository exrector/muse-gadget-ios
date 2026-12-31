import SwiftUI
import CoreBluetooth
import UIKit

final class Belkin15VM: NSObject, ObservableObject, CBCentralManagerDelegate, CBPeripheralDelegate {
    @Published var stage = "Инициализация..."
    @Published var log = [String]()
    @Published var isConnected = false
    @Published var autoIntercept = true

    private var central: CBCentralManager?
    private var peer: CBPeripheral?
    private var pollTimer: Timer?
    private var pendingReads = [CBCharacteristic]()
    private var pendingSubs = [CBCharacteristic]()
    private var subsDone = false

    private let belkinServices: [CBUUID] = [
        "0000003E-0000-1000-8000-4D69736D6574",
        "000000A2-0000-1000-8000-4D69736D6574",
        "00000010-0000-1000-8000-4D69736D6574",
        "00000129-0000-1000-8000-4D69736D6574",
        "00000100-0000-1000-8000-4D69736D6574",
        "00000200-0000-1000-8000-4D69736D6574",
        "00000300-0000-1000-8000-4D69736D6574"
    ].map { CBUUID(string: $0) }

    private let timeFmt: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss.SSS"
        return f
    }()

    func note(_ s: String) {
        let line = "\(timeFmt.string(from: Date()))  \(s)"
        DispatchQueue.main.async {
            self.log.append(line)
            if self.log.count > 400 { self.log.removeFirst() }
        }
    }

    func start() {
        stop()
        UIApplication.shared.isIdleTimerDisabled = true
        stage = "Запуск Bluetooth..."
        note("Старт Belkin15Probe на \(UIDevice.current.model) (iOS \(UIDevice.current.systemVersion))")
        central = CBCentralManager(delegate: self, queue: .main)
    }

    func stop() {
        pollTimer?.invalidate()
        pollTimer = nil
        if central?.isScanning == true { central?.stopScan() }
        if let p = peer {
            p.delegate = nil
            if central?.state == .poweredOn { central?.cancelPeripheralConnection(p) }
        }
        central?.delegate = nil
        central = nil
        peer = nil
        pendingReads.removeAll()
        pendingSubs.removeAll()
        subsDone = false
        isConnected = false
    }

    func centralManagerDidUpdateState(_ c: CBCentralManager) {
        guard c.state == .poweredOn else {
            stage = "Bluetooth state: \(c.state.rawValue)"
            return
        }
        stage = "Поиск Belkin (эфир + системные DockKit)..."
        note("Сканирование BLE + проверка системных подключений (каждые 0.5с)...")
        c.scanForPeripherals(withServices: nil, options: [CBCentralManagerScanOptionAllowDuplicatesKey: true])
        pollTimer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            self?.checkSystemConnected()
        }
        checkSystemConnected()
    }

    private func checkSystemConnected() {
        guard let c = central, c.state == .poweredOn, peer == nil, autoIntercept else { return }
        let connected = c.retrieveConnectedPeripherals(withServices: belkinServices)
        if let p = connected.first {
            note("🔗 Найдена в системных подключениях iOS: \(p.name ?? p.identifier.uuidString)")
            connect(p)
        }
    }

    func centralManager(_ c: CBCentralManager, didDiscover p: CBPeripheral, advertisementData ad: [String: Any], rssi RSSI: NSNumber) {
        let name = (ad[CBAdvertisementDataLocalNameKey] as? String) ?? p.name ?? ""
        let lower = name.lowercased()
        let svcs = (ad[CBAdvertisementDataServiceUUIDsKey] as? [CBUUID])?.map { $0.uuidString } ?? []
        let mfg = (ad[CBAdvertisementDataManufacturerDataKey] as? Data)?.map { String(format: "%02X", $0) }.joined(separator: " ") ?? ""

        let isBelkin = lower.hasPrefix("bel") || lower.contains("belkin") || lower.contains("mma008")
        let isHapAdv = mfg.hasPrefix("4C 00 06") && RSSI.intValue > -60

        if isBelkin || isHapAdv {
            note("📡 \(name.isEmpty ? "HAP-Adv" : name) | \(RSSI) dBm | svcs=\(svcs) | mfg=[\(mfg)]")
            if autoIntercept && peer == nil && isBelkin {
                connect(p)
            }
        }
    }

    private func connect(_ p: CBPeripheral) {
        peer = p
        p.delegate = self
        pendingReads.removeAll()
        pendingSubs.removeAll()
        subsDone = false
        stage = "Подключение к \(p.name ?? "Belkin")..."
        note("Подключение к \(p.name ?? p.identifier.uuidString)...")
        central?.connect(p)
    }

    func centralManager(_ c: CBCentralManager, didConnect p: CBPeripheral) {
        isConnected = true
        stage = "Подключено! Поиск сервисов..."
        note("✅ BLE Connect OK! Поиск сервисов...")
        p.discoverServices(nil)
    }

    func centralManager(_ c: CBCentralManager, didFailToConnect p: CBPeripheral, error: Error?) {
        note("❌ Ошибка подключения: \(error?.localizedDescription ?? "?")")
        peer = nil
        isConnected = false
        stage = "Поиск Belkin..."
    }

    func centralManager(_ c: CBCentralManager, didDisconnectPeripheral p: CBPeripheral, error: Error?) {
        note("⚠️ Разрыв связи: \(error?.localizedDescription ?? "ok")")
        peer = nil
        isConnected = false
        stage = "Ожидание повторного появления..."
    }

    func peripheral(_ p: CBPeripheral, didDiscoverServices error: Error?) {
        if let error = error {
            note("Ошибка сервисов: \(error.localizedDescription)"); return
        }
        let svcs = p.services ?? []
        note("Найдено сервисов: \(svcs.count)")
        for s in svcs {
            p.discoverCharacteristics(nil, for: s)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
            self.processNext()
        }
    }

    func peripheral(_ p: CBPeripheral, didDiscoverCharacteristicsFor s: CBService, error: Error?) {
        let sShort = String(s.uuid.uuidString.prefix(8))
        for ch in s.characteristics ?? [] {
            let cShort = String(ch.uuid.uuidString.prefix(8))
            if cShort.uppercased() == "E604E95D" && ch.properties.contains(.read) {
                pendingReads.append(ch)
            }
            if ch.properties.contains(.notify) || ch.properties.contains(.indicate) {
                pendingSubs.append(ch)
            }
        }
        note("  SVC \(sShort): \(s.characteristics?.count ?? 0) хар.")
    }

    private func processNext() {
        guard let p = peer, p.state == .connected else { return }
        if !pendingReads.isEmpty {
            p.readValue(for: pendingReads.removeFirst())
            return
        }
        if !pendingSubs.isEmpty {
            p.setNotifyValue(true, for: pendingSubs.removeFirst())
            return
        }
        if !subsDone {
            subsDone = true
            stage = "Подключено! Слушаю уведомления (без чтения 0x20)..."
            note("🎧 Все InstanceID прочитаны, подписки отправлены. Слушаю эфир...")
        }
    }

    func peripheral(_ p: CBPeripheral, didUpdateValueFor ch: CBCharacteristic, error: Error?) {
        let sShort = String((ch.service?.uuid.uuidString ?? "?").prefix(8))
        let cShort = String(ch.uuid.uuidString.prefix(8))
        if let error = error {
            note("VAL ERR \(sShort)/\(cShort): \(error.localizedDescription)")
        } else if let d = ch.value {
            let hex = d.map { String(format: "%02X", $0) }.joined(separator: " ")
            note("VAL \(sShort)/\(cShort) (\(d.count)B): [\(hex)]")
        }
        if !subsDone { processNext() }
    }

    func peripheral(_ p: CBPeripheral, didUpdateNotificationStateFor ch: CBCharacteristic, error: Error?) {
        let sShort = String((ch.service?.uuid.uuidString ?? "?").prefix(8))
        let cShort = String(ch.uuid.uuidString.prefix(8))
        if let error = error {
            note("SUB ERR \(sShort)/\(cShort): \(error.localizedDescription)")
        } else {
            note("SUB OK  \(sShort)/\(cShort): notifying=\(ch.isNotifying)")
        }
        if !subsDone { processNext() }
    }
}

struct ContentView: View {
    @StateObject private var vm = Belkin15VM()

    var body: some View {
        NavigationView {
            VStack(alignment: .leading, spacing: 10) {
                Text(vm.stage)
                    .font(.headline)
                    .foregroundColor(vm.isConnected ? .green : .orange)

                HStack {
                    Toggle("Авто-перехват", isOn: $vm.autoIntercept)
                    Button("Рестарт") { vm.start() }
                        .buttonStyle(.borderedProminent)
                }

                HStack {
                    Text("Журнал Belkin BLE").font(.subheadline.bold())
                    Spacer()
                    Button("Копировать") {
                        UIPasteboard.general.string = vm.log.joined(separator: "\n")
                    }
                }

                ScrollView {
                    Text(vm.log.reversed().joined(separator: "\n"))
                        .font(.system(size: 11, design: .monospaced))
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .background(Color(UIColor.secondarySystemBackground))
                .cornerRadius(8)
            }
            .padding()
            .navigationTitle("Belkin 15 Probe")
            .navigationBarTitleDisplayMode(.inline)
        }
        .onAppear { vm.start() }
    }
}

@main
struct Belkin15ProbeApp: App {
    var body: some Scene {
        WindowGroup { ContentView() }
    }
}
