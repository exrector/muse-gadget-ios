import AppKit
import AVFoundation
import CoreBluetooth
import SwiftUI
import UniformTypeIdentifiers

extension DeviceIdentity {
    var displayName: String {
        let name = Host.current().localizedName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return name.isEmpty ? "Pal Mac Again" : name
    }
}

final class MacCommandRegistry: MuseCommandDispatching {
    var commandSpecs: [String: Any] {
        [
            "device.health": [
                "description": "Return macOS gadget health and connection status.",
                "params": [:],
            ]
        ]
    }

    func dispatchCommand(
        name: String,
        arguments: [String: Any],
        timeoutMS: Int?,
        onWorkerFinished: @escaping () -> Void,
        completion: @escaping (_ success: Bool, _ value: [String: Any]) -> Void
    ) {
        defer { onWorkerFinished() }
        switch name {
        case "device.health":
            completion(true, ["status": "ok", "platform": "macos"])
        default:
            completion(false, ["error": "unsupported_command"])
        }
    }
}

@main
struct PalMacAgainEntry {
    static func main() {
        let app = NSApplication.shared
        let delegate = PalMacAppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        app.run()
    }
}

final class PalMacState: ObservableObject {
    private static let showMenuBarKey = "PalMacAgain.showMenuBarIcon"
    private static let alwaysOnTopKey = "PalMacAgain.alwaysOnTop"
    private static let selectedSkinKey = "PalMacAgain.selectedSkin"

    @Published var isInCall = false
    @Published var isMuted = false
    @Published var selectedSkin: PalMacSkin {
        didSet {
            UserDefaults.standard.set(selectedSkin.rawValue, forKey: Self.selectedSkinKey)
        }
    }
    @Published var isAlwaysOnTop: Bool {
        didSet {
            UserDefaults.standard.set(isAlwaysOnTop, forKey: Self.alwaysOnTopKey)
            onAlwaysOnTopChanged?(isAlwaysOnTop)
        }
    }
    @Published var showMenuBarIcon: Bool {
        didSet {
            UserDefaults.standard.set(showMenuBarIcon, forKey: Self.showMenuBarKey)
            onShowMenuBarChanged?(showMenuBarIcon)
        }
    }
    @Published var pairingState: PairingCoordinator.State
    @Published var runtimeState: MuseRuntimeState = .idle
    @Published var pairingLogs: [String] = []
    @Published var sdkTokenInput = ""
    @Published var wifiSSIDInput: String
    @Published var hasStoredToken: Bool
    @Published var isPaired: Bool
    @Published var pairedUsername: String?
    @Published var statusBadge: String
    @Published var avatarImage: NSImage?
    @Published var isSyncingAvatar = false
    @Published var lastDroppedFile: String?
    @Published var lastSavedDownloadURL: URL?
    @Published var micAuthorized = false
    @Published var cameraAuthorized = false
    @Published var bluetoothAuthorized = false
    @Published var downloadsAccessible = false

    private var permissionProbePeripheral: CBPeripheralManager?

    let identity: DeviceIdentity
    let credentials = CredentialStore()
    let pairing: PairingCoordinator
    let commands = MacCommandRegistry()
    let runtime: MuseRuntime

    var onAlwaysOnTopChanged: ((Bool) -> Void)?
    var onShowMenuBarChanged: ((Bool) -> Void)?

