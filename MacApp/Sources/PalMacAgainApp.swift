import AppKit
import SwiftUI
import UniformTypeIdentifiers

enum MuseAppVersion {
    static var pairingFirmware: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0"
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

    @Published var isInCall = false
    @Published var isMuted = false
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
    @Published var pairingLogs: [String] = []
    @Published var sdkTokenInput = ""
    @Published var hasStoredToken: Bool
    @Published var isPaired: Bool
    @Published var pairedUsername: String?
    @Published var statusBadge: String
    @Published var lastDroppedFile: String?
    @Published var lastSavedDownloadURL: URL?

    let identity: DeviceIdentity
    let credentials = CredentialStore()
    let pairing: PairingCoordinator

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

        let store = DeviceIdentityStore(
            defaults: defaults,
            backupFileURL: DeviceIdentityStore.defaultBackupURL(),
            loadKeychainData: { CredentialStore().loadDeviceIdentityData() },
            saveKeychainData: { try CredentialStore().saveDeviceIdentityData($0) }
        )
        let loadedIdentity = store.loadOrCreate()
        self.identity = loadedIdentity
        self.pairing = PairingCoordinator(identity: loadedIdentity, credentials: credentials)
        self.pairingState = pairing.state

        let savedToken = credentials.loadSDKToken()
        self.hasStoredToken = (savedToken?.isEmpty == false)
        let savedCreds = credentials.loadDeviceCredentials()
        self.isPaired = (savedCreds != nil)
        self.pairedUsername = savedCreds?.username
        self.statusBadge = Self.badgeText(pairing: pairing.state, isInCall: false, isPaired: savedCreds != nil, hasToken: savedToken?.isEmpty == false)

