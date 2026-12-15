import AppKit
import ApplicationServices
import CoreGraphics
import Foundation

/// Нативный движок управления macOS (Computer Use Engine) для Direct Edition (без App Sandbox).
/// Использует только официальные публичные API Apple:
/// - Accessibility API (`AXIsProcessTrustedWithOptions`, `AXUIElement`)
/// - CoreGraphics (`CGEvent`, `CGPreflightScreenCaptureAccess`)
/// В App Store / Sandbox-сборке все команды `computer.*` заблокированы и не регистрируются.
final class MacComputerUseEngine {
    static let shared = MacComputerUseEngine()
    private static let enabledKey = "PalMacAgain.computerUseEnabled"

    private let lock = NSLock()
    /// Кэш элементов последнего `computer.inspect` (`e1`, `e2`, ...) для точного `computer.action`.
    private var inspectedElements: [String: AXUIElement] = [:]

    private init() {}

    /// Пользовательский тумблер безопасности (по умолчанию выключен до явного согласия в Настройках Direct Edition).
    var isEnabled: Bool {
        get {
            !MacNativeCapabilities.isSandboxed && UserDefaults.standard.bool(forKey: Self.enabledKey)
        }
        set {
            UserDefaults.standard.set(newValue, forKey: Self.enabledKey)
        }
    }

    // MARK: - Permissions (Accessibility + Screen Recording)

    static func isAccessibilityTrusted(prompt: Bool = false) -> Bool {
        let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        let options = [key: prompt] as CFDictionary
        return AXIsProcessTrustedWithOptions(options)
    }

    static func openAccessibilitySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    func statusPayload() -> [String: Any] {
        let sandboxed = MacNativeCapabilities.isSandboxed
        let axTrusted = Self.isAccessibilityTrusted(prompt: false)
        let screenOK = CGPreflightScreenCaptureAccess()
        let front = NSWorkspace.shared.frontmostApplication
        let mouse = NSEvent.mouseLocation
        let mainScreenH = NSScreen.screens.first?.frame.height ?? 900
        let cgMouseY = mainScreenH - mouse.y

        return [
            "edition": sandboxed ? "sandbox" : "direct",
            "supported": !sandboxed,
            "enabled": isEnabled,
            "accessibility_trusted": axTrusted,
            "screen_recording_granted": screenOK,
            "ready": !sandboxed && isEnabled && axTrusted,
            "frontmost_app": front?.localizedName ?? "",
            "frontmost_bundle_id": front?.bundleIdentifier ?? "",
            "cursor": ["x": Int(mouse.x.rounded()), "y": Int(cgMouseY.rounded())],
            "displays": MacNativeCapabilities.displayInfo()
        ]
    }

    private func ensureReady() throws {
        guard !MacNativeCapabilities.isSandboxed else {
            throw Self.err(403, "direct_edition_only: Computer Use requires the non-sandboxed GitHub Direct Edition")
        }
        guard isEnabled else {
            throw Self.err(403, "computer_use_disabled: ask the user to enable Computer Use in Pal Again Settings")
        }
        guard Self.isAccessibilityTrusted(prompt: false) else {
            throw Self.err(403, "accessibility_not_trusted: ask the user to grant Accessibility permission in System Settings -> Privacy & Security -> Accessibility")
        }
    }

    // MARK: - Mouse (CGEvent)

    func moveCursor(x: Double, y: Double) -> Result<[String: Any], Error> {
        do {
            try ensureReady()
            let pt = CGPoint(x: x, y: y)
            guard let ev = CGEvent(mouseEventSource: nil, mouseType: .mouseMoved, mouseCursorPosition: pt, mouseButton: .left) else {
                throw Self.err(500, "cgevent_create_failed")
            }
            ev.post(tap: .cghidEventTap)
            return .success(["moved": true, "x": x, "y": y])
        } catch {
            return .failure(error)
        }
    }

