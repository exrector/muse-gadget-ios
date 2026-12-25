import Combine
import Foundation

/// Opt-in анонимная телеметрия использования для Pal Again (macOS).
/// Отправляет только короткие технические события (скин, звонки, команды, ошибки)
/// на тот же Cloudflare Worker, что и iOS-версия. Никогда не отправляет тексты чатов,
/// токены, пути или имена файлов.
final class MacTelemetryService: ObservableObject {
    static let shared = MacTelemetryService()

    private static let enabledKey = "PalMacAgain.telemetryEnabled"
    private static let installationIDKey = "PalMacAgain.telemetryInstallationID"
    private static let endpoint = URL(string: "https://pal-again-diagnostics.exrector.workers.dev/v1/events")!

    static let allowedEvents: Set<String> = [
        "app_launch", "app_foreground", "app_background", "diagnostics_consent",
        "gadget_chat", "pairing_state", "runtime_state", "pairing_start", "pairing_stop",
        "permission_request", "permission_result", "command_finish",
        "call", "shortcut", "wake_word",
        "skin_change", "edge_dock", "file_drop", "file_download", "folder_access", "edition",
    ]

    private struct TelemetryEvent: Codable {
        let id: UUID
        let at: Date
        let event: String
        let detail: String?
    }

    private struct TelemetryBatch: Codable {
        let schemaVersion: Int
        let batchID: UUID
        let installationID: UUID
        let sessionID: UUID
        let sentAt: Date
        let appVersion: String
        let build: String
        let platform: String
        let osVersion: String
        let model: String
        let locale: String
        let testFlight: Bool
        let events: [TelemetryEvent]
    }

    @Published var enabled: Bool {
        didSet {
            UserDefaults.standard.set(enabled, forKey: Self.enabledKey)
            if enabled {
                enqueue(event: "diagnostics_consent", detail: "enabled")
                scheduleUpload(delay: 3.0)
            } else {
                queue.async { [weak self] in
                    self?.buffer.removeAll()
                }
            }
        }
    }

    private let queue = DispatchQueue(label: "com.exrector.palagain.mac.telemetry", qos: .utility)
    private let installationID: UUID
    private let sessionID = UUID()
    private var buffer: [TelemetryEvent] = []
    private var isUploading = false
    private var uploadWorkItem: DispatchWorkItem?

    private let encoder: JSONEncoder = {
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .iso8601
        return enc
    }()

    private init() {
        self.enabled = UserDefaults.standard.bool(forKey: Self.enabledKey)
        if let raw = UserDefaults.standard.string(forKey: Self.installationIDKey),
           let parsed = UUID(uuidString: raw) {
            self.installationID = parsed
        } else {
            let fresh = UUID()
            UserDefaults.standard.set(fresh.uuidString, forKey: Self.installationIDKey)
            self.installationID = fresh
        }
    }

    func record(_ event: String, detail: String? = nil) {
        guard enabled, Self.allowedEvents.contains(event) else { return }
        if event == "runtime_state", let detail {
            if detail == "fetchingVM" || detail == "connecting" || detail == "handshaking" || detail == "registering" {
                return
            }
        }
        enqueue(event: event, detail: detail)
    }

    private func enqueue(event: String, detail: String?) {
        let clipped = detail.map { String($0.prefix(160)) }
        let item = TelemetryEvent(id: UUID(), at: Date(), event: event, detail: clipped)
        queue.async { [weak self] in
            guard let self else { return }
            self.buffer.append(item)
            if self.buffer.count > 500 {
                self.buffer.removeFirst(self.buffer.count - 500)
            }
            if self.buffer.count >= 25 {
                self.uploadNextBatchLocked()
            } else {
                self.scheduleUploadLocked(delay: 45.0)
            }
        }
    }

    func flush() {
        guard enabled else { return }
        queue.async { [weak self] in
            self?.uploadNextBatchLocked()
        }
    }

    private func scheduleUpload(delay: TimeInterval) {
        queue.async { [weak self] in
            self?.scheduleUploadLocked(delay: delay)
        }
    }

    private func scheduleUploadLocked(delay: TimeInterval) {
        guard uploadWorkItem == nil else { return }
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.uploadWorkItem = nil
            self.uploadNextBatchLocked()
        }
        uploadWorkItem = work
        queue.asyncAfter(deadline: .now() + delay, execute: work)
    }

    private func uploadNextBatchLocked() {
        guard !isUploading, !buffer.isEmpty else { return }
        let chunk = Array(buffer.prefix(100))
        isUploading = true

        let v = ProcessInfo.processInfo.operatingSystemVersion
        let osVer = "\(v.majorVersion).\(v.minorVersion).\(v.patchVersion)"
        let appVer = (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String) ?? "1.0"
        let buildVer = (Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String) ?? "1"
        let isTF = Bundle.main.appStoreReceiptURL?.lastPathComponent == "sandboxReceipt"

        let batch = TelemetryBatch(
            schemaVersion: 1,
            batchID: UUID(),
            installationID: installationID,
            sessionID: sessionID,
            sentAt: Date(),
            appVersion: appVer,
            build: buildVer,
            platform: "macos",
            osVersion: osVer,
            model: Self.hardwareModel(),
            locale: Locale.current.identifier,
            testFlight: isTF,
            events: chunk
        )

        guard let body = try? encoder.encode(batch) else {
            isUploading = false
            return
        }

        var req = URLRequest(url: Self.endpoint)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.timeoutInterval = 15
        req.httpBody = body

        URLSession.shared.dataTask(with: req) { [weak self] _, response, _ in
            guard let self else { return }
            let code = (response as? HTTPURLResponse)?.statusCode ?? 0
            self.queue.async {
                self.isUploading = false
                if (200..<300).contains(code) || code == 400 {
                    // Удаляем отправленные события (при 2xx — приняты, при 400 — чтобы не зацикливаться)
                    let ids = Set(chunk.map(\.id))
                    self.buffer.removeAll { ids.contains($0.id) }
                    if !self.buffer.isEmpty {
                        self.scheduleUploadLocked(delay: 5.0)
                    }
                } else {
                    self.scheduleUploadLocked(delay: 120.0)
                }
            }
        }.resume()
    }

    private static func hardwareModel() -> String {
        var size = 0
        sysctlbyname("hw.model", nil, &size, nil, 0)
        guard size > 0 else { return "Mac" }
        var buf = [CChar](repeating: 0, count: size)
        sysctlbyname("hw.model", &buf, &size, nil, 0)
        let str = String(cString: buf)
        return str.isEmpty ? "Mac" : String(str.prefix(64))
    }
}