    init() {
        let defaults = UserDefaults.standard
        if defaults.object(forKey: Self.showMenuBarKey) == nil {
            defaults.set(true, forKey: Self.showMenuBarKey)
        }
        if defaults.object(forKey: Self.alwaysOnTopKey) == nil {
            defaults.set(true, forKey: Self.alwaysOnTopKey)
        }
        self.showMenuBarIcon = defaults.bool(forKey: Self.showMenuBarKey)
        self.isAlwaysOnTop = defaults.bool(forKey: Self.alwaysOnTopKey)
        let savedSkinRaw = defaults.string(forKey: Self.selectedSkinKey) ?? ""
        self.selectedSkin = PalMacSkin(rawValue: savedSkinRaw) ?? .circuitGlass

        let store = DeviceIdentityStore(
            defaults: defaults,
            backupFileURL: DeviceIdentityStore.defaultBackupURL(),
            loadKeychainData: { CredentialStore().loadDeviceIdentityData() },
            saveKeychainData: { try CredentialStore().saveDeviceIdentityData($0) }
        )
        let loadedIdentity = store.loadOrCreate()
        self.identity = loadedIdentity
        self.pairing = PairingCoordinator(identity: loadedIdentity, credentials: credentials)
        self.runtime = MuseRuntime(identity: loadedIdentity, commands: commands, credentialStore: credentials)
        self.pairingState = pairing.state
        self.wifiSSIDInput = CurrentWiFi.pairingSSID()

        let savedToken = credentials.loadSDKToken()
        self.hasStoredToken = (savedToken?.isEmpty == false)
        let savedCreds = credentials.loadDeviceCredentials()
        self.isPaired = (savedCreds != nil)
        self.pairedUsername = savedCreds?.username
        self.statusBadge = Self.badgeText(pairing: pairing.state, runtime: .idle, isInCall: false, isPaired: savedCreds != nil, hasToken: savedToken?.isEmpty == false)
        refreshPermissionStatuses()

        pairing.onStateChange = { [weak self] newState in
            guard let self else { return }
            self.pairingState = newState
            let creds = self.credentials.loadDeviceCredentials()
            self.isPaired = (creds != nil)
            self.pairedUsername = creds?.username
            self.refreshBadge()
        }
        pairing.onLog = { [weak self] line in
            self?.appendLog("[BLE] " + line)
        }
        pairing.onCredentialsStored = { [weak self] creds in
            guard let self else { return }
            self.isPaired = true
            self.pairedUsername = creds.username
            self.appendLog("[VM] Запуск подключения к Muse VM…")
            self.runtime.start(credentials: creds)
            self.refreshBadge()
        }

        runtime.onStateChange = { [weak self] newState in
            guard let self else { return }
            self.runtimeState = newState
            self.refreshBadge()
            if newState == .registered {
                self.syncAvatarFromVM()
            }
        }
        runtime.onLog = { [weak self] line in
            self?.appendLog("[VM] " + line)
        }
        runtime.onUnpaired = { [weak self] in
            self?.forgetPairing()
        }

        if let savedCreds {
            runtime.start(credentials: savedCreds)
        }
    }

    var isConnectingOrSyncing: Bool {
        if isSyncingAvatar { return true }
        switch runtimeState {
        case .fetchingVM, .connecting, .handshaking, .registering:
            return true
        case .idle, .registered, .failed:
            return false
        }
    }

    private func appendLog(_ line: String) {
        pairingLogs.append(line)
        if pairingLogs.count > 40 {
            pairingLogs.removeFirst(pairingLogs.count - 40)
        }
    }

    private func refreshBadge() {
        statusBadge = Self.badgeText(
            pairing: pairingState,
            runtime: runtimeState,
            isInCall: isInCall,
            isPaired: isPaired,
            hasToken: hasStoredToken
        )
    }

    private static func badgeText(
        pairing: PairingCoordinator.State,
        runtime: MuseRuntimeState,
        isInCall: Bool,
        isPaired: Bool,
        hasToken: Bool
    ) -> String {
        if isInCall { return "В эфире" }
        switch pairing {
        case .advertising: return "Поиск Muse (MG-mac)"
        case .connected: return "BLE подключён"
        case .encrypted: return "Шифрование OK"
        case .provisioning: return "Сохранение пары…"
        case .failed: return "Ошибка Bluetooth"
        default: break
        }
        if isPaired {
            switch runtime {
            case .fetchingVM: return "Поиск VM…"
            case .connecting: return "Подключение…"
            case .handshaking: return "Noise-рукопожатие…"
            case .registering: return "Регистрация…"
            case .registered: return "В сети · Muse"
            case .failed: return "Ошибка связи"
            case .idle: return "Готов"
            }
        }
        return hasToken ? "Не спарен" : "Нужен токен"
    }

    func reconnectRuntime() {
        guard let creds = credentials.loadDeviceCredentials() else { return }
        runtime.start(credentials: creds)
    }

    private func syncAvatarFromVM() {
        guard !isSyncingAvatar else { return }
        isSyncingAvatar = true
        runtime.readVMFile(path: "workspace/pal-again/avatars.json", maxBytes: 64 * 1024) { [weak self] result in
            guard let self else { return }
            if case .success(let data) = result,
               let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let anims = json["animations"] as? [String: Any] {
                let candidatePath = ((anims["idle"] as? [String: Any])?["path"] as? String)
                    ?? ((anims["listening"] as? [String: Any])?["path"] as? String)
                if let candidatePath, candidatePath.lowercased().hasSuffix(".png") || candidatePath.lowercased().hasSuffix(".jpg") || candidatePath.lowercased().hasSuffix(".jpeg") {
                    self.fetchAvatarImage(path: candidatePath)
                    return
                }
            }
            self.fetchAvatarImage(path: "workspace/face.jpg")
        }
    }

