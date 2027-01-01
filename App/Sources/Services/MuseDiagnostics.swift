import Combine
import Foundation
import MetricKit
import UIKit

/// Opt-in product telemetry and crash diagnostics for TestFlight and App Store builds. Only short,
/// controlled event names and bounded technical details are accepted. Chat text, transcripts,
/// tokens, account details, gadget names, filenames, photos and audio never enter this service.
final class MuseDiagnostics: NSObject, ObservableObject {
    enum Consent: Int {
        case unknown
        case enabled
        case disabled
    }

    struct Breadcrumb: Codable, Equatable {
        let at: Date
        let event: String
        let detail: String?
    }

    private struct ReportEnvelope: Codable {
        let schemaVersion: Int
        let reportID: UUID
        let sentAt: Date
        let appVersion: String
        let build: String
        let platform: String
        let osVersion: String
        let model: String
        let locale: String
        let testFlight: Bool
        let kind: String
        let reason: String?
        let diagnostic: JSONValue
        let breadcrumbs: [Breadcrumb]
    }

    private struct TelemetryEvent: Codable, Equatable {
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

    private enum JSONValue: Codable {
        case object([String: JSONValue])
        case array([JSONValue])
        case string(String)
        case number(Double)
        case bool(Bool)
        case null

        init(any value: Any) {
            switch value {
            case let value as [String: Any]: self = .object(value.mapValues(JSONValue.init(any:)))
            case let value as [Any]: self = .array(value.map(JSONValue.init(any:)))
            case let value as String: self = .string(String(value.prefix(8_192)))
            case let value as NSNumber:
                self = CFGetTypeID(value) == CFBooleanGetTypeID() ? .bool(value.boolValue) : .number(value.doubleValue)
            default: self = .null
            }
        }

        func encode(to encoder: Encoder) throws {
            var container = encoder.singleValueContainer()
            switch self {
            case .object(let value): try container.encode(value)
            case .array(let value): try container.encode(value)
            case .string(let value): try container.encode(value)
            case .number(let value): try container.encode(value)
            case .bool(let value): try container.encode(value)
            case .null: try container.encodeNil()
            }
        }

        init(from decoder: Decoder) throws {
            let container = try decoder.singleValueContainer()
            if container.decodeNil() { self = .null }
            else if let value = try? container.decode([String: JSONValue].self) { self = .object(value) }
            else if let value = try? container.decode([JSONValue].self) { self = .array(value) }
            else if let value = try? container.decode(Bool.self) { self = .bool(value) }
            else if let value = try? container.decode(Double.self) { self = .number(value) }
            else { self = .string(try container.decode(String.self)) }
        }
    }

    @Published private(set) var consent: Consent
    @Published private(set) var pendingReportCount = 0
    @Published private(set) var lastUploadStatus: String?

