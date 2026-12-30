import SwiftUI
import CoreBluetooth
import AppKit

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
        packet(48, step, [104,240,0,0,0,0,0,0,128,37,0,0])
    }
    static func pulse() -> Data {
        let ms = UInt64(Date().timeIntervalSince1970 * 1000)
        let time = (0..<8).map { UInt8(truncatingIfNeeded: ms >> ($0 * 8)) }
        return packet(176, 0, time + [255,0,0,0,0,0,0,0])
    }
    static func hex(_ data: Data) -> String {
        data.map { String(format: "%02X", $0) }.joined(separator: " ")
    }
    static func isStatus(_ b: [UInt8]) -> Bool {
        b.count == 10 && b[1] == 52 && (b[2] == 0 || b[2] == 128) && b[3] == 4 && b[4] <= 100
    }
    static func check() -> Bool {
        let tests: [(Data,String)] = [
            (hello(0),"A5 30 00 0C 68 F0 00 00 00 00 00 00 80 25 00 00 B2 AE"),
            (hello(1),"A5 30 01 0C 68 F0 00 00 00 00 00 00 80 25 00 00 98 E6"),
            (packet(52),"A5 34 00 00 D9 BA"), (packet(97,1),"A5 61 01 00 6C 5E")]
        let observed: [UInt8] = [0xa5, 0x34, 0, 4, 0x4b, 2, 0, 0, 0x73, 0x23]
        return valid(observed) && isStatus(observed) && !isStatus(Array(packet(52)))
            && tests.allSatisfy { hex($0.0) == $0.1 && valid(Array($0.0)) }
            && pulse().count == 22 && !valid([165,52,0,0,217,0])
    }
}

final class Lab: NSObject, ObservableObject, CBCentralManagerDelegate, CBPeripheralDelegate {
    @Published var watching = false
    @Published var stage = "Готов к поиску"
    @Published var status = "Нет данных"
    @Published var roll: Double = 0
    @Published var pitch: Double = 0
    @Published var yaw: Double = 0
    @Published var hasAngles = false
    @Published var minRoll: Double = .infinity
    @Published var maxRoll: Double = -.infinity
    @Published var minPitch: Double = .infinity
    @Published var maxPitch: Double = -.infinity
    @Published var minYaw: Double = .infinity
    @Published var maxYaw: Double = -.infinity
    @Published var yawLimit = false
    @Published var pitchLimit = false
    @Published var orientation = "—"
    @Published var modeNum: UInt8 = 0
    @Published var battery: UInt8 = 0
    @Published var mounted = false
    @Published var log = [String]()
    @Published var angleSamples = 0

    private var target: UUID?
    private var active = false
    private var scanning = false
    private var central: CBCentralManager?
    private var peer: CBPeripheral?
    private var channel: CBCharacteristic?
    private var mode = CBCharacteristicWriteType.withoutResponse
    private var pending = [Data]()
    private var writing = false
    private var waiting = false
    private let service = CBUUID(string: "3366")
    private let ptz = CBUUID(string: "2726")
    private var timer: Timer?
    private var generation = 0
    private var ack = false
    private var second = false
    private var live = false
    private var lastStatus = 0.0
    private var lastStatusHex = ""
    private var samples = 0
    private var started = 0.0
    private var tickCount = 0
    private var csvHandle: FileHandle?
    private let csvPath: String
    private var now: Double { ProcessInfo.processInfo.systemUptime }

    override init() {
        let args = ProcessInfo.processInfo.arguments
        if let idx = args.firstIndex(of: "--csv"), idx + 1 < args.count {
            self.csvPath = args[idx + 1]
        } else {
            self.csvPath = FileManager.default.temporaryDirectory.appendingPathComponent("pal-again-flow-manual-angles.csv").path
        }
        super.init()
        setupCSV()
    }

