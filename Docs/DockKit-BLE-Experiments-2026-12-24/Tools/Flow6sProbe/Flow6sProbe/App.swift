import SwiftUI
import CoreBluetooth
import UIKit
import os.log

enum Wire {
    static func packet(_ cmd: UInt8, _ frame: UInt8 = 0, _ payload: [UInt8] = []) -> Data {
        var b = [0xa5, cmd, frame, UInt8(payload.count)] + payload
        var crc: UInt16 = 0xffff
        for x in b + [cmd ^ 255] {
            crc ^= UInt16(x)
            for _ in 0..<8 {
                crc = (crc >> 1) ^ ((crc & 1) == 1 ? 0x8408 : 0)
            }
        }
        b += [UInt8(truncatingIfNeeded: crc), UInt8(crc >> 8)]
        return Data(b)
    }

    static func valid(_ b: [UInt8]) -> Bool {
        guard b.count >= 6, b.count == 6 + Int(b[3]) else { return false }
        return packet(b[1], b[2], Array(b.dropFirst(4).dropLast(2))) == Data(b)
    }

    static func hello(_ step: UInt8) -> Data {
        packet(48, step, [104, 240, 0, 0, 0, 0, 0, 0, 128, 37, 0, 0])
    }

    static func pulse() -> Data {
        let ms = UInt64(Date().timeIntervalSince1970 * 1000)
        let time = (0..<8).map { UInt8(truncatingIfNeeded: ms >> ($0 * 8)) }
        return packet(176, 0, time + [255, 0, 0, 0, 0, 0, 0, 0])
    }

    static func hex(_ data: Data) -> String {
        data.map { String(format: "%02X", $0) }.joined(separator: " ")
    }

    static func isStatus(_ b: [UInt8]) -> Bool {
        b.count == 10 && b[1] == 52 && (b[2] == 0 || b[2] == 128) && b[3] == 4 && b[4] <= 100
    }

    static func selfTest() -> Bool {
        let t1 = hex(hello(0)) == "A5 30 00 0C 68 F0 00 00 00 00 00 00 80 25 00 00 B2 AE"
        let t2 = hex(hello(1)) == "A5 30 01 0C 68 F0 00 00 00 00 00 00 80 25 00 00 98 E6"
        let t3 = hex(packet(59, 1)) == "A5 3B 01 00 0B AA"
        return t1 && t2 && t3 && pulse().count == 22
    }
}

final class Flow6sLab: NSObject, ObservableObject, CBCentralManagerDelegate, CBPeripheralDelegate {
    @Published var stage = "Инициализация..."
    @Published var statusLine = "Нет данных"
    @Published var anglesLine = "Roll —  Pitch —  Yaw —"
    @Published var diagLine = ""
    @Published var testResult = "Ожидание подключения..."
    @Published var log = [String]()
    @Published var isConnected = false
    @Published var isRunningSequence = false

    private var central: CBCentralManager?
    private var peer: CBPeripheral?
    private var channel: CBCharacteristic?
    private var writeMode = CBCharacteristicWriteType.withoutResponse
    private var pending = [Data]()
    private var writing = false
    private var waitingQueue = false

    private let serviceUUID = CBUUID(string: "3366")
    private let ptzUUID = CBUUID(string: "2726")
    private var generation = 0
    private var timer: Timer?

    private var ack = false
    private var secondHello = false
    private var live = false
    private var landscape = false
    private var mounted = false
    private var safe = false

    private var scanStartedAt = 0.0
    private var connectedAt = 0.0
    private var liveAt = 0.0
    private var lastStatusAt = 0.0
    private var rssiValue = 0
    private var mtuNoResp = 0
    private var mtuWithResp = 0

    private var statusCount = 0
    private var angleCount = 0
    private var crcErrors = 0
    private var queueWaits = 0

    private var sequenceRemaining = 0
    private var autoSequenceStarted = false
    private var expectedLandscape: Bool?
    private var toggleSentAt = 0.0
    private var toggleSuccesses = 0
    private var toggleTotal = 0