    private func fetchAvatarImage(path: String) {
        runtime.readVMFile(path: path, maxBytes: 2 * 1024 * 1024) { [weak self] result in
            guard let self else { return }
            self.isSyncingAvatar = false
            if case .success(let data) = result, let image = NSImage(data: data) {
                self.avatarImage = image
                self.appendLog("[Avatar] Загружен (\(path))")
            }
        }
    }

    func saveToken() {
        let trimmed = sdkTokenInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        do {
            try pairing.saveSDKToken(trimmed)
            sdkTokenInput = ""
            hasStoredToken = true
            refreshBadge()
        } catch {
            appendLog("Токен отклонён: нужен формат mgst_...")
        }
    }

    func startBluetoothPairing() {
        let cleanSSID = wifiSSIDInput.trimmingCharacters(in: .whitespacesAndNewlines)
        if !cleanSSID.isEmpty {
            CurrentWiFi.saveFallbackSSID(cleanSSID)
        }
        pairing.start()
    }

    func pasteTokenFromClipboard() {
        if let text = NSPasteboard.general.string(forType: .string) {
            sdkTokenInput = text.trimmingCharacters(in: .whitespacesAndNewlines)
        }
    }

    func refreshPermissionStatuses() {
        micAuthorized = AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
        cameraAuthorized = AVCaptureDevice.authorizationStatus(for: .video) == .authorized
        bluetoothAuthorized = CBManager.authorization == .allowedAlways
        if let downloads = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first {
            downloadsAccessible = FileManager.default.isWritableFile(atPath: downloads.path)
        }
    }

    func requestSystemPermissions() {
        if AVCaptureDevice.authorizationStatus(for: .audio) == .notDetermined {
            AVCaptureDevice.requestAccess(for: .audio) { [weak self] granted in
                DispatchQueue.main.async {
                    self?.micAuthorized = granted
                    self?.refreshPermissionStatuses()
                }
            }
        }
        if AVCaptureDevice.authorizationStatus(for: .video) == .notDetermined {
            AVCaptureDevice.requestAccess(for: .video) { [weak self] granted in
                DispatchQueue.main.async {
                    self?.cameraAuthorized = granted
                    self?.refreshPermissionStatuses()
                }
            }
        }
        if CBManager.authorization == .notDetermined {
            // Initializing CBPeripheralManager triggers the macOS Bluetooth permission prompt.
            permissionProbePeripheral = CBPeripheralManager(delegate: nil, queue: .main)
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
                self?.refreshPermissionStatuses()
            }
        }
        refreshPermissionStatuses()
    }

    func refreshWiFiSSID() {
        wifiSSIDInput = CurrentWiFi.pairingSSID()
    }

    func stopBluetoothPairing() {
        pairing.stop()
    }

    func forgetPairing() {
        runtime.stop()
        try? pairing.forgetPairing()
        isPaired = false
        pairedUsername = nil
        avatarImage = nil
        isInCall = false
        refreshBadge()
    }

    func toggleCall() {
        isInCall.toggle()
        if !isInCall { isMuted = false }
        refreshBadge()
    }

    func acceptDroppedProviders(_ providers: [NSItemProvider]) -> Bool {
        var urls: [URL] = []
        let group = DispatchGroup()
        for provider in providers {
            if provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
                group.enter()
                provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                    if let data = item as? Data, let url = URL(dataRepresentation: data, relativeTo: nil) {
                        urls.append(url)
                    } else if let url = item as? URL {
                        urls.append(url)
                    }
                    group.leave()
                }
            }
        }
        group.notify(queue: .main) { [weak self] in
            self?.handleDroppedFile(urls: urls)
        }
        return !providers.isEmpty
    }

    func handleDroppedFile(urls: [URL]) {
        guard let first = urls.first else { return }
        lastDroppedFile = first.lastPathComponent
        statusBadge = "Файл: \(first.lastPathComponent)"
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { [weak self] in
            self?.refreshBadge()
        }
    }

    func saveReceivedFileToDownloads(name: String, data: Data) throws -> URL {
        let downloads = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let safeName = (name as NSString).lastPathComponent
        var target = downloads.appendingPathComponent(safeName)
        if FileManager.default.fileExists(atPath: target.path) {
            let stem = target.deletingPathExtension().lastPathComponent
            let ext = target.pathExtension
            let stamp = Int(Date().timeIntervalSince1970)
            target = downloads.appendingPathComponent(ext.isEmpty ? "\(stem)-\(stamp)" : "\(stem)-\(stamp).\(ext)")
        }
        try data.write(to: target, options: .atomic)
        DispatchQueue.main.async { [weak self] in
            self?.lastSavedDownloadURL = target
        }
        return target
    }
}