    func click(
        x: Double,
        y: Double,
        button: String = "left",
        clicks: Int = 1,
        modifiers: [String] = []
    ) -> Result<[String: Any], Error> {
        do {
            try ensureReady()
            let pt = CGPoint(x: x, y: y)
            let isRight = button.lowercased() == "right"
            let downType: CGEventType = isRight ? .rightMouseDown : .leftMouseDown
            let upType: CGEventType = isRight ? .rightMouseUp : .leftMouseUp
            let cgButton: CGMouseButton = isRight ? .right : .left
            let flags = Self.eventFlags(from: modifiers)
            let clickCount = max(1, min(3, clicks))

            // Плавно подводим курсор в точку перед кликом
            if let moveEv = CGEvent(mouseEventSource: nil, mouseType: .mouseMoved, mouseCursorPosition: pt, mouseButton: .left) {
                moveEv.post(tap: .cghidEventTap)
            }
            usleep(20_000)

            for idx in 1...clickCount {
                guard let down = CGEvent(mouseEventSource: nil, mouseType: downType, mouseCursorPosition: pt, mouseButton: cgButton),
                      let up = CGEvent(mouseEventSource: nil, mouseType: upType, mouseCursorPosition: pt, mouseButton: cgButton) else {
                    throw Self.err(500, "cgevent_create_failed")
                }
                down.setIntegerValueField(.mouseEventClickState, value: Int64(idx))
                up.setIntegerValueField(.mouseEventClickState, value: Int64(idx))
                if !flags.isEmpty {
                    down.flags = flags
                    up.flags = flags
                }
                down.post(tap: .cghidEventTap)
                usleep(25_000)
                up.post(tap: .cghidEventTap)
                if idx < clickCount { usleep(40_000) }
            }
            return .success(["clicked": true, "x": x, "y": y, "button": isRight ? "right" : "left", "clicks": clickCount])
        } catch {
            return .failure(error)
        }
    }

    func drag(fromX: Double, fromY: Double, toX: Double, toY: Double, steps: Int = 12) -> Result<[String: Any], Error> {
        do {
            try ensureReady()
            let start = CGPoint(x: fromX, y: fromY)
            let end = CGPoint(x: toX, y: toY)
            let totalSteps = max(2, min(40, steps))

            guard let down = CGEvent(mouseEventSource: nil, mouseType: .leftMouseDown, mouseCursorPosition: start, mouseButton: .left),
                  let up = CGEvent(mouseEventSource: nil, mouseType: .leftMouseUp, mouseCursorPosition: end, mouseButton: .left) else {
                throw Self.err(500, "cgevent_create_failed")
            }
            down.post(tap: .cghidEventTap)
            usleep(35_000)

            for i in 1...totalSteps {
                let t = Double(i) / Double(totalSteps)
                let cur = CGPoint(x: fromX + (toX - fromX) * t, y: fromY + (toY - fromY) * t)
                if let dragEv = CGEvent(mouseEventSource: nil, mouseType: .leftMouseDragged, mouseCursorPosition: cur, mouseButton: .left) {
                    dragEv.post(tap: .cghidEventTap)
                }
                usleep(12_000)
            }
            up.post(tap: .cghidEventTap)
            return .success(["dragged": true, "from": ["x": fromX, "y": fromY], "to": ["x": toX, "y": toY]])
        } catch {
            return .failure(error)
        }
    }

    func scroll(dx: Int32, dy: Int32, x: Double? = nil, y: Double? = nil) -> Result<[String: Any], Error> {
        do {
            try ensureReady()
            if let x, let y {
                if let moveEv = CGEvent(mouseEventSource: nil, mouseType: .mouseMoved, mouseCursorPosition: CGPoint(x: x, y: y), mouseButton: .left) {
                    moveEv.post(tap: .cghidEventTap)
                    usleep(15_000)
                }
            }
            guard let ev = CGEvent(scrollWheelEvent2Source: nil, units: .line, wheelCount: 2, wheel1: dy, wheel2: dx, wheel3: 0) else {
                throw Self.err(500, "cgevent_scroll_failed")
            }
            ev.post(tap: .cghidEventTap)
            return .success(["scrolled": true, "dx": Int(dx), "dy": Int(dy)])
        } catch {
            return .failure(error)
        }
    }

    // MARK: - Keyboard (CGEvent)

    func typeText(_ text: String) -> Result<[String: Any], Error> {
        do {
            try ensureReady()
            let limited = String(text.prefix(4096))
            guard !limited.isEmpty else { throw Self.err(400, "empty_text") }
            // Отправляем посимвольно через UTF-16 Unicode string — работает на любой раскладке (EN, RU, CJK, emoji)
            for scalar in limited.unicodeScalars {
                var chars = Array(String(scalar).utf16)
                guard let down = CGEvent(keyboardEventSource: nil, virtualKey: 0, keyDown: true),
                      let up = CGEvent(keyboardEventSource: nil, virtualKey: 0, keyDown: false) else {
                    throw Self.err(500, "cgevent_key_failed")
                }
                down.keyboardSetUnicodeString(stringLength: chars.count, unicodeString: &chars)
                up.keyboardSetUnicodeString(stringLength: chars.count, unicodeString: &chars)
                down.post(tap: .cghidEventTap)
                up.post(tap: .cghidEventTap)
                usleep(4_000)
            }
            return .success(["typed": true, "length": limited.count])
        } catch {
            return .failure(error)
        }
    }