    private let timeFmt: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss.SSS"
        return f
    }()

    private var now: Double { ProcessInfo.processInfo.systemUptime }

    override init() {
        super.init()
        let sys = UIDevice.current
        diagLine = "\(sys.model) • \(sys.systemName) \(sys.systemVersion)"
    }

    private let sysLog = OSLog(subsystem: "com.exrector.Flow6sProbe", category: "BLE")

    func note(_ s: String) {
        let line = "\(timeFmt.string(from: Date()))  \(s)"
        os_log("%{public}@", log: sysLog, type: .default, line)
        DispatchQueue.main.async {
            self.log.append(line)
            if self.log.count > 300 { self.log.removeFirst() }
        }
    }

    func updateDiag() {
        let sys = UIDevice.current
        let modeStr = writeMode == .withoutResponse ? "noResp" : "withResp"
        diagLine = "\(sys.model) • iOS \(sys.systemVersion) • RSSI \(rssiValue) dBm • MTU \(mtuNoResp)/\(mtuWithResp) (\(modeStr)) • st:\(statusCount) ang:\(angleCount) crcErr:\(crcErrors) qWait:\(queueWaits)"
    }

    func start() {
        stop("Перезапуск...")
        guard Wire.selfTest() else {
            stage = "Ошибка самопроверки CRC"
            return
        }
        UIApplication.shared.isIdleTimerDisabled = true
        autoSequenceStarted = false
        toggleSuccesses = 0
        toggleTotal = 0
        statusCount = 0
        angleCount = 0
        crcErrors = 0
        queueWaits = 0
        scanStartedAt = now
        generation += 1
        stage = "Проверка Bluetooth (CRC OK)..."
        note("Старт на \(UIDevice.current.model) (iOS \(UIDevice.current.systemVersion))")
        central = CBCentralManager(delegate: self, queue: .main)
    }

    func stop(_ reason: String) {
        generation += 1
        timer?.invalidate()
        timer = nil
        if central?.isScanning == true { central?.stopScan() }
        if let p = peer {
            p.delegate = nil
            if central?.state == .poweredOn { central?.cancelPeripheralConnection(p) }
        }
        central?.delegate = nil
        central = nil
        peer = nil
        channel = nil
        pending.removeAll()
        writing = false
        waitingQueue = false
        ack = false
        secondHello = false
        live = false
        isConnected = false
        isRunningSequence = false
        stage = reason
        note("STOP: \(reason)")
    }

    func later(_ delay: Double, _ fn: @escaping (Flow6sLab) -> Void) {
        let token = generation
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            guard let self = self, self.generation == token else { return }
            fn(self)
        }
    }

    func centralManagerDidUpdateState(_ c: CBCentralManager) {
        switch c.state {
        case .poweredOn:
            stage = "Поиск Flow 2 Pro..."
            let already = c.retrieveConnectedPeripherals(withServices: [serviceUUID])
            if let p = already.first(where: { matches([$0.name].compactMap { $0 }) }) {
                note("Найдена уже подключённая к iOS: \(p.name ?? "?")")
                connect(c, p)
                return
            }
            note("Сканирование BLE (allowDuplicates=true)...")
            c.scanForPeripherals(withServices: nil, options: [CBCentralManagerScanOptionAllowDuplicatesKey: true])
            later(12) { lab in
                if lab.peer == nil { lab.note("Всё ещё ищу Flow 2 Pro — убедитесь, что она включена") }
            }
        case .unauthorized:
            stage = "Нет доступа к Bluetooth (Настройки -> Конфиденциальность)"
        case .poweredOff:
            stage = "Bluetooth выключен"
        default:
            stage = "Bluetooth state: \(c.state.rawValue)"
        }
    }

    func matches(_ names: [String]) -> Bool {
        names.contains { name in
            let n = name.lowercased().filter { $0.isLetter || $0.isNumber }
            return n.hasPrefix("flow2pro") || n.hasPrefix("insta360flow2pro")
        }
    }

    func centralManager(_ c: CBCentralManager, didDiscover p: CBPeripheral, advertisementData ad: [String: Any], rssi RSSI: NSNumber) {
        guard peer == nil else { return }
        let names = [ad[CBAdvertisementDataLocalNameKey] as? String, p.name].compactMap { $0 }
        guard matches(names) else { return }
        rssiValue = RSSI.intValue
        let has3366 = (ad[CBAdvertisementDataServiceUUIDsKey] as? [CBUUID])?.contains(serviceUUID) == true
        let dt = String(format: "%.2f", now - scanStartedAt)
        note("Поймана Flow 2 Pro за \(dt)с • RSSI \(rssiValue) dBm • 3366 в рекламе: \(has3366 ? "да" : "нет")")
        connect(c, p)
    }

    func connect(_ c: CBCentralManager, _ p: CBPeripheral) {
        if c.isScanning { c.stopScan() }
        peer = p
        p.delegate = self
        stage = "Подключение к Flow 2 Pro..."
        c.connect(p)
        later(15) { lab in
            if !lab.live {
                lab.stop("Тайм-аут подключения/handshake")
                lab.later(1.5) { $0.start() }
            }
        }
    }

    func centralManager(_ c: CBCentralManager, didConnect p: CBPeripheral) {
        connectedAt = now
        stage = "Подключено • поиск сервиса 3366..."
        note("BLE Connect OK за \(String(format: "%.2f", connectedAt - scanStartedAt))с")
        p.discoverServices([serviceUUID])
    }

    func centralManager(_ c: CBCentralManager, didFailToConnect p: CBPeripheral, error: Error?) {
        stop("Ошибка подключения: \(error?.localizedDescription ?? "?")")
        later(2) { $0.start() }
    }

    func centralManager(_ c: CBCentralManager, didDisconnectPeripheral p: CBPeripheral, error: Error?) {
        stop("Разрыв связи: \(error?.localizedDescription ?? "ok")")
        later(2) { $0.start() }
    }

    func peripheral(_ p: CBPeripheral, didDiscoverServices error: Error?) {
        guard let s = p.services?.first(where: { $0.uuid == serviceUUID }) else {
            stop("Сервис 3366 не найден"); return
        }
        stage = "3366 найден • поиск 2726..."
        p.discoverCharacteristics([ptzUUID], for: s)
    }

    func peripheral(_ p: CBPeripheral, didDiscoverCharacteristicsFor s: CBService, error: Error?) {
        guard let ch = s.characteristics?.first(where: { $0.uuid == ptzUUID }) else {
            stop("Характеристика 2726 не найдена"); return
        }
        mtuNoResp = p.maximumWriteValueLength(for: .withoutResponse)
        mtuWithResp = p.maximumWriteValueLength(for: .withResponse)
        if ch.properties.contains(.writeWithoutResponse), mtuNoResp >= 22 {
            writeMode = .withoutResponse
        } else if ch.properties.contains(.write), mtuWithResp >= 22 {
            writeMode = .withResponse
        } else {
            stop("Нет режима записи 22 Б"); return
        }
        channel = ch
        updateDiag()
        note("2726 OK • MTU noResp=\(mtuNoResp)B withResp=\(mtuWithResp)B")
        p.setNotifyValue(true, for: ch)
    }

    func peripheral(_ p: CBPeripheral, didUpdateNotificationStateFor ch: CBCharacteristic, error: Error?) {
        guard error == nil, ch.isNotifying else {
            stop("Ошибка подписки: \(error?.localizedDescription ?? "?")"); return
        }
        stage = "Подписка OK • Handshake 48..."
        later(0.25) { lab in
            guard lab.send(Wire.hello(0)) else { return }
            lab.later(0.25) { s in
                guard s.send(Wire.hello(1)) else { return }
                s.secondHello = true
                s.startIfReady()
            }
        }
    }

    @discardableResult
    func send(_ data: Data) -> Bool {
        guard let p = peer, p.state == .connected, let ch = channel, ch.isNotifying else { return false }
        if pending.count >= 8 { return false }
        pending.append(data)
        drain()
        return true
    }

    private func drain() {
        guard !writing, let p = peer, let ch = channel, !pending.isEmpty else { return }
        if writeMode == .withoutResponse && !p.canSendWriteWithoutResponse {
            if !waitingQueue {
                queueWaits += 1
                note("Очередь CB занята (canSendWriteWithoutResponse=false)")
                updateDiag()
            }
            waitingQueue = true
            return
        }
        waitingQueue = false
        let d = pending.removeFirst()
        if d[1] == 48 || d[1] == 59 { note("TX \(Wire.hex(d))") }
        writing = (writeMode == .withResponse)
        p.writeValue(d, for: ch, type: writeMode)
        if !pending.isEmpty && !writing { later(0.04) { $0.drain() } }
    }

    func peripheralIsReady(toSendWriteWithoutResponse p: CBPeripheral) {
        if p === peer { drain() }
    }

    func peripheral(_ p: CBPeripheral, didWriteValueFor ch: CBCharacteristic, error: Error?) {
        if let error = error { stop("Ошибка записи: \(error.localizedDescription)"); return }
        writing = false
        drain()
    }

    func startIfReady() {
        guard secondHello, ack, !live else { return }
        live = true
        liveAt = now
        isConnected = true
        stage = "Связь активна (iOS 15 BLE OK)"
        note("Handshake завершён за \(String(format: "%.2f", liveAt - connectedAt))с")
        let token = generation
        timer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            guard let self = self, self.generation == token else { return }
            self.tick()
        }
        tick()
    }

    func tick() {
        guard live else { return }
        if statusCount > 0 && now - lastStatusAt > 4.5 {
            stop("Потерян статус 52"); return
        }
        _ = send(Wire.pulse())
        later(0.15) { _ = $0.send(Wire.packet(52)) }
        later(0.35) { _ = $0.send(Wire.packet(97, 1)) }
    }

    func peripheral(_ p: CBPeripheral, didUpdateValueFor ch: CBCharacteristic, error: Error?) {
        guard error == nil, let data = ch.value else { return }
        let b = Array(data)
        guard Wire.valid(b) else {
            crcErrors += 1
            updateDiag()
            note("CRC ERROR len=\(b.count)")
            return
        }
        if b[1] == 48 && (b[2] == 128 || b[2] == 131) {
            note("RX ACK 48 (frame \(b[2]))")
            ack = true
            startIfReady()
            return
        }
        guard live else { return }

        if Wire.isStatus(b) {
            lastStatusAt = now
            statusCount += 1
            landscape = (b[7] & 4) != 0
            mounted = (b[6] & 8) != 0
            safe = (b[6] & 0xb3 == 0) && (b[7] & 3 == 0)
            let orient = landscape ? "Альбом" : "Портрет"
            let mountStr = mounted ? "телефон установлен" : "нет телефона"
            statusLine = "\(orient) • \(mountStr) • \(b[4])% • режим \(b[5])"
            if !safe { statusLine += " • [LOCK/LIMIT]" }
            updateDiag()

            if statusCount == 1 {
                note("Первый статус: \(statusLine) • \(Wire.hex(data))")
                if !autoSequenceStarted {
                    autoSequenceStarted = true
                    if mounted && safe {
                        startToggleSequence(count: 4)
                    } else {
                        testResult = "Повороты пропущены: \(mounted ? "блокировка движения" : "установите телефон в держатель")"
                        note(testResult)
                    }
                }
            }

            if let exp = expectedLandscape, exp == landscape {
                let dtMs = Int((now - toggleSentAt) * 1000)
                expectedLandscape = nil
                toggleSuccesses += 1
                note("✅ Подтверждён переход -> \(orient) за \(dtMs) мс")
                testResult = "Повороты: \(toggleSuccesses)/\(toggleTotal) OK (последний \(dtMs) мс)"
                if sequenceRemaining > 0 {
                    later(2.0) { $0.sendNextToggle() }
                } else {
                    isRunningSequence = false
                    note("🎉 Серия поворотов завершена: \(toggleSuccesses)/\(toggleTotal)")
                }
            }
        } else if b[1] == 97, b[2] == 128, b[3] == 12 {
            var deg = [Double]()
            for off in [4, 8, 12] {
                var bits: UInt32 = 0
                for i in 0..<4 { bits |= UInt32(b[off + i]) << (8 * i) }
                deg.append(Double(Float(bitPattern: bits)) * 180.0 / .pi)
            }
            angleCount += 1
            anglesLine = String(format: "Roll %.1f°   Pitch %.1f°   Yaw %.1f°", deg[0], deg[1], deg[2])
            updateDiag()
        } else if b[1] == 59 {
            note("RX ACK 59 frame=\(b[2])")
        }
    }

    func startToggleSequence(count: Int) {
        guard live, !isRunningSequence else { return }
        guard mounted, safe else {
            testResult = "Старт невозможен: \(mounted ? "блокировка" : "нет телефона")"
            note(testResult)
            return
        }
        isRunningSequence = true
        sequenceRemaining = count
        toggleSuccesses = 0
        toggleTotal = count
        testResult = "Выполняется серия из \(count) поворотов..."
        note("Старт автоматической серии: \(count)× Портрет ↔ Альбом")
        later(0.8) { $0.sendNextToggle() }
    }

    private func sendNextToggle() {
        guard live, isRunningSequence, sequenceRemaining > 0 else {
            isRunningSequence = false
            return
        }
        sequenceRemaining -= 1
        let target = !landscape
        expectedLandscape = target
        toggleSentAt = now
        note("Команда поворота -> \(target ? "Альбом" : "Портрет") (осталось \(sequenceRemaining))")
        guard send(Wire.packet(59, 1)) else {
            expectedLandscape = nil
            isRunningSequence = false
            testResult = "Ошибка отправки команды 59"
            return
        }
        later(6.0) { lab in
            if lab.expectedLandscape == target {
                lab.expectedLandscape = nil
                lab.note("⚠️ Тайм-аут подтверждения поворота")
                lab.testResult = "Повороты: \(lab.toggleSuccesses)/\(lab.toggleTotal) (тайм-аут)"
                if lab.sequenceRemaining > 0 {
                    lab.later(1.0) { $0.sendNextToggle() }
                } else {
                    lab.isRunningSequence = false
                }
            }
        }
    }
}

