import AppKit
import SwiftUI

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
    @Published var isInCall = false
    @Published var isMuted = false
    @Published var alwaysOnTop = true
    @Published var statusText: String
    @Published var sdkTokenInput = ""
    @Published var hasStoredToken: Bool

    let identity: DeviceIdentity
    private let credentials = CredentialStore()

    init() {
        let store = DeviceIdentityStore(
            defaults: .standard,
            backupFileURL: DeviceIdentityStore.defaultBackupURL(),
            loadKeychainData: { CredentialStore().loadDeviceIdentityData() },
            saveKeychainData: { try CredentialStore().saveDeviceIdentityData($0) }
        )
        let loaded = store.loadOrCreate()
        self.identity = loaded
        let savedToken = credentials.loadSDKToken()
        self.hasStoredToken = (savedToken?.isEmpty == false)
        self.statusText = (savedToken?.isEmpty == false)
            ? "Готов · MG-mac (\(loaded.suffix.uppercased()))"
            : "Нужен SDK-токен"
    }

    func toggleCall() {
        isInCall.toggle()
        if !isInCall { isMuted = false }
        statusText = isInCall ? "Разговор с Muse…" : (hasStoredToken ? "Готов · MG-mac" : "Нужен SDK-токен")
    }

    func saveToken() {
        let trimmed = sdkTokenInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        try? credentials.saveSDKToken(trimmed)
        sdkTokenInput = ""
        hasStoredToken = true
        statusText = "Токен сохранён · MG-mac"
    }
}

final class FloatingGadgetPanel: NSPanel {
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
        hasShadow = true
        isMovableByWindowBackground = true
        hidesOnDeactivate = false
    }

    override var canBecomeKey: Bool { true }
}

final class PalMacAppDelegate: NSObject, NSApplicationDelegate {
    private let state = PalMacState()
    private var panel: FloatingGadgetPanel?
    private var settingsWindow: NSWindow?
    private var statusItem: NSStatusItem?

    func applicationDidFinishLaunching(_ notification: Notification) {
        setupStatusItem()
        setupFloatingPanel()
    }

    private func setupStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let button = item.button {
            button.image = NSImage(systemSymbolName: "waveform.circle.fill", accessibilityDescription: "Pal Mac Again")
        }
        let menu = NSMenu()
        menu.addItem(withTitle: "Показать / скрыть окно", action: #selector(togglePanel), keyEquivalent: "p")
        menu.addItem(withTitle: "Поверх всех окон", action: #selector(toggleAlwaysOnTop), keyEquivalent: "")
        menu.addItem(.separator())
        menu.addItem(withTitle: "Настройки и токен…", action: #selector(openSettings), keyEquivalent: ",")
        menu.addItem(.separator())
        menu.addItem(withTitle: "Выйти из Pal Mac Again", action: #selector(quitApp), keyEquivalent: "q")
        item.menu = menu
        statusItem = item
    }

    private func setupFloatingPanel() {
        let size = NSSize(width: 196, height: 236)
        let visible = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1200, height: 800)
        let origin = NSPoint(x: visible.maxX - size.width - 24, y: visible.minY + 24)
        let rect = NSRect(origin: origin, size: size)

        let panel = FloatingGadgetPanel(contentRect: rect)
        panel.contentView = NSHostingView(
            rootView: FloatingGadgetView(
                state: state,
                onOpenSettings: { [weak self] in self?.openSettings() },
                onHide: { [weak panel] in panel?.orderOut(nil) }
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
        state.alwaysOnTop.toggle()
        panel?.level = state.alwaysOnTop ? .floating : .normal
        sender.state = state.alwaysOnTop ? .on : .off
    }

    @objc private func openSettings() {
        if settingsWindow == nil {
            let win = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 380, height: 240),
                styleMask: [.titled, .closable],
                backing: .buffered,
                defer: false
            )
            win.title = "Pal Mac Again — Настройки"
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

private struct FloatingGadgetView: View {
    @ObservedObject var state: PalMacState
    let onOpenSettings: () -> Void
    let onHide: () -> Void

    private let accent = Color(red: 0.00, green: 0.64, blue: 0.72)

    var body: some View {
        VStack(spacing: 12) {
            HStack {
                Circle()
                    .fill(state.isInCall ? Color.green : (state.hasStoredToken ? accent : Color.orange))
                    .frame(width: 8, height: 8)
                Text("Pal Mac")
                    .font(.caption.weight(.semibold))
                    .foregroundColor(.secondary)
                Spacer()
                Button(action: onOpenSettings) {
                    Image(systemName: "gearshape")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
                .buttonStyle(.plain)
                Button(action: onHide) {
                    Image(systemName: "xmark")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
                .buttonStyle(.plain)
            }

            ZStack {
                Circle()
                    .fill(
                        LinearGradient(
                            colors: [accent.opacity(0.25), accent.opacity(0.08)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .frame(width: 96, height: 96)
                    .overlay(
                        Circle()
                            .stroke(state.isInCall ? Color.green : accent.opacity(0.6), lineWidth: state.isInCall ? 2.5 : 1.5)
                    )

                Image(systemName: state.isInCall ? "waveform" : "sparkles")
                    .font(.system(size: 34, weight: .medium))
                    .foregroundColor(state.isInCall ? .green : accent)
            }

            Text(state.statusText)
                .font(.caption2)
                .foregroundColor(.secondary)
                .lineLimit(1)

            HStack(spacing: 10) {
                if state.isInCall {
                    Button {
                        state.isMuted.toggle()
                    } label: {
                        Image(systemName: state.isMuted ? "mic.slash.fill" : "mic.fill")
                            .frame(width: 34, height: 34)
                            .background(Color.primary.opacity(0.08))
                            .clipShape(Circle())
                    }
                    .buttonStyle(.plain)
                }

                Button(action: state.toggleCall) {
                    Label(state.isInCall ? "Завершить" : "Спросить", systemImage: state.isInCall ? "phone.down.fill" : "phone.fill")
                        .font(.subheadline.weight(.semibold))
                        .foregroundColor(.white)
                        .frame(maxWidth: .infinity)
                        .frame(height: 34)
                        .background(state.isInCall ? Color.red : accent)
                        .clipShape(Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(14)
        .frame(width: 196, height: 236)
        .background(.ultraThinMaterial)
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .stroke(Color.white.opacity(0.22), lineWidth: 1)
        )
    }
}

private struct MacSettingsView: View {
    @ObservedObject var state: PalMacState

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Идентификатор устройства")
                .font(.headline)
            Text("Node ID: \(state.identity.nodeID) · BLE: MG-mac")
                .font(.caption.monospaced())
                .foregroundColor(.secondary)

            Divider()

            Text("Muse SDK Token")
                .font(.subheadline.weight(.medium))
            SecureField("mgst_...", text: $state.sdkTokenInput)
                .textFieldStyle(.roundedBorder)

            HStack {
                Text(state.hasStoredToken ? "Токен сохранён в Keychain" : "Токен не задан")
                    .font(.caption)
                    .foregroundColor(.secondary)
                Spacer()
                Button("Сохранить") {
                    state.saveToken()
                }
                .disabled(state.sdkTokenInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(18)
        .frame(width: 380, height: 220)
    }
}