    func pressKey(combo: String) -> Result<[String: Any], Error> {
        do {
            try ensureReady()
            let parts = combo
                .lowercased()
                .split(separator: "+")
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
            guard let keyToken = parts.last else { throw Self.err(400, "missing_key") }
            let mods = Array(parts.dropLast())
            guard let keyCode = Self.virtualKeyCode(for: keyToken) else {
                throw Self.err(400, "unknown_key: \(keyToken)")
            }
            let flags = Self.eventFlags(from: mods)
            guard let down = CGEvent(keyboardEventSource: nil, virtualKey: keyCode, keyDown: true),
                  let up = CGEvent(keyboardEventSource: nil, virtualKey: keyCode, keyDown: false) else {
                throw Self.err(500, "cgevent_key_failed")
            }
            if !flags.isEmpty {
                down.flags = flags
                up.flags = flags
            }
            down.post(tap: .cghidEventTap)
            usleep(25_000)
            up.post(tap: .cghidEventTap)
            return .success(["pressed": true, "combo": combo])
        } catch {
            return .failure(error)
        }
    }

    // MARK: - Accessibility Tree Inspection & Direct UI Actions (AXUIElement)

    func inspectFrontmostUI(maxElements: Int = 80) -> Result<[String: Any], Error> {
        do {
            try ensureReady()
            guard let app = NSWorkspace.shared.frontmostApplication else {
                throw Self.err(404, "no_frontmost_app")
            }
            let axApp = AXUIElementCreateApplication(app.processIdentifier)
            var focusedWinRef: CFTypeRef?
            let winRoot: AXUIElement
            if AXUIElementCopyAttributeValue(axApp, kAXFocusedWindowAttribute as CFString, &focusedWinRef) == .success,
               let win = focusedWinRef {
                winRoot = (win as! AXUIElement)
            } else {
                winRoot = axApp
            }

            let cap = max(10, min(150, maxElements))
            var collected: [[String: Any]] = []
            var idMap: [String: AXUIElement] = [:]
            var visited = 0

            func traverse(_ el: AXUIElement, depth: Int) {
                if collected.count >= cap || visited > 600 || depth > 10 { return }
                visited += 1

                let role = Self.axString(el, kAXRoleAttribute) ?? ""
                let title = Self.axString(el, kAXTitleAttribute) ?? ""
                let desc = Self.axString(el, kAXDescriptionAttribute) ?? ""
                let value = Self.axString(el, kAXValueAttribute) ?? ""
                let frame = Self.axFrame(el)

                let isInteresting = Self.interactiveRoles.contains(role)
                    || !title.isEmpty
                    || !desc.isEmpty
                if isInteresting, let frame, frame.width > 1, frame.height > 1 {
                    let elemID = "e\(collected.count + 1)"
                    idMap[elemID] = el
                    var entry: [String: Any] = [
                        "id": elemID,
                        "role": role,
                        "x": Int(frame.midX.rounded()),
                        "y": Int(frame.midY.rounded()),
                        "width": Int(frame.width.rounded()),
                        "height": Int(frame.height.rounded())
                    ]
                    if !title.isEmpty { entry["title"] = String(title.prefix(120)) }
                    if !desc.isEmpty && desc != title { entry["description"] = String(desc.prefix(120)) }
                    if !value.isEmpty { entry["value"] = String(value.prefix(120)) }
                    collected.append(entry)
                }

                var childrenRef: CFTypeRef?
                if AXUIElementCopyAttributeValue(el, kAXChildrenAttribute as CFString, &childrenRef) == .success,
                   let children = childrenRef as? [AXUIElement] {
                    for child in children {
                        if collected.count >= cap || visited > 600 { break }
                        traverse(child, depth: depth + 1)
                    }
                }
            }

            traverse(winRoot, depth: 0)
            lock.lock()
            inspectedElements = idMap
            lock.unlock()

            let windowTitle = Self.axString(winRoot, kAXTitleAttribute) ?? ""
            return .success([
                "app": app.localizedName ?? "",
                "bundle_id": app.bundleIdentifier ?? "",
                "window_title": windowTitle,
                "count": collected.count,
                "elements": collected
            ])
        } catch {
            return .failure(error)
        }
    }