    private func setupCSV() {
        let fm = FileManager.default
        if !fm.fileExists(atPath: csvPath) {
            fm.createFile(atPath: csvPath, contents: Data("time,t_sec,roll,pitch,yaw,mode,orientation,mounted,yaw_limit,pitch_limit,battery,status_hex,angle_hex\n".utf8))
        }
        csvHandle = FileHandle(forWritingAtPath: csvPath)
        csvHandle?.seekToEndOfFile()
    }

    private func writeCSV(_ line: String) {
        if let data = (line + "\n").data(using: .utf8) {
            csvHandle?.write(data)
        }
    }

    func setMode(_ m: UInt8) {
        guard live else { return }
        _ = send(Wire.packet(65, 1, [m]))
        note("TX SET MODE \(m)")
    }

    func resetMinMax() {
        minRoll = .infinity; maxRoll = -.infinity
        minPitch = .infinity; maxPitch = -.infinity
        minYaw = .infinity; maxYaw = -.infinity
        note("Сброшены Min/Max")
    }

    func note(_ s: String) {
        let line = Date().formatted(date: .omitted, time: .standard) + "  " + s
        log.append(line)
        print(line)
        fflush(stdout)
        if log.count > 250 { log.removeFirst() }
    }

    func phase(_ s: String) { stage = s; note(s) }

