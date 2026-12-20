// Local Bluetooth peripheral only. No Muse runtime and no macOS device credential store.
import Foundation
import Darwin

enum MuseAppVersion {
    static var pairingFirmware = ""
}

final class TransferSink: PairingStorage {
    let session: PhonePair
    let token: String
    let folder: URL
    var saved = false

    init(session: PhonePair, token: String, folder: URL) {
        self.session = session
        self.token = token
        self.folder = folder
    }

    func loadSDKToken() -> String? { token }
    func loadDeviceCredentials() -> DeviceCredentials? { nil }
    func saveSDKToken(_ token: String) throws { throw PhonePair.Failure.invalid }
    func clearPairing() throws { throw PhonePair.Failure.invalid }

    func saveDeviceCredentials(_ credentials: DeviceCredentials) throws {
        guard !saved else { throw PhonePair.Failure.busy }
        let blob = try session.seal(credentials)
        try blob.write(to: folder.appendingPathComponent("result.sealed"), options: .withoutOverwriting)
        saved = true
    }
}

func run() throws {
    let args = CommandLine.arguments
    guard args.count == 4, let id = UUID(uuidString: args[2]),
          let token = readLine(), token.utf8.count == 48 else { throw PhonePair.Failure.invalid }
    let folder = URL(fileURLWithPath: args[3], isDirectory: true)
    let request = try Data(contentsOf: folder.appendingPathComponent("ticket"))
    let session = try PhonePair(request: request, token: token, id: id)
    let identity = session.ticket.identity
    let name = identity.bluetoothName + " · iPhone " + identity.suffix.uppercased()
    MuseAppVersion.pairingFirmware = session.ticket.firmware
    print("Запрос iPhone проверен. \(name) · Pal Again \(session.ticket.firmware)")
    if args[1] == "check" { return }
    guard args[1] == "pair" else { throw PhonePair.Failure.invalid }
    try session.receipt.write(to: folder.appendingPathComponent("expected"), options: .withoutOverwriting)
    let sink = TransferSink(session: session, token: token, folder: folder)
    let coordinator = PairingCoordinator(identity: identity, credentials: sink)
    coordinator.onStateChange = { state in
        switch state {
        case .bluetooth(let status): print("Bluetooth: \(status)")
        case .advertising(let name): print("В Muse откройте Settings → Devices → + и выберите \(name).")
        case .connected: print("Клиент подключился.")
        case .encrypted: print("Защищённый канал установлен.")
        case .provisioning: print("Получена новая привязка.")
        case .paired:
            // Allow the last encrypted notifications to drain before opening Pal Again.
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
                coordinator.stop()
                exit(sink.saved ? 0 : 1)
            }
        case .failed, .needsSDKToken:
            if !sink.saved {
                print("Сопряжение не удалось. Проверьте разрешение Bluetooth и выбранное устройство.")
                coordinator.stop()
                exit(1)
            }
        case .idle: break
        }
    }
    let remaining = 600.0
    DispatchQueue.main.asyncAfter(deadline: .now() + remaining) {
        coordinator.stop()
        print("Окно сопряжения закрыто.")
        exit(1)
    }
    coordinator.start()
    dispatchMain()
}

setbuf(stdout, nil)
do { try run() }
catch {
    print("Запрос недействителен. Проверьте время и совпадение SDK-токенов.")
    exit(1)
}