final class FloatingCharmPanel: NSPanel {
    private static let originXKey = "PalMacAgain.panelOriginX"
    private static let originYKey = "PalMacAgain.panelOriginY"
    private var dragStartMouse: NSPoint?
    private var dragStartOrigin: NSPoint?

    static func savedOrigin(for size: NSSize) -> NSPoint? {
        let defaults = UserDefaults.standard
        guard defaults.object(forKey: originXKey) != nil,
              defaults.object(forKey: originYKey) != nil else { return nil }
        let point = NSPoint(
            x: defaults.double(forKey: originXKey),
            y: defaults.double(forKey: originYKey)
        )
        let rect = NSRect(origin: point, size: size)
        guard NSScreen.screens.contains(where: { $0.visibleFrame.intersects(rect) }) else {
            return nil
        }
        return point
    }

    private func persistOrigin() {
        let defaults = UserDefaults.standard
        defaults.set(Double(frame.origin.x), forKey: Self.originXKey)
        defaults.set(Double(frame.origin.y), forKey: Self.originYKey)
    }

    init(contentRect: NSRect) {
        super.init(
            contentRect: contentRect,
            styleMask: [.nonactivatingPanel, .borderless, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        isFloatingPanel = true
        level = .floating
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        isMovableByWindowBackground = false
        hidesOnDeactivate = false
    }

    override var canBecomeKey: Bool { false }

    override func sendEvent(_ event: NSEvent) {
        switch event.type {
        case .leftMouseDown:
            dragStartMouse = NSEvent.mouseLocation
            dragStartOrigin = frame.origin
            super.sendEvent(event)
        case .leftMouseDragged:
            if let startMouse = dragStartMouse, let startOrigin = dragStartOrigin {
                let current = NSEvent.mouseLocation
                let dx = current.x - startMouse.x
                let dy = current.y - startMouse.y
                if abs(dx) > 2 || abs(dy) > 2 {
                    setFrameOrigin(NSPoint(x: startOrigin.x + dx, y: startOrigin.y + dy))
                    return
                }
            }
            super.sendEvent(event)
        case .leftMouseUp:
            if dragStartMouse != nil {
                persistOrigin()
            }
            dragStartMouse = nil
            dragStartOrigin = nil
            super.sendEvent(event)
        default:
            super.sendEvent(event)
        }
    }
}

final class PalMacAppDelegate: NSObject, NSApplicationDelegate {
    private let state = PalMacState()
    private var panel: FloatingCharmPanel?
    private var settingsWindow: NSWindow?
    private var statusItem: NSStatusItem?

    func applicationDidFinishLaunching(_ notification: Notification) {
        setupEditMenuForShortcuts()
        setupFloatingPanel()
        updateStatusItem(visible: state.showMenuBarIcon)
        state.requestSystemPermissions()
        state.onAlwaysOnTopChanged = { [weak self] onTop in
            self?.panel?.level = onTop ? .floating : .normal
        }
        state.onShowMenuBarChanged = { [weak self] visible in
            self?.updateStatusItem(visible: visible)
        }
    }

    private func setupEditMenuForShortcuts() {
        let mainMenu = NSMenu()
        let appItem = NSMenuItem()
        mainMenu.addItem(appItem)
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "Выйти", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = appMenu

        let editItem = NSMenuItem()
        mainMenu.addItem(editItem)
        let editMenu = NSMenu(title: "Edit")
        editMenu.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        editMenu.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "Z")
        editMenu.addItem(.separator())
        editMenu.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editItem.submenu = editMenu

        NSApp.mainMenu = mainMenu
    }

    private func updateStatusItem(visible: Bool) {
        if !visible {
            if let statusItem {
                NSStatusBar.system.removeStatusItem(statusItem)
                self.statusItem = nil
            }
            return
        }
        guard statusItem == nil else { return }
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let button = item.button {
            button.image = NSImage(systemSymbolName: "circle.inset.filled", accessibilityDescription: "Pal Mac Again")
        }
        let menu = NSMenu()
        menu.addItem(withTitle: "Показать / скрыть шар", action: #selector(togglePanel), keyEquivalent: "p")
        let topItem = NSMenuItem(title: "Поверх всех окон", action: #selector(toggleAlwaysOnTop), keyEquivalent: "")
        topItem.state = state.isAlwaysOnTop ? .on : .off
        menu.addItem(topItem)
        menu.addItem(.separator())
        menu.addItem(withTitle: "Настройки и Bluetooth…", action: #selector(openSettings), keyEquivalent: ",")
        menu.addItem(.separator())
        menu.addItem(withTitle: "Выйти", action: #selector(quitApp), keyEquivalent: "q")
        item.menu = menu
        statusItem = item
    }

    private func setupFloatingPanel() {
        let size = NSSize(width: 256, height: 266)
        let visible = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1200, height: 800)
        let defaultOrigin = NSPoint(x: visible.maxX - size.width - 28, y: visible.minY + 28)
        let origin = FloatingCharmPanel.savedOrigin(for: size) ?? defaultOrigin
        let panel = FloatingCharmPanel(contentRect: NSRect(origin: origin, size: size))
        panel.level = state.isAlwaysOnTop ? .floating : .normal
        panel.contentView = NSHostingView(
            rootView: CharmSkinHostView(
                state: state,
                onOpenSettings: { [weak self] in self?.openSettings() },
                onToggleMenuBar: { [weak self] in self?.state.showMenuBarIcon.toggle() },
                onHide: { [weak panel] in panel?.orderOut(nil) },
                onQuit: { NSApp.terminate(nil) }
            )
        )
        panel.orderFrontRegardless()
        self.panel = panel
    }

    @objc private func togglePanel() {
        guard let panel else { return }
        if panel.isVisible {
            panel.orderOut(nil)
        } else {
            panel.orderFrontRegardless()
        }
    }

    @objc private func toggleAlwaysOnTop(_ sender: NSMenuItem) {
        state.isAlwaysOnTop.toggle()
        sender.state = state.isAlwaysOnTop ? .on : .off
    }

    @objc private func openSettings() {
        state.refreshWiFiSSID()
        state.refreshPermissionStatuses()
        if settingsWindow == nil {
            let win = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 440, height: 590),
                styleMask: [.titled, .closable],
                backing: .buffered,
                defer: false
            )
            win.title = "Pal Mac Again"
            win.center()
            win.isReleasedWhenClosed = false
            win.contentView = NSHostingView(rootView: MacSettingsView(state: state))
            settingsWindow = win
        }
        NSApp.activate(ignoringOtherApps: true)
        settingsWindow?.makeKeyAndOrderFront(nil)
    }

    @objc private func quitApp() {
        NSApp.terminate(nil)
    }
}

private struct MacSettingsView: View {
    @ObservedObject var state: PalMacState

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Pal Mac Again")
                        .font(.headline)
                    Text("Node ID: \(state.identity.nodeID) · BLE: \(state.identity.bluetoothName)")
                        .font(.caption.monospaced())
                        .foregroundColor(.secondary)
                }
                Spacer()
                Text(state.isPaired ? "Спарен" : "Не спарен")
                    .font(.caption.weight(.semibold))
                    .foregroundColor(state.isPaired ? .green : .orange)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background((state.isPaired ? Color.green : Color.orange).opacity(0.15))
                    .clipShape(Capsule())
            }

