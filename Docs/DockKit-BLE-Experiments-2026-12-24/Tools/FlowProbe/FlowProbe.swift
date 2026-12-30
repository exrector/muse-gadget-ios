import Foundation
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
    static func rc(_ state: UInt8, _ rollDeg: Double = 0, _ pitchDeg: Double = 0, _ yawDeg: Double = 0) -> Data {
        let vals = [rollDeg, pitchDeg, yawDeg].map { Float($0 * .pi / 180.0) }
        var bytes = [UInt8]()
        for v in vals {
            for i in 0..<4 { bytes.append(UInt8(truncatingIfNeeded: v.bitPattern >> (8 * i))) }
        }
        return packet(96, state, bytes)
    }
    static func hex(_ data: Data) -> String {
        data.map { String(format: "%02X", $0) }.joined(separator: " ")
    }
    static func isStatus(_ b: [UInt8]) -> Bool {
        b.count == 10 && b[1] == 52 && (b[2] == 0 || b[2] == 128) && b[3] == 4 && b[4] <= 100
    }
}

final class Probe: NSObject, CBCentralManagerDelegate, CBPeripheralDelegate {
    private let service = CBUUID(string: "3366")
    private let ptz = CBUUID(string: "2726")
    private var central: CBCentralManager?
    private var peer: CBPeripheral?
    private var channel: CBCharacteristic?
    private var writeMode = CBCharacteristicWriteType.withoutResponse
    private var pending = [Data]()
    private var writing = false
    private var ack = false
    private var second = false
    private var live = false
    private var generation = 0
    private var timer: Timer?

    private var started = 0.0
    private var lastStatus = 0.0
    private var lastB6: UInt8 = 0
    private var lastB7: UInt8 = 0
    private var currentMode: UInt8 = 0
    private var initialMode: UInt8?
    private var landscape = false
    private var mounted = false
    private var roll = 0.0
    private var pitch = 0.0
    private var yaw = 0.0
    private var angleCount = 0
    private var tickCount = 0
    private var done = false

    private var now: Double { ProcessInfo.processInfo.systemUptime }

    func log(_ s: String) {
        let t = live ? String(format: "t=%6.2f", now - started) : "t=  init"
        print("\(Date().formatted(date: .omitted, time: .standard)) \(t)  \(s)")
        fflush(stdout)
    }

    func start() {
        log("Запуск FlowProbe...")
        central = CBCentralManager(delegate: self, queue: .main)
    }

