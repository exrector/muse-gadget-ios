import XCTest

final class PalUISmokeTests: XCTestCase {
    private var app: XCUIApplication!
    override func setUpWithError() throws {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        app = XCUIApplication()
    }

    private func launch(modern: Bool, connecting: Bool = false) {
        app.launchArguments = ["--pal-ui-smoke", "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        if modern { app.launchArguments.append("--pal-ui-modern") }
        if connecting { app.launchArguments.append("--pal-ui-connecting") }
        app.launch()
    }
    private func element(_ id: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: id).firstMatch
    }
    private func check(_ id: String, timeout: TimeInterval = 8) -> XCUIElement {
        let e = element(id)
        XCTAssertTrue(e.waitForExistence(timeout: timeout), "Missing \(id)")
        return e
    }
    func testCompactClassicStatusScreenshot() {
        launch(modern: false, connecting: true)
        let settings = check("classic.settings")
        XCTAssertTrue(settings.isHittable)
        XCTAssertFalse(check("classic.call").isEnabled)
        let snapshot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        snapshot.name = "Classic connecting header"
        snapshot.lifetime = .keepAlways
        add(snapshot)
    }

    func testClassicOfflineNavigationAndSettingsMode() {
        launch(modern: false)
        XCTAssertFalse(check("classic.call").isEnabled)
        _ = check("classic.composer")
        _ = check("classic.voiceNote")
        let settings = check("classic.settings")
        XCTAssertTrue(settings.isHittable)
        settings.tap()
        _ = check("settings.interface")
        let modern = app.buttons["Modern"].firstMatch
        XCTAssertTrue(modern.waitForExistence(timeout: 5))
        modern.tap()
        // Mode selection may rebuild the owning presentation; close only if still visible.
        if element("settings.close").exists { element("settings.close").tap() }
        _ = check("modern.settings")
        _ = check("modern.chat")
    }

    func testModernButtonsChatAndPin() {
        launch(modern: true)
        XCTAssertFalse(check("modern.call").isEnabled)
        let mic = check("modern.mic")
        let priorMic = mic.label
        mic.tap()
        XCTAssertNotEqual(mic.label, priorMic)
        mic.tap()
        XCTAssertEqual(mic.label, priorMic)
        let speaker = check("modern.speaker")
        let priorSpeaker = speaker.label
        speaker.tap()
        XCTAssertNotEqual(speaker.label, priorSpeaker)
        speaker.tap()
        XCTAssertEqual(speaker.label, priorSpeaker)
        let heyMuse = check("modern.heyMuse")
        let previousHeyMuse = heyMuse.label
        heyMuse.tap()
        XCTAssertNotEqual(heyMuse.label, previousHeyMuse)
        XCTAssertEqual(mic.label, priorMic)
        heyMuse.tap()
        XCTAssertEqual(heyMuse.label, previousHeyMuse)
        check("modern.chat").tap()
        _ = check("modern.chat.switcher")
        check("modern.pinnedImage.open").tap()
        _ = check("modern.pinnedImage.viewer")
    }

    func testModernChatSideSelectionAndRotation() {
        launch(modern: true)
        check("modern.chat").tap()
        check("modern.chat.switcher").tap()
        let side = app.buttons.containing(.staticText, identifier: "QA side chat").firstMatch
        let target = side.exists ? side : app.buttons["QA side chat"].firstMatch
        XCTAssertTrue(target.waitForExistence(timeout: 5))
        target.tap()
        XCTAssertTrue(app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "QA side-only reply")).firstMatch.waitForExistence(timeout: 5))
        XCUIDevice.shared.orientation = .landscapeLeft
        XCTAssertTrue(check("modern.settings").isHittable)
        XCTAssertTrue(check("modern.mic").isHittable)
    }

    func testModernCachedFileAndAudioAttachments() {
        launch(modern: true)
        check("modern.chat").tap()
        let note = check("chat.attachment.workspace/qa-note.txt")
        if !note.isHittable { app.swipeUp() }
        XCTAssertTrue(note.isHittable)
        note.tap()
        let close = check("chat.preview.close")
        XCTAssertEqual(close.label, "Close")
        close.tap()
        let audio = check("chat.attachment.workspace/qa-audio.wav")
        if !audio.isHittable { app.swipeUp() }
        XCTAssertTrue(audio.isHittable)
        audio.tap()
        let playing = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value CONTAINS %@", "/"), object: audio)
        XCTAssertEqual(XCTWaiter.wait(for: [playing], timeout: 3), .completed)
        audio.tap()
        XCTAssertTrue(audio.exists)
    }

    func testClassicCachedAudioAttachmentPlayPause() {
        launch(modern: false)
        let audio = check("chat.attachment.workspace/qa-audio.wav")
        // A short synthetic WAV is decoded from the local attachment cache.
        if !audio.isHittable { app.swipeUp() }
        XCTAssertTrue(audio.isHittable)
        audio.tap()
        let playing = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value CONTAINS %@", "/"), object: audio)
        XCTAssertEqual(XCTWaiter.wait(for: [playing], timeout: 3), .completed)
        audio.tap()
        XCTAssertTrue(audio.exists)
    }
}