        pairing.onStateChange = { [weak self] newState in
            guard let self else { return }
            self.pairingState = newState
            let creds = self.credentials.loadDeviceCredentials()
            self.isPaired = (creds != nil)
            self.pairedUsername = creds?.username
            self.statusBadge = Self.badgeText(
                pairing: newState,
                isInCall: self.isInCall,
                isPaired: self.isPaired,
                hasToken: self.hasStoredToken
            )
        }
        pairing.onLog = { [weak self] line in
            guard let self else { return }
            self.pairingLogs.append(line)
            if self.pairingLogs.count > 40 {
                self.pairingLogs.removeFirst(self.pairingLogs.count - 40)
            }
        }
        pairing.onCredentialsStored = { [weak self] creds in
            guard let self else { return }
            self.isPaired = true
            self.pairedUsername = creds.username
        }
    }

    private static func badgeText(
        pairing: PairingCoordinator.State,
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
        default:
            if isPaired { return "Готов" }
            return hasToken ? "Не спарен" : "Нужен токен"
        }
    }

    func saveToken() {
        let trimmed = sdkTokenInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        do {
            try pairing.saveSDKToken(trimmed)
            sdkTokenInput = ""
            hasStoredToken = true
            statusBadge = Self.badgeText(pairing: pairingState, isInCall: isInCall, isPaired: isPaired, hasToken: true)
        } catch {
            pairingLogs.append("Токен отклонён: нужен формат mgst_...")
        }
    }

    func startBluetoothPairing() {
        pairing.start()
    }

    func stopBluetoothPairing() {
        pairing.stop()
    }

    func forgetPairing() {
        try? pairing.forgetPairing()
        isPaired = false
        pairedUsername = nil
        isInCall = false
        statusBadge = Self.badgeText(pairing: pairingState, isInCall: false, isPaired: false, hasToken: hasStoredToken)
    }

    func toggleCall() {
        isInCall.toggle()
        if !isInCall { isMuted = false }
        statusBadge = Self.badgeText(pairing: pairingState, isInCall: isInCall, isPaired: isPaired, hasToken: hasStoredToken)
    }

    func handleDroppedFile(urls: [URL]) {
        guard let first = urls.first else { return }
        lastDroppedFile = first.lastPathComponent
        statusBadge = "Файл: \(first.lastPathComponent)"
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { [weak self] in
            guard let self else { return }
            self.statusBadge = Self.badgeText(pairing: self.pairingState, isInCall: self.isInCall, isPaired: self.isPaired, hasToken: self.hasStoredToken)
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
        setupFloatingPanel()
        updateStatusItem(visible: state.showMenuBarIcon)
        state.onAlwaysOnTopChanged = { [weak self] onTop in
            self?.panel?.level = onTop ? .floating : .normal
        }
        state.onShowMenuBarChanged = { [weak self] visible in
            self?.updateStatusItem(visible: visible)
        }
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
            rootView: CircularCharmView(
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
        if settingsWindow == nil {
            let win = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 420, height: 390),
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

private struct CircularCharmView: View {
    @ObservedObject var state: PalMacState
    let onOpenSettings: () -> Void
    let onToggleMenuBar: () -> Void
    let onHide: () -> Void
    let onQuit: () -> Void

    @State private var isHovered = false
    @State private var isDropTargeted = false

    private let accent = Color(red: 0.00, green: 0.64, blue: 0.72)
    private let stopwatchYellow = Color(red: 0.98, green: 0.76, blue: 0.14)
    private let stopwatchBlue = Color(red: 0.12, green: 0.56, blue: 0.98)

    private var ringColor: Color {
        if isDropTargeted { return .white }
        if state.isInCall { return .green }
        if case .advertising = state.pairingState { return .orange }
        if case .connected = state.pairingState { return .blue }
        if state.isPaired { return accent }
        return .orange
    }

    var body: some View {
        ZStack {
            // Top crown: same dark metallic finish as bezel, with knurled finger ridges
            Button {
                if state.isInCall {
                    state.isMuted.toggle()
                } else {
                    onOpenSettings()
                }
            } label: {
                ZStack {
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: [Color(white: 0.42), Color(white: 0.16), Color(white: 0.28)],
                                startPoint: .leading,
                                endPoint: .trailing
                            )
                        )
                        .frame(width: 32, height: 18)
                        .overlay(
                            // Knurled finger ridges
                            HStack(spacing: 3) {
                                ForEach(0..<7, id: \.self) { _ in
                                    Capsule()
                                        .fill(Color.black.opacity(0.45))
                                        .frame(width: 1.4, height: 11)
                                        .overlay(
                                            Capsule()
                                                .fill(Color.white.opacity(0.22))
                                                .frame(width: 0.7, height: 11)
                                                .offset(x: 0.7)
                                        )
                                }
                            }
                            .offset(y: -1)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .stroke(Color.white.opacity(0.45), lineWidth: 0.9)
                        )
                    if state.isInCall {
                        Image(systemName: state.isMuted ? "mic.slash.fill" : "mic.fill")
                            .font(.system(size: 9, weight: .bold))
                            .foregroundColor(state.isMuted ? .orange : .white)
                            .padding(3)
                            .background(Color.black.opacity(0.55))
                            .clipShape(Circle())
                            .offset(y: -2)
                    }
                }
            }
            .buttonStyle(.plain)
            .offset(y: -104)
            .help(state.isInCall ? (state.isMuted ? "Включить микрофон" : "Выключить микрофон") : "Настройки")

            // Top-left pusher (-42°): Blue button protruding cleanly from the bezel
            Button(action: onOpenSettings) {
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [stopwatchBlue, stopwatchBlue.opacity(0.78)],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                    .frame(width: 32, height: 24)
                    .overlay(
                        Image(systemName: "gearshape.fill")
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundColor(.white)
                            .offset(y: -3)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .stroke(Color.white.opacity(0.55), lineWidth: 1)
                    )
            }
            .buttonStyle(.plain)
            .rotationEffect(.degrees(-42))
            .offset(x: -70, y: -77)
            .help("Настройки и Bluetooth")

            // Top-right pusher (+42°): Yellow button protruding cleanly from the bezel
            Button(action: state.toggleCall) {
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: state.isInCall
                                ? [Color.red, Color.red.opacity(0.78)]
                                : [stopwatchYellow, stopwatchYellow.opacity(0.80)],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                    .frame(width: 32, height: 24)
                    .overlay(
                        Image(systemName: state.isInCall ? "phone.down.fill" : "phone.fill")
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundColor(state.isInCall ? .white : Color.black.opacity(0.82))
                            .offset(y: -3)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .stroke(Color.white.opacity(0.60), lineWidth: 1)
                    )
            }
            .buttonStyle(.plain)
            .rotationEffect(.degrees(42))
            .offset(x: 70, y: -77)
            .help(state.isInCall ? "Завершить разговор" : "Начать разговор")

            // Distinct dark metallic watch bezel + airy translucent interior with accent rings
            ZStack {
                // Airy translucent interior behind the avatar
                Circle()
                    .fill(.ultraThinMaterial)
                    .opacity(0.42)
                    .frame(width: 178, height: 178)
                    .overlay(
                        Circle()
                            .fill(
                                RadialGradient(
                                    colors: [ringColor.opacity(0.16), Color.black.opacity(0.08)],
                                    center: .center,
                                    startRadius: 8,
                                    endRadius: 88
                                )
                            )
                    )

                // Subtle inner precision ring holding the dial look
                Circle()
                    .strokeBorder(Color.white.opacity(0.20), lineWidth: 0.75)
                    .frame(width: 164, height: 164)

                // Accent status ring
                Circle()
                    .strokeBorder(ringColor.opacity(isDropTargeted ? 0.98 : 0.85), lineWidth: isDropTargeted ? 3.2 : 2.0)
                    .frame(width: 176, height: 176)

                // Distinct physical metallic bezel ring
                Circle()
                    .strokeBorder(
                        LinearGradient(
                            colors: [Color(white: 0.42), Color(white: 0.16), Color(white: 0.28)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ),
                        lineWidth: 10
                    )
                    .frame(width: 196, height: 196)
                    .overlay(
                        Circle()
                            .strokeBorder(
                                LinearGradient(
                                    colors: [Color.white.opacity(0.55), Color.white.opacity(0.10)],
                                    startPoint: .top,
                                    endPoint: .bottom
                                ),
                                lineWidth: 1.0
                            )
                    )
                    .overlay(
                        Circle()
                            .strokeBorder(Color.black.opacity(0.45), lineWidth: 0.8)
                            .padding(9.5)
                    )
                    .shadow(color: .black.opacity(0.28), radius: 12, y: 6)

                Image(systemName: isDropTargeted ? "arrow.down.doc.fill" : (state.isInCall ? "waveform" : "sparkles"))
                    .font(.system(size: 46, weight: .light))
                    .foregroundColor(.white.opacity(0.95))
                    .shadow(color: Color.black.opacity(0.40), radius: 6, y: 2)

                if isHovered || isDropTargeted || state.isInCall || !state.isPaired {
                    Text(isDropTargeted ? "Отправить в Muse" : state.statusBadge)
                        .font(.caption2.weight(.semibold))
                        .foregroundColor(.white)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .background(Color.black.opacity(0.48))
                        .clipShape(Capsule())
                        .overlay(
                            Capsule()
                                .stroke(Color.white.opacity(0.28), lineWidth: 0.8)
                        )
                        .offset(y: 54)
                }
            }
            .frame(width: 196, height: 196)
        }
        .offset(y: 8)
        .frame(width: 256, height: 266)
        .onHover { hovering in
            withAnimation(.easeInOut(duration: 0.16)) { isHovered = hovering }
        }
        .onDrop(of: [.fileURL], isTargeted: $isDropTargeted) { providers in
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
            group.notify(queue: .main) {
                state.handleDroppedFile(urls: urls)
            }
            return !providers.isEmpty
        }
        .contextMenu {
            Button(state.isInCall ? "Завершить звонок" : "Начать звонок") {
                state.toggleCall()
            }
            Divider()
            Toggle("Поверх всех окон", isOn: $state.isAlwaysOnTop)
            Button(state.showMenuBarIcon ? "Скрыть иконку из строки меню" : "Показать иконку в строке меню", action: onToggleMenuBar)
            Button("Настройки и Bluetooth…", action: onOpenSettings)
            Divider()
            Button("Скрыть шар", action: onHide)
            Button("Выйти из Pal Mac Again", action: onQuit)
        }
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
                Text("1. SDK-токен (mgst_...)")
                    .font(.subheadline.weight(.medium))
                HStack {
                    SecureField("mgst_...", text: $state.sdkTokenInput)
                        .textFieldStyle(.roundedBorder)
                    Button("Сохранить") { state.saveToken() }
                        .disabled(state.sdkTokenInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
                Text(state.hasStoredToken ? "Токен сохранён в Keychain" : "Введите SDK-токен из gadgets.muse.ai")
                    .font(.caption)
                    .foregroundColor(.secondary)
            }

            Divider()

            VStack(alignment: .leading, spacing: 6) {
                Text("2. Сопряжение по Bluetooth")
                    .font(.subheadline.weight(.medium))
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
                        Button("Удалить пару", role: .destructive) {
                            state.forgetPairing()
                        }
                    }
                }
                Text("Статус BLE: \(state.pairingState.title)")
                    .font(.caption)
                    .foregroundColor(.secondary)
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
        .frame(width: 420, height: 390)
    }
}