    private static let consentKey = "palUsageTelemetryConsentV2"
    private static let installationIDKey = "palUsageTelemetryInstallationID"
    private static let legacyMigrationKey = "palUsageTelemetryLegacyBreadcrumbsV2"
    private static let reportEndpoint = URL(string: "https://pal-again-diagnostics.exrector.workers.dev/v1/reports")!
    private static let telemetryEndpoint = URL(string: "https://pal-again-diagnostics.exrector.workers.dev/v1/events")!
    static let allowedEvents: Set<String> = [
        "app_launch", "app_foreground", "app_background", "diagnostics_consent",
        "gadget_chat", "pairing_state", "runtime_state", "pairing_start", "pairing_stop",
        "permission_request", "permission_result", "command_finish", "chat_send",
        "photo_send", "camera_delivery", "document_send", "voice_record_start", "voice_record_finish",
        "voice_send", "request_finish", "call", "shortcut", "history_sync", "reply_detached",
        "late", "late_reply", "presentation", "chat_pruned", "wake_word", "link"
    ]
    /// A call notes its microphone every 5 s, so 100 steps covered barely a minute of one.
    private static let maxBreadcrumbs = 400
    /// The diagnostics backend refuses a report with more than 100 steps (DiagnosticsBackend/src/index.ts).
    private static let maxUploadedBreadcrumbs = 100
    private static let maxTelemetryEvents = 1_000
    private static let maxTelemetryBatch = 100
    private static let telemetryUploadDelay: TimeInterval = 60
    private static let maxDiagnosticBytes = 192 * 1024
    private let queue = DispatchQueue(label: "com.exrector.palagain.diagnostics", qos: .utility)
    private let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys]
        return encoder
    }()
    private let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }()
    private var breadcrumbs: [Breadcrumb] = []
    private var telemetryEvents: [TelemetryEvent] = []
    private var isUploading = false
    private var isTelemetryUploading = false
    private var telemetryUploadScheduled = false
    private var observers: [NSObjectProtocol] = []
    private let installationID: UUID
    private let sessionID = UUID()

    var sharingEnabled: Bool { consent == .enabled }
    var shouldAskForConsent: Bool { consent == .unknown }
    let isTestFlight: Bool

    override init() {
        isTestFlight = MuseAppVersion.isTestFlight
        consent = Consent(rawValue: UserDefaults.standard.integer(forKey: Self.consentKey)) ?? .unknown
        installationID = Self.loadOrCreateInstallationID()
        super.init()
        prepareStorage()
        loadBreadcrumbs()
        loadTelemetryEvents()
        MXMetricManager.shared.add(self)
        let center = NotificationCenter.default
        observers = [
            center.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
                self?.record("app_foreground")
                self?.uploadPending()
                self?.uploadTelemetry()
            },
            center.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { [weak self] _ in
                self?.record("app_background")
                self?.uploadTelemetry()
            }
        ]
        record("app_launch", detail: isTestFlight ? "testflight" : "direct")
        refreshPendingCount()
        uploadPending()
        uploadTelemetry()
    }

    deinit {
        observers.forEach(NotificationCenter.default.removeObserver)
    }

    /// Call before letting go of this object. MetricKit removes a subscriber a moment later on
    /// its own queue, so doing it in deinit leaves it touching an object that is already gone.
    func stop() {
        MXMetricManager.shared.remove(self)
        observers.forEach(NotificationCenter.default.removeObserver)
        observers = []
    }

    func setSharingEnabled(_ enabled: Bool) {
        consent = enabled ? .enabled : .disabled
        UserDefaults.standard.set(consent.rawValue, forKey: Self.consentKey)
        record("diagnostics_consent", detail: enabled ? "enabled" : "disabled")
        queue.async { [weak self] in
            guard let self else { return }
            if enabled {
                migrateLegacyBreadcrumbsLocked()
                uploadPendingLocked()
                uploadTelemetryLocked()
            } else {
                telemetryEvents.removeAll()
                persistTelemetryEvents()
                pendingFiles.forEach { try? FileManager.default.removeItem(at: $0) }
                refreshPendingCountLocked()
            }
        }
    }

    func record(_ event: String, detail: String? = nil) {
        let safeEvent = Self.safe(event, limit: 64)
        guard Self.allowedEvents.contains(safeEvent) else { return }
        let safeDetail = detail.map { Self.safe($0, limit: 160) }
        MuseCallProfiler.shared.event(cat: "diag", name: safeEvent, detail: safeDetail)
        queue.async { [weak self] in
            guard let self else { return }
            let now = Date()
            breadcrumbs.append(Breadcrumb(at: now, event: safeEvent, detail: safeDetail))
            if breadcrumbs.count > Self.maxBreadcrumbs {
                breadcrumbs.removeFirst(breadcrumbs.count - Self.maxBreadcrumbs)
            }
            persistBreadcrumbs()
            guard consent == .enabled else { return }
            guard Self.shouldUploadTelemetry(event: safeEvent, detail: safeDetail) else { return }
            appendTelemetryLocked(TelemetryEvent(id: UUID(), at: now, event: safeEvent, detail: safeDetail))
            if telemetryEvents.count >= Self.maxTelemetryBatch {
                uploadTelemetryLocked()
            } else {
                scheduleTelemetryUploadLocked()
            }
        }
    }

    static func shouldUploadTelemetry(event: String, detail: String?) -> Bool {
        if event == "camera_delivery" || event == "link" { return false }
        if event == "runtime_state", let detail {
            // Keep registered and all failure/retry states; drop normal intermediate churn.
            if detail == "fetchingVM" || detail == "connecting" || detail == "handshaking" || detail == "registering" {
                return false
            }
        }
        if event == "call", let detail {
            // Raw streaming transcription deltas stay in local breadcrumbs, not D1.
            if detail.hasPrefix("event=conversation.item.input_audio_transcription.") {
                return false
            }
        }
        return true
    }

    func sendCurrentSnapshot() {
        queue.async { [weak self] in
            guard let self else { return }
            persistReport(kind: "manual", reason: "user_requested", diagnostic: .object(["snapshot": .bool(true)]))
            uploadPendingLocked()
            uploadTelemetryLocked()
        }
    }

    func uploadPending() {
        queue.async { [weak self] in self?.uploadPendingLocked() }
    }

    func uploadTelemetry() {
        queue.async { [weak self] in self?.uploadTelemetryLocked() }
    }

    private func persistDiagnosticPayload(_ payload: MXDiagnosticPayload) {
        guard consent == .enabled else { return }
        let raw = payload.jsonRepresentation()
        let diagnostic: JSONValue
        if raw.count <= Self.maxDiagnosticBytes,
           let object = try? JSONSerialization.jsonObject(with: raw) {
            diagnostic = JSONValue(any: object)
        } else {
            diagnostic = .object([
                "truncated": .bool(true),
                "originalBytes": .number(Double(raw.count))
            ])
        }
        if !(payload.crashDiagnostics ?? []).isEmpty {
            persistReport(kind: "metrickit_crash", reason: "MetricKit crash diagnostic", diagnostic: diagnostic)
        }
        if !(payload.hangDiagnostics ?? []).isEmpty {
            persistReport(kind: "metrickit_hang", reason: "MetricKit hang diagnostic", diagnostic: diagnostic)
        }
    }

    private func persistReport(kind: String, reason: String?, diagnostic: JSONValue) {
        let report = ReportEnvelope(
            schemaVersion: 1,
            reportID: UUID(),
            sentAt: Date(),
            appVersion: MuseAppVersion.current,
            build: Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "0",
            platform: UIDevice.current.userInterfaceIdiom == .pad ? "ipados" : "ios",
            osVersion: UIDevice.current.systemVersion,
            model: MuseHapticRoute.machineIdentifier,
            locale: Locale.current.identifier,
            testFlight: isTestFlight,
            kind: kind,
            reason: reason,
            diagnostic: diagnostic,
            breadcrumbs: Array(breadcrumbs.suffix(Self.maxUploadedBreadcrumbs))
        )
        guard let data = try? encoder.encode(report) else { return }
        let url = pendingDirectory.appendingPathComponent("\(report.reportID.uuidString.lowercased()).json")
        try? data.write(to: url, options: .atomic)
        refreshPendingCountLocked()
    }

    private func uploadPendingLocked() {
        guard consent == .enabled, !isUploading else { return }
        guard let file = pendingFiles.first else {
            publishStatus(nil)
            return
        }
        guard let data = try? Data(contentsOf: file) else {
            try? FileManager.default.removeItem(at: file)
            refreshPendingCountLocked()
            uploadPendingLocked()
            return
        }
        isUploading = true
        var request = URLRequest(url: Self.reportEndpoint)
        request.httpMethod = "POST"
        request.httpBody = data
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.timeoutInterval = 20
        let configuration = URLSessionConfiguration.ephemeral
        configuration.waitsForConnectivity = false
        URLSession(configuration: configuration).dataTask(with: request) { [weak self] _, response, error in
            guard let self else { return }
            self.queue.async {
                self.isUploading = false
                let status = (response as? HTTPURLResponse)?.statusCode
                if error == nil, let status, (200..<300).contains(status) {
                    try? FileManager.default.removeItem(at: file)
                    self.publishStatus("sent")
                    self.refreshPendingCountLocked()
                    self.uploadPendingLocked()
                } else {
                    self.publishStatus(status.map { "HTTP \($0)" } ?? "offline")
                }
            }
        }.resume()
    }

    private func appendTelemetryLocked(_ event: TelemetryEvent) {
        telemetryEvents.append(event)
        if telemetryEvents.count > Self.maxTelemetryEvents {
            telemetryEvents.removeFirst(telemetryEvents.count - Self.maxTelemetryEvents)
        }
        persistTelemetryEvents()
        refreshPendingCountLocked()
    }

    private func migrateLegacyBreadcrumbsLocked() {
        guard !UserDefaults.standard.bool(forKey: Self.legacyMigrationKey) else { return }
        for breadcrumb in breadcrumbs.suffix(Self.maxUploadedBreadcrumbs)
        where breadcrumb.event != "diagnostics_consent" && Self.allowedEvents.contains(breadcrumb.event) {
            appendTelemetryLocked(TelemetryEvent(
                id: UUID(),
                at: breadcrumb.at,
                event: breadcrumb.event,
                detail: breadcrumb.detail
            ))
        }
        UserDefaults.standard.set(true, forKey: Self.legacyMigrationKey)
    }

    private func scheduleTelemetryUploadLocked() {
        guard !telemetryUploadScheduled else { return }
        telemetryUploadScheduled = true
        queue.asyncAfter(deadline: .now() + Self.telemetryUploadDelay) { [weak self] in
            guard let self else { return }
            telemetryUploadScheduled = false
            uploadTelemetryLocked()
        }
    }

    private func uploadTelemetryLocked() {
        guard consent == .enabled, !isTelemetryUploading, !telemetryEvents.isEmpty else { return }
        let events = Array(telemetryEvents.prefix(Self.maxTelemetryBatch))
        let batch = TelemetryBatch(
            schemaVersion: 1,
            batchID: UUID(),
            installationID: installationID,
            sessionID: sessionID,
            sentAt: Date(),
            appVersion: MuseAppVersion.current,
            build: Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "0",
            platform: UIDevice.current.userInterfaceIdiom == .pad ? "ipados" : "ios",
            osVersion: UIDevice.current.systemVersion,
            model: MuseHapticRoute.machineIdentifier,
            locale: Locale.current.identifier,
            testFlight: isTestFlight,
            events: events
        )
        guard let data = try? encoder.encode(batch) else { return }
        isTelemetryUploading = true
        var request = URLRequest(url: Self.telemetryEndpoint)
        request.httpMethod = "POST"
        request.httpBody = data
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.timeoutInterval = 20
        let configuration = URLSessionConfiguration.ephemeral
        configuration.waitsForConnectivity = false
        let sentIDs = Set(events.map(\.id))
        URLSession(configuration: configuration).dataTask(with: request) { [weak self] _, response, error in
            guard let self else { return }
            self.queue.async {
                self.isTelemetryUploading = false
                let status = (response as? HTTPURLResponse)?.statusCode
                if error == nil, let status, (200..<300).contains(status) {
                    self.telemetryEvents.removeAll { sentIDs.contains($0.id) }
                    self.persistTelemetryEvents()
                    self.publishStatus("sent")
                    self.refreshPendingCountLocked()
                    self.uploadTelemetryLocked()
                } else {
                    self.publishStatus(status.map { "HTTP \($0)" } ?? "offline")
                }
            }
        }.resume()
    }

    private var supportDirectory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("PalAgainDiagnostics", isDirectory: true)
    }

    private var pendingDirectory: URL { supportDirectory.appendingPathComponent("Pending", isDirectory: true) }
    private var breadcrumbsURL: URL { supportDirectory.appendingPathComponent("breadcrumbs.json") }
    private var telemetryEventsURL: URL { supportDirectory.appendingPathComponent("telemetry-events.json") }
    private var pendingFiles: [URL] {
        ((try? FileManager.default.contentsOfDirectory(
            at: pendingDirectory,
            includingPropertiesForKeys: [.creationDateKey],
            options: [.skipsHiddenFiles]
        )) ?? []).filter { $0.pathExtension == "json" }.sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    private func prepareStorage() {
        try? FileManager.default.createDirectory(at: pendingDirectory, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        var directory = supportDirectory
        try? directory.setResourceValues(values)
    }

    private func loadBreadcrumbs() {
        guard let data = try? Data(contentsOf: breadcrumbsURL),
              let decoded = try? decoder.decode([Breadcrumb].self, from: data) else { return }
        breadcrumbs = Array(decoded.suffix(Self.maxBreadcrumbs))
    }

    private func persistBreadcrumbs() {
        guard let data = try? encoder.encode(breadcrumbs) else { return }
        try? data.write(to: breadcrumbsURL, options: .atomic)
    }

    private func loadTelemetryEvents() {
        guard let data = try? Data(contentsOf: telemetryEventsURL),
              let decoded = try? decoder.decode([TelemetryEvent].self, from: data) else { return }
        telemetryEvents = Array(decoded.suffix(Self.maxTelemetryEvents))
    }

    private func persistTelemetryEvents() {
        guard let data = try? encoder.encode(telemetryEvents) else { return }
        try? data.write(to: telemetryEventsURL, options: .atomic)
    }

    private func refreshPendingCount() { queue.async { [weak self] in self?.refreshPendingCountLocked() } }
    private func refreshPendingCountLocked() {
        let count = pendingFiles.count + telemetryEvents.count
        DispatchQueue.main.async { [weak self] in self?.pendingReportCount = count }
    }

    private func publishStatus(_ status: String?) {
        DispatchQueue.main.async { [weak self] in self?.lastUploadStatus = status }
    }

    /// The name of an enum case without its associated values, so a state such as
    /// `advertising("MuseGadgetA1B2C3")` or `failed("…")` is logged as `advertising` or `failed`.
    static func label(_ value: Any) -> String {
        let text = String(describing: value)
        return String(text.prefix { $0 != "(" })
    }

    static func runtimeFailureDetail(_ reason: MuseRuntimeFailure, willRetry: Bool) -> String {
        "failed:\(reason.rawValue):\(willRetry ? "retry" : "stop")"
    }

    static func voiceRecordingFailureDetail(_ result: CommandResult) -> String {
        if let reason = result.recordingFailure { return "failure:\(reason.rawValue)" }
        switch result.value["error"] as? String {
        case "busy": return "failure:busy"
        case "foreground_required": return "failure:foreground_required"
        case "permission_required": return "failure:permission_required"
        case "unavailable": return "failure:microphone_unavailable"
        case "timeout": return "failure:timeout"
        case "payload_too_large": return "failure:payload_too_large"
        default: return "failure:unknown"
        }
    }

    static func requestFailureDetail(_ error: Error) -> String {
        switch error {
        case MuseRuntimeError.notConnected: return "failure:not_connected"
        case MuseRuntimeError.requestTimedOut: return "failure:timeout"
        case MuseRuntimeError.requestFailed(let status) where (100...599).contains(status):
            return "failure:http_\(status)"
        case MuseRuntimeError.connectionEnded: return "failure:connection_ended"
        case MuseRuntimeError.invalidResponse: return "failure:invalid_response"
        case MuseRuntimeError.payloadTooLarge: return "failure:payload_too_large"
        default: return "failure:unknown"
        }
    }

    private static func loadOrCreateInstallationID() -> UUID {
        if let stored = UserDefaults.standard.string(forKey: installationIDKey),
           let id = UUID(uuidString: stored) {
            return id
        }
        let id = UUID()
        UserDefaults.standard.set(id.uuidString.lowercased(), forKey: installationIDKey)
        return id
    }

    private static func safe(_ value: String, limit: Int) -> String {
        String(value.prefix(limit)).replacingOccurrences(
            of: "[\\u{0000}-\\u{001F}\\u{007F}]",
            with: "",
            options: .regularExpression
        )
    }
}

extension MuseDiagnostics: MXMetricManagerSubscriber {
    func didReceive(_ payloads: [MXDiagnosticPayload]) {
        queue.async { [weak self] in
            guard let self else { return }
            payloads.forEach(persistDiagnosticPayload)
            uploadPendingLocked()
        }
    }
}