struct ContentView: View {
    @StateObject private var lab = Flow6sLab()

    var body: some View {
        NavigationView {
            VStack(alignment: .leading, spacing: 12) {
                Text(lab.stage)
                    .font(.headline)
                    .foregroundColor(lab.isConnected ? .green : .orange)

                GroupBox("Состояние и телеметрия") {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(lab.statusLine).font(.subheadline.bold())
                        Text(lab.anglesLine).font(.system(.body, design: .monospaced))
                        Text(lab.testResult).font(.subheadline).foregroundColor(.blue)
                        Text(lab.diagLine).font(.caption2.monospaced()).foregroundColor(.secondary)
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }

                HStack(spacing: 10) {
                    Button("4× Поворот") { lab.startToggleSequence(count: 4) }
                        .buttonStyle(.borderedProminent)
                        .disabled(!lab.isConnected || lab.isRunningSequence)

                    Button("1× Поворот") { lab.startToggleSequence(count: 1) }
                        .buttonStyle(.bordered)
                        .disabled(!lab.isConnected || lab.isRunningSequence)

                    Button("Переподключить") { lab.start() }
                        .buttonStyle(.bordered)
                }

                HStack {
                    Text("Журнал BLE").font(.subheadline.bold())
                    Spacer()
                    Button("Копировать") {
                        UIPasteboard.general.string = lab.diagLine + "\n" + lab.log.joined(separator: "\n")
                    }.font(.caption)
                }

                ScrollView {
                    Text(lab.log.reversed().joined(separator: "\n"))
                        .font(.system(size: 11, design: .monospaced))
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .background(Color(UIColor.secondarySystemBackground))
                .cornerRadius(8)
            }
            .padding()
            .navigationTitle("Flow 6s Probe")
            .navigationBarTitleDisplayMode(.inline)
        }
        .onAppear { lab.start() }
    }
}

@main
struct Flow6sProbeApp: App {
    var body: some Scene {
        WindowGroup {
            ContentView()
        }
    }
}
