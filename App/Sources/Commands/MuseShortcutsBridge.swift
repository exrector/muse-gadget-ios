import Foundation
import UIKit

enum MuseShortcutCallback: Equatable {
    case success(result: String?)
    case cancelled
    case failed(message: String?)
}

/// Builds and reads the documented `shortcuts://x-callback-url` links.
enum MuseShortcutLink {
    static var callbackScheme: String {
        let types = Bundle.main.object(forInfoDictionaryKey: "CFBundleURLTypes") as? [[String: Any]]
        let schemes = types?.first?["CFBundleURLSchemes"] as? [String]
        return schemes?.first ?? "musegadget"
    }
    private static let callbackHost = "shortcut"

    static func runURL(name: String, input: String?, token: String) -> URL? {
        var parts = [
            "name=\(encode(name))",
            "x-success=\(encode(callback("success", token: token)))",
            "x-cancel=\(encode(callback("cancel", token: token)))",
            "x-error=\(encode(callback("error", token: token)))"
        ]
        if let input, !input.isEmpty {
            parts.insert(contentsOf: ["input=text", "text=\(encode(input))"], at: 1)
        }
        return URL(string: "shortcuts://x-callback-url/run-shortcut?" + parts.joined(separator: "&"))
    }

    static func parse(_ url: URL) -> (token: String, callback: MuseShortcutCallback)? {
        guard url.scheme == callbackScheme, url.host == callbackHost,
              let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems,
              let token = items.first(where: { $0.name == "token" })?.value else { return nil }
        let value = { (name: String) in items.first(where: { $0.name == name })?.value }
        switch url.path {
        case "/success": return (token, .success(result: value("result")))
        case "/cancel": return (token, .cancelled)
        case "/error": return (token, .failed(message: value("errorMessage")))
        default: return nil
        }
    }

    private static func callback(_ outcome: String, token: String) -> String {
        "\(callbackScheme)://\(callbackHost)/\(outcome)?token=\(token)"
    }

    private static func encode(_ value: String) -> String {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        return value.addingPercentEncoding(withAllowedCharacters: allowed) ?? ""
    }
}

/// Runs only the Shortcuts the user approved on this device. Main thread only.
final class MuseShortcutsBridge {
    private struct ActiveRun {
        let token: String
        let completion: (CommandResult) -> Void
        let timeout: DispatchWorkItem
        var backgroundTask: UIBackgroundTaskIdentifier
    }

    private struct QueuedRun {
        let name: String
        let input: String?
        let completion: (CommandResult) -> Void
    }

    private static let maxInputBytes = 4 * 1024
    private static let maxResultBytes = 16 * 1024
    private static let maxQueuedRuns = 16

    private let grants: MuseGrantStore
    private let approvals: MuseApprovalCenter
    private var active: ActiveRun?
    private var isAwaitingApproval = false
    private var pendingQueue: [QueuedRun] = []
    private var activeObserver: NSObjectProtocol?
    var waitForCallSpeechPause: ((_ ready: @escaping () -> Void) -> Void)?
    var onShortcutTransitionChanged: ((_ inFlight: Bool) -> Void)?
    var onTrace: ((String) -> Void)?

    init(grants: MuseGrantStore, approvals: MuseApprovalCenter) {
        self.grants = grants
        self.approvals = approvals
        activeObserver = NotificationCenter.default.addObserver(
            forName: UIApplication.didBecomeActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.drainQueueIfNeeded()
        }
    }

    deinit {
        if let activeObserver {
            NotificationCenter.default.removeObserver(activeObserver)
        }
    }

    func run(name rawName: String, input: String?, completion: @escaping (CommandResult) -> Void) {
        let name = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name.count <= 200, name == MuseDisplayText.sanitized(name) else {
            completion(CommandResult(success: false, value: ["error": "invalid_name"]))
            return
        }
        guard (input?.utf8.count ?? 0) <= Self.maxInputBytes else {
            completion(CommandResult(success: false, value: ["error": "input_too_large"]))
            return
        }
        if active != nil || isAwaitingApproval || UIApplication.shared.applicationState != .active {
            guard pendingQueue.count < Self.maxQueuedRuns else {
                onTrace?("busy:\(name)")
                completion(CommandResult(success: false, value: ["error": "busy"]))
                return
            }
            onTrace?("queued:\(name)")
            pendingQueue.append(QueuedRun(name: name, input: input, completion: completion))
            drainQueueIfNeeded()
            return
        }
        execute(name: name, input: input, completion: completion)
    }