    func later(_ delay: Double, _ action: @escaping (Lab) -> Void) {
        let token = generation
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            guard let self = self, self.generation == token else { return }
            action(self)
        }
    }

    func cancel() {
        watching = false
        target = nil
        stop("Поиск остановлен")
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
        waiting = false
        active = false
        scanning = false
        live = false
        second = false
        ack = false
        status = "Нет связи"
        phase(reason)
        if watching {
            note("Повторный поиск через 2 с")
            later(2) { lab in if lab.watching { lab.scan() } }
        }
    }

    func scan() {
        guard !active else { return }
        guard Wire.check() else { phase("Ошибка самопроверки CRC"); return }
        watching = true
        generation += 1
        status = "Нет данных"
        samples = 0
        lastStatus = 0
        tickCount = 0
        active = true
        phase("Проверка Bluetooth • CRC OK (пассивный мониторинг 10 Гц)")
        central = CBCentralManager(delegate: self, queue: .main)
    }

    func centralManagerDidUpdateState(_ c: CBCentralManager) {
        guard c === central else { return }
        switch c.state {
        case .poweredOn:
            guard peer == nil, !scanning else { return }
            scanning = true
            phase("Ожидание Flow 2 Pro • включите подвес")
            let connected = c.retrieveConnectedPeripherals(withServices: [service])
            if let p = connected.first(where: { dev in
                target.map { $0 == dev.identifier } ?? matches([dev.name].compactMap { $0 })
            }) {
                note("Flow уже связана с macOS по BLE")
                connect(c, p)
                return
            }
            c.scanForPeripherals(withServices: nil, options: [CBCentralManagerScanOptionAllowDuplicatesKey: true])
        case .unknown: break
        case .unauthorized: watching = false; stop("Разрешите Bluetooth для FlowLab в настройках конфиденциальности macOS")
        case .poweredOff: stop("Включите Bluetooth")
        default: watching = false; stop("Bluetooth недоступен, состояние \(c.state.rawValue)")
        }
    }

    func matches(_ names: [String]) -> Bool {
        names.contains { name in
            let n = name.lowercased().filter { $0.isLetter || $0.isNumber }
            return n.hasPrefix("flow2pro") || n.hasPrefix("insta360flow2pro")
        }
    }

    func centralManager(_ c: CBCentralManager, didDiscover p: CBPeripheral,
                        advertisementData ad: [String: Any], rssi RSSI: NSNumber) {
        guard c === central, scanning else { return }
        let names = [ad[CBAdvertisementDataLocalNameKey] as? String, p.name].compactMap { $0 }
        let hasService = (ad[CBAdvertisementDataServiceUUIDsKey] as? [CBUUID])?.contains(service) == true
        guard target.map({ $0 == p.identifier }) ?? matches(names) else { return }
        note("Пойман Flow 2 Pro • \(RSSI) dBm • 3366 в рекламе \(hasService ? "да" : "нет")")
        connect(c, p)
    }

    func connect(_ c: CBCentralManager, _ p: CBPeripheral) {
        target = p.identifier
        scanning = false
        if c.isScanning { c.stopScan() }
        peer = p
        peer?.delegate = self
        phase("Подключение к Flow 2 Pro")
        c.connect(p)
        later(18) { lab in
            if !lab.live { lab.stop("Тайм-аут • " + lab.stage) }
        }
    }

    func centralManager(_ c: CBCentralManager, didFailToConnect p: CBPeripheral, error: Error?) {
        if c === central && p === peer { stop(error?.localizedDescription ?? "Ошибка подключения") }
    }

    func centralManager(_ c: CBCentralManager, didDisconnectPeripheral p: CBPeripheral, error: Error?) {
        if c === central && p === peer { stop(error?.localizedDescription ?? "Связь потеряна") }
    }

    func centralManager(_ c: CBCentralManager, didConnect p: CBPeripheral) {
        guard c === central, p === peer else { return }
        phase("Подключено • поиск 3366")
        p.discoverServices([service])
    }

    func peripheral(_ p: CBPeripheral, didDiscoverServices error: Error?) {
        guard p === peer else { return }
        guard error == nil, let s = p.services?.first(where: { $0.uuid == service }) else {
            stop(error?.localizedDescription ?? "Нет сервиса 3366"); return
        }
        phase("3366 найден • поиск 2726")
        p.discoverCharacteristics([ptz], for: s)
    }

    func peripheral(_ p: CBPeripheral, didDiscoverCharacteristicsFor s: CBService, error: Error?) {
        guard p === peer else { return }
        guard error == nil, let ch = s.characteristics?.first(where: { $0.uuid == ptz }),
              !ch.properties.intersection([.notify,.indicate]).isEmpty else {
            stop(error?.localizedDescription ?? "2726 недоступна для подписки"); return
        }
        let a = p.maximumWriteValueLength(for: .withoutResponse)
        let b = p.maximumWriteValueLength(for: .withResponse)
        if ch.properties.contains(.writeWithoutResponse), a >= 22 { mode = .withoutResponse }
        else if ch.properties.contains(.write), b >= 22 { mode = .withResponse }
        else { stop("Нет режима записи heartbeat 22 Б"); return }
        channel = ch
        phase(mode == .withoutResponse ? "Подписка • запись без ответа" : "Подписка • запись с ответом")
        p.setNotifyValue(true, for: ch)
    }

    func peripheral(_ p: CBPeripheral, didUpdateNotificationStateFor ch: CBCharacteristic, error: Error?) {
        guard p === peer, ch === channel else { return }
        guard error == nil, ch.isNotifying else { stop(error?.localizedDescription ?? "Подписка потеряна"); return }
        phase("Подписка OK • ожидание ACK 48")
        later(0.3) { lab in
            guard lab.send(Wire.hello(0)) else { return }
            lab.later(0.3) { session in
                guard session.send(Wire.hello(1)) else { return }
                session.second = true
                session.startIfReady()
            }
        }
    }

    func send(_ data: Data) -> Bool {
        guard let p = peer, p.state == .connected, let ch = channel, ch.isNotifying,
              data.count <= p.maximumWriteValueLength(for: mode) else {
            stop("Канал записи закрыт"); return false
        }
        if pending.count >= 8 { return true }
        pending.append(data)
        drain()
        return true
    }

    private func drain() {
        guard !writing, let p = peer, let ch = channel, !pending.isEmpty else { return }
        if mode == .withoutResponse && !p.canSendWriteWithoutResponse {
            waiting = true
            return
        }
        waiting = false
        let data = pending.removeFirst()
        writing = mode == .withResponse
        p.writeValue(data, for: ch, type: mode)
        if !pending.isEmpty && !writing { later(0.02) { $0.drain() } }
    }

    func peripheralIsReady(toSendWriteWithoutResponse p: CBPeripheral) {
        if p === peer { drain() }
    }

    func peripheral(_ p: CBPeripheral, didWriteValueFor ch: CBCharacteristic, error: Error?) {
        guard p === peer, ch === channel else { return }
        if let error = error { stop(error.localizedDescription); return }
        writing = false
        drain()
    }

    func startIfReady() {
        guard second, ack, !live else { return }
        live = true
        started = now
        phase("Связь установлена • чтение углов 10 Гц")
        if ProcessInfo.processInfo.arguments.contains("--fpv") {
            later(0.3) { $0.setMode(4) }
        }
        let token = generation
        timer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
            if self?.generation == token { self?.fastTick() }
        }
        fastTick()
        later(7) { lab in
            if lab.samples == 0 { lab.stop("Нет корректного статуса 52") }
        }
    }

    func fastTick() {
        guard live else { return }
        if samples > 0 && now - lastStatus > 5 { stop("Нет свежего статуса 52"); return }
        let k = tickCount
        tickCount += 1
        if k % 10 == 0 {
            _ = send(Wire.pulse())
        }
        if k % 5 == 1 {
            _ = send(Wire.packet(52))
        }
        _ = send(Wire.packet(97, 1))
    }

    func peripheral(_ p: CBPeripheral, didUpdateValueFor ch: CBCharacteristic, error: Error?) {
        guard p === peer, ch === channel else { return }
        guard error == nil, let data = ch.value else { stop(error?.localizedDescription ?? "Нет данных"); return }
        let b = Array(data)
        guard Wire.valid(b) else { return }
        if b[1] == 48 && (b[2] == 128 || b[2] == 131) {
            note("RX ACK 48 • frame \(b[2])")
            ack = true
            startIfReady()
            return
        }
        guard live else { return }
        if Wire.isStatus(b) {
            lastStatus = now
            samples += 1
            lastStatusHex = Wire.hex(data)
            let prevOrient = orientation
            let prevMode = modeNum
            let prevYL = yawLimit
            let prevPL = pitchLimit
            orientation = (b[7] & 4 != 0) ? "Альбом" : "Портрет"
            mounted = (b[6] & 8 != 0)
            yawLimit = (b[6] & 1 != 0)
            pitchLimit = (b[7] & 2 != 0)
            battery = b[4]
            modeNum = b[5]
            let mountStr = mounted ? "телефон установлен" : "без телефона"
            var limStr = ""
            if yawLimit { limStr += " [YAW_LIMIT]" }
            if pitchLimit { limStr += " [PITCH_LIMIT]" }
            status = "\(orientation) • \(mountStr) • \(battery)% • режим \(modeNum)\(limStr)"
            stage = "Связь активна • углов \(angleSamples)"
            if samples == 1 || prevOrient != orientation || prevMode != modeNum || prevYL != yawLimit || prevPL != pitchLimit {
                note("STATUS: \(status) • RX \(lastStatusHex)")
            }
        } else if b[1] == 97, b[2] == 128, b[3] == 12 {
            var degrees = [Double]()
            for offset in [4,8,12] {
                var bits: UInt32 = 0
                for i in 0..<4 { bits |= UInt32(b[offset+i]) << (8*i) }
                let v = Double(Float(bitPattern: bits)) * 180 / Double.pi
                guard v.isFinite, abs(v) < 3600 else { return }
                degrees.append(v)
            }
            angleSamples += 1
            roll = degrees[0]; pitch = degrees[1]; yaw = degrees[2]
            hasAngles = true
            var newExt = false
            if roll < minRoll { minRoll = roll; newExt = true }
            if roll > maxRoll { maxRoll = roll; newExt = true }
            if pitch < minPitch { minPitch = pitch; newExt = true }
            if pitch > maxPitch { maxPitch = pitch; newExt = true }
            if yaw < minYaw { minYaw = yaw; newExt = true }
            if yaw > maxYaw { maxYaw = yaw; newExt = true }

            let tStr = String(format: "%.3f", now - started)
            let timeISO = ISO8601DateFormatter().string(from: Date())
            writeCSV("\(timeISO),\(tStr),\(String(format: "%.3f", roll)),\(String(format: "%.3f", pitch)),\(String(format: "%.3f", yaw)),\(modeNum),\(orientation),\(mounted ? 1 : 0),\(yawLimit ? 1 : 0),\(pitchLimit ? 1 : 0),\(battery),\(lastStatusHex),\(Wire.hex(data))")

            if angleSamples == 1 || angleSamples % 10 == 0 || newExt {
                let lim = (yawLimit ? " YLIM" : "") + (pitchLimit ? " PLIM" : "")
                note(String(format: "t=%@ R=%6.2f° [%6.2f..%6.2f]  P=%6.2f° [%6.2f..%6.2f]  Y=%7.2f° [%7.2f..%7.2f]%@",
                            tStr, roll, minRoll, maxRoll, pitch, minPitch, maxPitch, yaw, minYaw, maxYaw, lim))
            }
        }
    }
}