    func performUIAction(elementID: String, action: String = "press", value: String? = nil) -> Result<[String: Any], Error> {
        do {
            try ensureReady()
            lock.lock()
            let target = inspectedElements[elementID]
            lock.unlock()
            guard let el = target else {
                throw Self.err(404, "element_not_found: run computer.inspect first to get fresh element_id")
            }

            switch action.lowercased() {
            case "press", "click":
                let errCode = AXUIElementPerformAction(el, kAXPressAction as CFString)
                if errCode == .success {
                    return .success(["ok": true, "element_id": elementID, "action": "press"])
                }
                // Фоллбэк: если элемент не поддерживает AXPress, кликаем по его центру через CGEvent
                if let frame = Self.axFrame(el) {
                    return click(x: Double(frame.midX), y: Double(frame.midY))
                }
                throw Self.err(500, "ax_press_failed: \(errCode.rawValue)")
            case "focus":
                let errCode = AXUIElementSetAttributeValue(el, kAXFocusedAttribute as CFString, kCFBooleanTrue)
                return .success(["ok": errCode == .success, "element_id": elementID, "action": "focus"])
            case "set_value":
                guard let value else { throw Self.err(400, "missing_value") }
                let errCode = AXUIElementSetAttributeValue(el, kAXValueAttribute as CFString, value as CFString)
                if errCode == .success {
                    return .success(["ok": true, "element_id": elementID, "action": "set_value"])
                }
                throw Self.err(500, "ax_set_value_failed: \(errCode.rawValue)")
            default:
                throw Self.err(400, "unsupported_action: \(action)")
            }
        } catch {
            return .failure(error)
        }
    }

    // MARK: - Helpers

    private static let interactiveRoles: Set<String> = [
        "AXButton", "AXTextField", "AXTextArea", "AXSearchField", "AXCheckBox",
        "AXRadioButton", "AXPopUpButton", "AXMenuButton", "AXMenuItem",
        "AXLink", "AXTab", "AXSlider", "AXComboBox", "AXSwitch"
    ]

    private static func axString(_ el: AXUIElement, _ attr: String) -> String? {
        var ref: CFTypeRef?
        guard AXUIElementCopyAttributeValue(el, attr as CFString, &ref) == .success else { return nil }
        return ref as? String
    }

    private static func axFrame(_ el: AXUIElement) -> CGRect? {
        var posRef: CFTypeRef?
        var sizeRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(el, kAXPositionAttribute as CFString, &posRef) == .success,
              AXUIElementCopyAttributeValue(el, kAXSizeAttribute as CFString, &sizeRef) == .success,
              let pVal = posRef, let sVal = sizeRef else { return nil }
        var pos = CGPoint.zero
        var size = CGSize.zero
        guard AXValueGetValue(pVal as! AXValue, .cgPoint, &pos),
              AXValueGetValue(sVal as! AXValue, .cgSize, &size) else { return nil }
        return CGRect(origin: pos, size: size)
    }

    private static func eventFlags(from modifiers: [String]) -> CGEventFlags {
        var flags: CGEventFlags = []
        for m in modifiers {
            switch m.lowercased() {
            case "cmd", "command", "meta", "super": flags.insert(.maskCommand)
            case "shift": flags.insert(.maskShift)
            case "alt", "opt", "option": flags.insert(.maskAlternate)
            case "ctrl", "control": flags.insert(.maskControl)
            default: break
            }
        }
        return flags
    }

    private static func virtualKeyCode(for token: String) -> CGKeyCode? {
        switch token {
        case "a": return 0
        case "s": return 1
        case "d": return 2
        case "f": return 3
        case "h": return 4
        case "g": return 5
        case "z": return 6
        case "x": return 7
        case "c": return 8
        case "v": return 9
        case "b": return 11
        case "q": return 12
        case "w": return 13
        case "e": return 14
        case "r": return 15
        case "y": return 16
        case "t": return 17
        case "1": return 18
        case "2": return 19
        case "3": return 20
        case "4": return 21
        case "6": return 22
        case "5": return 23
        case "=": return 24
        case "9": return 25
        case "7": return 26
        case "-": return 27
        case "8": return 28
        case "0": return 29
        case "]": return 30
        case "o": return 31
        case "u": return 32
        case "[": return 33
        case "i": return 34
        case "p": return 35
        case "return", "enter": return 36
        case "l": return 37
        case "j": return 38
        case "'": return 39
        case "k": return 40
        case ";": return 41
        case "\\": return 42
        case ",": return 43
        case "/": return 44
        case "n": return 45
        case "m": return 46
        case ".": return 47
        case "tab": return 48
        case "space": return 49
        case "`": return 50
        case "backspace", "delete": return 51
        case "esc", "escape": return 53
        case "f1": return 122
        case "f2": return 120
        case "f3": return 99
        case "f4": return 118
        case "f5": return 96
        case "f6": return 97
        case "f7": return 98
        case "f8": return 100
        case "f9": return 101
        case "f10": return 109
        case "f11": return 103
        case "f12": return 111
        case "home": return 115
        case "pageup": return 116
        case "forwarddelete": return 117
        case "end": return 119
        case "pagedown": return 121
        case "left": return 123
        case "right": return 124
        case "down": return 125
        case "up": return 126
        default: return nil
        }
    }

    private static func err(_ code: Int, _ msg: String) -> NSError {
        NSError(domain: "PalMacAgain", code: code, userInfo: [NSLocalizedDescriptionKey: msg])
    }
}