    private func execute(name: String, input: String?, completion: @escaping (CommandResult) -> Void) {
        if grants.allowsShortcut(name) {
            onTrace?("approved_cached:\(name)")
            launch(name: name, input: input, waitForSpeech: true, completion: completion)
            return
        }
        isAwaitingApproval = true
        onTrace?("approval_ask:\(name)")
        approvals.ask(
            title: PalL10n.text("Запустить Быструю команду?"),
            message: PalL10n.format("shortcut.approval_format", name)
        ) { [weak self] decision in
            guard let self else { return }
            self.isAwaitingApproval = false
            self.onTrace?("approval_\(decision.errorCode):\(name)")
            guard case .granted = decision else {
                completion(CommandResult(success: false, value: ["error": decision.errorCode]))
                self.scheduleQueueDrain()
                return
            }
            self.grants.allowShortcut(name)
            self.launch(name: name, input: input, waitForSpeech: false, completion: completion)
        }
    }

    private func scheduleQueueDrain() {
        DispatchQueue.main.async { [weak self] in
            self?.drainQueueIfNeeded()
        }
    }

    private func drainQueueIfNeeded() {
        guard active == nil, !isAwaitingApproval, !pendingQueue.isEmpty,
              UIApplication.shared.applicationState == .active else { return }
        let next = pendingQueue.removeFirst()
        execute(name: next.name, input: next.input, completion: next.completion)
    }

    /// Returns true when the URL belonged to the shortcut run in progress.
    @discardableResult
    func handleCallback(_ url: URL) -> Bool {
        guard let parsed = MuseShortcutLink.parse(url), parsed.token == active?.token else { return false }
        switch parsed.callback {
        case .success(let result):
            onTrace?("callback_success")
            var value: [String: Any] = ["started": true, "finished": true]
            if let result {
                value["result"] = String(decoding: result.utf8.prefix(Self.maxResultBytes), as: UTF8.self)
            }
            finish(CommandResult(success: true, value: value))
        case .cancelled:
            onTrace?("callback_cancelled")
            finish(CommandResult(success: false, value: ["error": "shortcut_cancelled"]))
        case .failed:
            onTrace?("callback_failed")
            // Shortcuts' own message can quote user data, so only the code goes back to Muse.
            finish(CommandResult(success: false, value: ["error": "shortcut_failed"]))
        }
        return true
    }

    private func launch(name: String, input: String?, waitForSpeech: Bool, completion: @escaping (CommandResult) -> Void) {
        let token = UUID().uuidString.lowercased()
        guard active == nil, let url = MuseShortcutLink.runURL(name: name, input: input, token: token) else {
            completion(CommandResult(success: false, value: ["error": active == nil ? "invalid_name" : "busy"]))
            return
        }
        let timeout = DispatchWorkItem { [weak self] in
            // The shortcut may still be working; report that honestly rather than a failure.
            self?.onTrace?("launch_timeout:\(name)")
            self?.finish(CommandResult(success: true, value: ["started": true, "finished": false]))
        }
        // Keeps the Muse connection alive long enough to report the result from behind Shortcuts.
        let backgroundTask = UIApplication.shared.beginBackgroundTask(withName: "MuseShortcut") { [weak self] in
            self?.onTrace?("bg_expired:\(name)")
            self?.finish(CommandResult(success: true, value: ["started": true, "finished": false]))
        }
        active = ActiveRun(token: token, completion: completion, timeout: timeout, backgroundTask: backgroundTask)
        DispatchQueue.main.asyncAfter(deadline: .now() + 45, execute: timeout)
        let openShortcut = { [weak self] in
            guard let self, self.active?.token == token else { return }
            self.onTrace?("open_url:\(name)")
            self.onShortcutTransitionChanged?(true)
            UIApplication.shared.open(url, options: [:]) { [weak self] opened in
                if !opened {
                    self?.onTrace?("open_failed:\(name)")
                    self?.finish(CommandResult(success: false, value: ["error": "shortcuts_unavailable"]))
                }
            }
        }
        if waitForSpeech, let waitForCallSpeechPause {
            waitForCallSpeechPause(openShortcut)
        } else {
            openShortcut()
        }
    }

    private func finish(_ result: CommandResult) {
        guard let run = active else { return }
        active = nil
        run.timeout.cancel()
        onShortcutTransitionChanged?(false)
        run.completion(result)
        if run.backgroundTask != .invalid {
            UIApplication.shared.endBackgroundTask(run.backgroundTask)
        }
        scheduleQueueDrain()
    }
}
