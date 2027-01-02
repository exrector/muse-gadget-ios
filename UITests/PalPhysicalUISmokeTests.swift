import XCTest

/// Explicit manual run on an idle, already-paired physical device. No Debug fixture,
/// relaunch arguments, outgoing commands, media, recording, motor operation or chat writes.
/// This scheme is intentionally separate from ordinary CI and simulator smoke.
final class PalPhysicalUISmokeTests: XCTestCase {
    private let app = XCUIApplication(bundleIdentifier: "com.exrector.MuseGadgetLegacy")
    private enum Mode: Int { case classic = 0, modern = 1
        var settingsID: String { self == .classic ? "classic.settings" : "modern.settings" }
        var other: Self { self == .classic ? .modern : .classic }
    }

    private func element(_ id: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: id).firstMatch
    }
    private func currentMode() -> Mode? {
        if element("modern.settings").exists { return .modern }
        if element("classic.settings").exists { return .classic }
        return nil
    }
    private func canProceed() -> Bool {
        // The operator must first ensure the app is idle and no draft/dialog is open.
        // Never press the call button (its action changes to hang up during a call).
        !element("modern.call.captions").exists && !element("modern.call.interrupt").exists
    }
    private func openSettings(_ mode: Mode) -> Bool {
        guard canProceed() else { return false }
        if element("settings.interface").exists { return true }
        let button = element(mode.settingsID)
        guard button.waitForExistence(timeout: 5), button.isHittable, button.isEnabled else { return false }
        button.tap()
        return element("settings.interface").waitForExistence(timeout: 5)
    }
    private func closeSettingsIfOpen() {
        let close = element("settings.close")
        if close.exists && close.isHittable { close.tap() }
    }
    private func selectMode(_ target: Mode) -> Bool {
        let picker = element("settings.interface")
        guard picker.waitForExistence(timeout: 5), picker.isEnabled else { return false }
        // Avoid depending on the owner's language or reading a private chat title.
        let segments = picker.descendants(matching: .button)
        guard segments.count == 2 else { return false }
        let button = segments.element(boundBy: target.rawValue)
        guard button.isEnabled, button.isHittable else { return false }
        button.tap()
        // SwiftUI reconstructs the presentation when the mode changes.
        let close = element("settings.close")
        if close.waitForExistence(timeout: 2), close.isHittable { close.tap() }
        return element(target.settingsID).waitForExistence(timeout: 7)
    }
    private func checkIdleControls(_ mode: Mode) -> Bool {
        guard canProceed() else { return false }
        let all = mode == .classic
            ? ["classic.settings", "classic.call", "classic.composer", "classic.voiceNote", "classic.speaker"]
            : ["modern.settings", "modern.call", "modern.mic", "modern.heyMuse", "modern.speaker", "modern.chat"]
        // Controls can intentionally be disabled while disconnected. Do not interpret
        // their existence as live service readiness or tap call/voice-note/microphone.
        var okay = true
        for id in all {
            if !element(id).waitForExistence(timeout: 3) {
                XCTFail("Expected idle control missing: \(id)")
                okay = false
            }
        }
        return okay
    }
    private func checkModernChatWithoutSending() -> Bool {
        guard canProceed() else { return false }
        let button = element("modern.chat")
        guard button.waitForExistence(timeout: 3), button.isHittable, button.isEnabled else {
            XCTFail("Modern chat switch unavailable"); return false
        }
        let originallyOpen = element("modern.chat.switcher").exists
        if !originallyOpen {
            button.tap()
            guard element("modern.chat.switcher").waitForExistence(timeout: 5) else {
                XCTFail("Chat overlay did not open")
                return false
            }
        }
        // Do not select chats, type, open attachments, or expose conversation contents.
        if !originallyOpen, element("modern.chat.switcher").exists {
            guard button.isHittable else {
                XCTFail("Chat overlay opened but toolbar is obscured; close it manually"); return false
            }
            button.tap()
            if element("modern.chat.switcher").exists {
                XCTFail("Chat overlay not restored")
                return false
            }
        }
        return true
    }
    private func verifySettingsAndRestore(_ original: Mode) {
        guard openSettings(original) else {
            XCTFail("Settings unavailable; no mode change attempted"); return
        }
        let picker = element("settings.interface")
        // An active call disables this picker. Refuse to change settings in that case.
        guard picker.isEnabled, picker.descendants(matching: .button).count == 2 else {
            closeSettingsIfOpen()
            XCTFail("Mode selector unavailable or call active; no change attempted")
            return
        }
        var restorationNeeded = true
        defer {
            if restorationNeeded {
                if currentMode() == original.other {
                    if openSettings(original.other) { _ = selectMode(original) }
                }
                closeSettingsIfOpen()
                XCTAssertEqual(currentMode(), original, "Restore original mode manually if this fails")
            }
        }
        guard selectMode(original.other) else {
            XCTFail("Mode switch not confirmed"); return
        }
        _ = checkIdleControls(original.other)
        if original.other == .modern { _ = checkModernChatWithoutSending() }
        guard openSettings(original.other), selectMode(original) else {
            XCTFail("Could not restore mode"); return
        }
        restorationNeeded = false
        XCTAssertEqual(currentMode(), original)
    }

    func testIdlePhysicalControlsAndReversibleModeNavigation() throws {
        continueAfterFailure = true // explicit guards and defer restore state, rather than aborting mid-change
        #if targetEnvironment(simulator)
        throw XCTSkip("Physical-only suite; use PalUISmoke for simulator.")
        #endif
        // Activate the already-installed user app; never launch with synthetic fixtures,
        // overwrite its data, force English, or change screen orientation.
        app.activate()
        guard canProceed(), !element("settings.interface").exists,
              !element("modern.chat.switcher").exists, let original = currentMode() else {
            XCTFail("Open the idle main screen with settings/chat overlay closed; no actions performed"); return
        }
        guard checkIdleControls(original) else { return }
        if original == .modern, !checkModernChatWithoutSending() { return }
        verifySettingsAndRestore(original)
    }
}