    func later(_ delay: Double, _ fn: @escaping () -> Void) {
        let g = generation
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            guard let self = self, self.generation == g else { return }
            fn()
        }
    }

    func finish(_ reason: String) {
        guard !done else { return }
        done = true
        generation += 1
        timer?.invalidate()
        timer = nil
        log("FINISH: \(reason)")
        if let p = peer, let ch = channel, p.state == .connected {
            p.writeValue(Wire.rc(0), for: ch, type: writeMode)
            p.writeValue(Wire.packet(65, 1, [1]), for: ch, type: writeMode)
            p.writeValue(Wire.packet(54), for: ch, type: writeMode)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
            if let p = self.peer { self.central?.cancelPeripheralConnection(p) }
            exit(0)
        }
    }

    func centralManagerDidUpdateState(_ c: CBCentralManager) {
        guard c.state == .poweredOn else {
            if c.state != .unknown { finish("Bluetooth state \(c.state.rawValue)") }
            return
        }
        let connected = c.retrieveConnectedPeripherals(withServices: [service])
        if let p = connected.first(where: { ($0.name ?? "").lowercased().contains("flow") }) {
            log("Найдена уже подключённая Flow: \(p.name ?? "?")")
            connect(c, p)
            return
        }
        log("Сканирование BLE...")
        c.scanForPeripherals(withServices: nil, options: [CBCentralManagerScanOptionAllowDuplicatesKey: true])
        later(15) { if self.peer == nil { self.finish("Тайм-аут поиска Flow 2 Pro") } }
    }

    func centralManager(_ c: CBCentralManager, didDiscover p: CBPeripheral, advertisementData ad: [String: Any], rssi RSSI: NSNumber) {
        let names = [ad[CBAdvertisementDataLocalNameKey] as? String, p.name].compactMap { $0 }
        let hit = names.contains {
            let n = $0.lowercased().filter { $0.isLetter || $0.isNumber }
            return n.hasPrefix("flow2pro") || n.hasPrefix("insta360flow2pro")
        }
        guard hit else { return }
        log("Найден Flow 2 Pro (\(RSSI) dBm)")
        connect(c, p)
    }

    func connect(_ c: CBCentralManager, _ p: CBPeripheral) {
        if c.isScanning { c.stopScan() }
        peer = p
        p.delegate = self
        c.connect(p)
        later(15) { if !self.live { self.finish("Тайм-аут подключения") } }
    }

    func centralManager(_ c: CBCentralManager, didConnect p: CBPeripheral) {
        p.discoverServices([service])
    }

    func centralManager(_ c: CBCentralManager, didDisconnectPeripheral p: CBPeripheral, error: Error?) {
        finish("Разрыв связи: \(error?.localizedDescription ?? "ok")")
    }

    func peripheral(_ p: CBPeripheral, didDiscoverServices error: Error?) {
        guard let s = p.services?.first(where: { $0.uuid == service }) else {
            finish("Нет сервиса 3366"); return
        }
        p.discoverCharacteristics([ptz], for: s)
    }

    func peripheral(_ p: CBPeripheral, didDiscoverCharacteristicsFor s: CBService, error: Error?) {
        guard let ch = s.characteristics?.first(where: { $0.uuid == ptz }) else {
            finish("Нет характеристики 2726"); return
        }
        channel = ch
        writeMode = ch.properties.contains(.writeWithoutResponse) ? .withoutResponse : .withResponse
        p.setNotifyValue(true, for: ch)
    }

    func peripheral(_ p: CBPeripheral, didUpdateNotificationStateFor ch: CBCharacteristic, error: Error?) {
        guard error == nil, ch.isNotifying else { finish("Подписка не удалась"); return }
        later(0.25) {
            self.send(Wire.hello(0))
            self.later(0.25) {
                self.send(Wire.hello(1))
                self.second = true
                self.startIfReady()
            }
        }
    }

    func send(_ data: Data) {
        guard let p = peer, p.state == .connected, let ch = channel, ch.isNotifying else { return }
        if pending.count > 10 { return }
        pending.append(data)
        drain()
    }

    func drain() {
        guard !writing, let p = peer, let ch = channel, !pending.isEmpty else { return }
        if writeMode == .withoutResponse && !p.canSendWriteWithoutResponse { return }
        let d = pending.removeFirst()
        writing = writeMode == .withResponse
        p.writeValue(d, for: ch, type: writeMode)
        if !pending.isEmpty && !writing { later(0.02) { self.drain() } }
    }

    func peripheralIsReady(toSendWriteWithoutResponse p: CBPeripheral) { drain() }
    func peripheral(_ p: CBPeripheral, didWriteValueFor ch: CBCharacteristic, error: Error?) {
        writing = false; drain()
    }

    func startIfReady() {
        guard second, ack, !live else { return }
        live = true
        started = now
        log("Связь установлена! Запуск опроса 10 Гц и тестовой программы...")
        let g = generation
        timer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
            guard let self = self, self.generation == g else { return }
            self.tick()
        }
        later(1.8) { self.runScenario() }
    }

    func tick() {
        guard live else { return }
        if lastStatus > 0 && now - lastStatus > 4 { finish("Потеря статуса 52"); return }
        let k = tickCount
        tickCount += 1
        if k % 10 == 0 { send(Wire.pulse()) }
        if k % 3 == 0 { send(Wire.packet(52)) }
        send(Wire.packet(97, 1))
    }

    func peripheral(_ p: CBPeripheral, didUpdateValueFor ch: CBCharacteristic, error: Error?) {
        guard let data = ch.value else { return }
        let b = Array(data)
        guard Wire.valid(b) else { return }
        if b[1] == 48 && (b[2] == 128 || b[2] == 131) {
            ack = true; startIfReady(); return
        }
        guard live else { return }
        if Wire.isStatus(b) {
            lastStatus = now
            let first = initialMode == nil
            if initialMode == nil { initialMode = b[5] }
            let changed = first || b[5] != currentMode || b[6] != lastB6 || b[7] != lastB7
            currentMode = b[5]
            lastB6 = b[6]
            lastB7 = b[7]
            mounted = (b[6] & 8) != 0
            landscape = (b[7] & 4) != 0
            if changed {
                log(String(format: "STATUS mode=%d orient=%@ mounted=%d b6=0x%02X b7=0x%02X (YL=%d PL=%d prot=%d)",
                           b[5], landscape ? "Альбом" : "Портрет", mounted ? 1 : 0, b[6], b[7],
                           (b[6] & 1) != 0 ? 1 : 0, (b[7] & 2) != 0 ? 1 : 0, (b[6] & 2) != 0 ? 1 : 0))
            }
        } else if b[1] == 97, b[2] == 128, b[3] == 12 {
            var deg = [Double]()
            for off in [4, 8, 12] {
                var bits: UInt32 = 0
                for i in 0..<4 { bits |= UInt32(b[off + i]) << (8 * i) }
                deg.append(Double(Float(bitPattern: bits)) * 180.0 / .pi)
            }
            roll = deg[0]; pitch = deg[1]; yaw = deg[2]
            angleCount += 1
        } else if b[1] != 52 && b[1] != 97 && b[1] != 176 {
            log("RX OTHER cmd=\(b[1]) frame=\(b[2]) len=\(b[3]) hex=\(Wire.hex(data))")
        } else if b[1] == 97 && b[2] != 128 {
            log("RX 97-OTHER frame=\(b[2]) len=\(b[3]) hex=\(Wire.hex(data))")
        }
    }

    // --- Test scenario ---
    enum Phase {
        case setMode(UInt8)
        case toggleOrient
        case center
        case sweep(axis: String, modeLabel: String, targets: [Double])
        case done
    }
    private var queue = [Phase]()
    private var curTargets = [Double]()
    private var curAxis = ""
    private var curModeLabel = ""

    func runScenario() {
        guard mounted else { finish("Телефон не установлен!"); return }
        queue = [
            // 1. Check modes 2 and 3
            .setMode(2),
            .setMode(3),
            .setMode(4),
            .center,
            // 2. Roll beyond 90 in Portrait
            .sweep(axis: "roll", modeLabel: "FPV-Port", targets: [45, 90, 100, 110, 120, 130, 140, 150, 160, 170, 180]),
            .center,
            .sweep(axis: "roll", modeLabel: "FPV-Port", targets: [-45, -90, -100, -110, -120, -130, -140, -150, -160, -170, -180]),
            .center,
            // 3. Switch to Landscape and check Pitch limits + Roll 90
            .toggleOrient,
            .center,
            .sweep(axis: "pitch", modeLabel: "FPV-Land", targets: [20, 21, 22, 23, 24, 25, 26]),
            .center,
            .sweep(axis: "pitch", modeLabel: "FPV-Land", targets: [-20, -35, -36, -37, -38, -39, -40, -41, -42, -43, -44, -45]),
            .center,
            .sweep(axis: "roll", modeLabel: "FPV-Land", targets: [45, 90, -45, -90]),
            .center,
            // 4. Restore Portrait & Follow mode
            .toggleOrient,
            .center,
            .setMode(1),
            .done
        ]
        nextPhase()
    }

    func nextPhase() {
        guard !done, !queue.isEmpty else { return }
        let p = queue.removeFirst()
        switch p {
        case .setMode(let m):
            log("--- PHASE: Set mode \(m) ---")
            send(Wire.packet(65, 1, [m]))
            later(1.2) { self.nextPhase() }
        case .toggleOrient:
            log("--- PHASE: Toggle orientation (cmd 59) ---")
            send(Wire.packet(59, 1))
            later(3.0) { self.nextPhase() }
        case .center:
            log("--- PHASE: Center & RC STOP ---")
            send(Wire.rc(0))
            send(Wire.packet(54))
            later(1.8) { self.nextPhase() }
        case .sweep(let axis, let modeLabel, let targets):
            log("--- PHASE: Sweep \(axis) in \(modeLabel) ---")
            curAxis = axis
            curModeLabel = modeLabel
            curTargets = targets
            stepSweep()
        case .done:
            finish("Все проверки успешно завершены")
        }
    }

    func stepSweep() {
        guard !done else { return }
        if (lastB6 & 2) != 0 {
            log("ABORT SWEEP: сработал флаг защиты b6=0x\(String(format: "%02X", lastB6))")
            send(Wire.rc(0))
            later(1.0) { self.nextPhase() }
            return
        }
        guard !curTargets.isEmpty else {
            send(Wire.rc(0))
            later(0.8) { self.nextPhase() }
            return
        }
        let target = curTargets.removeFirst()
        let cmdData = curAxis == "roll" ? Wire.rc(1, target, 0, 0) : Wire.rc(1, 0, target, 0)
        send(cmdData)
        let wait = abs(target) == 20 || abs(target) == 45 ? 2.2 : 1.3
        later(wait) {
            let measured = self.curAxis == "roll" ? self.roll : self.pitch
            let yl = (self.lastB6 & 1) != 0 ? 1 : 0
            let pl = (self.lastB7 & 2) != 0 ? 1 : 0
            let prot = (self.lastB6 & 2) != 0 ? 1 : 0
            self.log(String(format: "STEP %@ %@ target=%6.1f° -> read R=%6.2f° P=%6.2f° Y=%6.2f° | orient=%@ YL=%d PL=%d prot=%d b6=0x%02X b7=0x%02X",
                            self.curModeLabel, self.curAxis, target, self.roll, self.pitch, self.yaw,
                            self.landscape ? "Альбом" : "Портрет", yl, pl, prot, self.lastB6, self.lastB7))
            let hitLimit = (self.curAxis == "pitch" && pl == 1) || prot == 1 || abs(measured - target) > 2.5
            if hitLimit {
                self.log("LIMIT REACHED on \(self.curAxis) at target=\(target)° (read=\(String(format: "%.2f", measured))°, PL=\(pl), prot=\(prot))")
                self.send(Wire.rc(0))
                self.later(1.0) { self.nextPhase() }
            } else {
                self.stepSweep()
            }
        }
    }
}

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let probe = Probe()
probe.start()
app.run()