struct Panel: View {
    @StateObject private var lab = Lab()
    func fmt(_ v: Double) -> String { v.isFinite ? String(format: "%.2f°", v) : "—" }
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("FlowLab Monitor").font(.title.bold())
                Text("Пассивный 10 Гц").foregroundColor(.secondary)
                Spacer()
                Button("Follow") { lab.setMode(1) }
                Button("FPV") { lab.setMode(4) }
                Button("Сбросить Min/Max") { lab.resetMinMax() }
                Button(lab.watching ? "Остановить" : "Начать поиск") {
                    if lab.watching { lab.cancel() } else { lab.scan() }
                }.buttonStyle(.borderedProminent)
            }
            Label(lab.stage, systemImage: "antenna.radiowaves.left.and.right")
            GroupBox {
                VStack(alignment: .leading, spacing: 8) {
                    Text(lab.status).font(.headline)
                    HStack(spacing: 24) {
                        VStack(alignment: .leading) {
                            Text("ROLL").font(.caption).foregroundColor(.secondary)
                            Text(lab.hasAngles ? fmt(lab.roll) : "—").font(.title2.monospacedDigit().bold())
                            Text("min \(fmt(lab.minRoll))  max \(fmt(lab.maxRoll))").font(.caption.monospacedDigit()).foregroundColor(.secondary)
                        }
                        VStack(alignment: .leading) {
                            Text("PITCH").font(.caption).foregroundColor(.secondary)
                            Text(lab.hasAngles ? fmt(lab.pitch) : "—").font(.title2.monospacedDigit().bold())
                            Text("min \(fmt(lab.minPitch))  max \(fmt(lab.maxPitch))").font(.caption.monospacedDigit()).foregroundColor(.secondary)
                        }
                        VStack(alignment: .leading) {
                            Text("YAW").font(.caption).foregroundColor(.secondary)
                            Text(lab.hasAngles ? fmt(lab.yaw) : "—").font(.title2.monospacedDigit().bold())
                            Text("min \(fmt(lab.minYaw))  max \(fmt(lab.maxYaw))").font(.caption.monospacedDigit()).foregroundColor(.secondary)
                        }
                    }
                }.frame(maxWidth: .infinity, alignment: .leading).padding(8)
            }
            ScrollView {
                Text(lab.log.reversed().joined(separator: "\n")).font(.system(.caption, design: .monospaced))
                    .textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
            }.frame(minHeight: 180)
        }
        .padding(20).frame(minWidth: 720, minHeight: 500)
        .onAppear { lab.scan() }
        .onDisappear { lab.cancel() }
    }
}

@main
struct FlowLab: App {
    var body: some Scene {
        Window("FlowLab Monitor", id: "lab") { Panel() }
    }
}