            Divider()

            VStack(alignment: .leading, spacing: 6) {
                Text("Оформление (скин)")
                    .font(.subheadline.weight(.medium))
                HStack(spacing: 8) {
                    ForEach(PalMacSkin.allCases) { skin in
                        let selected = state.selectedSkin == skin
                        Button {
                            withAnimation(.easeInOut(duration: 0.18)) {
                                state.selectedSkin = skin
                            }
                        } label: {
                            VStack(spacing: 5) {
                                Image(systemName: skin.icon)
                                    .font(.system(size: 16, weight: .semibold))
                                Text(skin.title)
                                    .font(.caption2.weight(.medium))
                                    .multilineTextAlignment(.center)
                                    .lineLimit(2)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 8)
                            .padding(.horizontal, 6)
                            .background(selected ? Color.accentColor.opacity(0.16) : Color.primary.opacity(0.05))
                            .foregroundColor(selected ? .accentColor : .primary)
                            .clipShape(RoundedRectangle(cornerRadius: 8))
                            .overlay(
                                RoundedRectangle(cornerRadius: 8)
                                    .stroke(selected ? Color.accentColor : Color.clear, lineWidth: 1.5)
                            )
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            Divider()

            VStack(alignment: .leading, spacing: 6) {
                Text("1. SDK-токен (mgst_...)")
                    .font(.subheadline.weight(.medium))
                HStack {
                    SecureField("mgst_...", text: $state.sdkTokenInput)
                        .textFieldStyle(.roundedBorder)
                    Button("Вставить") { state.pasteTokenFromClipboard() }
                    Button("Сохранить") { state.saveToken() }
                        .disabled(state.sdkTokenInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
                Text(state.hasStoredToken ? "Токен сохранён в Keychain" : "Введите SDK-токен из gadgets.muse.ai")
                    .font(.caption)
                    .foregroundColor(.secondary)
            }

            Divider()

            VStack(alignment: .leading, spacing: 6) {
                Text("2. Wi-Fi сеть и Bluetooth")
                    .font(.subheadline.weight(.medium))
                HStack {
                    TextField("Имя Wi-Fi сети (SSID)", text: $state.wifiSSIDInput)
                        .textFieldStyle(.roundedBorder)
                    Button {
                        state.refreshWiFiSSID()
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                    .help("Определить текущую Wi-Fi сеть")
                }
                Text("Mac уже в сети: если он по кабелю или SSID скрыт, оставьте «Current Wi-Fi».")
                    .font(.caption2)
                    .foregroundColor(.secondary)
                HStack {
                    Button("Открыть окно паринга (MG-mac)") {
                        state.startBluetoothPairing()
                    }
                    .disabled(!state.hasStoredToken)

                    Button("Остановить") {
                        state.stopBluetoothPairing()
                    }

                    Spacer()

                    if state.isPaired {
                        Button("Переподключить") {
                            state.reconnectRuntime()
                        }
                        Button("Удалить пару", role: .destructive) {
                            state.forgetPairing()
                        }
                    }
                }
                Text("BLE: \(state.pairingState.title) · VM: \(state.statusBadge)")
                    .font(.caption)
                    .foregroundColor(.secondary)
            }

            Divider()

            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("3. Системные разрешения macOS")
                        .font(.subheadline.weight(.medium))
                    Spacer()
                    Button("Запросить") {
                        state.requestSystemPermissions()
                    }
                    .controlSize(.small)
                }
                HStack(spacing: 12) {
                    permBadge("Микрофон", ok: state.micAuthorized)
                    permBadge("Камера", ok: state.cameraAuthorized)
                    permBadge("Bluetooth", ok: state.bluetoothAuthorized)
                    permBadge("Загрузки", ok: state.downloadsAccessible)
                }
            }

            Divider()

            HStack {
                Toggle("Поверх всех окон", isOn: $state.isAlwaysOnTop)
                Spacer()
                Toggle("Иконка в строке меню", isOn: $state.showMenuBarIcon)
            }
            .font(.subheadline)

            if !state.pairingLogs.isEmpty {
                ScrollView {
                    VStack(alignment: .leading, spacing: 2) {
                        ForEach(Array(state.pairingLogs.suffix(6).enumerated()), id: \.offset) { _, line in
                            Text(line)
                                .font(.caption2.monospaced())
                                .foregroundColor(.secondary)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(height: 64)
                .padding(6)
                .background(Color.primary.opacity(0.04))
                .clipShape(RoundedRectangle(cornerRadius: 6))
            }
        }
        .padding(18)
        .frame(width: 440, height: 590)
    }

    private func permBadge(_ title: String, ok: Bool) -> some View {
        HStack(spacing: 4) {
            Circle()
                .fill(ok ? Color.green : Color.orange)
                .frame(width: 7, height: 7)
            Text(title)
                .font(.caption2)
                .foregroundColor(.secondary)
        }
    }
}
