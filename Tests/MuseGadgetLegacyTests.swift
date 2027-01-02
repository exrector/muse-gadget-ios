import AVFoundation
import AVKit
import CallKit
import CryptoKit
import ImageIO
import SwiftUI
import XCTest
@testable import MuseGadgetLegacy

final class MuseGadgetLegacyTests: XCTestCase {

    func testAttachmentRequiresConfirmation() {
        let file = URL(fileURLWithPath: "/sample.pdf")
        var review = MuseAttachmentReview()
        var draft = "Caption"
        var documents: [URL] = []
        var captions: [String] = []
        func confirm(_ connected: Bool) {
            review.confirm(canSend: connected, draft: &draft,
                           document: { documents.append($0) }, photo: { _, text in captions.append(text) })
        }
        review.selection = .document(file)
        confirm(false)
        XCTAssertNotNil(review.selection)
        XCTAssertTrue(documents.isEmpty)
        review.selection = nil
        confirm(true)
        XCTAssertTrue(documents.isEmpty)
        XCTAssertEqual(draft, "Caption")
        review.selection = .document(file)
        confirm(true)
        confirm(true)
        XCTAssertEqual(documents, [file])
        XCTAssertEqual(draft, "Caption")
        review.selection = .photo(UIImage())
        review.selection = nil
        confirm(true)
        XCTAssertTrue(captions.isEmpty)
        XCTAssertEqual(draft, "Caption")
        review.selection = .photo(UIImage())
        confirm(true)
        confirm(true)
        XCTAssertEqual(captions, ["Caption"])
        XCTAssertEqual(draft, "")
    }

    func testPhoneChatFitsCompactViewport() {
        let portrait = CGSize(width: 375, height: 667)
        let landscape = CGSize(width: 667, height: 375)
        XCTAssertEqual(MusePhoneChatLayout.size(in: portrait), CGSize(width: 355, height: 320))
        XCTAssertEqual(MusePhoneChatLayout.size(in: landscape), CGSize(width: 647, height: 248))
        for screen in [portrait, landscape] {
            for keyboard in [0, 162, 216, 260] {
                let area = CGSize(width: screen.width, height: screen.height - CGFloat(keyboard))
                let card = MusePhoneChatLayout.size(in: area)
                XCTAssertLessThanOrEqual(card.height + 12, area.height)
                XCTAssertGreaterThanOrEqual(card.height, 46 + 52)
            }
        }
    }

    func testOverlayDragPosition() {
        let portrait = MuseChatPlacement(viewport: CGSize(width: 768, height: 1024))
        let start = CGSize(width: -40, height: 25)
        for x in 0...150 {
            let delta = CGSize(width: x, height: -x)
            XCTAssertEqual(portrait.position(from: start, translation: delta),
                           CGSize(width: x - 40, height: 25 - x))
        }
        let corner = portrait.position(from: start, translation: CGSize(width: 900, height: 900))
        XCTAssertEqual(corner, CGSize(width: 193, height: 286))
        let landscape = MuseChatPlacement(viewport: CGSize(width: 1024, height: 768))
        XCTAssertEqual(landscape.position(from: corner), CGSize(width: 193, height: 158))
        XCTAssertEqual(landscape.position(from: corner, translation: CGSize(width: 0, height: -1)).height, 157)
        let narrow = MuseChatPlacement(viewport: CGSize(width: 320, height: 400))
        XCTAssertEqual(narrow.position(from: corner), .zero)
    }

    @MainActor
    func testClassicChatScrollFollowsHistoryAndStreamingAcrossRebuilds() async throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        let history = (0..<50).map { MuseChatItem(author: .muse, text: "Row \($0)") }

        // Keep synthetic messages out of MuseAppModel, which persists and syncs every edit.
        func transcript(_ items: [MuseChatItem], thinking: Bool = false, generation: Int = 0) -> some View {
            MuseChatScrollView(items: items, showsThinking: thinking, animateInsertions: true) {
                VStack(spacing: 18) {
                    ForEach(items) { item in Text(item.text) }
                    if thinking { Text("Thinking").transition(.opacity) }
                    Spacer(minLength: 70)
                }
                .padding(20)
            }
            .frame(width: 350, height: 310)
            .id(generation)
        }
        let host = UIHostingController(rootView: transcript([]))
        window.rootViewController = host
        window.isHidden = false
        defer { window.isHidden = true }

        func findScroll(_ view: UIView) -> UIScrollView? {
            if let scroll = view as? UIScrollView { return scroll }
            return view.subviews.lazy.compactMap(findScroll).first
        }
        func checkBottom(file: StaticString = #filePath, line: UInt = #line) async throws -> UIScrollView {
            try await Task.sleep(nanoseconds: 500_000_000)
            let scroll = try XCTUnwrap(findScroll(host.view), file: file, line: line)
            let bottom = max(-scroll.adjustedContentInset.top,
                             scroll.contentSize.height - scroll.bounds.height + scroll.adjustedContentInset.bottom)
            XCTAssertEqual(scroll.contentOffset.y, bottom, accuracy: 2, file: file, line: line)
            return scroll
        }

        _ = try await checkBottom()
        host.rootView = transcript(history)
        let scroll = try await checkBottom()
        XCTAssertGreaterThan(scroll.contentSize.height, scroll.bounds.height)

        // An unrelated redraw must not move someone reading an earlier message.
        scroll.setContentOffset(CGPoint(x: 0, y: 100), animated: false)
        host.rootView = transcript(history)
        try await Task.sleep(nanoseconds: 100_000_000)
        XCTAssertEqual(scroll.contentOffset.y, 100, accuracy: 2)
        host.rootView = transcript(history, thinking: true)
        _ = try await checkBottom()

        var items = history
        for index in 0..<24 {
            if index.isMultiple(of: 4) { items.append(MuseChatItem(author: .muse, text: "Reply")) }
            items[items.count - 1].text += "\nMore text"
            host.rootView = transcript(items, thinking: index.isMultiple(of: 3))
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        _ = try await checkBottom()
        items[items.count - 1].text += String(repeating: "\nStreaming", count: 25)
        host.rootView = transcript(items)
        _ = try await checkBottom()

        // Rebuild the container with a queued scroll, as when returning from the background.
        host.rootView = transcript(items + [MuseChatItem(author: .user, text: "Next")])
        host.view.layoutIfNeeded()
        host.rootView = transcript(history, generation: 1)
        _ = try await checkBottom()
        host.rootView = transcript([], generation: 1)
        _ = try await checkBottom()
    }

    func testModernControlChromeUsesIdenticalRadiusForBothOrientations() {
        XCTAssertEqual(ModernControlLayout.panelCornerRadius(in: CGSize(width: 346, height: 62)), 31)
        XCTAssertEqual(ModernControlLayout.panelCornerRadius(in: CGSize(width: 62, height: 346)), 31)
        XCTAssertEqual(ModernControlLayout.panelCornerRadius(in: CGSize(width: 320, height: 54)), 27)
        XCTAssertEqual(ModernControlLayout.panelCornerRadius(in: .zero), 0)
    }

    func testModernOverlayKeepsAttachmentOnlyImageAndAudio() {
        let picture = MuseChatItem(author: .muse, text: "![Picture](sandbox:/workspace/picture.png)")
        let rendered = MuseOverlayMessageContent(picture)
        XCTAssertTrue(rendered.isVisible)
        XCTAssertTrue(rendered.hasMedia)
        XCTAssertTrue(rendered.text.isEmpty)
        XCTAssertEqual(rendered.attachments.map(\.vmPath), ["workspace/picture.png"])
        XCTAssertEqual(rendered.attachments.first?.isImage, true)

        let files = MuseOverlayMessageContent(.init(author: .muse,
            text: "[Audio](sandbox:/workspace/reply.m4a) [Notes](sandbox:/workspace/note.pdf)"))
        XCTAssertTrue(files.isVisible)
        XCTAssertEqual(files.attachments.map(\.vmPath), ["workspace/reply.m4a","workspace/note.pdf"])
        XCTAssertTrue(files.attachments.allSatisfy { !$0.isImage })
        XCTAssertFalse(MuseOverlayMessageContent(.init(author: .muse, text:" ")).isVisible)
    }

    func testModernOverlayKeepsUserTextAndPeerPhotoMarker() {
        let raw = "[my text](sandbox:/workspace/example.pdf)"
        let content = MuseOverlayMessageContent(.init(author:.user,text:raw))
        XCTAssertEqual(content.text, raw)
        XCTAssertTrue(content.attachments.isEmpty)
        let peer = MuseOverlayMessageContent(.init(author:.user,text:"",hasRemoteImage:true))
        XCTAssertTrue(peer.isVisible)
        XCTAssertFalse(peer.text.isEmpty)
    }

    @MainActor
    func testModernOverlayOpensCachedAttachmentPreview() async throws {
        // No VM connection or customer data: create a unique fixture in this test's
        // simulator cache, then use the same attachment store the Classic UI uses.
        let model = MuseAppModel(environment: AppEnvironment())
        let filename = "issue11-" + UUID().uuidString + ".txt"
        let path = "workspace/" + filename
        let digest = SHA256.hash(data: Data(path.utf8)).prefix(8).map { String(format: "%02x", $0) }.joined()
        let directory = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("MuseChatAttachments", isDirectory: true)
            .appendingPathComponent(digest, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let file = directory.appendingPathComponent(filename)
        try Data("Modern attachment test".utf8).write(to: file)
        defer { try? FileManager.default.removeItem(at: directory) }

        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let previousKey = scene.windows.first { $0.isKeyWindow }
        let window = UIWindow(windowScene: scene)
        let item = MuseChatItem(author: .muse, text: "[Notes](sandbox:/" + path + ")")
        let host = UIHostingController(rootView: MuseOverlayTranscript(items: [item], model: model)
            .frame(width: 335, height: 248))
        window.rootViewController = host
        window.makeKeyAndVisible()
        defer { window.isHidden = true; previousKey?.makeKey() }
        try await Task.sleep(nanoseconds: 300_000_000)
        let attachment = try XCTUnwrap(MuseOverlayMessageContent(item).attachments.first)
        model.loadChatAttachment(attachment, openWhenReady: true)
        XCTAssertEqual(model.chatAttachments.activePreview?.url, file)
        for _ in 0..<20 where host.presentedViewController == nil {
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        XCTAssertNotNil(host.presentedViewController, "Modern must present the same QuickLook used by Classic")
        model.chatAttachments.activePreview = nil
        try await Task.sleep(nanoseconds: 350_000_000)
    }

    @MainActor
    func testOverlayFollowsStreamingCall() async throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        var items = (0..<40).map { MuseChatItem(author: .muse, text: "Line \($0)") }
        let host = UIHostingController(rootView: MuseOverlayTranscript(items: items).frame(width: 350, height: 310))
        window.rootViewController = host
        window.isHidden = false
        defer { window.isHidden = true }

        func findScroll(_ view: UIView) -> UIScrollView? {
            if let scroll = view as? UIScrollView { return scroll }
            for child in view.subviews {
                if let scroll = findScroll(child) { return scroll }
            }
            return nil
        }

        func checkBottom() async throws -> CGFloat {
            try await Task.sleep(nanoseconds: 350_000_000)
            let scroll = try XCTUnwrap(findScroll(host.view))
            XCTAssertGreaterThan(scroll.contentSize.height, scroll.bounds.height)
            XCTAssertEqual(scroll.contentOffset.y + scroll.bounds.height, scroll.contentSize.height, accuracy: 2)
            return scroll.contentSize.height
        }

        let initial = try await checkBottom()
        items[39].text += String(repeating: "\nMore speech", count: 35)
        host.rootView = MuseOverlayTranscript(items: items).frame(width: 350, height: 310)
        let grown = try await checkBottom()
        XCTAssertGreaterThan(grown, initial + 310)
        items.removeFirst()
        items.append(MuseChatItem(author: .user, text: "Next turn"))
        host.rootView = MuseOverlayTranscript(items: items).frame(width: 350, height: 310)
        _ = try await checkBottom()
    }

    @MainActor
    func testHangupDisarmsFullScreenPiPAndIgnoresStaleSurface() throws {
        let video = MuseVideoRenderer()
        let first = MuseVideoPiPCoordinator(renderer: video)
        video.pipCoordinator = first
        first.sourceView.renderer = video
        first.update(enabled: false, videoSize: nil, subject: nil)
        XCTAssertNil(first.controller)
        first.update(enabled: true, videoSize: nil, subject: nil)
        let old = first.controller
        if MusePictureInPicturePolicy.isEnabled {
            XCTAssertNotNil(old?.contentSource)
            XCTAssertTrue(old?.canStartPictureInPictureAutomaticallyFromInline == true)
        }
        if let old { first.pictureInPictureControllerWillStartPictureInPicture(old) }
        video.reset()
        XCTAssertNil(old?.contentSource)
        XCTAssertNil(old?.delegate)
        XCTAssertNil(first.controller)
        XCTAssertNil(first.sourceView.renderer)
        XCTAssertNil(video.pipCoordinator)
        XCTAssertFalse(video.pictureInPictureActive)
        let second = MuseVideoPiPCoordinator(renderer: video)
        video.pipCoordinator = second
        second.sourceView.renderer = video
        second.update(enabled: true, videoSize: nil, subject: nil)
        first.update(enabled: true, videoSize: nil, subject: nil)
        if let old { first.pictureInPictureControllerDidStopPictureInPicture(old) }
        XCTAssertNil(first.controller)
        XCTAssertTrue(video.layer.superlayer === second.sourceView.layer)
        if MusePictureInPicturePolicy.isEnabled { XCTAssertNotNil(second.controller?.contentSource) }
        video.reset()
    }

    func testPictureInPictureRequiresIOS15AndSystemSupport() {
        XCTAssertFalse(MusePictureInPicturePolicy.isEnabled(osMajorVersion: 14, systemSupported: true))
        XCTAssertFalse(MusePictureInPicturePolicy.isEnabled(osMajorVersion: 15, systemSupported: false))
        XCTAssertTrue(MusePictureInPicturePolicy.isEnabled(osMajorVersion: 15, systemSupported: true))
        XCTAssertTrue(MusePictureInPicturePolicy.isEnabled(osMajorVersion: 17, systemSupported: true))
        XCTAssertTrue(MusePictureInPicturePolicy.isEnabled(osMajorVersion: 18, systemSupported: true))
    }

    func testPictureInPictureFrozenOnIPhone6sEvenWhenAVKitSupportsIt() {
        XCTAssertTrue(MusePictureInPicturePolicy.isModelFrozen("iPhone8,1"))
        XCTAssertFalse(MusePictureInPicturePolicy.isEnabled(machine: "iPhone8,1", systemSupported: true))
        XCTAssertFalse(MusePictureInPicturePolicy.isModelFrozen("iPhone8,2"))
        XCTAssertFalse(MusePictureInPicturePolicy.isModelFrozen("iPhone8,4"))
        XCTAssertTrue(MusePictureInPicturePolicy.isEnabled(machine: "iPhone16,2", systemSupported: true))
        XCTAssertTrue(MusePictureInPicturePolicy.isEnabled(machine: "iPad7,5", systemSupported: true))
        XCTAssertFalse(MusePictureInPicturePolicy.isEnabled(machine: "iPhone16,2", systemSupported: false))
    }

    @MainActor
    func testHeyMuseTogglePreservesMicrophoneAndMutePreservesPreference() async {
        let defaults = UserDefaults.standard
        let wake = defaults.object(forKey: "heyMuseEnabled")
        let mic = defaults.object(forKey: "callMicrophoneMuted")
        defer {
            defaults.set(wake, forKey: "heyMuseEnabled")
            defaults.set(mic, forKey: "callMicrophoneMuted")
        }
        defaults.set(false, forKey: "heyMuseEnabled")
        defaults.set(false, forKey: "callMicrophoneMuted")
        let model = MuseAppModel(environment: AppEnvironment())
        XCTAssertFalse(model.voiceCall.isMuted)
        for muted in [true, false] {
            model.voiceCall.isMuted = muted
            await Task.yield()
            XCTAssertFalse(model.heyMuseEnabled)
            model.toggleHeyMuseFromMainScreen()
            XCTAssertEqual(model.voiceCall.isMuted, muted)
            XCTAssertEqual(model.heyMuseAvailable, !muted)
            model.toggleHeyMuseFromMainScreen()
            XCTAssertEqual(model.voiceCall.isMuted, muted)
        }
        model.heyMuseEnabled = true
        model.voiceCall.isMuted = true
        await Task.yield()
        XCTAssertTrue(model.heyMuseEnabled)
        XCTAssertFalse(model.heyMuseAvailable)
        model.voiceCall.isMuted = false
        XCTAssertTrue(model.heyMuseAvailable)
    }

    @MainActor
    func testDockTrackingPreferenceIsIndependentOfHeyMuseAndMute() {
        let defaults = UserDefaults.standard
        let keys = ["heyMuseEnabled", "callMicrophoneMuted", "dockTrackingEnabled"]
        let original = keys.map { defaults.object(forKey: $0) }
        defer {
            for (key, value) in zip(keys, original) { defaults.set(value, forKey: key) }
        }
        defaults.set(false, forKey: "heyMuseEnabled")
        defaults.set(true, forKey: "callMicrophoneMuted")
        defaults.removeObject(forKey: "dockTrackingEnabled")

        let model = MuseAppModel(environment: AppEnvironment())
        XCTAssertFalse(model.dockTrackingEnabled)
        model.dockTrackingEnabled = true
        XCTAssertTrue(defaults.bool(forKey: "dockTrackingEnabled"))
        XCTAssertFalse(model.heyMuseEnabled)
        XCTAssertTrue(model.voiceCall.isMuted)

        model.heyMuseEnabled = true
        model.heyMuseEnabled = false
        XCTAssertTrue(model.dockTrackingEnabled)
        model.dockTrackingEnabled = false
        XCTAssertFalse(defaults.bool(forKey: "dockTrackingEnabled"))
        XCTAssertFalse(model.heyMuseEnabled)
        XCTAssertTrue(model.voiceCall.isMuted)
    }

    func testExpandedChatUsesAvailableHeightAndRestoresFloatingPosition() {
        for height: CGFloat in [190, 375, 812, 1024] {
            let area = CGSize(width: 768, height: height)
            XCTAssertEqual(MusePhoneChatLayout.size(in: area, expanded: true).height, height - 12)
            var layout = MuseChatPlacement(viewport: area)
            let position = layout.position(from: CGSize(width: 100, height: 120))
            layout.expanded = true
            XCTAssertEqual(layout.size.height, height - 32)
            XCTAssertEqual(layout.position(from: position), CGSize(width: 100, height: 0))
            layout.expanded = false
            XCTAssertEqual(layout.position(from: position), position)
        }
    }

    func testHeyMuseRequiresOptInForegroundReadyRuntimeAndIdleCallState() {
        func listens(
            enabled: Bool = true,
            foreground: Bool = true,
            runtimeReady: Bool = true,
            voiceCallsEnabled: Bool = true,
            callActive: Bool = false,
            mainScreenVisible: Bool = true,
            microphoneMuted: Bool = false,
            audioInterrupted: Bool = false
        ) -> Bool {
            MuseWakeWordPolicy.shouldListen(
                enabled: enabled,
                foreground: foreground,
                runtimeReady: runtimeReady,
                voiceCallsEnabled: voiceCallsEnabled,
                callActive: callActive,
                mainScreenVisible: mainScreenVisible,
                audioInterrupted: audioInterrupted,
                microphoneMuted: microphoneMuted
            )
        }

        XCTAssertTrue(listens())
        XCTAssertFalse(listens(microphoneMuted: true))
        XCTAssertFalse(listens(enabled: false))
        XCTAssertFalse(listens(foreground: false))
        XCTAssertFalse(listens(runtimeReady: false))
        XCTAssertFalse(listens(voiceCallsEnabled: false))
        XCTAssertFalse(listens(callActive: true))
        XCTAssertFalse(listens(mainScreenVisible: false))
        XCTAssertFalse(listens(audioInterrupted: true))
    }

    func testHeyMuseRunnerLoadsEmbeddedModelAndProcessesSilence() throws {
        let runner = try XCTUnwrap(ww_runner_create(nil))
        defer { ww_runner_destroy(runner) }
        XCTAssertTrue(ww_runner_ok(runner))
        ww_runner_set_listening(runner, true)
        var silence = [Int16](repeating: 0, count: 1_600)
        let event = silence.withUnsafeMutableBufferPointer { samples in
            ww_runner_feed(runner, samples.baseAddress, samples.count)
        }
        XCTAssertEqual(event, WW_EVENT_NONE)
    }

    #if !targetEnvironment(simulator)
    func testHeyMuseServiceCapturesAndFeedsAudioOnDevice() throws {
        try XCTSkipUnless(
            AVAudioSession.sharedInstance().recordPermission == .granted,
            "Requires granted microphone permission on device"
        )
        let service = MuseWakeWordService()
        var diagnostics: [String] = []
        let gotDiagnostic = expectation(description: "WakeWord service starts listening")
        var fulfilled = false
        service.onDiagnostic = { detail in
            diagnostics.append(detail)
            if !fulfilled && (detail.hasPrefix("listening[") || detail.hasPrefix("capture_error:") || detail == "runner_not_ready") {
                fulfilled = true
                gotDiagnostic.fulfill()
            }
        }
        service.configure(
            enabled: true,
            runtimeReady: true,
            voiceCallsEnabled: true,
            callActive: false,
            mainScreenVisible: true
        )
        wait(for: [gotDiagnostic], timeout: 5.0)
        XCTAssertTrue(service.isListening, "status=\(service.status) diagnostics=\(diagnostics)")

        let gotPCM = expectation(description: "Audio tap feeds PCM to runner")
        var gotPCMDiagnostic = false
        service.onDiagnostic = { detail in
            diagnostics.append(detail)
            if !gotPCMDiagnostic && detail.hasPrefix("pcm_peak=") {
                gotPCMDiagnostic = true
                gotPCM.fulfill()
            }
        }
        wait(for: [gotPCM], timeout: 7.0)
        service.configure(enabled: false, runtimeReady: false, voiceCallsEnabled: false, callActive: false, mainScreenVisible: true)

        let restarted = expectation(description: "WakeWord service restarts after stop")
        var restartedFulfilled = false
        service.onDiagnostic = { detail in
            diagnostics.append(detail)
            if !restartedFulfilled && detail.hasPrefix("listening[") {
                restartedFulfilled = true
                restarted.fulfill()
            }
        }
        service.configure(
            enabled: true,
            runtimeReady: true,
            voiceCallsEnabled: true,
            callActive: false,
            mainScreenVisible: true
        )
        wait(for: [restarted], timeout: 5.0)
        XCTAssertTrue(service.isListening, "restart failed: status=\(service.status) diagnostics=\(diagnostics)")
        service.configure(enabled: false, runtimeReady: false, voiceCallsEnabled: false, callActive: false, mainScreenVisible: true)
    }
    #endif

    func testNewIdentityUsesGadgetPrefixAndLegacyIdentityKeepsHomelinkPrefix() throws {
        let suite = "DeviceIdentityTests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = DeviceIdentityStore(defaults: defaults)

        let fresh = store.loadOrCreate()
        XCTAssertTrue(fresh.nodeID.hasPrefix("gadget-"))
        XCTAssertEqual(store.loadOrCreate().nodeID, fresh.nodeID)

        defaults.set(Data(#"{"mac":"02:11:22:aa:bb:cc"}"#.utf8), forKey: "MuseGadgetLegacy.deviceIdentity.v1")
        let migrated = store.loadOrCreate()
        XCTAssertEqual(migrated.nodeID, "homelink-aabbcc")
        XCTAssertEqual(store.loadOrCreate().nodeID, "homelink-aabbcc")
    }

    func testIdentityRecoversFromKeychainAndFileBackupWhenDefaultsCorrupted() throws {
        let suite = "DeviceIdentityBackupTests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        let backupURL = tempDir.appendingPathComponent("identity.json")
        var keychainStorage: Data?

        let store = DeviceIdentityStore(
            defaults: defaults,
            backupFileURL: backupURL,
            loadKeychainData: { keychainStorage },
            saveKeychainData: { keychainStorage = $0 }
        )

        let original = store.loadOrCreate()
        XCTAssertNotNil(keychainStorage)
        XCTAssertTrue(FileManager.default.fileExists(atPath: backupURL.path))

        // Corrupt defaults -> recovers from Keychain and restores defaults.
        defaults.set(Data("corrupted".utf8), forKey: "MuseGadgetLegacy.deviceIdentity.v1")
        XCTAssertEqual(store.loadOrCreate(), original)
        XCTAssertNotNil(defaults.data(forKey: "MuseGadgetLegacy.deviceIdentity.v1"))

        // Clear both defaults and Keychain -> recovers from file backup.
        defaults.removeObject(forKey: "MuseGadgetLegacy.deviceIdentity.v1")
        keychainStorage = nil
        XCTAssertEqual(store.loadOrCreate(), original)
        XCTAssertNotNil(keychainStorage)
        XCTAssertNotNil(defaults.data(forKey: "MuseGadgetLegacy.deviceIdentity.v1"))
    }

    func testVoiceOutboxRecoversInFlightEntriesWithoutRetryingThem() throws {
        var outbox = MuseVoiceOutbox(pairingID: "gadget-owner")
        let id = try outbox.enqueue(chatID: "side-chat", wav: validWAV(), durationSeconds: 4)
        let entry = try outbox.begin(id: id, pairingID: "gadget-owner")
        XCTAssertEqual(entry.durationSeconds, 4)
        XCTAssertThrowsError(try outbox.begin(id: id, pairingID: "another-owner"))

        XCTAssertTrue(outbox.recoverInterruptedSends())
        XCTAssertEqual(outbox.entries.first?.state, .uncertain)
        XCTAssertFalse(outbox.recoverInterruptedSends())
        XCTAssertThrowsError(try outbox.begin(id: id, pairingID: "gadget-owner"))
        try outbox.remove(id: id)
        XCTAssertTrue(outbox.entries.isEmpty)
    }

    func testVoiceOutboxStoreEncryptsAndRecoversPersistedAudio() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("MuseVoiceOutboxTests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let archive = directory.appendingPathComponent("outbox.bin")
        let key = Data(repeating: 0x5A, count: 32)
        let wav = validWAV()
        let first = MuseVoiceOutboxStore(
            pairingID: "gadget-owner",
            credentialStore: CredentialStore(),
            fileURL: archive,
            keyData: key
        )
        let id = try first.enqueue(chatID: "side-chat", wav: wav, durationSeconds: 7)
        _ = try first.begin(id: id)

        let ciphertext = try Data(contentsOf: archive)
        XCTAssertNil(ciphertext.range(of: wav))
        let restored = MuseVoiceOutboxStore(
            pairingID: "gadget-owner",
            credentialStore: CredentialStore(),
            fileURL: archive,
            keyData: key
        )
        let entry = try XCTUnwrap(restored.snapshot().entries.first)
        XCTAssertEqual(entry.id, id)
        XCTAssertEqual(entry.wav, wav)
        XCTAssertEqual(entry.durationSeconds, 7)
        XCTAssertEqual(entry.state, .uncertain)
        XCTAssertThrowsError(try restored.begin(id: id))
    }

    func testVoiceOutboxAcknowledgementRemovesEntryPersistently() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("MuseVoiceOutboxTests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let archive = directory.appendingPathComponent("outbox.bin")
        let key = Data(repeating: 0x3C, count: 32)
        let store = MuseVoiceOutboxStore(
            pairingID: "gadget-owner",
            credentialStore: CredentialStore(),
            fileURL: archive,
            keyData: key
        )
        let id = try store.enqueue(chatID: "", wav: validWAV(), durationSeconds: 1)
        _ = try store.begin(id: id)
        try store.finish(id: id, acknowledged: true)
        XCTAssertTrue(try store.snapshot().entries.isEmpty)
    }

    func testVoiceOutboxCannotLoadAnotherPairingAndCanBeClearedForANewPairing() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("MuseVoiceOutboxTests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let archive = directory.appendingPathComponent("outbox.bin")
        let key = Data(repeating: 0xC3, count: 32)
        let oldOwner = MuseVoiceOutboxStore(
            pairingID: "old-owner",
            credentialStore: CredentialStore(),
            fileURL: archive,
            keyData: key
        )
        _ = try oldOwner.enqueue(chatID: "chat", wav: validWAV(), durationSeconds: 2)

        let newOwner = MuseVoiceOutboxStore(
            pairingID: "new-owner",
            credentialStore: CredentialStore(),
            fileURL: archive,
            keyData: key
        )
        XCTAssertThrowsError(try newOwner.snapshot())
        try newOwner.clear()
        XCTAssertTrue(try newOwner.snapshot().entries.isEmpty)
    }

    private func validWAV() -> Data {
        var data = Data(repeating: 0xA7, count: 128)
        data.replaceSubrange(0..<4, with: Data("RIFF".utf8))
        data.replaceSubrange(8..<12, with: Data("WAVE".utf8))
        return data
    }

    func testHomeKitLocalNameMatching() {
        XCTAssertTrue(MuseHomeMatch.matches("КУХНЯ", names: ["Кухня"]))
        XCTAssertTrue(MuseHomeMatch.matches("Kitchen", names: ["Main Kitchen"]))
        XCTAssertFalse(MuseHomeMatch.matches("Kitchen", names: ["Kitchenette"]))
        XCTAssertFalse(MuseHomeMatch.matches(" ", names: ["Kitchen"]))
        XCTAssertFalse(MuseHomeMatch.matches("bedroom", names: ["Living room"]))
        XCTAssertTrue(MuseHomeMatch.matches(nil, names: []))
    }

    func testHomeKitSelectorValidation() {
        XCTAssertNotNil(MuseHomeKit.Query(["room": "Кухня", "service": "light", "characteristic": "power", "all": true]))
        XCTAssertNil(MuseHomeKit.Query(["characteristic": "power"]))
        XCTAssertNil(MuseHomeKit.Query(["room": "", "characteristic": "power"]))
        XCTAssertNil(MuseHomeKit.Query(["room": "Kitchen", "characteristic": "power", "all": "true"]))
    }


    func testReplyQuestionIsBoundToAcknowledgedSideChat() throws {
        let timeline = MuseChatTimeline()
        timeline.expectRequest()
        _ = timeline.acknowledge(["result": ["message_id": "user", "session_id": "side"]])
        let updates = timeline.feed([
            "type": "event", "event": "message.assistant",
            "payload": [
                "message_id": "assistant", "reply_to_message_id": "user",
                "session_id": "side", "role": "assistant", "display_text": "Choose",
                "widgets": [["kind": "option", "id": "w1", "data": ["options": ["A", "B"]]]]
            ]
        ])
        let questions = updates.compactMap { update -> MuseReplyQuestion? in
            if case .replyQuestion(let question) = update { return question }
            return nil
        }
        XCTAssertEqual(questions.count, 1)
        XCTAssertEqual(questions.first?.chatID, "side")
        XCTAssertEqual(questions.first?.choices, ["A", "B"])
        let foreign = timeline.feed([
            "type": "event", "event": "message.assistant",
            "payload": [
                "message_id": "other", "session_id": "elsewhere",
                "reply_to_message_id": "user", "role": "assistant",
                "widgets": [["kind": "option", "id": "w2", "data": ["options": ["X"]]]]
            ]
        ])
        XCTAssertTrue(foreign.isEmpty)
    }

    func testReplyOptionStateUpdatesLockTheMatchingSideChatQuestion() throws {
        let timeline = MuseChatTimeline()
        timeline.expectRequest()
        _ = timeline.acknowledge(["result": ["message_id": "user", "session_id": "side"]])
        let message = [
            "type": "event", "event": "message.assistant",
            "payload": [
                "message_id": "assistant-msg-assistant", "reply_to_message_id": "user",
                "session_id": "side", "role": "assistant", "display_text": "Choose",
                "widgets": [[
                    "kind": "option", "id": "w1", "data": ["options": ["A", "B"]],
                    "state": ["version": 1, "data": [:]]
                ]]
            ]
        ] as [String: Any]
        let initial = try XCTUnwrap(timeline.feed(message).compactMap { update -> MuseReplyQuestion? in
            if case .replyQuestion(let question) = update { return question }
            return nil
        }.first)
        XCTAssertEqual(initial.baseVersion, 1)
        XCTAssertFalse(initial.hasSelection)

        XCTAssertEqual(initial.messageID, "assistant")
        var gate = MuseReplySelectionGate(question: initial)
        let selection = try gate.select(index: 0, chatID: "side")
        XCTAssertEqual(selection.messageOrigin["message_id"] as? String, "assistant-msg-assistant")

        let update = timeline.feed([
            "type": "event", "event": "widget.state_updated",
            "payload": [
                "session_id": "side", "host_message_id": "assistant", "widget_id": "w1",
                "state": ["version": 2, "data": ["selectedText": "B"]]
            ]
        ])
        let selected = try XCTUnwrap(update.compactMap { item -> MuseReplyQuestion? in
            if case .replyQuestion(let question) = item { return question }
            return nil
        }.first)
        XCTAssertTrue(selected.hasSelection)
        XCTAssertEqual(selected.selectedText, "B")
        XCTAssertEqual(selected.baseVersion, 2)

        let repeated = timeline.feed(message).compactMap { item -> MuseReplyQuestion? in
            if case .replyQuestion(let question) = item { return question }
            return nil
        }.first
        XCTAssertTrue(repeated?.hasSelection == true)
        XCTAssertTrue(timeline.feed([
            "type": "event", "event": "widget.state_updated",
            "payload": [
                "session_id": "other", "host_message_id": "assistant", "widget_id": "w1",
                "state": ["version": 3, "data": ["selectedText": "A"]]
            ]
        ]).isEmpty)
    }

    func testReplyOptionSelectionIncludesStateMutationAndCannotBeRepeated() throws {
        let question = try MuseReplyQuestion(
            chatID: "side",
            messageID: "question",
            widget: [
                "kind": "option", "id": "widget",
                "data": ["options": ["Red", "Green"]],
                "state": ["version": 7, "data": [:]]
            ],
            fallbackTitle: "Pick"
        )
        var gate = MuseReplySelectionGate(question: question)
        let selection = try gate.select(index: 1, chatID: "side")
        XCTAssertEqual(selection.label, "Green")
        XCTAssertEqual(selection.messageOrigin["option_index"] as? Int, 1)
        XCTAssertEqual(selection.messageOrigin["message_id"] as? String, "question")
        XCTAssertEqual(selection.stateMutation?["base_version"] as? Int, 7)
        XCTAssertEqual(selection.stateMutation?["state"] as? [String: String], ["selectedText": "Green"])
        XCTAssertThrowsError(try gate.select(index: 1, chatID: "side"))
    }

    func testIdentityConventionsMatchMuseApps() {
        let identity = DeviceIdentity(mac: "02:11:22:aa:bb:cc")
        XCTAssertEqual(identity.suffix, "aabbcc")
        XCTAssertEqual(identity.nodeID, "homelink-aabbcc")
        XCTAssertEqual(identity.deviceID, "hatch-link:02:11:22:aa:bb:cc")
        XCTAssertEqual(identity.bluetoothName, "MuseGadgetAABBCC")
    }

    func testH264DepacketizerWaitsForAKeyframeAndDropsOnLoss() {
        func packet(_ seq: UInt16, _ payload: [UInt8], marker: Bool) -> MuseRTPPacket {
            MuseRTPPacket(payloadType: 127, marker: marker, sequence: seq, timestamp: 0, ssrc: 201, payload: Data(payload))
        }
        let depacketizer = MuseH264Depacketizer()
        // A P-frame before any keyframe is not shown.
        XCTAssertNil(depacketizer.push(packet(1, [0x41, 1, 2], marker: true)))
        // STAP-A with SPS and PPS, then an IDR slice split in two FU-A fragments.
        XCTAssertNil(depacketizer.push(packet(2, [0x18, 0, 2, 0x67, 9, 0, 2, 0x68, 8], marker: false)))
        XCTAssertNil(depacketizer.push(packet(3, [0x7C, 0x85, 0xAA], marker: false)))
        let unit = depacketizer.push(packet(4, [0x7C, 0x45, 0xBB], marker: true))
        XCTAssertEqual(unit, [Data([0x67, 9]), Data([0x68, 8]), Data([0x65, 0xAA, 0xBB])])
        XCTAssertFalse(depacketizer.needsKeyframe)
        // A lost packet drops the unit and waits for the next keyframe.
        XCTAssertNil(depacketizer.push(packet(6, [0x41, 3], marker: true)))
        XCTAssertTrue(depacketizer.needsKeyframe)
        XCTAssertNil(depacketizer.push(packet(7, [0x41, 4], marker: true)))
        XCTAssertNotNil(depacketizer.push(packet(8, [0x65, 5], marker: true)))
    }

    func testRTPReorderBufferReconstructsOutOfOrderKeyframesAndHandlesWrapAround() {
        func packet(_ seq: UInt16, _ payload: [UInt8], marker: Bool) -> MuseRTPPacket {
            MuseRTPPacket(payloadType: 127, marker: marker, sequence: seq, timestamp: 90_000, ssrc: 201, payload: Data(payload))
        }
        let reorder = MuseRTPReorderBuffer(maxWindow: 8)
        let depacketizer = MuseH264Depacketizer()

        // Sequence wrap-around: 65534 -> 65535 -> 0 -> 1 arriving out of order as 65534, 0, 1, 65535.
        let p0 = packet(65534, [0x18, 0, 2, 0x67, 9, 0, 2, 0x68, 8], marker: false)
        let p1 = packet(65535, [0x7C, 0x85, 0xAA], marker: false)
        let p2 = packet(0, [0x7C, 0x05, 0xBB], marker: false)
        let p3 = packet(1, [0x7C, 0x45, 0xCC], marker: true)

        var units: [[Data]] = []
        for incoming in [p0, p2, p3, p1, p2] { // includes duplicate p2
            for ordered in reorder.push(incoming) {
                if let unit = depacketizer.push(ordered) { units.append(unit) }
            }
        }
        XCTAssertEqual(units.count, 1)
        XCTAssertEqual(units.first, [Data([0x67, 9]), Data([0x68, 8]), Data([0x65, 0xAA, 0xBB, 0xCC])])
        XCTAssertFalse(depacketizer.needsKeyframe)

        let prepared = MuseVideoPreparedUnit.prepare(nals: units[0], rtpTimestamp: 90_000)
        XCTAssertTrue(prepared.isKeyframe)
        XCTAssertEqual(prepared.sps, Data([0x67, 9]))
        XCTAssertEqual(prepared.pps, Data([0x68, 8]))
        XCTAssertEqual(prepared.byteCount, 4 + 4)
        XCTAssertNotNil(prepared.blockBuffer)
    }

    func testVMVideoStatesReachTwoGadgetsAndSurviveReconnect() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let source = root.appendingPathComponent("sample.gif")
        let video = root.appendingPathComponent("sample.mp4")
        try sampleGIF(frames: 2).write(to: source)
        try MuseAvatarVideoBuilder.build(source: source, destination: video)
        let clip = try Data(contentsOf: video)
        let states = ["idle", "listening", "thinking", "speaking", "call_speaking"]
        let variants = Dictionary(uniqueKeysWithValues: states.map {
            ($0, ["light": "/api/gadget/identity/avatar?variant=\($0)&media=video&appearance=light"])
        })
        let identity = try JSONSerialization.data(withJSONObject: [
            "ok": true, "result": ["avatar": ["video_variants": variants]]
        ])
        let defaults = UserDefaults.standard
        let previous = defaults.object(forKey: "avatarSyncOff")
        defer { defaults.set(previous, forKey: "avatarSyncOff") }
        defaults.removeObject(forKey: "avatarSyncOff")
        for node in ["phone", "tablet"] {
            let store = MuseAvatarStore(directory: root.appendingPathComponent(node, isDirectory: true))
            let service = MuseVMImageService(store: store)
            service.selectVM(nodeID: node, vmID: "one")
            XCTAssertTrue(service.avatarVideoFiles().isEmpty)
            // A physical host can publish unrelated avatar updates while its real VM
            // connects. Wait only for the files in this test's isolated cache.
            let received = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
                Set(service.avatarVideoFiles().keys) == Set(states)
            }, object: nil)
            service.requestGadgetAPI = { request in
                if request.path == MuseGadgetRoute.identity {
                    return MuseGadgetResponse(status: 200, headers: [:], body: identity)
                }
                XCTAssertTrue(request.path.hasPrefix("/api/gadget/identity/avatar?"))
                return MuseGadgetResponse(status: 200, headers: ["etag": "\"clip\""], body: clip)
            }
            service.syncFromVM(preferDark: false)
            wait(for: [received], timeout: 8)
            let files = service.avatarVideoFiles()
            XCTAssertEqual(Set(files.keys), Set(states))
            let reopened = MuseVMImageService(store: store)
            reopened.setPreferredAppearance(dark: false)
            XCTAssertEqual(reopened.avatarVideoFiles(), files)
            reopened.selectVM(nodeID: node, vmID: "two")
            XCTAssertTrue(reopened.avatarVideoFiles().isEmpty)
            XCTAssertNil(reopened.currentAvatar())
            reopened.selectVM(nodeID: node, vmID: "one")
            XCTAssertEqual(reopened.avatarVideoFiles(), files)
            var result: CommandResult?
            reopened.playAvatar(name: "working") { result = $0 }
            XCTAssertEqual(result?.value["playing"] as? String, "thinking")
            XCTAssertEqual(result?.value["duration_ms"] as? Int, 1000)
        }
    }

    func testReconnectRevalidatesEachStateIndependently() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = MuseAvatarStore(directory: root)
        let theme = MuseAvatarStore(directory: root.appendingPathComponent("light", isDirectory: true))
        let transfers = MuseAvatarStore(directory: root.appendingPathComponent("transfers", isDirectory: true))
        let defaults = UserDefaults.standard
        let previous = defaults.object(forKey: "avatarSyncOff")
        defer { defaults.set(previous, forKey: "avatarSyncOff") }
        defaults.removeObject(forKey: "avatarSyncOff")
        // Files left by earlier builds must not mask either SDK rendition.
        for folder in [theme.storageDirectory, transfers.storageDirectory, root.appendingPathComponent("dark")] {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try Data([1]).write(to: folder.appendingPathComponent("idle.mp4"), options: .withoutOverwriting)
            try Data([2]).write(to: folder.appendingPathComponent("speaking.mp4"), options: .withoutOverwriting)
        }
        var variants = [String: [String: String]]()
        for name in ["idle", "speaking"] {
            let path = "/api/gadget/identity/avatar?variant=\(name)&media=video"
            variants[name] = ["light": path]
            let tag = name == "idle" ? "\"v1\"" : "\"v2\""
            theme.setGadgetClipReference(try MuseAvatarReference(path: path, revision: "1", etag: tag), for: name)
        }
        let body = try JSONSerialization.data(withJSONObject: [
            "ok": true, "result": ["updated_ms": 2, "avatar": ["video_variants": variants]]
        ])
        let service = MuseVMImageService(store: store)
        service.selectVM(nodeID: "phone", vmID: "one")
        let revalidated = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            ["idle", "speaking"].allSatisfy { theme.gadgetClipReference(of: $0)?.revision == "2" }
        }, object: nil)
        service.requestGadgetAPI = { request in
            if request.path == MuseGadgetRoute.identity {
                return MuseGadgetResponse(status: 200, headers: [:], body: body)
            }
            XCTAssertEqual(request.headers["If-None-Match"], request.path.contains("idle") ? "\"v1\"" : "\"v2\"")
            return MuseGadgetResponse(status: 304, headers: [:], body: Data())
        }
        service.syncFromVM(preferDark: false)
        wait(for: [revalidated], timeout: 3)
        let files = service.avatarVideoFiles()
        XCTAssertEqual(files["idle"], theme.videoFiles()["idle"])
        XCTAssertEqual(files["speaking"], theme.videoFiles()["speaking"])
    }

    func testOnlyGadgetThemeFilesAreShown() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let service = MuseVMImageService(store: MuseAvatarStore(directory: root))
        for folder in [root, root.appendingPathComponent("transfers")] {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try Data([1]).write(to: folder.appendingPathComponent("idle.mp4"))
            try Data([2]).write(to: folder.appendingPathComponent("avatar.png"))
        }
        service.setPreferredAppearance(dark: true)
        XCTAssertNil(service.currentAvatar())
        XCTAssertTrue(service.avatarVideoFiles().isEmpty)
        let light = root.appendingPathComponent("light", isDirectory: true)
        try FileManager.default.createDirectory(at: light, withIntermediateDirectories: true)
        let waking = light.appendingPathComponent("waking.mp4")
        try Data([3]).write(to: waking)
        service.setPreferredAppearance(dark: false)
        XCTAssertEqual(service.avatarVideoFiles(), ["waking": waking])
        XCTAssertNil(service.currentAvatar())
        service.setPreferredAppearance(dark: true)
        XCTAssertTrue(service.avatarVideoFiles().isEmpty)
    }

    func testOfficialGadgetAvatarIdentitySkipsLegacyWorkspaceManifest() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer {
            try? FileManager.default.removeItem(at: directory)
            UserDefaults.standard.removeObject(forKey: "avatarSyncOff")
        }
        UserDefaults.standard.removeObject(forKey: "avatarSyncOff")
        let store = MuseAvatarStore(directory: directory)
        let service = MuseVMImageService(store: store)
        let png = try samplePNG()

        let syncedStill = expectation(description: "Official avatar still saved")
        var didFulfill = false
        let observer = NotificationCenter.default.addObserver(
            forName: .museAvatarChanged, object: nil, queue: .main
        ) { _ in
            guard !didFulfill, service.currentAvatar() != nil else { return }
            didFulfill = true
            syncedStill.fulfill()
        }
        defer { NotificationCenter.default.removeObserver(observer) }

        service.readVMFile = { _, _, _ in
            XCTFail("Legacy workspace/pal-again/avatars.json must not be read when Gadget API returns an avatar")
        }
        service.requestGadgetAPI = { req in
            if req.path == MuseGadgetRoute.identity {
                let json = #"""
                {"ok":true,"result":{"updated_ms":100,"avatar":{"image":{"light":"/api/gadget/identity/avatar?id=1"}}}}
                """#
                return MuseGadgetResponse(status: 200, headers: [:], body: Data(json.utf8))
            }
            return MuseGadgetResponse(status: 200, headers: ["etag": "\"v1\""], body: png)
        }

        service.syncFromVM()
        wait(for: [syncedStill], timeout: 3.0)
        XCTAssertNotNil(service.currentAvatar())
    }

    func testCameraCaptureAcceptsFrontAndBackAndRejectsUnknownArguments() {
        XCTAssertEqual(MuseCameraLens(arguments: [:]), .front)
        XCTAssertEqual(MuseCameraLens(arguments: ["camera": " "]), .front)
        XCTAssertEqual(MuseCameraLens(arguments: ["camera": " ФРОНТАЛЬНАЯ "]), .front)
        XCTAssertEqual(MuseCameraLens(arguments: ["camera": "задняя"]), .back)
        XCTAssertEqual(MuseCameraLens(arguments: ["camera": "back"]), .back)
        XCTAssertEqual(MuseCameraLens(arguments: ["camera": "rear"]), .back)
        XCTAssertEqual(MuseCameraLens(arguments: ["camera": "front"]), .front)
        XCTAssertEqual(MuseCameraLens(arguments: ["camera": "selfie"]), .front)
        XCTAssertNil(MuseCameraLens(arguments: ["camera": "telephoto"]))
        XCTAssertNil(MuseCameraLens(arguments: ["camera": 1]))
        XCTAssertNil(MuseCameraLens(arguments: ["camera": "front", "extra": true]))
    }

    func testSandboxMarkupExtractsImagesAndWorkspaceFilesSafely() {
        let message = """
        Вот график и отчёт:
        ![График скорости](sandbox:/workspace/charts/speed%20test.png)
        Скачай текстовый файл [pal-again-test.txt](sandbox://workspace/pal-again-test.txt) или [лог](sandbox:/home/muse/workspace/logs/run.txt).
        Опасная ссылка [плохо](sandbox://workspace/../etc/passwd) не должна попасть во вложения.
        """
        let parsed = MuseSandboxMarkup.parse(message)
        XCTAssertEqual(parsed.attachments, [
            MuseSandboxAttachment(vmPath: "workspace/charts/speed test.png", displayName: "speed test.png", isImage: true),
            MuseSandboxAttachment(vmPath: "workspace/pal-again-test.txt", displayName: "pal-again-test.txt", isImage: false),
            MuseSandboxAttachment(vmPath: "workspace/logs/run.txt", displayName: "лог", isImage: false)
        ])
        XCTAssertFalse(parsed.text.contains("sandbox:/workspace/charts"))
        XCTAssertFalse(parsed.text.contains("sandbox://workspace/pal-again-test.txt"))
        XCTAssertTrue(parsed.text.contains("pal-again-test.txt"))
    }

    func testSharedChatAttachmentMarkupFindsPlayableFilesAndKeepsGenericFiles() {
        let message = """
        [Test WAV](sandbox:/workspace/audio/sample%20file.WAV)
        [MP3](/workspace/audio/other.mp3?download=1)
        sandbox:/workspace/audio/voice.m4a
        [same again](sandbox:/workspace/audio/voice.m4a)
        [Document](workspace/report.txt)
        ![Photo](sandbox:/workspace/photo.png)
        [Unsafe](sandbox:/workspace/../escape.wav)
        [Remote](https://example.invalid/workspace/speech.wav)
        """
        let parsed = MuseSandboxMarkup.parse(message)
        XCTAssertEqual(parsed.attachments.map(\.vmPath), [
            "workspace/audio/sample file.WAV", "workspace/audio/other.mp3",
            "workspace/audio/voice.m4a", "workspace/report.txt", "workspace/photo.png"
        ])
        XCTAssertEqual(parsed.attachments.map(\.isAudio), [true, true, true, false, false])
        XCTAssertEqual(parsed.attachments.map(\.isImage), [false, false, false, false, true])
        XCTAssertEqual(parsed.attachments.first?.displayName, "Test WAV")
        XCTAssertEqual(parsed.attachments[3].displayName, "Document")
        XCTAssertFalse(parsed.text.contains("Test WAV"))
        XCTAssertFalse(parsed.text.contains("Document"))
        XCTAssertTrue(parsed.text.contains("https://example.invalid/workspace/speech.wav"))
        XCTAssertFalse(parsed.text.contains("sandbox:/workspace/audio/voice.m4a"))
        XCTAssertEqual(MuseChatAudioPlayback.clock(65.9), "1:05")
    }

    func testExplicitChatCopyUsesOnlyPlainTextPasteboardRepresentation() throws {
        let name = UIPasteboard.Name("pal-chat-copy-test-" + UUID().uuidString)
        let pasteboard = try XCTUnwrap(UIPasteboard(name: name, create: true))
        defer { UIPasteboard.remove(withName: name) }
        MuseChatPlainTextClipboard.copy("**Проверка**\nEnglish", markdown: true, to: pasteboard)
        XCTAssertEqual(pasteboard.string, "Проверка\nEnglish")
        XCTAssertEqual(Set(pasteboard.items.flatMap(\.keys)), ["public.utf8-plain-text"])
        MuseChatPlainTextClipboard.copy("Raw **text**", to: pasteboard)
        XCTAssertEqual(pasteboard.string, "Raw **text**")
        XCTAssertEqual(Set(pasteboard.items.flatMap(\.keys)), ["public.utf8-plain-text"])
    }

    func testStandaloneAttachmentLabelDoesNotDuplicateCard() {
        let only = MuseSandboxMarkup.parse("[test.wav](sandbox:/workspace/test.wav)")
        XCTAssertEqual(only.text, "")
        XCTAssertEqual(only.attachments.first?.displayName, "test.wav")
        let withProse = MuseSandboxMarkup.parse("Here is the file.\n[Report](sandbox:/workspace/report.md)")
        XCTAssertEqual(withProse.text, "Here is the file.")
        XCTAssertEqual(withProse.attachments.first?.displayName, "Report")
        let inline = MuseSandboxMarkup.parse("Open [Report](sandbox:/workspace/report.md) now.")
        XCTAssertEqual(inline.text, "Open Report now.")
    }

    func testHistoryAudioPresentationPreservesCardWhenProseMentionsPath() throws {
        let json: [String: Any] = ["chat_events": [[
            "role": "assistant", "message_id": "audio-synthetic-1",
            "display_text": "Saved to workspace/test.wav",
            "payload": ["data": ["audio": ["path": "workspace/test.wav"]]]
        ]]]
        let messages = MuseServerHistory.parse(try JSONSerialization.data(withJSONObject: json))
        let markup = MuseSandboxMarkup.parse(try XCTUnwrap(messages.first?.text))
        XCTAssertEqual(markup.attachments.map(\.vmPath), ["workspace/test.wav"])
        XCTAssertEqual(markup.attachments.first?.isAudio, true)
    }

    func testCallHangupCommandAndIdleTimeoutOptions() {
        XCTAssertEqual(MuseCallIdleTimeout.allCases.map(\.rawValue), [30, 45, 60, 120, 300, 900, 1_800, 3_600])
        let permissions = PermissionCenter()
        let services = NativeCommandServices(permissions: permissions)
        var didHangUp = false
        services.onRemoteHangUp = {
            didHangUp = true
            return true
        }
        var result: CommandResult?
        services.hangUpCall { result = $0 }
        XCTAssertTrue(didHangUp)
        XCTAssertEqual(result?.success, true)
    }

    func testOpusThroughAudioToolboxRoundTrips() throws {
        let encoder = try MuseOpusEncoder()
        let decoder = try MuseOpusDecoder()
        var tone = Data()
        for frame in 0..<5 {
            for index in 0..<960 {
                let sample = Int16(8_000 * sin(2 * Double.pi * 440 * Double(frame * 960 + index) / 48_000))
                withUnsafeBytes(of: sample.littleEndian) { tone.append(contentsOf: $0) }
            }
        }
        var decoded = Data()
        for frame in 0..<5 {
            let packet = try encoder.encode(tone.subdata(in: frame * 1_920..<(frame + 1) * 1_920))
            XCTAssertGreaterThan(packet.count, 0)
            XCTAssertLessThan(packet.count, 400)
            decoded.append(try decoder.decode(packet))
        }
        XCTAssertGreaterThan(decoded.count, 0)
    }

    func testSRTPMatchesRFC3711AndRoundTrips() throws {
        func hex(_ text: String) -> Data {
            Data(stride(from: 0, to: text.count, by: 2).map {
                UInt8(text[text.index(text.startIndex, offsetBy: $0)..<text.index(text.startIndex, offsetBy: $0 + 2)], radix: 16)!
            })
        }
        // RFC 3711 appendix B.3: key derivation test vectors.
        let session = try MuseSRTPSession(keyAndSalt: hex("E1F97A0D3E018BE0D64FA32C06DE4139") + hex("0EC675AD498AFEEBB6960B3AABE6"))
        XCTAssertEqual(session.rtpKeys.encryption, hex("C61E7A93744F39EE10734AFE3FF7A087"))
        XCTAssertEqual(Data(session.rtpKeys.salt), hex("30CBBC08863D8C85D49DB34A9AE1"))
        XCTAssertEqual(session.rtpKeys.authentication, hex("CEBE321F6FF7716B6FD4AB49AF256A156D38BAA4"))

        // One key for both ends, as in a call: what one side protects the other reads back once.
        var key = [UInt8](repeating: 0, count: 30)
        _ = SecRandomCopyBytes(kSecRandomDefault, key.count, &key)
        let sender = try MuseSRTPSession(keyAndSalt: Data(key))
        let receiver = try MuseSRTPSession(keyAndSalt: Data(key))
        let packet = MuseRTPPacket.build(payloadType: 111, sequence: 65_535, timestamp: 960, ssrc: 200, payload: Data("opus".utf8))
        let protected = try sender.protectRTP(packet)
        XCTAssertNotEqual(protected.dropLast(10), packet)
        let read = try MuseRTPPacket.parse(try receiver.unprotectRTP(protected))
        XCTAssertEqual(read.payload, Data("opus".utf8))
        XCTAssertEqual(read.sequence, 65_535)
        XCTAssertThrowsError(try receiver.unprotectRTP(protected), "a replay is refused")
        var tampered = [UInt8](try sender.protectRTP(MuseRTPPacket.build(payloadType: 111, sequence: 0, timestamp: 1_920, ssrc: 200, payload: Data([1]))))
        tampered[12] ^= 1
        XCTAssertThrowsError(try receiver.unprotectRTP(Data(tampered)), "a changed packet fails authentication")

        let pli = MuseRTPPacket.pictureLossIndication(sender: 101, media: 201)
        XCTAssertTrue(MuseRTPPacket.isRTCP(pli))
        XCTAssertEqual(try receiver.unprotectRTCP(try sender.protectRTCP(pli)), pli)
    }

    func testVideoCallJoinPiecesMatchTheSDK() throws {
        // zlib's CRC-32 check value, which STUN's FINGERPRINT uses.
        XCTAssertEqual(MuseSTUN.crc32(Data("123456789".utf8)), 0xCBF4_3926)

        // A STUN check is 20 bytes of header plus attributes, authenticated with the password.
        let check = MuseSTUN.bindingRequest(username: "server:cl", password: "pw", priority: 1, tieBreaker: 2)
        XCTAssertTrue(MuseSTUN.isSTUN(check.packet))
        XCTAssertEqual(check.packet.count % 4, 0)

        // The JOIN reads back as a header struct and a body with joinRequest's fields.
        let offer = MuseCallJoinOffer.make(threadID: "t1", edgeHost: "edge.example", edgePort: 3478, vipType: 8, video: true)
        var reader = MuseThriftReader(offer.payload)
        let header = try reader.structure()
        let body = try reader.structure()
        XCTAssertEqual(header[1] as? Data, Data(offer.clientSessionID.utf8))
        XCTAssertEqual(header[3] as? Int, Int(offer.transactionID))
        let join = try XCTUnwrap(body[1] as? [Int: Any])
        XCTAssertEqual(join[1] as? Data, Data(offer.clientUfrag.utf8))
        XCTAssertEqual(join[6] as? Data, Data("edge.example:3478".utf8))
        XCTAssertEqual(join[12] as? Int, 2)
        XCTAssertEqual(join[13] as? Int, 8)
        XCTAssertEqual(join[14] as? Bool, false)
        let secrets = try XCTUnwrap(join[3] as? [Int: Any])
        XCTAssertEqual(secrets[1] as? Data, Data(offer.srtpKey.base64EncodedString().utf8))
        XCTAssertEqual(offer.srtpKey.count, 30)

        // The DTLS identity is a certificate iOS itself can parse.
        let identity = MuseDTLSIdentity.make()
        let base64 = identity.certificatePEM
            .replacingOccurrences(of: "-----BEGIN CERTIFICATE-----", with: "")
            .replacingOccurrences(of: "-----END CERTIFICATE-----", with: "")
            .replacingOccurrences(of: "\n", with: "")
        let der = try XCTUnwrap(Data(base64Encoded: base64))
        XCTAssertNotNil(SecCertificateCreateWithData(nil, der as CFData))
        XCTAssertTrue(identity.fingerprint.hasPrefix("sha-256 "))
        XCTAssertEqual(identity.fingerprint.split(separator: ":").count, 32)
        XCTAssertTrue(identity.privateKeyPEM.hasPrefix("-----BEGIN PRIVATE KEY-----"))
    }

    func testVoiceRoutesReadAudioAndSplitStreamedLines() throws {
        let pcm = Data([1, 0, 2, 0, 3, 0, 4, 0])
        let delta: [String: Any] = ["type": "response.output_audio.delta", "delta": pcm.base64EncodedString()]
        XCTAssertEqual(MuseVoiceEvents.audio(from: delta), pcm)
        let continuous: [String: Any] = ["type": "continuous_audio_video.delta", "audio_delta": [
            "format": ["type": "audio/pcm", "rate": 24_000], "audio_frames": pcm.base64EncodedString()
        ]]
        XCTAssertEqual(MuseVoiceEvents.audio(from: continuous), pcm)
        let wrongRate: [String: Any] = ["type": "continuous_audio_video.delta", "audio_delta": [
            "format": ["rate": 16_000], "audio_frames": pcm.base64EncodedString()
        ]]
        XCTAssertNil(MuseVoiceEvents.audio(from: wrongRate))
        XCTAssertNil(MuseVoiceEvents.audio(from: ["type": "hatch.voice.session"]))

        var lines = MuseNDJSONLines()
        XCTAssertTrue(lines.feed(Data("{\"type\":\"par".utf8)).isEmpty)
        let records = lines.feed(Data("tial\"}\nnot json\n{\"type\":\"final\"}\n".utf8))
        XCTAssertEqual(records.compactMap { $0["type"] as? String }, ["partial", "final"])

        let append = try XCTUnwrap(JSONSerialization.jsonObject(with: MuseVoiceEvents.appendLine(pcm).dropLast()) as? [String: Any])
        XCTAssertEqual(append["type"] as? String, "input_audio_buffer.append")
        XCTAssertEqual(append["audio"] as? String, pcm.base64EncodedString())
        XCTAssertEqual(MuseRuntime.spokenTurnHint["device"] as? String, "mcu-wearable")
    }

    // Fixed fixtures independently validated by the SDK's Python validate_pack.
    private func sdkPixelFixtures() throws -> (Data, Data) {
        (try XCTUnwrap(Data(base64Encoded: "TVNQSVgwMQBEAgAAEAAQAAIAAAAPAAAAAAECAwQFBgcICQoLDA0ODxAREhMUFRYXGBkaGxwdHh/MKpTrynmFqgD4AAAAAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBgAD//////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////w==")),
         try XCTUnwrap(Data(base64Encoded: "TVNQSVgwMgCABgAAEAAQAAIAAAAPAAAAAAECAwQFBgcICQoLDA0ODxAREhMUFRYXGBkaGxwdHh99zlKY2zL1NAAAAQABAAAAZAACAAQCAADMKpTrAPgAAAABAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQGAAP//////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////AwAAAAIAAAAUAAIABAIAAMwqlOsA+AAAAAEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAYAA///////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////0AQIABAIAAMwqlOsA+AAAAAEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAYAA//////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////8=")))
    }

    private func repairPixelPackCRC(_ data: inout Data) {
        func le32(_ n: UInt32) -> [UInt8] {
            (0..<4).map { UInt8(truncatingIfNeeded: n >> (8 * $0)) }
        }
        data.replaceSubrange(8..<12, with: le32(UInt32(data.count)))
        data.replaceSubrange(56..<60, with: le32(MuseSTUN.crc32(Data(data.dropFirst(64)))))
        data.replaceSubrange(60..<64, with: le32(MuseSTUN.crc32(Data(data.prefix(60)))))
    }

    func testPixelAvatarStaticAndAnimatedSDKPacks() throws {
        let (v1, v2) = try sdkPixelFixtures()
        let still = try MusePixelAvatarPack.parse(v1)
        XCTAssertEqual(still.width, 16)
        XCTAssertEqual(still.height, 16)
        XCTAssertEqual(still.sourceKey, Data((0..<32).map { UInt8($0) }))
        let rgba = try XCTUnwrap(still.actions[.idle]?.frames.first?.rgba)
        XCTAssertEqual(Array(rgba.prefix(12)), [128, 0, 0, 128, 0, 0, 0, 0, 0, 0, 0, 255])
        XCTAssertEqual(still.resolvedAction(.speaking), .idle)
        let animated = try MusePixelAvatarPack.parse(v2)
        XCTAssertEqual(animated.actions[.idle]?.loops, true)
        XCTAssertEqual(animated.actions[.working]?.loops, false)
        XCTAssertEqual(animated.actions[.working]?.frames.map(\.durationMS), [20, 500])
        XCTAssertEqual(animated.resolvedAction(.thinking), .working)
        XCTAssertEqual(animated.resolvedAction(.listening), .idle)
    }

    func testPixelAvatarRejectsCorruptLengthCRCAndPalette() throws {
        let (v1, v2) = try sdkPixelFixtures()
        XCTAssertThrowsError(try MusePixelAvatarPack.parse(Data(v1.dropLast())))
        XCTAssertThrowsError(try MusePixelAvatarPack.parse(Data(count: 65_537)))
        var corrupt = v1
        corrupt[64] ^= 1
        XCTAssertThrowsError(try MusePixelAvatarPack.parse(corrupt))
        // Invalid index even on the transparent second pixel, with valid pack CRCs.
        corrupt = v1
        corrupt[69] = 2
        repairPixelPackCRC(&corrupt)
        XCTAssertThrowsError(try MusePixelAvatarPack.parse(corrupt))
        corrupt = v2
        corrupt[84] ^= 1
        repairPixelPackCRC(&corrupt)
        XCTAssertThrowsError(try MusePixelAvatarPack.parse(corrupt)) // inner frame CRC
    }

    func testPixelAvatarRejectsInvalidActionsDurationsAndTrailingBytes() throws {
        let (_, v2) = try sdkPixelFixtures()
        let mutations: [(Int, UInt8)] = [(64, 1), (66, 0), (72, 19), (70, 1)]
        for (offset, value) in mutations {
            var corrupt = v2
            corrupt[offset] = value
            repairPixelPackCRC(&corrupt)
            XCTAssertThrowsError(try MusePixelAvatarPack.parse(corrupt))
        }
        var trailing = v2
        trailing.append(0)
        repairPixelPackCRC(&trailing)
        XCTAssertThrowsError(try MusePixelAvatarPack.parse(trailing))
    }

    func testNDJSONDropsOversizedLinesWithoutReadingTheirSuffix() {
        var lines = MuseNDJSONLines(maxLine: 24)
        XCTAssertTrue(lines.feed(Data(repeating: 0x78, count: 25)).isEmpty)
        let next = lines.feed(Data("{\"type\":\"bogus\"}\n{\"type\":\"final\"}\n".utf8))
        XCTAssertEqual(next.compactMap { $0["type"] as? String }, ["final"])

        let tooLong = "{\"text\":\"12345678901234567890123456\"}\n{\"type\":\"partial\"}\n"
        XCTAssertEqual(lines.feed(Data(tooLong.utf8)).compactMap { $0["type"] as? String }, ["partial"])
        var exact = MuseNDJSONLines(maxLine: 2)
        XCTAssertTrue(exact.feed(Data("{}".utf8)).isEmpty)
        XCTAssertEqual(exact.feed(Data("\n".utf8)).count, 1)
    }

    func testDictationCommitsSegmentsAndWaitsForSuccessfulStreamEnd() {
        var transcript = MuseDictationTranscript()
        transcript.receive(["type": "session", "session_id": "dictation"])
        transcript.receive(["type": "partial", "text": "hel"])
        transcript.receive(["type": "partial", "text": "hello"])
        XCTAssertEqual(transcript.text, "hello")
        transcript.receive(["type": "final", "text": "Hello."])
        XCTAssertFalse(transcript.isFinal)
        transcript.receive(["type": "partial", "text": "how"])
        XCTAssertEqual(transcript.text, "Hello. how")
        transcript.receive(["type": "final", "text": "How are you?"])
        XCTAssertEqual(transcript.text, "Hello. How are you?")
        XCTAssertFalse(transcript.isFinal)
        transcript.finish(status: 200, requestEnded: true, transportSucceeded: true)
        XCTAssertTrue(transcript.isFinal)
        transcript.receive(["type": "final", "text": "stale"])
        XCTAssertEqual(transcript.text, "Hello. How are you?")
    }

    func testDictationKeepsLastPartialOnCleanEndButRejectsErrorsAndEarlyClose() {
        var clean = MuseDictationTranscript()
        clean.receive(["type": "partial", "text": "almost there"])
        clean.finish(status: 200, requestEnded: true, transportSucceeded: true)
        XCTAssertTrue(clean.isFinal)
        XCTAssertEqual(clean.text, "almost there")

        for (status, ended, transport, error) in [(200, false, true, false),
                                                  (503, true, true, false),
                                                  (200, true, false, false),
                                                  (200, true, true, true)] {
            var failed = MuseDictationTranscript()
            failed.receive(["type": "partial", "text": "incomplete"])
            if error { failed.receive(["type": "error", "code": "unavailable"]) }
            failed.finish(status: status, requestEnded: ended, transportSucceeded: transport)
            XCTAssertTrue(failed.isFinished)
            XCTAssertFalse(failed.isFinal)
            XCTAssertEqual(failed.text, "incomplete")
        }
    }

    func testDictationTranscriptLimitKeepsWholeCharactersAndDoesNotAppendAfterFull() {
        var transcript = MuseDictationTranscript(maxBytes: 5)
        transcript.receive(["type": "final", "text": "ééé"])
        XCTAssertEqual(transcript.text, "éé")
        transcript.receive(["type": "final", "text": "a"])
        XCTAssertEqual(transcript.text, "éé")
        transcript.finish(status: 200, requestEnded: true, transportSucceeded: true)
        XCTAssertTrue(transcript.isFinal)
    }

    func testDiagnosticsLogStatesWithoutGadgetNamesOrErrorText() {
        XCTAssertEqual(MuseDiagnostics.label(PairingCoordinator.State.advertising("MuseGadgetA1B2C3")), "advertising")
        XCTAssertEqual(MuseDiagnostics.label(PairingCoordinator.State.failed("token mgst_secret")), "failed")
        XCTAssertEqual(MuseDiagnostics.label(PairingCoordinator.State.connected(mtu: 185)), "connected")
        XCTAssertEqual(MuseDiagnostics.label(PairingCoordinator.State.paired), "paired")
        XCTAssertEqual(MuseDiagnostics.label(MuseRuntimeState.failed("HTTP 401 for homelink-a1b2c3")), "failed")
        XCTAssertEqual(MuseDiagnostics.label(MuseRuntimeState.registered), "registered")
    }

    func testLocalNetworkPermissionIsRemembered() {
        let key = "MuseGadgetLegacy.localNetworkPermission"
        let previous = UserDefaults.standard.object(forKey: key)
        defer {
            if let previous { UserDefaults.standard.set(previous, forKey: key) }
            else { UserDefaults.standard.removeObject(forKey: key) }
        }
        UserDefaults.standard.set(PermissionState.granted.rawValue, forKey: key)

        XCTAssertEqual(PermissionCenter().status(for: .localNetwork), .granted)
    }

    func testDiagnosticsFailureDetailsUseOnlyKnownCodes() {
        let recording = CommandResult(
            success: false,
            value: ["error": "recording_failed"],
            recordingFailure: .audioSession
        )
        XCTAssertEqual(MuseDiagnostics.voiceRecordingFailureDetail(recording), "failure:audio_session")
        XCTAssertEqual(recording.value["error"] as? String, "recording_failed")
        let unknown = CommandResult(success: false, value: ["error": "sensitive text"])
        XCTAssertEqual(MuseDiagnostics.voiceRecordingFailureDetail(unknown), "failure:unknown")
        XCTAssertEqual(MuseDiagnostics.runtimeFailureDetail(.pingTimeout, willRetry: true), "failed:ping_timeout:retry")
        XCTAssertEqual(MuseDiagnostics.runtimeFailureDetail(.registrationRejected, willRetry: false), "failed:registration_rejected:stop")
        XCTAssertEqual(MuseDiagnostics.requestFailureDetail(MuseRuntimeError.requestFailed(503)), "failure:http_503")
        XCTAssertEqual(MuseDiagnostics.requestFailureDetail(MuseRuntimeError.requestFailed(600)), "failure:unknown")
        XCTAssertEqual(MuseDiagnostics.requestFailureDetail(NSError(domain: "sensitive text", code: 42)), "failure:unknown")
    }

    func testTelemetryAcceptsOnlyControlledEventNames() {
        XCTAssertTrue(MuseDiagnostics.allowedEvents.contains("app_launch"))
        XCTAssertTrue(MuseDiagnostics.allowedEvents.contains("pairing_state"))
        XCTAssertTrue(MuseDiagnostics.allowedEvents.contains("call"))
        XCTAssertFalse(MuseDiagnostics.allowedEvents.contains("chat_text"))
        XCTAssertFalse(MuseDiagnostics.allowedEvents.contains("user@example.com"))
    }

    func testOnlyTestFlightBuildsCallThemselvesBeta() {
        XCTAssertTrue(MuseAppVersion.testFlight(receiptName: "sandboxReceipt", debugBuild: false))
        XCTAssertFalse(MuseAppVersion.testFlight(receiptName: "sandboxReceipt", debugBuild: true))
        XCTAssertFalse(MuseAppVersion.testFlight(receiptName: "receipt", debugBuild: false))
        XCTAssertFalse(MuseAppVersion.testFlight(receiptName: nil, debugBuild: false))
        // Xcode can install a sandbox receipt, but a DEBUG build must never label itself TestFlight.
        XCTAssertFalse(MuseAppVersion.isTestFlight)
        XCTAssertEqual(MuseAppVersion.display, MuseAppVersion.current)
    }

    func testPairingAdvertisesANumericFirmwareVersion() {
        XCTAssertEqual(MuseAppVersion.pairingFirmware, MuseAppVersion.current)
        XCTAssertNotNil(
            MuseAppVersion.pairingFirmware.range(
                of: #"^\d+(?:\.\d+){1,2}$"#,
                options: .regularExpression
            )
        )
    }

    func testFreshInstallClearsKeychainButAnUpdateKeepsIt() throws {
        let suite = "FreshInstallReset.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        var clears = 0

        // A new install: nothing in UserDefaults, so the Keychain left by a deleted copy goes.
        XCTAssertTrue(FreshInstallReset.runIfNeeded(defaults: defaults) { clears += 1 })
        XCTAssertEqual(clears, 1)
        // Later launches of the same install leave it alone.
        XCTAssertFalse(FreshInstallReset.runIfNeeded(defaults: defaults) { clears += 1 })
        XCTAssertEqual(clears, 1)

        // An update from a version without the marker already has a device identity.
        defaults.removeObject(forKey: FreshInstallReset.markerKey)
        _ = DeviceIdentityStore(defaults: defaults).loadOrCreate()
        XCTAssertFalse(FreshInstallReset.runIfNeeded(defaults: defaults) { clears += 1 })
        XCTAssertEqual(clears, 1)
    }

    func testBLEFramingRoundTrip() throws {
        let payload = Data((0..<600).map { UInt8($0 % 251) })
        let frames = try BLEFraming.encode(payload, mtu: 80)
        let assembler = BLEChunkAssembler()
        let rebuilt = frames.compactMap(assembler.feed).last
        XCTAssertEqual(rebuilt, payload)
    }

    func testOutOfOrderBLEFrameIsRejected() throws {
        let frames = try BLEFraming.encode(Data(repeating: 7, count: 300), mtu: 64)
        XCTAssertGreaterThan(frames.count, 2)
        let assembler = BLEChunkAssembler()
        XCTAssertNil(assembler.feed(frames[1]))
        XCTAssertNil(assembler.feed(frames[0]))
        XCTAssertNil(assembler.feed(frames[2]))
    }

    func testHKDFExpandMatchesRFC5869Vector() {
        let prk = Data([
            0x07, 0x77, 0x09, 0x36, 0x2c, 0x2e, 0x32, 0xdf, 0x0d, 0xdc, 0x3f,
            0x0d, 0xc4, 0x7b, 0xba, 0x63, 0x90, 0xb6, 0xc7, 0x3b, 0xb5, 0x0f,
            0x9c, 0x31, 0x22, 0xec, 0x84, 0x4a, 0xd7, 0xc2, 0xb3, 0xe5
        ])
        let info = Data([0xf0, 0xf1, 0xf2, 0xf3, 0xf4, 0xf5, 0xf6, 0xf7, 0xf8, 0xf9])
        let output = HKDFTools.expand(prk: prk, info: info, count: 42)
        XCTAssertEqual(output.map { String(format: "%02x", $0) }.joined(),
                       "3cb25f25faacd57a90434f64d0362f2a" +
                       "2d2d0a90cf1a5a4c5db02d56ecc4c5bf" +
                       "34007208d5b887185865")
    }

    func testNoiseCipherMatchesOfficialSDKVector() throws {
        let cipher = MuseNoiseCipherState()
        try cipher.initializeKey(Data(0..<32))
        XCTAssertEqual(
            try cipher.encrypt(ad: Data("ad".utf8), plaintext: Data("hello".utf8)).hex,
            "66d9d9b2da11bae424ce671b6e7ef04a4d98656a32"
        )
        XCTAssertEqual(
            try cipher.encrypt(ad: Data(), plaintext: Data()).hex,
            "367ef8288831557408e102950a16e26a"
        )
    }

    func testControlStreamEnvelopeMatchesOfficialSDK() {
        let request = MuseNoiseWire.startControlStream(streamID: 1)
        XCTAssertEqual(
            request.hex,
            "1219080112150a04504f5354120d2f6c696e6b2d636f6e74726f6c"
        )
        XCTAssertEqual(
            MuseNoiseWire.noiseFrame(payload: request, chunkID: 7).hex,
            "08071801221b1219080112150a04504f5354120d2f6c696e6b2d636f6e74726f6c"
        )
    }

    func testChatRequestEnvelopeMatchesOfficialSDK() {
        let request = MuseNoiseWire.applicationRequest(
            streamID: 2,
            method: "POST",
            path: "/chat/stream",
            headers: [
                MuseHTTPHeader(name: "Content-Type", value: "application/json"),
                MuseHTTPHeader(name: "x-app-id", value: "musegadget")
            ],
            body: Data(#"{"message":"hi"}"#.utf8),
            endBody: true
        )
        XCTAssertEqual(
            request.hex,
            "1266080212620a04504f5354120c2f636861742f73747265616d" +
            "1a200a0c436f6e74656e742d5479706512106170706c69636174696f6e2f6a736f6e" +
            "1a160a08782d6170702d6964120a6d757365676164676574" +
            "22107b226d657373616765223a226869227d2801"
        )
    }

    func testGadgetServiceEnvelopeMatchesProtocolServiceID() throws {
        let payload = Data([0x08, 0x01])
        XCTAssertEqual(
            try MuseNoiseWire.serviceRequestEnvelope(serviceType: MuseGadgetRoute.serviceType, payload: payload).hex,
            "080612020801"
        )
        XCTAssertThrowsError(try MuseNoiseWire.serviceRequestEnvelope(serviceType: 5, payload: payload))
    }

    func testRoutedGadgetRequestsHaveOneEnvelope() throws {
        for request in [
            MuseNoiseWire.applicationRequest(streamID: 2, method: "GET", path: MuseGadgetRoute.identity, endBody: true),
            MuseNoiseWire.bodyChunk(streamID: 2, data: Data([1]), endBody: true),
            MuseNoiseWire.reset(streamID: 2, reason: "done")
        ] {
            let routed = try MuseNoiseWire.routeServiceRequest(request, to: MuseGadgetRoute.serviceType)
            XCTAssertEqual(routed, Data([0x08, 0x06]) + request)
            XCTAssertThrowsError(try MuseNoiseWire.routeServiceRequest(routed, to: MuseGadgetRoute.serviceType))
        }
    }

    func testGadgetResponsePreservesHeadersForConditionalRequests() throws {
        let frame = Data([
            0x0a, 0x1a, 0x08, 0x02, 0x1a, 0x16, 0x08, 0xc8, 0x01,
            0x12, 0x0c, 0x0a, 0x04, 0x45, 0x54, 0x61, 0x67, 0x12,
            0x04, 0x22, 0x76, 0x31, 0x22, 0x1a, 0x01, 0x78, 0x20, 0x01
        ])
        guard case let .response(streamID, response)? = try MuseNoiseWire.decodeServiceFrame(frame) else {
            return XCTFail("Expected an HTTP response frame")
        }
        XCTAssertEqual(streamID, 2)
        XCTAssertEqual(response.status, 200)
        XCTAssertEqual(response.headers.first?.name, "etag")
        XCTAssertEqual(response.headers.first?.value, "\"v1\"")
        XCTAssertEqual(response.body, Data("x".utf8))
    }

    func testNDJSONDecoderHandlesFragmentedUTF8AndFinalRecord() throws {
        let decoder = MuseNDJSONDecoder()
        let event = #"{"type":"event","event":"delta.text_append","payload":{"text":"café"}}"#
        let encoded = Data(event.utf8)
        let split = try XCTUnwrap(encoded.firstIndex(of: 0xc3)).advanced(by: 1)
        XCTAssertTrue(try decoder.feed(encoded.prefix(upTo: split)).isEmpty)
        let records = try decoder.feed(encoded.suffix(from: split) + Data("\n".utf8))
        XCTAssertEqual(records.first?["event"] as? String, "delta.text_append")
        XCTAssertEqual((records.first?["payload"] as? [String: Any])?["text"] as? String, "café")

        let done = Data(#"{"type":"event","event":"delta.message_done","payload":{"message_id":"reply-1"}}"#.utf8)
        let final = try decoder.feed(done, end: true)
        XCTAssertEqual((final.first?["payload"] as? [String: Any])?["message_id"] as? String, "reply-1")
    }

    func testBodyChunkAndResetMatchOfficialSDK() {
        XCTAssertEqual(
            MuseNoiseWire.bodyChunk(streamID: 2, data: Data("hi".utf8), endBody: true).hex,
            "120a080222060a0268691001"
        )
        XCTAssertEqual(
            MuseNoiseWire.reset(streamID: 3, reason: "request ended").hex,
            "121508032a110801120d7265717565737420656e646564"
        )
    }

    func testBodyChunksSplitAndMarkOnlyTheLastPart() {
        let body = Data((0..<40_000).map { UInt8($0 % 251) })
        let parts = MuseNoiseWire.bodyChunks(streamID: 7, data: body, endBody: true)
        XCTAssertEqual(parts.count, 3)
        XCTAssertEqual(parts[0], MuseNoiseWire.bodyChunk(streamID: 7, data: body.prefix(16_384)))
        XCTAssertEqual(
            parts[2],
            MuseNoiseWire.bodyChunk(streamID: 7, data: body.suffix(40_000 - 32_768), endBody: true)
        )
    }

    func testTimelineReplacesDeltasWithFinalMessageWithoutDuplicates() {
        let timeline = acknowledgedTimeline()
        _ = timeline.feed(chatEvent("delta.text_append", ["message_id": "reply-1", "text": "Прив"]))
        XCTAssertEqual(
            timeline.feed(chatEvent("delta.text_append", ["message_id": "reply-1", "text": "ет"])),
            [.reply(messageID: "reply-1", text: "Привет", done: false)]
        )
        XCTAssertEqual(
            timeline.feed(chatEvent("delta.message_done", ["message_id": "reply-1"])),
            [.reply(messageID: "reply-1", text: "Привет", done: true)]
        )
        XCTAssertEqual(
            timeline.feed(chatEvent("message.assistant", ["message_id": "reply-1", "display_text": "Привет!"])),
            [.reply(messageID: "reply-1", text: "Привет!", done: true)]
        )
    }

    func testTimelineHoldsEventsUntilAcknowledged() {
        let timeline = MuseChatTimeline()
        timeline.expectRequest()
        XCTAssertTrue(timeline.feed(chatEvent("delta.text_append", [
            "message_id": "reply-1", "reply_to_message_id": "user-1", "text": "ok"
        ])).isEmpty)
        XCTAssertEqual(
            timeline.acknowledge(["result": ["message_id": "user-1", "session_id": "main"]]),
            [.reply(messageID: "reply-1", text: "ok", done: false)]
        )
    }

    func testTimelineDropsForeignRepliesOtherChatsAndUserEcho() {
        let timeline = acknowledgedTimeline()
        XCTAssertTrue(timeline.feed(chatEvent("delta.text_append", [
            "message_id": "foreign", "reply_to_message_id": "someone-else", "text": "x"
        ])).isEmpty)
        // An ignored message is never shown as a reply; finished, it asks for the chat's history.
        XCTAssertEqual(timeline.feed(chatEvent("message.assistant", [
            "message_id": "foreign", "display_text": "x"
        ])), [.otherMessage])
        XCTAssertTrue(timeline.feed(chatEvent("delta.text_append", [
            "message_id": "side", "session_id": "other-chat", "text": "x"
        ])).isEmpty)
        XCTAssertTrue(timeline.feed(chatEvent("message.assistant", [
            "message_id": "user-1", "role": "user", "display_text": "echo"
        ])).isEmpty)
    }

    func testTimelineDropsUnscopedFollowupsToKnownForeignChatRows() {
        let timeline = acknowledgedTimeline()
        XCTAssertTrue(timeline.feed(chatEvent("message.user", [
            "session_id": "other-chat", "message_id": "foreign-user", "display_text": "other"
        ])).isEmpty)
        XCTAssertTrue(timeline.feed(chatEvent("delta.message_start", [
            "message_id": "foreign-reply", "reply_to_message_id": "foreign-user"
        ])).isEmpty)
        XCTAssertTrue(timeline.feed(chatEvent("delta.text_append", [
            "message_id": "foreign-reply", "text": "not ours"
        ])).isEmpty)
        XCTAssertTrue(timeline.feed(chatEvent("message.assistant", [
            "message_id": "assistant-msg-foreign-reply", "display_text": "not ours"
        ])).isEmpty)
        XCTAssertEqual(timeline.feed(chatEvent("delta.text_append", [
            "message_id": "ours", "reply_to_message_id": "user-1", "text": "valid"
        ])), [.reply(messageID: "ours", text: "valid", done: false)])
    }

    func testTimelineReplaysHeldForeignChatRowsWithoutShowingTheirUnscopedDeltas() {
        let timeline = MuseChatTimeline()
        timeline.expectRequest()
        XCTAssertTrue(timeline.feed(chatEvent("message.assistant", [
            "session_id": "other-chat", "message_id": "assistant-msg-other", "display_text": "foreign"
        ])).isEmpty)
        XCTAssertTrue(timeline.feed(chatEvent("delta.text_append", [
            "message_id": "other", "text": "foreign follow-up"
        ])).isEmpty)
        XCTAssertTrue(timeline.feed(chatEvent("delta.text_append", [
            "message_id": "ours", "reply_to_message_id": "user-1", "text": "valid"
        ])).isEmpty)
        XCTAssertEqual(timeline.acknowledge(["message_id": "user-1", "session_id": "main"]),
                       [.reply(messageID: "ours", text: "valid", done: false)])
    }

    /// Public synthetic community_app_v6 vector, SDK commit 9b17187.
    /// No real credentials; these keys must never be used for provisioning.
    func testPairingV6CommunityTranscriptAndHybridKeySchedule() throws {
        let identity = DeviceIdentity(mac: "02:00:00:00:00:01", nodeID: "homelink-000001")
        let mobile = try Base64URL.decode("BCTNw0Q5UFvSd-siZcM2J4SQJwFRPPb1VEBt1hXPXaUgEn7TNRzYmJwFyXYsKONPa7BIaqAk6gKY_UbysgHLrAylIQDE-RmFJQEvvPXH65PGnSI8bgnn4lNxCO3nB-eQ2Q")
        let device = try Base64URL.decode("BELgLbf-MK3XQvOiVcRvYpN_XRxHNgIVuItt4e9f9ht8E6aB7Z7KWcRzYeIC2o4yBMfuyffrUO0N7j9huFH_4soDHlZBBR1wCmqsjmI8Q_E0cSB_EmJwTMGN6cnOfLHAxA")
        let kemPublic = try Base64URL.decode("KtcnTKpFO_gL36di5Ul5QgATrBHNh5CwClQyDPaYM2BZFnmoI4ErmqpN4fU5ZXN23rUorvqTPgR3Awai1RIHCfYlFke3ISBgjzUbBiNCw_AASfOjEUSnsve1BKkBzxMmmvUkD8Fc1uaePimIWnu5sixvVfMbl6NvJ1Ir5okCkchKxaanhjhPRSZFWBuw3RQEsTwJzuGw6uDMlxfFskuMpjoyffeEy2uJDpUOyLZoKKm-rVm7yfcFgYbA0nUqfuXG0MYC_vAtIhqJs5uaEzlvuPMnpjIdL_OZkOBT3IwA7IoQ6Mgy_hsJmxSvGIWpe_xNfWG1F_RVNSCXb3x49qJflwQru9MLt2IpiYyEn8Kcc1yNWWF39ex5GHU6d6gnGMtZi0lhEzqFhbELrmt75BFo4pyY06S8cJKHr-QrC-IlwXZYiCwSwrGxz8u8tAhm-PLKLqG1MCI-jNYGdPs-QxC73_urHEkLjUtjcoKYALYk95YjjEawd0AJgwa5T3QmeCOcHIUGFoQVlhQ4KmYJMYwaKddquuW7DxU0KkQ965OnKukwT3Vl14BG6BRk7Ctj70iCBnB7UMBAuEkIyqa7uqOG36KePxeo6vtOwmcGT1XGa2BOIFkshXKDJbkEcSdAqTd4BZzJh1uanRIw-WMwS-e0SnQzqaRsbGNj6AAsrekhxkk3TtocN2tCl1EjwEbCfRHF3nc80-VLSYXIlWRKoxi3wdhvRKGsz1uSBPC8wgxj3gd9nRon-MzJ9SeKr-cbbEBoVJoXtcZJI_t_B0c_cMoVM4hDfQStBtiZWZVmpyO9PNRlu9QND7sdZPF2Cgk3sJaDCVIiAlsOqekJudE7kaGoOnt5Tgg3JhAoAAm_CQgi-BFSP2qztrixlVsp50IRY4q7R8ZIrAkyZ6FdsRYBdXxExFl8kNCOipGfXCWep5YIebU8EsuauVyAZwBeINCn3QqLX-y5VoKrTtQHLEgpkqrCn1wFVqRTfvhoq7GuEfQ4YwecxbnEAsuMcktq3uGVN5efnAVo32m7Q4KzZyrOG8JqoDkJ62WIRYvPebtuyGplJYiv-KGtVwNMjfDMllWHk3MG1xauOnSekfFkADOm7_wn64GOtvY_PdEMB1ip5bAhsFKc56xsssUCdFRLScZdgsUE5bMh2QhKOUl1r7Y1cdzKSuxtS_Z5RBg1AOehx6RWELYW5tmMjevNwTIuy5V0TARRiYsEvFJ9viPGe2Vor1u--igq1gm4ZeWYM2UEqzIXhZwgqnZzsqFuE2msbSN4EgIoPVcaGCFI_pFxVgt-WBskc_sOiEGYy7KJnvsSITGbdLvJoBKfVdRGFzB_xQAcyveKYMsW8jR8qCGdgTZf6SZiwpUoWNqs4WmcV5N3_kemwGK4yycNgrbFI_V79vde6AzBlESMzGlk8COHBKEVDIJboNMLnXGeUTdKShI5rtPONXALXtyiUashcGmUwFB5ojc9WysNogFZJoJf7Xhb9HE886mKb2ATB_epp_hFz5RN9mYZdlRIGwnH-idBeQE0U0WXmvBRSOSxPaw1SeIhhuQlecmF_3rIsSRC7fxsClCIWco9WXyeRIKbc3BT_uRKPDwGkTECPMnLASwcfvu5EDQ-jGTBa_YN6pxNNnLCXlgULpZhfwaVUEQFN2iUR_SVSwbBvVw-gYcMegKbnAnHtlx9cSkPHTOYr0IIkQuzRQSpd4e5YEZqbIeIhDcnJCA_7zYjCfrHbIQYCWttiPaVv2KFgsqumOyq0AWiTQfD25ouXWo86uKSj1GJnUpwnRzFFPpyWDIe75BsOgM9ZVFpdzSHBgRECCGBonAt56ll2uFikLcYvrth3Buu8cU_RBW3LyB1bFBFgbU_5SaPqbAxaOAuOpJHRdIRXSJXp_JYcmdZhkQ-jLVCFIIbOOukSrqp1cbBYVNQcrVUDpcs8smhSHUdZIt99nVlG2da3vN0O6Os_3UKg-MINqrBnYlPmcit4ZZxP7G4mvWNnXVGspma4vcXrmcr_xU13dsKmDaydVUM2luRFbU_Nvm8wzB7QZNWYDVHXnG-t3D9yijJDgH_dj8AdkjY473HjeGqV5kdBEmBD2A")
        let ciphertext = try Base64URL.decode("EmFm23YFOO0bj6CaQf0X7Zoq4NDIDWZGddAaBSQUb7RHB6D7rJQpAQHexaK7xPOI7SUdTiJYKjeFXe_ddq9joSvbAsoWXjPxaRDW1sebckHB-Fwcm7NUMgcauiq5c9_PuRDWtWwKD-9UPdhSmSd8SEdhFlaPeh8dlAlgJ0AB-vXFwRZH4CpQV5GSVg1mETMjXluNw3ALliEr5N4L7F52vUj6hU7-OT02O13D80c4YF5ag9EYS4LGpYLy6AH3-gBPzYhYLAVovg1lOjkEq2leUNeUhjsFgLNr0vNwFAs5NE8q3EYxG_9JKWocd62HgKoyTVaAxHgftdWwSROnT7SgQA5IHkHvEgG9rmUQqKkqXWn9SuEVDO4XNMivWDx_IzwK49dj5-U_7Ey-zauPclIrwq6Zbv2YHeSoUetoOJMY0MVyjPXDvyWXUmN_tZxWptFVufEorzEA6Hw9Ilm4kqchIHqgyoVs2vVvrvUFdexwtQsYj3ufI7AW0D0gBXR8tMUXqyKiu5WGfcCJ2NEONhDDGFUPNi5lSfEotqHcnGq2dPnyNttLrz4C6Uj3Exe-8dEj74EWY7IfZleARiJvA6biRIi_3BDbJPH_Luu43-zzYQXJ4d_swcXrpWgekdyj2GBC3MpIljiWvSyvBlBLc6oUzeLYLuN-TayuVwKkSdEpDt4L3UxsqVDqbXABfq7MUPlIkyt6CEFqQpiykG10OzWnx56PrS2uUOLxbp3KQAV8YmfD2LUMvL6013jRfbzzU_nNVlEx3MmI42sb78cx3De8zkkDCsTQfk5g3bPFlb8V3j5f3RIcM_8-zFergehVqifFqXEfLXaf8MlKY3oQ3wa4xX1aHM187Xkyph7XdrfcGAPf97VQoVY_VhO66Jv9AcJwirOqt3cFClA5UoM8SpjLN1I2rCKWTL5GMZnG88bkfeX0-OEsCkgDQ3CavsgdngLEm2ulKNORKy3NtP_9nERMRc0ZhO3MHrLKvl0fTUSZzVrdLZ3P3EmXtK7gS9tYCM4m28lJb8c9roXgJ_o6NuhhU1p6H9sY-PlfWh3J7Ve1SJgphdPB3VPT4k4x1XjwPaICT62G_MlJ7lxNK70TvNf4nO-uVgo125Aw7XO20kA6mgvXAjxEeO-EcaInG9bKlM6KCNiObvRVse6SzVz7zdoWhb0OTxutPBXyn9-b-8wLaZbw89dnbgCysPWodBFtjyOxJWUVhQgsj3lXhqmE3Nni7-OzEsUMYo4LgFQJ2jPnnbnXGSZOextrKsME6JHLHUl3E2j_VekHs0tPpAwqFWZTw7dYUu1QihZz8dBp-X2K-8viXQQlJBkMv0tLjiv9twlFJzHZOGUsCGYec8e12AjMlpIxtpL8n2__Y1XuuLX3p1xf2haN0Qt1asZYh6bOmDSTlF_PKQcBssMyu-7zvNpe7zpybW1PRG8XM5RjCytiJx429yf1LcJQsaUvgNeUojgvUyN2uHZ1XKwp6sbakTr3cP0AaJ1cpLG17ySv7DYaqUWg82CIVQuLlxcXlhyB9RTmwir1IuTN5e3s0ImezF5lm1tcprYvR42UPFqWN94RQaYrRYSZj0AX3v5zNRUfZuisBaMPaUlb7NwQ5OnKD3ejLV-_L5Oj3KfXDiUle8OnNMAQo6IZvAEtB_O5nbcvBS-FgT10Xig0HSKp5zC2pbIUEnFswTAan8ua4Y6rMUrgBFd47EEjIzY04D3-y0-OoSeMyvWSXpI2aP6PVfFMcJi8_Zp2C6KRS25cYd0hcLUI-FHlVC-03a8z6BjLz0zqM9Obe00ykv2Nl2SdtTO2K0eI592bVTj_jzmgld8KXQ0URZR2577Hlzgu0y66g3wTQokbS7AOgOGNoFpv8rv_dhBwatUUj74H4WTPuBRJEDpNBB2il1USiGa9y5FgVAGbdXN_-to4OxNB5m-gxjwcH0PQSyCLvu3uEIycLUHSKSJXwX7NcHZyguJMaVuOslcc4LHxJO9aoX4HFSfmUj4KY3mldQYA0OrYAVTajitOKJrYDYNFz--yfSJI6zRwilw-XTeKmxIUYzXoMa_Ef1VIscN_hIzonptJ6PfjYFcan3GoGMk")
        let mobileNonce = try Base64URL.decode("AAECAwQFBgcICQoLDA0ODw")
        let deviceNonce = try Base64URL.decode("EBESExQVFhcYGRobHB0eHw")
        let transcript = try PairingV6Codec.transcriptHash(
            identity: identity, firmwareVersion: "1.0.0",
            mobilePublic: mobile, devicePublic: device,
            mobileKEMPublic: kemPublic, kemCiphertext: ciphertext,
            mobileNonce: mobileNonce, deviceNonce: deviceNonce
        )
        XCTAssertEqual(Base64URL.encode(transcript), "7U-tk95UhhrBsumPjkwOFo8hR8wfb0EZ9Di8rhJ8UtkQiNrmP_o30k-r0QRLeWns")
        // Real P-384 ECDH using the upstream public synthetic mobile scalar.
        let privateKey = try P384.KeyAgreement.PrivateKey(rawRepresentation: Base64URL.decode("bjqDlFbBW14QIOALXla0btEMiA0snspYxSaKkbw1ARzOKfWvYjHu-l-k05Cf37Ft"))
        let shared = try privateKey.sharedSecretFromKeyAgreement(
            with: P384.KeyAgreement.PublicKey(x963Representation: device)
        ).withUnsafeBytes { Data($0) }
        XCTAssertEqual(Base64URL.encode(shared), "_1k8GCM9eHVTZy8G-kQbGvZe-g3GsYEgnoutzr7xqinxsDTjxl48v9omMzeSjoB6")
        let expectedKEMSecret = try Base64URL.decode("J3iGbIPQIoQFWfOoPq3rQ6-6KshGjlYNYd5Eegw0Vo0")
        #if DEBUG
        // Public deterministic fixture randomness, never used for provisioning.
        let encapsulation = try MusePortableMLKEM.encapsulateFixture(
            publicKey: kemPublic, coins: Data((0x60...0x7f).map(UInt8.init))
        )
        XCTAssertEqual(encapsulation.ciphertext, ciphertext)
        XCTAssertEqual(encapsulation.sharedSecret, expectedKEMSecret)
        let kemSecret = encapsulation.sharedSecret
        #else
        let kemSecret = expectedKEMSecret
        #endif
        let keys = try PairingV6Codec.derive(
            ecdhSecret: shared, kemSecret: kemSecret,
            mobileNonce: mobileNonce, deviceNonce: deviceNonce, transcriptHash: transcript
        )
        XCTAssertEqual(keys.mobileToDevice.withUnsafeBytes { Base64URL.encode(Data($0)) }, "ACFmmwEJcuo2c628YSVq-2dDz1fmA470JnIYYrLDPn8")
        XCTAssertEqual(keys.deviceToMobile.withUnsafeBytes { Base64URL.encode(Data($0)) }, "s0swaDvZJZw0aSwK_UKDA56G82icDbik6ylvivZvcfs")
        XCTAssertEqual(Base64URL.encode(keys.sessionID), "L86lyEbwBAZse3DXsmjLmQ")
        XCTAssertThrowsError(try PairingV6Codec.derive(
            ecdhSecret: shared, kemSecret: Data(), mobileNonce: mobileNonce,
            deviceNonce: deviceNonce, transcriptHash: transcript
        ))
        XCTAssertThrowsError(try PairingV6Codec.transcriptHash(
            identity: identity, firmwareVersion: "1.0.0",
            mobilePublic: mobile, devicePublic: device,
            mobileKEMPublic: Data(kemPublic.dropLast()), kemCiphertext: ciphertext,
            mobileNonce: mobileNonce, deviceNonce: deviceNonce
        ))
        // The new codec must not affect advertised production pairing.
        let legacy = PairingSession(identity: identity, firmwareVersion: "test", sdkToken: "synthetic")
        XCTAssertEqual(legacy.deviceInfo["pairing_protocol"] as? Int, 5)
        XCTAssertThrowsError(try legacy.handleHello([
            "version": 6, "pairing_auth": "none", "pairing_policy": "confirm_app"
        ]))
    }

    func testPortableMLKEMRejectsMalformedPublicKeys() {
        XCTAssertThrowsError(try MusePortableMLKEM.encapsulate(publicKey: Data(count: 1567))) { error in
            XCTAssertEqual(error as? MusePortableMLKEM.Error, .invalidPublicKey)
        }
        // This intentionally malformed fixture has out-of-range coefficients.
        XCTAssertThrowsError(try MusePortableMLKEM.encapsulate(publicKey: Data(repeating: 255, count: 1568))) { error in
            XCTAssertEqual(error as? MusePortableMLKEM.Error, .invalidPublicKey)
        }
    }

    func testShareInboxClaimsExactlyOneDraftAndRejectsOverwrite() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let inbox = MuseShareInbox(root: root)
        let now = Date(timeIntervalSince1970: 100)
        let first = try MuseSharedDraft(kind: .link, bytes: Data("https://example.com/article".utf8), now: now)
        let second = try MuseSharedDraft(kind: .text, bytes: Data("other".utf8), now: now)
        try inbox.stage(first, now: now)
        XCTAssertThrowsError(try inbox.stage(second, now: now))
        XCTAssertEqual(try inbox.pending(now: now), first)
        XCTAssertThrowsError(try inbox.consume(id: second.id, now: now))
        XCTAssertEqual(try inbox.consume(id: first.id, now: now), first)
        XCTAssertThrowsError(try inbox.consume(id: first.id, now: now))
        XCTAssertNil(try inbox.pending(now: now))
    }

    func testShareDraftRejectsUnboundedAndUnsafeInputs() throws {
        for invalid in ["file:///tmp/private", "https://user:password@example.com", "javascript:alert(1)"] {
            XCTAssertThrowsError(try MuseSharedDraft(kind: .link, bytes: Data(invalid.utf8)))
        }
        XCTAssertThrowsError(try MuseSharedDraft(kind: .text, bytes: Data(repeating: 1, count: MuseSharedDraft.maxTextBytes + 1)))
        XCTAssertThrowsError(try MuseSharedDraft(kind: .document, bytes: Data(repeating: 0, count: MuseSharedDraft.maxFileBytes + 1), filename: "file.pdf"))
        XCTAssertThrowsError(try MuseSharedDraft(kind: .document, bytes: Data([1]), filename: "../file.pdf"))
        XCTAssertThrowsError(try MuseSharedDraft(kind: .text, bytes: Data(" ".utf8)))
        XCTAssertNoThrow(try MuseSharedDraft(kind: .document, bytes: Data([1, 2, 3]), filename: "file.pdf"))
    }

    func testShareInboxExpiresWithoutSendingAndSupportsBinaryData() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let inbox = MuseShareInbox(root: root)
        let now = Date(timeIntervalSince1970: 100)
        let first = try MuseSharedDraft(kind: .document, bytes: Data([0, 128, 255]), filename: "file.pdf", now: now)
        try inbox.stage(first, now: now)
        let expiry = now.addingTimeInterval(MuseSharedDraft.lifetime)
        XCTAssertNil(try inbox.pending(now: expiry))
        XCTAssertThrowsError(try inbox.consume(id: first.id, now: expiry))
        let second = try MuseSharedDraft(kind: .document, bytes: Data([0, 128, 255]), filename: "file.pdf", now: expiry)
        try inbox.stage(second, now: expiry)
        XCTAssertEqual(try inbox.consume(id: second.id, now: expiry).bytes, second.bytes)
    }

    func testThreeVideoTurnsKeepRuntimeContinuationAndWholeTail() throws {
        var gate = MuseServerCallCaptionGate()
        var band = MuseCallBand()
        let start = Date(timeIntervalSince1970: 100)
        for (i, lengths) in [(45,135), (54,182), (67,753)].enumerated() {
            let user = "u" + String(i)
            let first = "a" + String(i)
            let second = "b" + String(i)
            let t = Double(i * 100)
            gate.beginUser(user)
            let intro = String(repeating: "а", count: lengths.0)
            let body = String(repeating: "б", count: lengths.1 - 1) + "!"
            for (id, source, parent, text, stamp) in [(first, "runtime.voice_audio", user, intro, t),
                        (second, "runtime", i == 0 ? "assistant-msg-" + first : user, body, t + 1)] {
                let event = chatEvent("delta.message_start", ["session_id": "room", "message_id": id,
                    "metadata": ["source": source], "reply_to_message_id": parent])
                XCTAssertTrue(gate.accepts(event, callID: "c", threadID: "room", messageID: id,
                                           allowVoiceSource: true, now: stamp))
                _ = gate.snapshot(id: id, text: "", done: false, now: stamp)
                let result = try XCTUnwrap(gate.snapshot(id: id, text: text, done: true, now: stamp + 0.2))
                XCTAssertEqual(result.id, first)
                XCTAssertEqual(result.text, id == first ? intro : intro + " " + body)
                band.receive(result.text, id: result.id, done: result.done, waitForAudio: true,
                             now: start.addingTimeInterval(stamp), fits: { $0.count <= 30 })
                _ = band.visible(now: start.addingTimeInterval(stamp), playing: true)
            }
            for step in 1...35 {
                _ = band.visible(now: start.addingTimeInterval(t + Double(step * 2)), playing: true, holdDuringPlayback: true)
            }
            XCTAssertTrue(band.visible(now: start.addingTimeInterval(t + 71), playing: false)?.hasSuffix("!") == true)
            XCTAssertNil(band.visible(now: start.addingTimeInterval(t + 74), playing: false))
            XCTAssertNil(band.visible(now: start.addingTimeInterval(t + 75), playing: true, holdDuringPlayback: true))
        }
    }

    func testRuntimeContinuationRejectsUnrelatedLateAndForeignRows() {
        var gate = MuseServerCallCaptionGate()
        gate.beginUser("u")
        func accept(_ id: String, _ parent: String, _ time: Double, room: String = "room") -> Bool {
            let source = id == "v" ? "runtime.voice_audio" : "runtime"
            let row = chatEvent("delta.message_start", ["session_id": room, "reply_to_message_id": parent,
                                                    "metadata": ["source": source]])
            return gate.accepts(row, callID: "live", threadID: "room", messageID: id, allowVoiceSource: true, now: time)
        }
        XCTAssertFalse(accept("alone", "u", 1))
        XCTAssertTrue(accept("v", "u", 2))
        _ = gate.snapshot(id: "v", text: "hello", done: true, now: 3)
        XCTAssertFalse(accept("wrong", "other", 4))
        XCTAssertFalse(accept("foreign", "u", 4, room: "elsewhere"))
        XCTAssertFalse(accept("late", "u", 10))
        gate.beginUser("next")
        XCTAssertFalse(accept("stale", "u", 11))
        XCTAssertFalse(accept("v", "u", 12))
    }

    func testServerBurstShowsEveryLineAfterAudioStartsEvenAcrossSilence() {
        let start = Date(timeIntervalSince1970: 123)
        var band = MuseCallBand()
        let words = (1...80).map { "слово\($0)" }
        let text = words.joined(separator: " ")
        band.receive(text, id: "answer", done: true, waitForAudio: true, now: start, fits: { $0.count <= 8 })
        XCTAssertNil(band.visible(now: start, playing: false))
        for index in words.indices {
            let now = start.addingTimeInterval(Double(index + 1))
            let visible = band.visible(now: now, playing: index == 0)
            XCTAssertEqual(visible, words[max(0, index - 1)...index].joined(separator: "\n"))
        }
        XCTAssertNil(band.visible(now: start.addingTimeInterval(90), playing: false))
    }

    func testCallBandHandlesPartialWordsRevisionAndNewReply() {
        var band = MuseCallBand()
        let t = Date()
        func update(_ text: String, id: String = "a") {
            band.receive(text, id: id, done: false, waitForAudio: false, now: t, fits: { $0.count <= 8 })
        }
        update("При")
        XCTAssertEqual(band.visible(now: t, playing: false), "При")
        update("Привет мир")
        XCTAssertEqual(band.visible(now: t.addingTimeInterval(1), playing: false), "Привет\nмир")
        update("Привет!")
        XCTAssertEqual(band.visible(now: t.addingTimeInterval(2), playing: false), "Привет!")
        update("Снова", id: "b")
        update("поздний пакет")
        XCTAssertEqual(band.visible(now: t.addingTimeInterval(2), playing: false), "Снова")
        let long = String(repeating: "👩‍💻", count: 37)
        XCTAssertEqual(MuseCallBand.wrap(long, fits: { $0.count <= 5 }).joined(), long)
    }

    func testVideoCallerUsesImmediateLiveChatUpdateWithoutReplyOrPlayback() throws {
        let timeline = MuseChatTimeline()
        timeline.setActiveSession("room")
        let event = chatEvent("message.user", ["role": "user", "message_id": "u",
            "display_text": "Проверка", "display_text_ready": true,
            "reply_to_message_id": "previous", "session_id": "room"])
        guard case .userMessage(let id, let text) = try XCTUnwrap(timeline.feed(event).first) else {
            return XCTFail("Expected live user update")
        }
        XCTAssertTrue(MuseVideoCallerLine.accepts(event, thread: "room", call: "local", id: id))
        var line = MuseModernSubtitle()
        line.replace(text)
        XCTAssertEqual(line.visibleText(), "Проверка")
        XCTAssertTrue(timeline.feed(event).isEmpty)
    }

    func testVideoCallerRejectsForeignAndAmbiguousEvents() {
        let base: [String: Any] = ["role": "user", "session_id": "room", "message_id": "u"]
        for change: [String: Any] in [["call_id": "foreign"], ["voice_call_id": "foreign"],
                                     ["role": "assistant"], ["recipient": "commentary"], ["session_id": "other"]] {
            let event = chatEvent("message.user", base.merging(change) { _, new in new })
            XCTAssertFalse(MuseVideoCallerLine.accepts(event, thread: "room", call: "local", id: "u"))
        }
        var conflict = chatEvent("message.user", base)
        conflict["session_id"] = "other"
        XCTAssertFalse(MuseVideoCallerLine.accepts(conflict, thread: "room", call: "local", id: "u"))
        XCTAssertFalse(MuseVideoCallerLine.accepts(chatEvent("message.user", [:]), thread: "room", call: "local", id: "u"))
        XCTAssertFalse(MuseVideoCallerLine.accepts(chatEvent("message.assistant", base), thread: "room", call: "local", id: "u"))
    }

    func testServerVideoCaptionsRequireExplicitLiveCallOwnershipBeforeDeltas() {
        var gate = MuseServerCallCaptionGate()
        let unrelated = chatEvent("message.assistant", ["session_id": "side", "message_id": "r"])
        let live = chatEvent("delta.message_start", ["session_id": "side", "message_id": "r", "call_id": "mine"])
        let delta = chatEvent("delta.text_append", ["message_id": "r", "text": "test"])
        let foreign = chatEvent("message.assistant", ["session_id": "side", "message_id": "r", "call_id": "elsewhere"])
        XCTAssertFalse(gate.accepts(unrelated, callID: "mine", threadID: "side", messageID: "r"))
        XCTAssertFalse(gate.accepts(delta, callID: "mine", threadID: "side", messageID: "r"))
        XCTAssertTrue(gate.accepts(live, callID: "mine", threadID: "side", messageID: "r"))
        XCTAssertTrue(gate.accepts(delta, callID: "mine", threadID: "side", messageID: "r"))
        XCTAssertFalse(gate.accepts(delta, callID: "mine", threadID: "side", messageID: "unknown"))
        XCTAssertFalse(gate.accepts(foreign, callID: "mine", threadID: "side", messageID: "r"))
        XCTAssertFalse(gate.accepts(delta, callID: "mine", threadID: "side", messageID: "r"))
        gate = MuseServerCallCaptionGate()
        XCTAssertFalse(gate.accepts(live, callID: "new", threadID: "side", messageID: "r"))
    }

    func testServerVideoVoiceSourceRequiresExplicitChatAndTracksOnlyThatMessage() {
        var gate = MuseServerCallCaptionGate()
        let voice = chatEvent("delta.message_start", [
            "session_id": "room", "message_id": "r", "metadata": ["source": "runtime.voice_audio"]
        ])
        let ordinary = chatEvent("delta.message_start", [
            "session_id": "room", "message_id": "t", "metadata": ["source": "chat"]
        ])
        let words = chatEvent("delta.text_append", ["session_id": "room", "message_id": "r", "text": "hello"])
        XCTAssertFalse(gate.accepts(voice, callID: "live", threadID: nil, messageID: "r", allowVoiceSource: true))
        XCTAssertFalse(gate.accepts(ordinary, callID: "live", threadID: "room", messageID: "t", allowVoiceSource: true))
        XCTAssertFalse(gate.accepts(words, callID: "live", threadID: "room", messageID: "r", allowVoiceSource: true))
        XCTAssertTrue(gate.accepts(voice, callID: "live", threadID: "room", messageID: "r", allowVoiceSource: true))
        XCTAssertTrue(gate.needsLocalPlayback("r"))
        XCTAssertTrue(gate.accepts(words, callID: "live", threadID: "room", messageID: "r", allowVoiceSource: true))
        XCTAssertFalse(gate.accepts(words, callID: "live", threadID: "elsewhere", messageID: "r", allowVoiceSource: true))
        XCTAssertFalse(gate.needsLocalPlayback("r"))
    }

    func testServerVideoCaptionsRejectOtherThreadsAndCommentary() {
        var gate = MuseServerCallCaptionGate()
        let wrongThread = chatEvent("message.assistant", ["session_id": "other", "call_id": "mine"])
        let commentary = chatEvent("message.assistant", ["call_id": "mine", "recipient": "commentary"])
        let user = chatEvent("message.user", ["call_id": "mine", "role": "user"])
        XCTAssertFalse(gate.accepts(wrongThread, callID: "mine", threadID: "side", messageID: "wrong"))
        XCTAssertFalse(gate.accepts(commentary, callID: "mine", threadID: "side", messageID: "thought"))
        XCTAssertFalse(gate.accepts(user, callID: "mine", threadID: "side", messageID: "user"))
    }

    func testModernClockStepsFitPhoneAndTablet() {
        for side: CGFloat in [320, 375, 430, 768, 1024] {
            for wide in [false, true] {
                func size(_ step: Int) -> CGFloat {
                    ModernClockLayout.pointSize(shortSide: side, wide: wide, step: step)
                }
                let steps = ModernClockLayout.steps
                XCTAssertEqual(size(-100), size(steps.lowerBound))
                XCTAssertEqual(size(100), size(steps.upperBound))
                for step in steps.dropLast() { XCTAssertGreaterThan(size(step + 1), size(step)) }
                XCTAssertGreaterThanOrEqual(size(steps.lowerBound), 26)
            }
        }
        XCTAssertGreaterThan(ModernClockLayout.top, 44 + 6)
    }

    func testModernClockDefaultsToLargestSizeForAvailableSpace() {
        let step = ModernClockLayout.defaultStep
        XCTAssertEqual(step, ModernClockLayout.steps.upperBound)
        for wide in [false, true] {
            let sides: [CGFloat] = [375, 430, 768, 1024]
            let sizes = sides.map { ModernClockLayout.pointSize(shortSide: $0, wide: wide, step: step) }
            for (smaller, larger) in zip(sizes, sizes.dropFirst()) {
                XCTAssertLessThan(smaller, larger)
            }
        }
        XCTAssertEqual(ModernClockLayout.pointSize(shortSide: 430, wide: false, step: 0), 65)
        XCTAssertEqual(ModernClockLayout.pointSize(shortSide: 430, wide: false, step: 4), 98)
    }

    func testModernClockLargeScreenAndPreviousMaximum() {
        let largest = ModernClockLayout.defaultStep
        XCTAssertEqual(ModernClockLayout.pointSize(shortSide: 430, wide: false, step: 5), 106)
        XCTAssertEqual(ModernClockLayout.pointSize(shortSide: 430, wide: false, step: largest, longSide: 839), 198)
        XCTAssertLessThan(ModernClockLayout.pointSize(shortSide: 375, wide: false, step: largest, longSide: 647), 198)
        XCTAssertGreaterThan(ModernClockLayout.pointSize(shortSide: 768, wide: false, step: largest, longSide: 984), 198)
    }

    func testModernClockExplicitFormats() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(secondsFromGMT: 0))
        for (hour, short, period, full) in [(0, "12:03", "AM", "00:03"), (12, "12:03", "PM", "12:03"),
                                            (21, "9:03", "PM", "21:03")] {
            let date = Date(timeIntervalSince1970: TimeInterval(hour * 3600 + 180))
            let twelve = ModernClockFormat.twelve.parts(date, calendar: calendar)
            XCTAssertEqual(twelve.digits, short)
            XCTAssertEqual(twelve.period, period)
            let twentyFour = ModernClockFormat.twentyFour.parts(date, calendar: calendar)
            XCTAssertEqual(twentyFour.digits, full)
            XCTAssertTrue(twentyFour.period.isEmpty)
        }
    }

    func testModernClockEveryStepScalesTheWholeFace() {
        for (short, long): (CGFloat, CGFloat) in [(375, 647), (430, 839), (768, 984), (1024, 1320)] {
            for wide in [false, true] {
                var previous: CGFloat = 0
                for step in ModernClockLayout.steps {
                    let scale = ModernClockLayout.scale(shortSide: short, longSide: long, wide: wide, step: step)
                    XCTAssertGreaterThan(scale, previous)
                    XCTAssertLessThanOrEqual(scale, 1)
                    previous = scale
                }
                XCTAssertEqual(previous, 1)
            }
        }
    }

    func testModernCallActionsClearSideControlsOnShortScreens() {
        for size in [CGSize(width: 667, height: 375), CGSize(width: 812, height: 375),
                     CGSize(width: 932, height: 430), CGSize(width: 1024, height: 768)] {
            let right = ModernControlLayout.trailingInset(for: size)
            let railLeft = size.width - ModernControlLayout.edge - ModernControlLayout.railWidth
            let railTop = (size.height - ModernControlLayout.railHeight) / 2
            let actions = CGRect(x: size.width - right - 148, y: ModernControlLayout.top, width: 148, height: 44)
            let rail = CGRect(x: railLeft, y: railTop, width: ModernControlLayout.railWidth, height: ModernControlLayout.railHeight)
            XCTAssertFalse(actions.insetBy(dx: -9, dy: -9).intersects(rail))
        }
        for size in [CGSize(width: 375, height: 667), CGSize(width: 1024, height: 768)] {
            XCTAssertEqual(ModernControlLayout.trailingInset(for: size), ModernControlLayout.edge)
        }
    }

    func testModernClockProfilesFollowUntilEditedInEitherOrder() throws {
        for first in [false, true] {
            let name = "ClockTests." + UUID().uuidString
            let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
            defer { defaults.removePersistentDomain(forName: name) }
            var profiles = ModernClockProfiles(defaults: defaults)
            profiles[first].step = 3
            let inherited = profiles[!first]
            profiles[!first] = inherited
            profiles[first].font = .typewriter
            profiles[first].format = .twelve
            profiles[first].automatic = false
            profiles[first].green = 0.25
            XCTAssertEqual(profiles[!first], profiles[first])
            profiles.save(to: defaults)
            profiles = ModernClockProfiles(defaults: defaults)
            profiles[first].red = 0.5
            XCTAssertEqual(profiles[!first].red, 0.5)
            profiles[!first].step = -1
            XCTAssertEqual(profiles[!first].font, .typewriter)
            XCTAssertEqual(profiles[!first].green, 0.25)
            profiles[first].font = .mono
            profiles[!first].blue = 0.75
            profiles[!first].format = .twentyFour
            XCTAssertEqual(profiles[first].step, 3)
            XCTAssertEqual(profiles[first].blue, 1)
            XCTAssertEqual(profiles[first].format, .twelve)
            XCTAssertEqual(profiles[!first].font, .typewriter)
            profiles.save(to: defaults)
            XCTAssertEqual(ModernClockProfiles(defaults: defaults), profiles)
        }
    }

    func testModernClockLegacySettingsStartLinked() throws {
        let name = "ClockTests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        defaults.set(0, forKey: "PalAgain.modernClockSize")
        defaults.set("Futura-CondensedExtraBold", forKey: "PalAgain.clock.font")
        defaults.set("twentyFour", forKey: "PalAgain.clock.format")
        defaults.set(false, forKey: "PalAgain.clock.autoColor")
        defaults.set(0.0, forKey: "PalAgain.clock.red")
        var profiles = ModernClockProfiles(defaults: defaults)
        XCTAssertEqual(profiles[false], profiles[true])
        XCTAssertEqual(profiles[false].step, 0)
        XCTAssertEqual(profiles[false].font, .futura)
        XCTAssertEqual(profiles[true].format, .twentyFour)
        XCTAssertFalse(profiles[true].automatic)
        XCTAssertEqual(profiles[true].red, 0)
        profiles[true].step = 4
        XCTAssertEqual(profiles[false].step, 4)
    }

    func testModernClockMatchingProfilesRemainIndependent() throws {
        let name = "ClockTests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        var profiles = ModernClockProfiles(defaults: defaults)
        profiles[false].step = 1
        profiles[true].step = 2
        profiles[true].step = 1
        profiles.save(to: defaults)
        profiles = ModernClockProfiles(defaults: defaults)
        profiles[false].font = .serif
        XCTAssertEqual(profiles[true].font, .rounded)
    }

    func testLandscapeClockReservesCaptionSpace() {
        XCTAssertEqual(ModernClockLayout.captionLeading(clockRight: 240, stageLeft: 20, minimum: 74), 232)
        XCTAssertEqual(ModernClockLayout.captionLeading(clockRight: 240, stageLeft: 20, minimum: 20), 232)
        XCTAssertEqual(ModernClockLayout.captionLeading(clockRight: nil, stageLeft: 0, minimum: 20), 20)
    }

    func testModernClockStyleDefaultsEnabledWhenMissingInSavedProfile() throws {
        let json = #"{"step":3,"font":"serif","format":"twentyFour","automatic":false,"red":0.2,"green":0.4,"blue":0.6}"#
        let decoded = try JSONDecoder().decode(ModernClockStyle.self, from: Data(json.utf8))
        XCTAssertTrue(decoded.enabled)
        XCTAssertEqual(decoded.step, 3)
        XCTAssertEqual(decoded.font, .serif)
        XCTAssertEqual(decoded.format, .twentyFour)
        XCTAssertFalse(decoded.automatic)
    }

    func testModernLongChatShowsEveryWordAcrossBurstsAndFinalSnapshots() {
        let start = Date(timeIntervalSince1970: 100)
        for width in [18, 52] {
            var stream = MuseChatCaptionStream()
            let words = (1...280).map { "слово\($0)" }
            let fits: (String) -> Bool = { $0.count <= width }
            stream.receive(id: "a", text: "Начало", done: true, now: start, fits: fits)
            for n in [40, 120, 280, 280] {
                stream.receive(id: "b", text: words.prefix(n).joined(separator: " "),
                               done: n == 280, now: start, fits: fits)
            }
            var seen = [String]()
            var overlay = MuseModernSubtitle()
            for tick in 0...350 {
                let now = start.addingTimeInterval(Double(tick) * 2)
                guard let page = stream.visible(now: now) else { break }
                // A timer can sample the same page again during the final reading interval.
                if overlay.text == page { continue }
                overlay.replace(page, now: now)
                XCTAssertEqual(overlay.visibleText(now: now), page)
                let lines = page.split(separator: "\n")
                XCTAssertLessThanOrEqual(lines.count, 2)
                seen += lines.last!.split(separator: " ").map(String.init)
            }
            XCTAssertEqual(seen, ["Начало"] + words)
            XCTAssertNil(stream.visible(now: start.addingTimeInterval(800)))
        }
    }

    func testLongPlayingVideoIntroAllowsLinkedContinuationOnly() throws {
        var gate = MuseServerCallCaptionGate()
        gate.beginUser("speaker")
        func accept(_ id: String, parent: String, playing: Bool, room: String = "room") -> Bool {
            let event = chatEvent("delta.message_start", ["session_id": room, "reply_to_message_id": parent,
                "metadata": ["source": id == "intro" ? "runtime.voice_audio" : "runtime"]])
            return gate.accepts(event, callID: "live", threadID: "room", messageID: id,
                                allowVoiceSource: true, playing: playing, now: id == "intro" ? 1 : 17)
        }
        XCTAssertTrue(accept("intro", parent: "speaker", playing: false))
        _ = gate.snapshot(id: "intro", text: "Вступление", done: true, now: 2)
        XCTAssertFalse(accept("late", parent: "intro", playing: false))
        XCTAssertFalse(accept("another", parent: "other", playing: true))
        XCTAssertFalse(accept("unrelated", parent: "speaker", playing: true, room: "other"))
        XCTAssertFalse(accept("self", parent: "self", playing: true))
        XCTAssertTrue(accept("tail", parent: "intro", playing: true))
        let result = try XCTUnwrap(gate.snapshot(id: "tail", text: "Продолжение", done: true, now: 18))
        XCTAssertEqual(result.text, "Вступление Продолжение")
    }

    func testModernSubtitleOnlyShowsRecentBoundedText() {
        let start = Date(timeIntervalSince1970: 100)
        var subtitle = MuseModernSubtitle()
        XCTAssertNil(subtitle.visibleText(now: start))
        subtitle.replace("  Hello!", now: start)
        XCTAssertEqual(subtitle.visibleText(now: start.addingTimeInterval(14)), "Hello!")
        subtitle.replace("Hello!", now: start.addingTimeInterval(14))
        XCTAssertNil(subtitle.visibleText(now: start.addingTimeInterval(15)))
        let long = String(repeating: "👩‍💻", count: 400)
        subtitle.replace(long, now: start.addingTimeInterval(20))
        XCTAssertEqual(subtitle.text.count, 360)
        XCTAssertTrue(subtitle.text.hasSuffix("👩‍💻"))
        subtitle.clear()
        XCTAssertNil(subtitle.visibleText(now: start.addingTimeInterval(21)))
    }

    func testModernCaptionOwnershipDoesNotIncludeOtherClientsOrProactiveReplies() {
        let timeline = MuseChatTimeline()
        timeline.setActiveSession("chat")
        timeline.expectRequest(captionReply: true)
        _ = timeline.acknowledge(["message_id": "local", "session_id": "chat"])
        _ = timeline.feed(chatEvent("message.user", [
            "session_id": "chat", "message_id": "foreign", "display_text": "another question"
        ]))
        for payload in [
            ["session_id": "chat", "message_id": "other", "reply_to_message_id": "foreign", "display_text": "foreign"],
            ["session_id": "chat", "message_id": "proactive", "display_text": "proactive"],
            ["session_id": "side", "message_id": "different", "reply_to_message_id": "local", "display_text": "side"]
        ] {
            _ = timeline.feed(chatEvent("message.assistant", payload))
            XCTAssertFalse(timeline.ownsCaptionReply(payload["message_id"]!))
        }
        _ = timeline.feed(chatEvent("delta.text_append", [
            "session_id": "chat", "message_id": "answer", "reply_to_message_id": "local", "text": "hi"
        ]))
        XCTAssertTrue(timeline.ownsCaptionReply("answer"))
        let updates = timeline.feed(chatEvent("message.assistant", [
            "session_id": "chat", "message_id": "assistant-msg-answer", "display_text": "hello"
        ]))
        XCTAssertTrue(timeline.ownsCaptionReply("answer"))
        XCTAssertFalse(updates.contains { if case .spokenReply = $0 { return true }; return false })
        _ = timeline.feed(chatEvent("message.assistant", [
            "session_id": "chat", "message_id": "answer", "reply_to_message_id": "foreign", "display_text": "other"
        ]))
        XCTAssertFalse(timeline.ownsCaptionReply("answer"))
    }

    func testModernCaptionOwnershipClearsWhenStoppedOrChatChanges() {
        for action in 0...3 {
            let timeline = MuseChatTimeline()
            timeline.setActiveSession("chat")
            timeline.expectRequest(captionReply: true)
            _ = timeline.acknowledge(["message_id": "local", "session_id": "chat"])
            _ = timeline.feed(chatEvent("delta.text_append", [
                "session_id": "chat", "message_id": "answer", "reply_to_message_id": "local", "text": "hi"
            ]))
            XCTAssertTrue(timeline.ownsCaptionReply("answer"))
            switch action {
            case 0: timeline.stopCurrentReply()
            case 1: timeline.setActiveSession("side")
            case 2: timeline.expectRequest()
            default: timeline.cancelCaptionReply()
            }
            XCTAssertFalse(timeline.ownsCaptionReply("answer"))
        }
    }

    func testVoiceReplySpeechRequiresCanonicalOwnedAnswerAndConsumesOnce() {
        let timeline = MuseChatTimeline()
        timeline.setActiveSession("main")
        timeline.expectRequest(speakReply: true)
        // The early delta waits for ACK, which authorizes only this voice note.
        XCTAssertTrue(timeline.feed(chatEvent("delta.text_append", [
            "message_id": "answer", "reply_to_message_id": "voice-1", "text": "draft"
        ])).isEmpty)
        XCTAssertEqual(timeline.acknowledge(["message_id": "voice-1", "session_id": "main"]),
                       [.reply(messageID: "answer", text: "draft", done: false)])
        XCTAssertEqual(timeline.feed(chatEvent("delta.message_done", [
            "message_id": "answer", "content": "draft"
        ])), [.reply(messageID: "answer", text: "draft", done: true)])
        let final = chatEvent("message.assistant", [
            "message_id": "assistant-msg-answer", "display_text": "Final"
        ])
        XCTAssertEqual(timeline.feed(final),
                       [.reply(messageID: "answer", text: "Final", done: true), .spokenReply(text: "Final")])
        XCTAssertEqual(timeline.feed(final), [.reply(messageID: "answer", text: "Final", done: true)])
    }

    func testVoiceReplySpeechRejectsOtherClientAndUnscopedProactiveMessages() {
        let timeline = MuseChatTimeline()
        timeline.setActiveSession("main")
        timeline.expectRequest(speakReply: true)
        _ = timeline.acknowledge(["message_id": "voice-1", "session_id": "main"])
        _ = timeline.feed(chatEvent("message.user", [
            "session_id": "main", "message_id": "foreign", "display_text": "question"
        ]))
        for payload in [
            ["session_id": "main", "message_id": "other", "reply_to_message_id": "foreign", "display_text": "foreign reply"],
            ["session_id": "main", "message_id": "proactive", "display_text": "proactive"],
            ["session_id": "different", "message_id": "side", "reply_to_message_id": "voice-1", "display_text": "side"]
        ] {
            XCTAssertFalse(timeline.feed(chatEvent("message.assistant", payload)).contains {
                if case .spokenReply = $0 { return true }; return false
            })
        }
        XCTAssertEqual(timeline.feed(chatEvent("message.assistant", [
            "session_id": "main", "message_id": "ours", "reply_to_message_id": "voice-1", "display_text": "ours"
        ])), [.reply(messageID: "ours", text: "ours", done: true), .spokenReply(text: "ours")])
    }

    func testVoiceReplySpeechNeverArmsForTextOrAfterCancelOrChatSwitch() {
        for mode in 0..<4 {
            let timeline = MuseChatTimeline()
            timeline.setActiveSession("main")
            timeline.expectRequest(speakReply: mode != 0)
            _ = timeline.acknowledge(["message_id": "voice-1", "session_id": "main"])
            if mode == 1 { timeline.cancelSpokenReply() }
            if mode == 2 { timeline.stopCurrentReply() }
            if mode == 3 { timeline.setActiveSession("other") }
            let updates = timeline.feed(chatEvent("message.assistant", [
                "message_id": "reply", "reply_to_message_id": "voice-1", "display_text": "answer"
            ]))
            XCTAssertFalse(updates.contains { if case .spokenReply = $0 { return true }; return false })
        }
    }

    func testVoiceReplySpeechRejectsChangedParentAndUnreadyPayload() {
        let timeline = MuseChatTimeline()
        timeline.expectRequest(speakReply: true)
        _ = timeline.acknowledge(["message_id": "voice-1", "session_id": "main"])
        _ = timeline.feed(chatEvent("delta.text_append", [
            "message_id": "reply", "reply_to_message_id": "voice-1", "text": "draft"
        ]))
        XCTAssertFalse(timeline.feed(chatEvent("message.assistant", [
            "message_id": "reply", "display_text": "draft", "display_text_ready": false
        ])).contains(.spokenReply(text: "draft")))
        XCTAssertFalse(timeline.feed(chatEvent("message.assistant", [
            "session_id": "main", "message_id": "reply", "reply_to_message_id": "other", "display_text": "foreign"
        ])).contains(.spokenReply(text: "foreign")))
        XCTAssertFalse(timeline.feed(chatEvent("message.assistant", [
            "message_id": "reply", "display_text": "foreign"
        ])).contains(.spokenReply(text: "foreign")))
    }

    func testTimelineShowsNoReplyBeforeTheFirstRequestButAsksForHistory() {
        XCTAssertEqual(MuseChatTimeline().feed(chatEvent("message.assistant", [
            "message_id": "old", "display_text": "history"
        ])), [.otherMessage])
        XCTAssertTrue(MuseChatTimeline().feed(chatEvent("delta.text_append", [
            "message_id": "old", "text": "partial"
        ])).isEmpty)
    }

    func testTimelineStopKeepsLateReplyAndAcceptsNextRequest() {
        let timeline = acknowledgedTimeline()
        timeline.stopCurrentReply()
        XCTAssertEqual(timeline.feed(chatEvent("delta.message_done", [
            "message_id": "late", "reply_to_message_id": "user-1", "content": "late"
        ])), [.lateReply(messageID: "late", text: "late", done: true)])
        XCTAssertFalse(timeline.isWaitingForLateReply)
        timeline.expectRequest()
        _ = timeline.acknowledge(["message_id": "user-2", "session_id": "main"])
        XCTAssertEqual(
            timeline.feed(chatEvent("delta.message_done", [
                "message_id": "next", "reply_to_message_id": "user-2", "content": "next"
            ])),
            [.reply(messageID: "next", text: "next", done: true)]
        )
    }

    func testTimelineReadsStructuredTranscriptAndRespectsReadyFlag() {
        let timeline = acknowledgedTimeline()
        let transcript: [String: Any] = ["messages": [
            ["role": "user", "id": "user-1", "content": [["type": "text", "text": "вопрос"]]],
            ["role": "assistant", "id": "reply-2", "content": [["type": "text", "text": "ответ"]]]
        ]]
        XCTAssertEqual(
            timeline.feed(chatEvent("message.assistant", [
                "message_id": "reply-2", "transcript": transcript, "display_text_ready": false
            ])),
            [.reply(messageID: "reply-2", text: "ответ", done: false)]
        )
    }

    func testTimelineStreamsLiveVideoCallUserAndAssistantTurns() {
        let timeline = MuseChatTimeline()
        timeline.setActiveSession("gadget-1")

        // Meta emits `message.user` twice for the same spoken turn; second must be deduplicated.
        let userEvent = chatEvent("message.user", [
            "session_id": "gadget-1",
            "message_id": "u-call-1",
            "role": "user",
            "display_text": "Какие интересные афоризмы ты знаешь?",
            "display_text_ready": true
        ])
        XCTAssertEqual(
            timeline.feed(userEvent),
            [.userMessage(messageID: "u-call-1", text: "Какие интересные афоризмы ты знаешь?")]
        )
        XCTAssertTrue(timeline.feed(userEvent).isEmpty)

        // Assistant response streams live with self-referencing parent_message_id.
        XCTAssertEqual(
            timeline.feed(chatEvent("delta.message_start", [
                "session_id": "gadget-1", "message_id": "a-call-1"
            ])),
            [.reply(messageID: "a-call-1", text: "", done: false)]
        )
        XCTAssertEqual(
            timeline.feed(chatEvent("delta.text_append", [
                "session_id": "gadget-1", "message_id": "a-call-1", "parent_message_id": "a-call-1", "text": "Вот пара"
            ])),
            [.reply(messageID: "a-call-1", text: "Вот пара", done: false)]
        )
        XCTAssertEqual(
            timeline.feed(chatEvent("delta.message_done", [
                "session_id": "gadget-1", "message_id": "a-call-1"
            ])),
            [.reply(messageID: "a-call-1", text: "Вот пара", done: true)]
        )
    }

    func testTimelineStreamsProactiveAssistantGreetingInActiveSession() {
        let timeline = MuseChatTimeline()
        timeline.setActiveSession("gadget-1")

        // Different session is still ignored.
        XCTAssertTrue(timeline.feed(chatEvent("delta.text_append", [
            "session_id": "other-chat", "message_id": "a-other", "text": "nope"
        ])).isEmpty)

        // Proactive greeting in the open session streams even before any user turn.
        XCTAssertEqual(
            timeline.feed(chatEvent("delta.text_append", [
                "session_id": "gadget-1", "message_id": "a-greet", "text": "Привет!"
            ])),
            [.reply(messageID: "a-greet", text: "Привет!", done: false)]
        )
        XCTAssertEqual(
            timeline.feed(chatEvent("delta.message_done", [
                "session_id": "gadget-1", "message_id": "a-greet"
            ])),
            [.reply(messageID: "a-greet", text: "Привет!", done: true)]
        )
    }

    func testTimelineIgnoresEmptyCallHTMLPresentation() {
        let timeline = MuseChatTimeline()
        timeline.setActiveSession("gadget-1")

        XCTAssertTrue(timeline.feed(chatEvent("delta.presentation", [
            "session_id": "gadget-1",
            "message_id": "p-call-start",
            "data": ["html": "<div>call</div>", "type": "call", "version": 1]
        ])).isEmpty)

        XCTAssertEqual(
            timeline.feed(chatEvent("delta.presentation", [
                "session_id": "gadget-1",
                "message_id": "p-img-1",
                "data": ["images": [["path": "/workspace/photo.jpg", "label": "Фото"]]]
            ])),
            [.presentation(id: "p-img-1#image", text: "![Фото](sandbox:/workspace/photo.jpg)", late: false)]
        )
    }

    func testMediaDeduplicationNormalizesSingleAndDoubleSlashSandboxURLs() {
        let payload: [String: Any] = [
            "images": [
                ["path": "sandbox://workspace/selfie-front-2026-12-06.jpg", "label": "Селфи"],
                ["path": "sandbox:/workspace/selfie-front-2026-12-06.jpg", "label": "selfie-front-2026-12-06.jpg"],
                ["path": "/workspace/selfie-front-2026-12-06.jpg"]
            ]
        ]
        let links = MuseChatTimeline.extractImageMarkdown(from: payload)
        XCTAssertEqual(links.count, 1)
        XCTAssertEqual(links.first, "![Селфи](sandbox://workspace/selfie-front-2026-12-06.jpg)")

        // When delta.presentation carries both data.images and an identical fallback_text link,
        // the image must appear only once.
        let timeline = MuseChatTimeline()
        timeline.setActiveSession("gadget-1")
        XCTAssertEqual(
            timeline.feed(chatEvent("delta.presentation", [
                "session_id": "gadget-1",
                "message_id": "widget-1",
                "data": [
                    "images": [["path": "sandbox://workspace/cam.jpg", "label": "Фото с задней камеры"]],
                    "fallback_text": "![Фото с задней камеры](sandbox://workspace/cam.jpg)"
                ]
            ])),
            [.presentation(id: "widget-1#image", text: "![Фото с задней камеры](sandbox://workspace/cam.jpg)", late: false)]
        )
    }

    func testTimelineStripsControlCharactersAndFinishesOnTerminalTask() {
        let timeline = acknowledgedTimeline()
        XCTAssertEqual(
            timeline.feed(chatEvent("delta.text_append", ["message_id": "r", "text": "a\u{1b}[31mb\nc"])),
            [.reply(messageID: "r", text: "a[31mb\nc", done: false)]
        )
        XCTAssertEqual(
            timeline.feed(chatEvent("task.status", ["status": "completed", "reply_to_message_id": "user-1"])),
            [.finished]
        )
        XCTAssertTrue(timeline.feed(chatEvent("task.status", [
            "status": "completed", "reply_to_message_id": "someone-else"
        ])).isEmpty)
    }

    func testHapticRouteMatchesDeviceGeneration() {
        XCTAssertEqual(MuseHapticRoute.route(machine: "iPhone8,1"), .systemVibration)
        XCTAssertEqual(MuseHapticRoute.route(machine: "iPhone7,2"), .systemVibration)
        XCTAssertEqual(MuseHapticRoute.route(machine: "iPhone9,1"), .impactGenerator)
        XCTAssertEqual(MuseHapticRoute.route(machine: "iPhone16,2"), .impactGenerator)
        XCTAssertEqual(MuseHapticRoute.route(machine: "iPad7,5"), .unavailable)
        XCTAssertEqual(MuseHapticRoute.route(machine: "arm64"), .unavailable)
    }

    func testRefreshAuthorizationNeverDoublesThePrefix() {
        XCTAssertEqual(MuseAPIClient.refreshAuthorization("abc"), "Bearer hatch_refresh:abc")
        XCTAssertEqual(MuseAPIClient.refreshAuthorization("hatch_refresh:abc"), "Bearer hatch_refresh:abc")
    }

    func testRotatedTokensParseWrappedAndRejectPartialResponses() {
        let expected = MuseRotatedTokens(accessToken: "a", refreshToken: "r")
        XCTAssertEqual(MuseAPIClient.parseRotatedTokens(Data(#"{"access_token":"a","refresh_token":"r"}"#.utf8)), expected)
        XCTAssertEqual(
            MuseAPIClient.parseRotatedTokens(Data(#"{"payload":{"access_token":"a","refresh_token":"r"}}"#.utf8)),
            expected
        )
        XCTAssertNil(MuseAPIClient.parseRotatedTokens(Data(#"{"access_token":"a"}"#.utf8)))
    }

    func testEarlyWebSocketRetryOnlyDuringSameUnregisteredUpgrade() {
        XCTAssertTrue(MuseRuntime.mayFastRetryUpgrade(sameSocket: true, sameGeneration: true, sameCredentials: true, state: .connecting))
        for state in [MuseRuntimeState.handshaking, .registering, .registered, .idle, .failed("error")] {
            XCTAssertFalse(MuseRuntime.mayFastRetryUpgrade(sameSocket: true, sameGeneration: true, sameCredentials: true, state: state))
        }
        XCTAssertFalse(MuseRuntime.mayFastRetryUpgrade(sameSocket: false, sameGeneration: true, sameCredentials: true, state: .connecting))
        XCTAssertFalse(MuseRuntime.mayFastRetryUpgrade(sameSocket: true, sameGeneration: false, sameCredentials: true, state: .connecting))
        XCTAssertFalse(MuseRuntime.mayFastRetryUpgrade(sameSocket: true, sameGeneration: true, sameCredentials: false, state: .connecting))
    }

    func testReconnectDelayMatchesSDKBackoff() {
        XCTAssertEqual(MuseRuntime.reconnectDelay(failures: 0), 2)
        XCTAssertEqual(MuseRuntime.reconnectDelay(failures: 1), 4)
        XCTAssertEqual(MuseRuntime.reconnectDelay(failures: 50), 60)
        XCTAssertEqual(MuseRuntime.reconnectDelay(failures: 0, floor: 15), 15)
    }

    func testBoundedJPEGRespectsSizeAndDimension() throws {
        let image = UIGraphicsImageRenderer(size: CGSize(width: 2_000, height: 1_000)).image { context in
            for x in stride(from: 0, to: 2_000, by: 20) {
                UIColor(hue: CGFloat(x) / 2_000, saturation: 1, brightness: 1, alpha: 1).setFill()
                context.fill(CGRect(x: x, y: 0, width: 20, height: 1_000))
            }
        }
        let original = try XCTUnwrap(image.jpegData(compressionQuality: 1))
        let bounded = try XCTUnwrap(MuseJPEG.bounded(original, maxBytes: 96 * 1024, maxDimension: 800))
        XCTAssertLessThanOrEqual(bounded.count, 96 * 1024)
        let decoded = try XCTUnwrap(UIImage(data: bounded))
        XCTAssertLessThanOrEqual(max(decoded.size.width, decoded.size.height) * decoded.scale, 800)
    }

    func testChatHistorySurvivesReopeningAndDropsFailureNotices() throws {
        let directory = temporaryChatDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let image = UIGraphicsImageRenderer(size: CGSize(width: 8, height: 8)).image { context in
            UIColor.red.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 8, height: 8))
        }
        let question = MuseChatItem(author: .user, text: "вопрос", image: image)
        let answer = MuseChatItem(author: .muse, text: "ответ", museMessageID: "reply-1")
        let notice = MuseChatItem(author: .system, text: "сбой")

        let store = MuseChatStore(directory: directory)
        store.scheduleSave([question, answer, notice])
        store.flush()

        let reopened = MuseChatStore(directory: directory).load()
        XCTAssertEqual(reopened.map(\.id), [question.id, answer.id])
        XCTAssertEqual(reopened.map(\.text), ["вопрос", "ответ"])
        XCTAssertEqual(reopened[0].author, .user)
        XCTAssertNotNil(reopened[0].image)
        XCTAssertEqual(reopened[1].author, .muse)
        XCTAssertEqual(reopened[1].museMessageID, "reply-1")
    }

    func testChatHistoryKeepsNewestItemsAndRemovesDroppedImages() throws {
        let directory = temporaryChatDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let image = UIGraphicsImageRenderer(size: CGSize(width: 4, height: 4)).image { _ in }
        let oldest = MuseChatItem(author: .user, text: "старое", image: image)
        let store = MuseChatStore(directory: directory)
        store.scheduleSave([oldest])
        store.flush()
        XCTAssertEqual(try jpegCount(in: directory), 1)

        let newest = (0..<MuseChatStore.maxStoredItems).map { MuseChatItem(author: .muse, text: "\($0)") }
        store.scheduleSave([oldest] + newest)
        store.flush()

        let reopened = MuseChatStore(directory: directory).load()
        XCTAssertEqual(reopened.map(\.id), newest.map(\.id))
        XCTAssertEqual(try jpegCount(in: directory), 0)
    }

    func testChatHistorySetsAsideUnreadableFile() throws {
        let directory = temporaryChatDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try Data("не json".utf8).write(to: directory.appendingPathComponent("history.json"))

        XCTAssertTrue(MuseChatStore(directory: directory).load().isEmpty)
        XCTAssertTrue(FileManager.default.fileExists(
            atPath: directory.appendingPathComponent("history.unreadable.json").path
        ))
    }

    func testClearingChatHistoryRemovesItFromDisk() {
        let directory = temporaryChatDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = MuseChatStore(directory: directory)
        store.scheduleSave([MuseChatItem(author: .user, text: "вопрос")])
        store.flush()
        store.clear()
        XCTAssertTrue(MuseChatStore(directory: directory).load().isEmpty)
    }

    func testLANPolicyAllowsOnlyPrivateAddressesAndLocalNames() {
        for host in ["192.168.1.20", "10.0.0.5", "172.16.0.1", "172.31.255.1", "169.254.3.4", "hue-bridge.local"] {
            XCTAssertTrue(MuseLANPolicy.isAllowedHost(host), host)
        }
        for host in ["8.8.8.8", "172.32.0.1", "127.0.0.1", "0.0.0.0", "example.com", "192.168.1", "192.168.1.256",
                     "192.168.001.1", ".local", "evil.com#.local", "a b.local", "::1", ""] {
            XCTAssertFalse(MuseLANPolicy.isAllowedHost(host), host)
        }
    }

    func testLANRequestDefaultsAndValidation() throws {
        let request = try MuseLANPolicy.request(from: ["host": "192.168.1.20"]).get()
        XCTAssertEqual(request.url.absoluteString, "http://192.168.1.20:80/")
        XCTAssertEqual(request.method, "GET")
        XCTAssertEqual(request.port, 80)
        XCTAssertEqual(request.timeout, 8)

        let secure = try MuseLANPolicy.request(from: [
            "host": "Bridge.local", "scheme": "https", "method": "put",
            "path": "/clip/v2/resource/light/1?x=1", "headers": ["hue-application-key": "k"],
            "body": "{}", "timeout_ms": 90_000
        ]).get()
        XCTAssertEqual(secure.url.absoluteString, "https://bridge.local:443/clip/v2/resource/light/1?x=1")
        XCTAssertEqual(secure.method, "PUT")
        XCTAssertEqual(secure.body, Data("{}".utf8))
        XCTAssertEqual(secure.timeout, 15)

        let rejected: [([String: Any], String)] = [
            (["host": "8.8.8.8"], "host_not_local"),
            ([:], "host_not_local"),
            (["host": "10.0.0.1", "scheme": "ftp"], "invalid_scheme"),
            (["host": "10.0.0.1", "port": 70_000], "invalid_port"),
            (["host": "10.0.0.1", "method": "TRACE"], "invalid_method"),
            (["host": "10.0.0.1", "path": "no-slash"], "invalid_path"),
            (["host": "10.0.0.1", "path": "/a b"], "invalid_path"),
            (["host": "10.0.0.1", "path": "/a\r\nX: y"], "invalid_path"),
            (["host": "10.0.0.1", "headers": ["Host": "evil"]], "invalid_headers"),
            (["host": "10.0.0.1", "headers": ["X": "a\r\nB: c"]], "invalid_headers"),
            (["host": "10.0.0.1", "body_base64": "%%%"], "invalid_body"),
            (["host": "10.0.0.1", "body": String(repeating: "x", count: 256 * 1024 + 1)], "body_too_large")
        ]
        for (arguments, code) in rejected {
            XCTAssertEqual(MuseLANPolicy.request(from: arguments), .failure(MuseLANRequestError(code)), code)
        }
    }

    func testLANResponseKeepsTextAndEncodesBinary() {
        let text = MuseLANPolicy.responseValue(status: 200, headers: ["A": "b"], body: Data("ок".utf8), truncated: false)
        XCTAssertEqual(text["status"] as? Int, 200)
        XCTAssertEqual(text["body"] as? String, "ок")
        XCTAssertEqual(text["headers"] as? [String: String], ["A": "b"])

        let binary = MuseLANPolicy.responseValue(status: 200, headers: [:], body: Data([0xff, 0xfe]), truncated: false)
        XCTAssertNil(binary["body"])
        XCTAssertEqual(binary["body_base64"] as? String, "//4=")

        // A body cut in the middle of a character is still text.
        let cut = Data("ок".utf8).dropLast()
        let truncated = MuseLANPolicy.responseValue(status: 200, headers: [:], body: Data(cut), truncated: true)
        XCTAssertEqual(truncated["body"] as? String, "о")
    }

    func testGrantsPersistAndPinTheFirstCertificate() throws {
        let suite = "MuseGrantTests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let store = MuseGrantStore(defaults: defaults)
        XCTAssertFalse(store.trustCertificate(host: "10.0.0.1", port: 443, sha256: "aa"), "not approved yet")
        store.allowLANDevice(host: "10.0.0.1", port: 443)
        store.allowShortcut("Кино")
        XCTAssertTrue(store.trustCertificate(host: "10.0.0.1", port: 443, sha256: "aa"))
        XCTAssertTrue(store.trustCertificate(host: "10.0.0.1", port: 443, sha256: "aa"))
        XCTAssertFalse(store.trustCertificate(host: "10.0.0.1", port: 443, sha256: "bb"))

        let reopened = MuseGrantStore(defaults: defaults)
        XCTAssertTrue(reopened.allowsShortcut("Кино"))
        XCTAssertEqual(reopened.lanGrant(host: "10.0.0.1", port: 443)?.certificateSHA256, "aa")
        XCTAssertNil(reopened.lanGrant(host: "10.0.0.1", port: 80))
        reopened.revokeShortcut("Кино")
        reopened.revokeLANDevice(try XCTUnwrap(reopened.lanGrant(host: "10.0.0.1", port: 443)))
        XCTAssertTrue(reopened.shortcuts.isEmpty)
        XCTAssertTrue(reopened.lanDevices.isEmpty)
    }

    func testShortcutLinkEncodesEverythingAndParsesCallbacks() throws {
        let url = try XCTUnwrap(MuseShortcutLink.runURL(name: "Кино & свет", input: "a=1&b", token: "T"))
        let items = try XCTUnwrap(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems)
        let value = { (name: String) in items.first(where: { $0.name == name })?.value }
        XCTAssertEqual(url.scheme, "shortcuts")
        XCTAssertEqual(url.host, "x-callback-url")
        XCTAssertEqual(url.path, "/run-shortcut")
        XCTAssertEqual(value("name"), "Кино & свет")
        XCTAssertEqual(value("input"), "text")
        XCTAssertEqual(value("text"), "a=1&b")
        let callbackScheme = MuseShortcutLink.callbackScheme
        XCTAssertEqual(value("x-success"), "\(callbackScheme)://shortcut/success?token=T")

        let noInput = try XCTUnwrap(MuseShortcutLink.runURL(name: "A", input: nil, token: "T"))
        XCTAssertFalse(noInput.absoluteString.contains("input="))

        func parsed(_ text: String) -> (String, MuseShortcutCallback)? {
            URL(string: text).flatMap(MuseShortcutLink.parse).map { ($0.token, $0.callback) }
        }
        XCTAssertEqual(parsed("\(callbackScheme)://shortcut/success?token=T&result=ok")?.1, .success(result: "ok"))
        XCTAssertEqual(parsed("\(callbackScheme)://shortcut/success?token=T")?.1, .success(result: nil))
        XCTAssertEqual(parsed("\(callbackScheme)://shortcut/cancel?token=T")?.1, .cancelled)
        XCTAssertEqual(parsed("\(callbackScheme)://shortcut/error?token=T&errorMessage=x")?.1, .failed(message: "x"))
        XCTAssertNil(parsed("\(callbackScheme)://shortcut/success"))
        XCTAssertNil(parsed("\(callbackScheme)://other/success?token=T"))
        XCTAssertNil(parsed("https://shortcut/success?token=T"))
    }

    func testDisplayTextRemovesControlsAndDirectionTricks() {
        XCTAssertEqual(MuseDisplayText.sanitized("a\nb\u{202e}c"), "abc")
        XCTAssertEqual(MuseDisplayText.sanitized(String(repeating: "x", count: 5), maxLength: 3), "xxx…")
    }

    func testCommandSpecsDeclareOptionalParametersAndCustomTimeouts() throws {
        let registry = IOSCommandRegistry()
        registry.register(CommandDefinition(
            name: "x.y",
            summary: "s",
            parameters: ["a": ["type": "string", "description": "d"]],
            optional: ["b": ["type": "integer", "description": "e"]],
            timeoutMS: 45_000
        )) { _, _ in }
        let spec = try XCTUnwrap(registry.commandSpecs["x.y"] as? [String: Any])
        XCTAssertEqual(spec["required"] as? [String: [String: String]], ["a": ["type": "string", "description": "d"]])
        XCTAssertEqual(spec["optional"] as? [String: [String: String]], ["b": ["type": "integer", "description": "e"]])
        XCTAssertEqual(spec["timeout_ms"] as? Int, 45_000)
    }

    func testChatStoreKeepsDatesAndRemotePhotoMark() throws {
        let directory = temporaryChatDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let created = Date(timeIntervalSince1970: 1_000)
        let item = MuseChatItem(author: .user, text: "фото", createdAt: created, hasRemoteImage: true)
        let store = MuseChatStore(directory: directory)
        store.scheduleSave([item])
        store.flush()
        let loaded = try XCTUnwrap(MuseChatStore(directory: directory).load().first)
        XCTAssertEqual(loaded.createdAt, created)
        XCTAssertTrue(loaded.hasRemoteImage)
    }

    func testChatStoreReadsHistoryWrittenBeforeDatesExisted() throws {
        let directory = temporaryChatDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let first = UUID(), second = UUID()
        let old = #"{"version":1,"items":[{"id":"\#(first)","author":"user","text":"а"},{"id":"\#(second)","author":"muse","text":"б"}]}"#
        try Data(old.utf8).write(to: directory.appendingPathComponent("history.json"))
        let loaded = MuseChatStore(directory: directory).load()
        XCTAssertEqual(loaded.map(\.id), [first, second])
        XCTAssertLessThan(loaded[0].createdAt, loaded[1].createdAt)
    }

    func testMergeCombinesDevicesInTimeOrderAndMarksRemotePhotos() {
        let mine = syncItem("мой", at: 10)
        let theirs = syncedMessage("чужой", at: 5, hasImage: true)
        let merged = MuseChatMerge.merge(
            local: [mine],
            remote: MuseSyncedHistory(messages: [theirs]),
            clearedBefore: nil
        ).items
        XCTAssertEqual(merged.map(\.text), ["чужой", "мой"])
        XCTAssertTrue(merged[0].hasRemoteImage)
        XCTAssertNil(merged[0].image)
        XCTAssertFalse(merged[1].hasRemoteImage)
    }

    func testMergeKeepsTheNewestTextOfOneMessage() {
        let local = syncItem("старый", at: 1, updated: 2)
        let newer = MuseSyncedMessage(
            id: local.id, author: "muse", text: "новый", museMessageID: nil,
            createdAt: local.createdAt, updatedAt: Date(timeIntervalSince1970: 3), hasImage: false
        )
        let older = MuseSyncedMessage(
            id: local.id, author: "muse", text: "древний", museMessageID: nil,
            createdAt: local.createdAt, updatedAt: Date(timeIntervalSince1970: 1), hasImage: false
        )
        let history = { (message: MuseSyncedMessage) in MuseSyncedHistory(messages: [message]) }
        XCTAssertEqual(
            MuseChatMerge.merge(local: [local], remote: history(newer), clearedBefore: nil).items.map(\.text),
            ["новый"]
        )
        XCTAssertEqual(
            MuseChatMerge.merge(local: [local], remote: history(older), clearedBefore: nil).items.map(\.text),
            ["старый"]
        )
    }

    func testMergeShowsOneMuseReplySeenByTwoDevices() {
        let local = syncItem("ответ", at: 5, museMessageID: "reply-1")
        let same = syncedMessage("ответ", at: 6, museMessageID: "reply-1")
        let merged = MuseChatMerge.merge(
            local: [local],
            remote: MuseSyncedHistory(messages: [same]),
            clearedBefore: nil
        ).items
        XCTAssertEqual(merged.count, 1)
        XCTAssertEqual(merged[0].id, local.id)
    }

    func testServerHistoryParsesTextAndMergesWithoutDuplicates() throws {
        let json = #"{"result":{"messages":[{"id":"u1","role":"user","created_at":10,"content":[{"type":"text","text":"Hello"}]},{"id":"a1","role":"assistant","created_at":"1970-01-01T00:00:20Z","content":[{"type":"text","text":"Hi"}]},{"id":"tool","role":"tool","content":"hidden"}]}}"#
        let parsed = MuseServerHistory.parse(Data(json.utf8))
        XCTAssertEqual(parsed.map(\.messageID), ["u1", "a1"])
        XCTAssertEqual(parsed.map(\.text), ["Hello", "Hi"])

        let local = MuseChatItem(
            author: .user,
            text: "Hello",
            createdAt: Date(timeIntervalSince1970: 10)
        )
        let merged = MuseChatMerge.mergeServer(local: [local], server: parsed, clearedBefore: nil)
        XCTAssertEqual(merged.map(\.text), ["Hello", "Hi"])
        XCTAssertEqual(merged.first?.museMessageID, "u1")
        XCTAssertEqual(MuseChatMerge.mergeServer(local: merged, server: parsed, clearedBefore: nil).count, 2)
    }

    func testHistoryReconcilesCachedPrefixWithoutExposingCommentary() {
        let json = #"{"messages":[{"id":"r","role":"assistant","content":"fallback","transcript":{"messages":[{"id":"assistant-msg-r","role":"assistant","content":[{"type":"text","recipient":" Commentary ","text":"private"},{"type":"text","text":"public"}]}]}}]}"#
        let cached = MuseChatItem(author: .muse, text: "draft", museMessageID: "assistant-msg-r")
        let parsed = MuseServerHistory.parse(Data(json.utf8))
        let merged = MuseChatMerge.mergeServer(local: [cached], server: parsed, clearedBefore: nil)
        XCTAssertEqual(merged.map(\.id), [cached.id])
        XCTAssertEqual(merged.map(\.text), ["public"])
        XCTAssertEqual(merged.first?.museMessageID, "r")
    }

    func testServerHistoryKeepsSideChatSession() {
        let json = #"{"result":{"messages":[{"id":"a1","role":"assistant","session_id":"side-1","text":"Hi"}]}}"#
        let parsed = MuseServerHistory.parse(Data(json.utf8))
        XCTAssertEqual(parsed.first?.sessionID, "side-1")
        XCTAssertEqual(
            MuseChatMerge.mergeServer(local: [], server: parsed, clearedBefore: nil).first?.sessionID,
            "side-1"
        )
    }

    func testServerHistoryReadsLiveChatEventsAndDoesNotExposeMainSession() {
        let json = #"{"result":{"chat_events":[{"message_id":"u1","role":"user","display_text":"Account side chat","occurred_at_ms":20000,"payload":{"session_id":"side-live","is_thread":true}},{"message_id":"a1","role":"assistant","display_text":"Main reply","occurred_at_ms":21000,"payload":{"session_id":"main-internal","is_thread":false}}]}}"#
        let parsed = MuseServerHistory.parse(Data(json.utf8))

        XCTAssertEqual(parsed.map(\.messageID), ["u1", "a1"])
        XCTAssertEqual(parsed.map(\.sessionID), ["side-live", nil])
        XCTAssertEqual(parsed.first?.createdAt, Date(timeIntervalSince1970: 20))
    }

    func testChatReferenceAcceptsAnIDOrMuseLink() {
        let id = "ABE174C7-1234-4ABC-8DEF-1234567890AB"
        let account = "11111111-2222-4333-8444-555555555555"
        XCTAssertEqual(MuseChatSessionReference.id(from: id), id.lowercased())
        XCTAssertEqual(
            MuseChatSessionReference.id(from: "https://muse.ai/account/\(account)/chat/\(id)?source=share"),
            id.lowercased()
        )
        XCTAssertEqual(
            MuseChatSessionReference.id(from: "https://muse.ai/chat?session_id=\(id)&account_id=\(account)"),
            id.lowercased()
        )
        XCTAssertNil(MuseChatSessionReference.id(from: "https://muse.ai/chat/"))
    }

    func testDocumentPathStaysInsidePalAgainFolder() {
        XCTAssertEqual(MuseDocumentPath.remotePath("notes.txt"), "pal-again-documents/notes.txt")
        XCTAssertEqual(MuseDocumentPath.remotePath("folder/photo 1.jpg"), "pal-again-documents/folder/photo 1.jpg")
        XCTAssertNil(MuseDocumentPath.remotePath("../secret"))
        XCTAssertNil(MuseDocumentPath.remotePath("/absolute"))
        XCTAssertNil(MuseDocumentPath.remotePath(".hidden"))
    }

    func testServerHistoryRespectsLocalClearDate() {
        let old = MuseServerChatMessage(
            author: .muse, text: "old", messageID: "a1", createdAt: Date(timeIntervalSince1970: 1)
        )
        let new = MuseServerChatMessage(
            author: .muse, text: "new", messageID: "a2", createdAt: Date(timeIntervalSince1970: 3)
        )
        let merged = MuseChatMerge.mergeServer(
            local: [], server: [old, new], clearedBefore: Date(timeIntervalSince1970: 2)
        )
        XCTAssertEqual(merged.map(\.text), ["new"])
    }

    func testClearingOnOneDeviceReachesTheOthersButKeepsNewerMessages() {
        let older = syncItem("старое", at: 1)
        let newer = syncItem("новое", at: 100)
        let cleared = Date(timeIntervalSince1970: 50)
        let merged = MuseChatMerge.merge(
            local: [older, newer],
            remote: MuseSyncedHistory(clearedBefore: cleared, messages: []),
            clearedBefore: nil
        )
        XCTAssertEqual(merged.items.map(\.text), ["новое"])
        XCTAssertEqual(merged.clearedBefore, cleared)
        // A device that has not cleared must not bring the old message back.
        let revived = MuseChatMerge.merge(
            local: [newer],
            remote: MuseSyncedHistory(messages: [syncedMessage("старое", at: 1)]),
            clearedBefore: cleared
        )
        XCTAssertEqual(revived.items.map(\.text), ["новое"])
    }

    func testMergeIsStableSoDevicesConverge() throws {
        let a = syncItem("а", at: 1)
        let b = syncItem("б", at: 2)
        let data = try XCTUnwrap(MuseChatMerge.encoded(items: [a, b], clearedBefore: nil, maxBytes: 100_000))
        let history = try XCTUnwrap(MuseChatMerge.decoded(data))
        let merged = MuseChatMerge.merge(local: [b, a], remote: history, clearedBefore: nil).items
        XCTAssertEqual(
            MuseChatMerge.encoded(items: merged, clearedBefore: nil, maxBytes: 100_000),
            data
        )
    }

    func testEncodingDropsOldestMessagesToFitAndSkipsNotices() throws {
        var random = SystemRandomNumberGenerator()
        let noise = { String((0..<2_000).map { _ in Character(UnicodeScalar(UInt8.random(in: 33...126, using: &random))) }) }
        let items = (0..<50).map { syncItem("\($0) \(noise())", at: TimeInterval($0)) }
            + [MuseChatItem(author: .system, text: "сбой")]
        let data = try XCTUnwrap(MuseChatMerge.encoded(items: items, clearedBefore: nil, maxBytes: 30_000))
        XCTAssertLessThanOrEqual(data.count, 30_000)
        let history = try XCTUnwrap(MuseChatMerge.decoded(data))
        XCTAssertLessThan(history.messages.count, 50)
        XCTAssertTrue(history.messages.last?.text.hasPrefix("49 ") ?? false)
        XCTAssertFalse(history.messages.contains { $0.text == "сбой" })
    }

    func testCloudSyncPublishesOnlyChangesAndRespectsTheSwitch() throws {
        let suite = "MuseCloudTests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let cloud = FakeCloudKeyValues()
        let sync = MuseChatCloudSync(cloud: cloud, defaults: defaults, publishDelay: 60)
        let item = syncItem("а", at: 1)

        sync.publish([item])
        XCTAssertEqual(cloud.writes, 0, "writes wait for the delay")
        sync.flush()
        XCTAssertEqual(cloud.writes, 1)
        XCTAssertEqual(sync.remoteHistory()?.messages.map(\.text), ["а"])

        sync.publish([item])
        sync.flush()
        XCTAssertEqual(cloud.writes, 1, "unchanged history is not written again")

        sync.isEnabled = false
        sync.publish([syncItem("б", at: 2)])
        sync.flush()
        XCTAssertEqual(cloud.writes, 1)
        XCTAssertNil(sync.remoteHistory())
    }

    func testFailureNoticesStayOutOfMerge() {
        let notice = MuseChatItem(author: .system, text: "сбой", createdAt: Date(timeIntervalSince1970: 3))
        let merged = MuseChatMerge.merge(local: [notice], remote: MuseSyncedHistory(messages: []), clearedBefore: nil)
        XCTAssertEqual(merged.items.map(\.text), ["сбой"])
    }

    func testPeerKeysMatchOnlyForTheSameToken() {
        let first = MusePeerKeys(token: "token-a")
        let second = MusePeerKeys(token: "token-a")
        let other = MusePeerKeys(token: "token-b")
        XCTAssertEqual(first.groupID, second.groupID)
        XCTAssertEqual(first.groupID.count, 16)
        XCTAssertNotEqual(first.groupID, other.groupID)
        XCTAssertFalse(first.groupID.contains("token"))
    }

    func testPeerFramesSurviveFragmentationAndRejectOtherKeysAndOversize() throws {
        let key = MusePeerKeys(token: "token-a").symmetric
        var writer = MusePeerFrameCodec(key: key)
        let one = try writer.seal(Data("один".utf8))
        let two = try writer.seal(Data("два".utf8))
        let stream = one + two

        var reader = MusePeerFrameCodec(key: key)
        var received: [Data] = []
        for byte in stream { received += try reader.open(Data([byte])) }
        XCTAssertEqual(received, [Data("один".utf8), Data("два".utf8)])

        var stranger = MusePeerFrameCodec(key: MusePeerKeys(token: "token-b").symmetric)
        XCTAssertThrowsError(try stranger.open(one))

        var flooded = MusePeerFrameCodec(key: key)
        XCTAssertThrowsError(try flooded.open(Data([0xff, 0xff, 0xff, 0xff])))
        var empty = MusePeerFrameCodec(key: key)
        XCTAssertThrowsError(try empty.open(Data([0, 0, 0, 0])))
        writer = MusePeerFrameCodec(key: key)
    }

    func testExactlyOneGadgetDials() {
        XCTAssertTrue(MuseChatPeerSync.shouldDial(local: "homelink-aaaaaa", remote: "homelink-bbbbbb"))
        XCTAssertFalse(MuseChatPeerSync.shouldDial(local: "homelink-bbbbbb", remote: "homelink-aaaaaa"))
    }

    func testMergeKeepsOnlyTheNewestItems() {
        let local = (0..<MuseChatStore.maxStoredItems).map { syncItem("\($0)", at: TimeInterval($0 + 10)) }
        let merged = MuseChatMerge.merge(
            local: local,
            remote: MuseSyncedHistory(messages: [syncedMessage("старое", at: 1)]),
            clearedBefore: nil
        ).items
        XCTAssertEqual(merged.count, MuseChatStore.maxStoredItems)
        XCTAssertFalse(merged.contains { $0.text == "старое" })
    }

    /// Real sockets and Bonjour on this machine: two gadgets find each other and swap history.
    func testTwoGadgetsExchangeHistoryOverTheNetwork() throws {
        let suffix = UUID().uuidString.prefix(8).lowercased()
        let token = "peer-test-\(UUID().uuidString)"
        let left = MuseChatPeerSync(serviceName: "gadget-a-\(suffix)", publishDelay: 0.05)
        let right = MuseChatPeerSync(serviceName: "gadget-b-\(suffix)", publishDelay: 0.05)
        let stranger = MuseChatPeerSync(serviceName: "gadget-c-\(suffix)", publishDelay: 0.05)
        defer {
            for gadget in [left, right, stranger] {
                gadget.onHistory = nil
                gadget.stop()
            }
        }

        let leftReceived = expectation(description: "left received right's history")
        let rightReceived = expectation(description: "right received left's history")
        // A reconnect sends the history again, and that is allowed.
        leftReceived.assertForOverFulfill = false
        rightReceived.assertForOverFulfill = false
        left.onHistory = { history in
            if history.messages.contains(where: { $0.text == "от правого" }) { leftReceived.fulfill() }
        }
        right.onHistory = { history in
            if history.messages.contains(where: { $0.text == "от левого" }) { rightReceived.fulfill() }
        }
        stranger.onHistory = { _ in XCTFail("a gadget with another token must not read the history") }

        left.publish([syncItem("от левого", at: 1)], clearedBefore: nil)
        right.publish([syncItem("от правого", at: 2)], clearedBefore: nil)
        stranger.publish([syncItem("чужое", at: 3)], clearedBefore: nil)
        left.start(token: token)
        right.start(token: token)
        stranger.start(token: "another-token")

        wait(for: [leftReceived, rightReceived], timeout: 60)
    }

    func testAvatarStatusAndChatTranslations() throws {
        let keys = [
            "Онлайн", "Слушает «Hey Muse»", "Muse готовится…", "Не расслышал, повторите",
            "Соединяю с Muse…", "Микрофон выключен", "Говорите, Muse слушает", "Muse думает…",
            "Muse говорит", "Ожидание", "Поиск VM", "Соединение", "Шифрование", "Регистрация",
            "Подключена", "Повторяем", "Готов", "Чат", "Напишите сообщение Muse…", "Сообщение…",
            "chat.add_attachment", "chat.send_photo", "Отмена", "Отправить", "Выбрать документ",
            "Выбрать из галереи", "Сделать фото", "Muse не расслышал, скажите ещё раз",
            "Muse готовится, сейчас поздоровается…"
        ]
        for language in ["ru", "en", "es", "ja", "zh-Hans", "de", "fr", "it", "ko", "pt-BR", "zh-Hant"] {
            let url = try XCTUnwrap(Bundle.main.url(forResource: language, withExtension: "lproj"))
            let bundle = try XCTUnwrap(Bundle(url: url))
            for key in keys {
                let text = bundle.localizedString(forKey: key, value: "__missing__", table: "Localizable")
                XCTAssertNotEqual(text, "__missing__", "\(language): \(key)")
                XCTAssertFalse(text.isEmpty, "\(language): \(key)")
                if language != "ru" {
                    XCTAssertNil(text.range(of: "[А-Яа-яЁё]", options: .regularExpression), "\(language): \(key)")
                }
            }
        }
    }

    func testAllSupportedLocalizationsAreBundled() throws {
        let bundles = try Dictionary(uniqueKeysWithValues: ["en", "ru", "es", "ja", "zh-Hans", "de", "fr", "it", "ko", "pt-BR", "zh-Hant"].map { language in
            let path = try XCTUnwrap(Bundle.main.path(forResource: language, ofType: "lproj"))
            return (language, try XCTUnwrap(Bundle(path: path)))
        })
        let english = try XCTUnwrap(bundles["en"])
        let russian = try XCTUnwrap(bundles["ru"])

        XCTAssertEqual(
            english.localizedString(forKey: "Настройки", value: nil, table: "Localizable"),
            "Settings"
        )
        XCTAssertEqual(
            russian.localizedString(forKey: "Настройки", value: "Настройки", table: "Localizable"),
            "Настройки"
        )
        XCTAssertEqual(
            english.localizedString(forKey: "pairing.choose_device_format", value: nil, table: "Localizable"),
            "Tap + and choose %@."
        )
        XCTAssertEqual(
            russian.localizedString(forKey: "pairing.choose_device_format", value: nil, table: "Localizable"),
            "Нажмите + и выберите %@."
        )
        for language in ["en", "ru", "es", "ja", "zh-Hans", "de", "fr", "it", "ko", "pt-BR", "zh-Hant"] {
            let bundle = try XCTUnwrap(bundles[language])
            XCTAssertFalse(bundle.localizedString(forKey: "Не проверено", value: "", table: "Localizable").isEmpty)
            XCTAssertFalse(bundle.localizedString(forKey: "Подключить Apple Home", value: "", table: "Localizable").isEmpty)
        }
        XCTAssertEqual(
            russian.localizedString(forKey: "Не проверено", value: nil, table: "Localizable"),
            "Не проверено"
        )
    }

    func testEveryLanguageCoversAllKeysWithMatchingFormatSpecifiers() throws {
        let languages = ["en", "ru", "es", "ja", "zh-Hans", "de", "fr", "it", "ko", "pt-BR", "zh-Hant"]
        let specifierRegex = try NSRegularExpression(pattern: "%(?:\\d+\\$)?[@d%]")
        func specifiers(_ value: String) -> [String] {
            let range = NSRange(value.startIndex..., in: value)
            return specifierRegex.matches(in: value, range: range).compactMap { match in
                Range(match.range, in: value).map { String(value[$0]) }
            }
        }
        func table(_ language: String) throws -> [String: String] {
            let path = try XCTUnwrap(Bundle.main.path(forResource: language, ofType: "lproj"))
            let file = (path as NSString).appendingPathComponent("Localizable.strings")
            return try XCTUnwrap(NSDictionary(contentsOfFile: file) as? [String: String])
        }
        let english = try table("en")
        XCTAssertGreaterThan(english.count, 800)
        for language in languages {
            let localized = try table(language)
            XCTAssertEqual(Set(localized.keys), Set(english.keys), "\(language): key set differs from en")
            for (key, englishValue) in english {
                let value = try XCTUnwrap(localized[key], "\(language): missing key \(key)")
                XCTAssertFalse(value.isEmpty, "\(language): empty value for \(key)")
                XCTAssertEqual(specifiers(value), specifiers(englishValue), "\(language): format specifiers differ for \(key)")
                if language != "ru" {
                    XCTAssertNil(value.range(of: "[А-Яа-яЁё]", options: .regularExpression), "\(language): Cyrillic leaked into \(key)")
                }
            }
        }
    }

    func testMuseWidgetMarkupExtractsIDsAndHidesWireMarkers() {
        let parsed = MuseWidgetMarkup.parse(
            "Готово.\n\n[[hatch_widget:widget-one]]\n[[hatch_widget:widget-two]]"
        )
        XCTAssertEqual(parsed.text, "Готово.")
        XCTAssertEqual(parsed.widgetIDs, ["widget-one", "widget-two"])
    }

    func testMuseWidgetMarkupKeepsOrdinaryTextAndDeduplicatesWidgets() {
        XCTAssertEqual(
            MuseWidgetMarkup.parse("Обычный ответ"),
            MuseWidgetMarkup(text: "Обычный ответ", widgetIDs: [])
        )
        let parsed = MuseWidgetMarkup.parse("[[hatch_widget:same]] [[hatch_widget:same]]")
        XCTAssertEqual(parsed.widgetIDs, ["same"])
        XCTAssertTrue(parsed.text.isEmpty)
    }

    func testAgentIdentityReadsTheWrappedNameAndRejectsAnEmptyOne() {
        XCTAssertEqual(MuseAgentIdentity.parse(Data(#"{"ok":true,"result":{"name":"Muse"}}"#.utf8))?.name, "Muse")
        XCTAssertEqual(MuseAgentIdentity.parse(Data(#"{"ok":true,"result":{"muse_name":"Muse from Gadget API"}}"#.utf8))?.name,
                       "Muse from Gadget API")
        XCTAssertNil(MuseAgentIdentity.parse(Data(#"{"result":{"name":"  "}}"#.utf8)))
        XCTAssertNil(MuseAgentIdentity.parse(Data("route not allowed".utf8)))
    }

    func testNativeGadgetRouteScopesAndEncoding() {
        XCTAssertEqual(MuseNativeGadgetAPI.mainHistory(limit: 80), "/api/gadget/chat/history?limit=50")
        XCTAssertEqual(MuseNativeGadgetAPI.filePath("workspace/a+b &c.jpg"),
                       "/api/gadget/files?path=workspace/a%2Bb%20%26c.jpg")
        XCTAssertNil(MuseNativeGadgetAPI.filePath("/absolute/path"))
        XCTAssertNil(MuseNativeGadgetAPI.filePath("workspace/../file"))
        XCTAssertNil(MuseNativeGadgetAPI.filePath(".ssh/key"))
        XCTAssertNil(MuseNativeGadgetAPI.filePath("workspace//a"))
        XCTAssertNil(MuseNativeGadgetAPI.filePath("https://example.com/x"))
        XCTAssertNil(MuseNativeGadgetAPI.documentWritePath("workspace/a"))
        XCTAssertEqual(MuseNativeGadgetAPI.documentWritePath("pal-again-documents/a.txt"),
                       "/api/gadget/files?path=pal-again-documents/a.txt&overwrite=true&create_parent=true")
        for status in [401, 403, 404, 409, 429, 500, 503] {
            XCTAssertFalse(MuseNativeGadgetAPI.routeUnavailable(status))
        }
        XCTAssertTrue(MuseNativeGadgetAPI.routeUnavailable(405))
        XCTAssertTrue(MuseNativeGadgetAPI.routeUnavailable(501))
    }

    func testNativeGadgetRangeValidation() {
        let good = MuseNativeGadgetAPI.rangeEnd("bytes 4-7/8", offset: 4, byteCount: 4)
        XCTAssertEqual(good?.end, 7)
        XCTAssertEqual(good?.total, 8)
        XCTAssertNil(MuseNativeGadgetAPI.rangeEnd("bytes 0-3/8", offset: 4, byteCount: 4))
        XCTAssertNil(MuseNativeGadgetAPI.rangeEnd("bytes 4-7/8", offset: 4, byteCount: 3))
        XCTAssertNil(MuseNativeGadgetAPI.rangeEnd("bytes 4-8/8", offset: 4, byteCount: 5))
        XCTAssertNil(MuseNativeGadgetAPI.rangeEnd(nil, offset: 0, byteCount: 1))
    }

    func testNativeMuseMP3ContractForPlayback() throws {
        let body = try XCTUnwrap(MuseNativeGadgetAPI.speechBody("Hello", format: .mp3))
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: body) as? [String: Any])
        XCTAssertEqual(json["format"] as? String, "mp3")
        XCTAssertTrue(MuseNativeGadgetAPI.validSpeechMP3(contentType: "audio/mpeg", bytes: Data([0x49, 0x44, 0x33, 0])))
        XCTAssertTrue(MuseNativeGadgetAPI.validSpeechMP3(contentType: "audio/mpeg", bytes: Data([0xff, 0xfb, 0x90, 0])))
        XCTAssertFalse(MuseNativeGadgetAPI.validSpeechMP3(contentType: "application/json", bytes: Data([0x49, 0x44, 0x33, 0])))
        XCTAssertFalse(MuseNativeGadgetAPI.validSpeechMP3(contentType: "audio/mpeg", bytes: Data([1, 2, 3])))
    }

    func testNativeGadgetSpeechRequiresPCMAndBoundedText() throws {
        let body = try XCTUnwrap(MuseNativeGadgetAPI.speechBody(" Hello "))
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: body) as? [String: Any])
        XCTAssertEqual(object["text"] as? String, "Hello")
        XCTAssertEqual(object["format"] as? String, "pcm16")
        XCTAssertEqual(object["stream"] as? Bool, true)
        XCTAssertNil(MuseNativeGadgetAPI.speechBody(" "))
        XCTAssertNil(MuseNativeGadgetAPI.speechBody(String(repeating: "a", count: 1001)))
        XCTAssertTrue(MuseNativeGadgetAPI.validSpeechPCM(contentType: "audio/L16;rate=24000;channels=1", bytes: Data([1,0])))
        XCTAssertFalse(MuseNativeGadgetAPI.validSpeechPCM(contentType: "application/json", bytes: Data([1,0])))
        XCTAssertFalse(MuseNativeGadgetAPI.validSpeechPCM(contentType: "audio/L16;rate=16000;channels=1", bytes: Data([1,0])))
        XCTAssertFalse(MuseNativeGadgetAPI.validSpeechPCM(contentType: "audio/L16;rate=24000;channels=1", bytes: Data([1])))
    }

    func testGadgetRequestsAreLimitedToDocumentedRoutes() throws {
        XCTAssertNoThrow(try MuseGadgetRequest(method: "GET", path: MuseGadgetRoute.me))
        XCTAssertNoThrow(try MuseGadgetRequest(method: "GET", path: MuseGadgetRoute.identity))
        XCTAssertNoThrow(try MuseGadgetRequest(
            method: "GET",
            path: "/api/gadget/identity/avatar?variant=idle&media=video&appearance=light"
        ))
        XCTAssertThrowsError(try MuseGadgetRequest(method: "GET", path: "/identity"))
        XCTAssertThrowsError(try MuseGadgetRequest(method: "GET", path: "/api/gadget/control"))
    }

    func testGadgetAvatarIdentitySelectsSafeStillAndAnimationURLs() throws {
        let body = Data(#"{"ok":true,"result":{"updated_ms":42,"avatar":{"image":{"light":"/api/gadget/identity/avatar?variant=still&appearance=light","dark":"/api/gadget/identity/avatar?variant=still&appearance=dark"},"still_renditions":{"sizes":[128,512,1024],"formats":["jpeg","webp"]},"video_variants":{"idle":{"light":"/api/gadget/identity/avatar?variant=idle&media=video&appearance=light"},"working":{"dark":"/api/gadget/identity/avatar?variant=working&media=video&appearance=dark"},"untrusted":{"light":"/fs/raw/private.gif"}}}}}"#.utf8)
        let identity = try XCTUnwrap(MuseGadgetAvatarIdentity.parse(body))
        XCTAssertEqual(identity.revision, "42")
        XCTAssertEqual(
            identity.stillPath,
            "/api/gadget/identity/avatar?variant=still&appearance=light"
        )
        XCTAssertEqual(identity.animationPaths["idle"], "/api/gadget/identity/avatar?variant=idle&media=video&appearance=light")
        XCTAssertEqual(identity.animationPaths["thinking"], "/api/gadget/identity/avatar?variant=working&media=video&appearance=dark")
        XCTAssertNil(identity.animationPaths["untrusted"])
        XCTAssertNil(MuseGadgetAvatarIdentity.parse(Data(#"{"ok":false,"result":{}}"#.utf8)))
    }

    func testGadgetAvatarIdentityPrefersDarkAppearanceWhenAsked() throws {
        let body = Data(#"{"ok":true,"result":{"avatar":{"image":{"light":"/api/gadget/identity/avatar?variant=still&appearance=light","dark":"/api/gadget/identity/avatar?variant=still&appearance=dark"},"video_variants":{"idle":{"light":"/api/gadget/identity/avatar?variant=idle&media=video&appearance=light","dark":"/api/gadget/identity/avatar?variant=idle&media=video&appearance=dark"},"working":{"light":"/api/gadget/identity/avatar?variant=working&media=video&appearance=light"}}}}}"#.utf8)
        let identity = try XCTUnwrap(MuseGadgetAvatarIdentity.parse(body, preferDark: true))
        XCTAssertEqual(identity.stillPath, "/api/gadget/identity/avatar?variant=still&appearance=dark")
        XCTAssertEqual(identity.animationPaths["idle"], "/api/gadget/identity/avatar?variant=idle&media=video&appearance=dark")
        // A state with no dark rendition falls back to light instead of disappearing.
        XCTAssertEqual(identity.animationPaths["thinking"], "/api/gadget/identity/avatar?variant=working&media=video&appearance=light")
    }

    func testAvatarBackgroundSamplesTheCornerPixel() throws {
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 1
        let image = UIGraphicsImageRenderer(size: CGSize(width: 4, height: 4), format: format).image { context in
            UIColor.blue.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 4, height: 4))
            UIColor.red.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 1, height: 1))
        }
        let data = try XCTUnwrap(image.pngData())
        let color = try XCTUnwrap(MuseVMImageService.backgroundColor(from: data))
        let components = try XCTUnwrap(color.components)
        XCTAssertEqual(components[0], 1, accuracy: 0.02)
        XCTAssertEqual(components[1], 0, accuracy: 0.02)
        XCTAssertEqual(components[2], 0, accuracy: 0.02)
        XCTAssertNil(MuseVMImageService.backgroundColor(from: Data("not an image".utf8)))
    }

    func testAppearanceOverrideDecidesDarkRegardlessOfSystem() {
        UserDefaults.standard.set(MuseAppearanceMode.dark.rawValue, forKey: MuseAppearanceMode.defaultsKey)
        XCTAssertTrue(MuseVMImageService.currentAppearanceIsDark)
        UserDefaults.standard.set(MuseAppearanceMode.light.rawValue, forKey: MuseAppearanceMode.defaultsKey)
        XCTAssertFalse(MuseVMImageService.currentAppearanceIsDark)
        UserDefaults.standard.removeObject(forKey: MuseAppearanceMode.defaultsKey)
        XCTAssertEqual(MuseAppearanceMode.stored, .system)
    }

    func testGadgetOriginalSurvivesIdlePoster() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = MuseAvatarStore(directory: directory)
        let original = try samplePNG(side: 1600)
        try store.saveGadgetStill(original)
        let ref = try MuseAvatarReference(path: "/api/gadget/identity/avatar?id=1", revision: "1", etag: "v1")
        store.setGadgetStillReference(ref)
        _ = try store.saveAnimation(sampleGIF(frames: 2), name: "idle")
        XCTAssertThrowsError(try store.saveGadgetStill(Data("bad".utf8)))
        XCTAssertEqual(store.gadgetStillReference(), ref)
        XCTAssertEqual(MuseAvatarStore(directory: directory).load(), original)
        store.clear()
        XCTAssertNil(store.load())
    }

    func testGadgetStillETagCacheIsInvalidatedWhenTheImageChanges() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("MuseGadgetAvatarCache-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = MuseAvatarStore(directory: directory)
        _ = try store.save(imageData: samplePNG())
        let reference = try MuseAvatarReference(
            path: "/api/gadget/identity/avatar?variant=still&appearance=light",
            revision: "1",
            etag: "\"strong\""
        )
        store.setGadgetStillReference(reference)
        XCTAssertEqual(store.gadgetStillReference(), reference)

        _ = try store.save(imageData: samplePNG(side: 24))
        XCTAssertNil(store.gadgetStillReference())
    }

    func testAvatarPathMustBeRelativeAndInsideTheVM() {
        XCTAssertTrue(MuseVMImageService.isValidVMPath("workspace/pal-again-avatar.png"))
        XCTAssertTrue(MuseVMImageService.isValidVMPath("аватар.png"))
        for path in ["", "/etc/passwd", "../secret.png", "workspace/../../x.png", "workspace//x.png",
                     "workspace/./x.png", "workspace\\x.png", "x\n.png", String(repeating: "a", count: 513)] {
            XCTAssertFalse(MuseVMImageService.isValidVMPath(path), path)
        }
    }

    private func samplePNG(side: CGFloat = 32) throws -> Data {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let image = UIGraphicsImageRenderer(size: CGSize(width: side, height: side), format: format).image { context in
            UIColor.red.setFill()
            context.fill(CGRect(x: 0, y: 0, width: side, height: side))
        }
        return try XCTUnwrap(image.pngData())
    }

    private func sampleGIF(frames: Int) throws -> Data {
        let output = NSMutableData()
        let destination = try XCTUnwrap(CGImageDestinationCreateWithData(output, "com.compuserve.gif" as CFString, frames, nil))
        let image = try XCTUnwrap(UIImage(data: try samplePNG())?.cgImage)
        for _ in 0..<frames {
            CGImageDestinationAddImage(destination, image, [
                kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFDelayTime: 0.5]
            ] as CFDictionary)
        }
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        return output as Data
    }

    func testAnimationInfoReportsTheFilesRealSizeAndTiming() throws {
        let info = try XCTUnwrap(MuseAvatarAnimationInfo(data: try sampleGIF(frames: 100)))
        XCTAssertEqual(info.delays.count, 100)
        XCTAssertEqual(info.duration, 50, accuracy: 0.1)
        XCTAssertEqual(info.pixelWidth, 32)
        XCTAssertNil(MuseAvatarAnimationInfo(data: Data("not an image".utf8)))
    }

    func testAvatarNamesAcceptMuseVariantsAndNewMovements() {
        XCTAssertEqual(MuseAvatarState.animationName("working"), "thinking")
        XCTAssertEqual(MuseAvatarState.animationName("TALKING"), "speaking")
        XCTAssertEqual(MuseAvatarState.animationName("wag-tail_2"), "wag-tail_2")
        XCTAssertNil(MuseAvatarState.animationName("../secret"))
        XCTAssertNil(MuseAvatarState.animationName(""))
        XCTAssertNil(MuseAvatarState.animationName(String(repeating: "a", count: 33)))
    }

    func testAnimationBecomesAVideoAssetThatKeepsItsTiming() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = MuseAvatarStore(directory: directory)
        let gif = try sampleGIF(frames: 4)

        _ = try store.saveAnimation(gif, name: "wag")
        XCTAssertNil(store.load(), "only idle sets the still picture")
        XCTAssertTrue(store.videoFiles().isEmpty)
        XCTAssertEqual(store.availableAnimations, ["wag"])
        XCTAssertEqual(store.animationsToBuild, ["wag"])

        store.buildMissingVideos()
        let video = try XCTUnwrap(store.videoFiles()["wag"])
        XCTAssertEqual(CMTimeGetSeconds(AVURLAsset(url: video).duration), 2, accuracy: 0.05)
        XCTAssertEqual(store.duration(of: "wag") ?? 0, 2, accuracy: 0.05)
        XCTAssertTrue(store.animationsToBuild.isEmpty)

        // The same file again costs nothing, and a new one keeps the old video until it is built.
        _ = try store.saveAnimation(gif, name: "wag")
        XCTAssertTrue(store.animationsToBuild.isEmpty)
        Thread.sleep(forTimeInterval: 1.1)
        _ = try store.saveAnimation(try sampleGIF(frames: 2), name: "wag")
        XCTAssertEqual(store.animationsToBuild, ["wag"])
        XCTAssertNotNil(store.videoFiles()["wag"])

        store.clear()
        XCTAssertTrue(store.availableAnimations.isEmpty)
    }

    func testAnMP4IsReadyAtOnceAndNeedsNoBuild() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let mp4 = directory.deletingLastPathComponent().appendingPathComponent(UUID().uuidString + ".mp4")
        defer { try? FileManager.default.removeItem(at: mp4) }
        let source = directory.deletingLastPathComponent().appendingPathComponent(UUID().uuidString + ".gif")
        defer { try? FileManager.default.removeItem(at: source) }
        try sampleGIF(frames: 4).write(to: source)
        try MuseAvatarVideoBuilder.build(source: source, destination: mp4)

        let store = MuseAvatarStore(directory: directory)
        let info = try store.saveAnimation(try Data(contentsOf: mp4), name: "idle")
        XCTAssertEqual(info.duration, 2, accuracy: 0.05)
        XCTAssertEqual(info.pixelWidth, 32)
        XCTAssertNotNil(store.videoFiles()["idle"])
        XCTAssertTrue(store.animationsToBuild.isEmpty)
        XCTAssertNotNil(store.load(), "the first frame becomes the still picture")
        let original = try samplePNG(side: 1600)
        try store.saveGadgetStill(original)
        _ = try store.saveAnimation(Data(contentsOf: mp4), name: "idle")
        XCTAssertEqual(store.load(), original)
        XCTAssertThrowsError(try store.saveAnimation(Data("....ftypnot a video".utf8), name: "idle"))
    }

    func testCustomReactionImportDoesNotChangeOfficialAvatarAndIsVMBound() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let gif = directory.appendingPathComponent("source.gif")
        let mp4 = directory.appendingPathComponent("source.mp4")
        try sampleGIF(frames: 4).write(to: gif)
        try MuseAvatarVideoBuilder.build(source: gif, destination: mp4)
        let data = try Data(contentsOf: mp4)
        let service = MuseVMImageService(store: MuseAvatarStore(directory: directory))
        service.selectVM(nodeID: "node", vmID: "first")
        service.setPreferredAppearance(dark: false)
        let official = MuseAvatarStore(directory: directory.appendingPathComponent("light", isDirectory: true))
        _ = try official.saveAnimation(data, name: "idle")
        let before = service.avatarVideoFiles()
        service.readVMFile = { _, _, done in done(.success(data)) }
        let added = expectation(description: "reaction cached")
        service.installReaction(name: "spin_360", path: "workspace/spin_360.mp4") { result in
            XCTAssertTrue(result.success)
            XCTAssertEqual(result.value["duration_ms"] as? Int, 2000)
            added.fulfill()
        }
        wait(for: [added], timeout: 8)
        XCTAssertEqual(service.avatarVideoFiles(), before)
        let listed = expectation(description: "reaction listed")
        service.listReactions { result in
            XCTAssertEqual(result.value["available"] as? [String], ["spin_360"])
            listed.fulfill()
        }
        wait(for: [listed], timeout: 5)
        service.readVMFile = { _, _, done in done(.success(Data("invalid".utf8))) }
        let rejected = expectation(description: "invalid replacement rejected")
        service.installReaction(name: "spin_360", path: "workspace/spin_360.mp4") { result in
            XCTAssertFalse(result.success)
            rejected.fulfill()
        }
        wait(for: [rejected], timeout: 5)
        service.selectVM(nodeID: "node", vmID: "second")
        let isolated = expectation(description: "other VM has no reactions")
        service.listReactions { result in
            XCTAssertEqual(result.value["available"] as? [String], [])
            isolated.fulfill()
        }
        wait(for: [isolated], timeout: 5)
        service.selectVM(nodeID: "node", vmID: "first")
        let restored = expectation(description: "original VM cache retained")
        service.listReactions { result in
            XCTAssertEqual(result.value["available"] as? [String], ["spin_360"])
            restored.fulfill()
        }
        wait(for: [restored], timeout: 5)
    }

    func testExplicitStateAnimationOverridesOnlyTheSelectedPairingVMAndAppearance() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let defaults = UserDefaults.standard
        let previous = defaults.object(forKey: "avatarSyncOff")
        defer { defaults.set(previous, forKey: "avatarSyncOff") }
        defaults.removeObject(forKey: "avatarSyncOff")
        let source = directory.appendingPathComponent("long.gif")
        let movie = directory.appendingPathComponent("long.mp4")
        try sampleGIF(frames: 40).write(to: source)
        try MuseAvatarVideoBuilder.build(source: source, destination: movie)
        let longClip = try Data(contentsOf: movie)
        let info = try XCTUnwrap(MuseAvatarAnimationInfo(videoAt: movie))
        XCTAssertEqual(info.duration, 20, accuracy: 0.1)
        let store = MuseAvatarStore(directory: directory)
        let service = MuseVMImageService(store: store)
        service.selectVM(nodeID: "node", vmID: "first")
        service.setPreferredAppearance(dark: false)
        let initial: MuseWakePhraseRegistrationScope = .init(node: "node", vm: "first", registration: "first-session", generation: 1)
        var registration: MuseWakePhraseRegistrationScope? = initial
        let identity = MuseVMImageService.avatarPairingFingerprint(username: "one", apiURL: "api",
            apiURLV2: "v2", noiseHost: "host", preferredVMID: "first")
        var fingerprint: String? = identity
        service.stateAnimationRegistration = { registration }
        service.stateAnimationPairingFingerprint = { fingerprint }
        let official = MuseAvatarStore(directory: directory.appendingPathComponent("light", isDirectory: true))
        _ = try official.saveAnimation(longClip, name: "idle")
        let original = try XCTUnwrap(service.avatarVideoFiles()["idle"])
        let still = official.load()
        service.readVMFile = { _, _, done in done(.success(longClip)) }
        let cached = expectation(description: "named reaction installed")
        service.installReaction(name: "extended_idle", path: "workspace/long.mp4") {
            XCTAssertTrue($0.success); cached.fulfill()
        }
        wait(for: [cached], timeout: 8)
        XCTAssertEqual(service.avatarVideoFiles()["idle"], original)

        let set = expectation(description: "explicit state override installed")
        service.setStateAnimation(state: "idle", name: "extended_idle") {
            XCTAssertTrue($0.success)
            XCTAssertEqual($0.value["duration_ms"] as? Int, 20_000)
            XCTAssertEqual($0.value["appearance"] as? String, "light")
            set.fulfill()
        }
        wait(for: [set], timeout: 8)
        let override = try XCTUnwrap(service.avatarVideoFiles()["idle"])
        XCTAssertNotEqual(override, original)
        XCTAssertEqual(try Data(contentsOf: override), longClip)
        XCTAssertEqual(official.videoFiles()["idle"], original)
        XCTAssertEqual(official.load(), still)

        let invalid = expectation(description: "unknown reaction not installed")
        service.setStateAnimation(state: "idle", name: "missing") {
            XCTAssertFalse($0.success); invalid.fulfill()
        }
        wait(for: [invalid], timeout: 5)
        XCTAssertEqual(service.avatarVideoFiles()["idle"], override)
        let wrongState = expectation(description: "nonstandard state rejected")
        service.setStateAnimation(state: "call_speaking", name: "extended_idle") {
            XCTAssertFalse($0.success); wrongState.fulfill()
        }
        wait(for: [wrongState], timeout: 5)
        let wrongAppearance = expectation(description: "invalid appearance rejected")
        service.clearStateAnimation(state: "idle", appearance: "../../") {
            XCTAssertFalse($0.success); wrongAppearance.fulfill()
        }
        wait(for: [wrongAppearance], timeout: 5)
        XCTAssertEqual(service.avatarVideoFiles()["idle"], override)

        // Official sync may replace the server asset independently; the local clip is a separate snapshot.
        _ = try official.saveAnimation(longClip, name: "idle")
        XCTAssertEqual(service.avatarVideoFiles()["idle"], override)
        service.setPreferredAppearance(dark: true)
        XCTAssertNil(service.avatarVideoFiles()["idle"])
        service.setPreferredAppearance(dark: false)
        XCTAssertEqual(service.avatarVideoFiles()["idle"], override)
        fingerprint = nil
        XCTAssertEqual(service.avatarVideoFiles()["idle"], original)
        fingerprint = MuseVMImageService.avatarPairingFingerprint(username: "different", apiURL: "api",
            apiURLV2: "v2", noiseHost: "host", preferredVMID: "first")
        XCTAssertEqual(service.avatarVideoFiles()["idle"], original)
        fingerprint = identity
        registration = nil
        XCTAssertEqual(service.avatarVideoFiles()["idle"], override, "cached local loop usable while offline")
        var offline: CommandResult?
        service.clearStateAnimation(state: "idle") { offline = $0 }
        XCTAssertEqual(offline?.value["error"] as? String, "not_connected")
        XCTAssertEqual(service.avatarVideoFiles()["idle"], override)

        let reopened = MuseVMImageService(store: store)
        reopened.stateAnimationPairingFingerprint = { fingerprint }
        reopened.stateAnimationRegistration = { registration }
        reopened.setPreferredAppearance(dark: false)
        XCTAssertEqual(reopened.avatarVideoFiles()["idle"], override)
        reopened.selectVM(nodeID: "node", vmID: "second")
        XCTAssertNil(reopened.avatarVideoFiles()["idle"])
        reopened.selectVM(nodeID: "node", vmID: "first")
        XCTAssertEqual(reopened.avatarVideoFiles()["idle"], override)

        registration = .init(node: "node", vm: "second", registration: "other", generation: 2)
        var stale: CommandResult?
        reopened.clearStateAnimation(state: "idle") { stale = $0 }
        XCTAssertEqual(stale?.value["error"] as? String, "not_connected")
        XCTAssertEqual(reopened.avatarVideoFiles()["idle"], override)
        registration = initial

        let cleared = expectation(description: "explicit clear restores server state")
        reopened.clearStateAnimation(state: "idle") {
            XCTAssertTrue($0.success); cleared.fulfill()
        }
        wait(for: [cleared], timeout: 5)
        XCTAssertEqual(reopened.avatarVideoFiles()["idle"], original)
        XCTAssertEqual(official.videoFiles()["idle"], original)
        XCTAssertEqual(official.load(), still)
        let listed = expectation(description: "reaction remains independent after clear")
        reopened.listReactions {
            XCTAssertEqual($0.value["available"] as? [String], ["extended_idle"]); listed.fulfill()
        }
        wait(for: [listed], timeout: 5)
    }

    func testPlayingAMovementStillBeingBuiltSaysItIsNotReady() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = MuseAvatarStore(directory: directory)
        let service = MuseVMImageService(store: store)
        service.setPreferredAppearance(dark: false)
        let light = MuseAvatarStore(directory: directory.appendingPathComponent("light", isDirectory: true))
        _ = try light.saveAnimation(try sampleGIF(frames: 2), name: "listening")
        var result: CommandResult?
        service.playAvatar(name: "listening") { result = $0 }
        XCTAssertEqual(result?.value["error"] as? String, "not_ready")
    }

    func testPinnedCardSurvivesARestartWithItsTimerStillRunning() throws {
        let previous = MuseCard.loadPinned()
        defer { MuseCard.savePinned(previous) }
        let started = Date(timeIntervalSince1970: 1_000)
        MuseCard.savePinned(MuseCard(title: "Таймер", body: "1 час", kind: .timer, durationSeconds: 3_600, shownAt: started))
        let restored = try XCTUnwrap(MuseCard.loadPinned())
        XCTAssertEqual(restored.title, "Таймер")
        XCTAssertEqual(restored.kind, .timer)
        XCTAssertEqual(restored.durationSeconds, 3_600)
        XCTAssertEqual(restored.shownAt, started)
        MuseCard.savePinned(nil)
        XCTAssertNil(MuseCard.loadPinned())
    }

    func testAgentNameIsKeptAndBadNamesAreRefused() {
        let previous = UserDefaults.standard.string(forKey: "agentName")
        defer { UserDefaults.standard.set(previous, forKey: "agentName") }
        XCTAssertTrue(MuseAgentName.save("  Nova \n"))
        XCTAssertEqual(MuseAgentName.saved, "Nova")
        XCTAssertFalse(MuseAgentName.save("   "))
        XCTAssertFalse(MuseAgentName.save("two\nlines"))
        XCTAssertFalse(MuseAgentName.save(String(repeating: "a", count: 41)))
        XCTAssertEqual(MuseAgentName.saved, "Nova")
    }

    func testPlayingAnUnknownMovementListsTheAvailableOnes() {
        let service = MuseVMImageService(store: MuseAvatarStore(
            directory: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        ))
        var result: CommandResult?
        service.playAvatar(name: "dance") { result = $0 }
        XCTAssertEqual(result?.value["error"] as? String, "unknown_animation")
        XCTAssertEqual(result?.value["available"] as? [String], [])
    }

    func testDrawFileShowsAnImageAndReportsFailuresWithoutShowingOne() throws {
        let png = try samplePNG()
        let service = MuseVMImageService(store: MuseAvatarStore(
            directory: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        ))
        var responses: [Result<Data, Error>] = [
            .success(png),
            .success(Data("not an image".utf8)),
            .failure(MuseVMFileError.status(403)),
            .failure(MuseVMFileError.tooLarge)
        ]
        service.readVMFile = { path, maxBytes, completion in
            XCTAssertEqual(path, "workspace/picture.png")
            XCTAssertEqual(maxBytes, MuseVMImageService.maxFileBytes)
            completion(responses.removeFirst())
        }
        var results: [CommandResult] = []
        for _ in 0..<4 {
            service.draw(path: "workspace/picture.png") { results.append($0) }
        }
        service.draw(path: "../secret.png") { results.append($0) }

        XCTAssertEqual(results[0].value["drawn"] as? Bool, true)
        XCTAssertEqual(results[0].value["width"] as? Int, 32)
        XCTAssertEqual(results[1].value["error"] as? String, "not_an_image")
        XCTAssertEqual(results[2].value["error"] as? String, "file_unavailable")
        XCTAssertEqual(results[2].value["http_status"] as? Int, 403)
        XCTAssertEqual(results[3].value["error"] as? String, "file_too_large")
        XCTAssertEqual(results[4].value["error"] as? String, "invalid_path")
    }

    func testParkedMuseVoiceFailsClosedWithoutInvokingProvider() {
        let services = NativeCommandServices(permissions: PermissionCenter())
        XCTAssertFalse(NativeCommandServices.nativeMuseVoiceEnabled)
        var providerCalls = 0
        var progressCalls = 0
        services.museSpeechProvider = { _, completion in
            providerCalls += 1
            completion(.failure(MuseRuntimeError.notConnected))
        }
        let one = expectation(description: "single voice stub")
        let multiple = expectation(description: "segmented voice stub")
        services.playMuseVoice(text: "Hello", id: UUID(), progress: { _ in progressCalls += 1 }) { result in
            XCTAssertFalse(result.success)
            XCTAssertEqual(result.value["error"] as? String, "muse_voice_unavailable")
            one.fulfill()
        }
        services.playMuseVoice(parts: ["Hello", "there"], id: UUID(), progress: { _ in progressCalls += 1 }) { result in
            XCTAssertFalse(result.success)
            XCTAssertEqual(result.value["error"] as? String, "muse_voice_unavailable")
            multiple.fulfill()
        }
        wait(for: [one, multiple], timeout: 1)
        XCTAssertEqual(providerCalls, 0)
        XCTAssertEqual(progressCalls, 0)
    }

    func testVoiceConfigureKeepsVolumeInRangeAndReportsIt() {
        let registry = IOSCommandRegistry.defaultRegistry(
            nativeServices: NativeCommandServices(permissions: PermissionCenter()),
            shortcuts: MuseShortcutsBridge(grants: MuseGrantStore(), approvals: MuseApprovalCenter()),
            grants: MuseGrantStore(),
            lan: MuseLANServices(permissions: PermissionCenter(), grants: MuseGrantStore(), approvals: MuseApprovalCenter()),
            images: MuseVMImageService()
        )
        let previous = MuseSpeechVolume.current
        defer { MuseSpeechVolume.set(previous) }

        var result: CommandResult?
        registry.invoke(name: "voice.configure", arguments: ["volume": 40]) { result = $0 }
        XCTAssertEqual(result?.value["volume"] as? Int, 40)
        registry.invoke(name: "voice.configure", arguments: [:]) { result = $0 }
        XCTAssertEqual(result?.value["volume"] as? Int, 40)
        registry.invoke(name: "voice.configure", arguments: ["volume": 101]) { result = $0 }
        XCTAssertEqual(result?.value["error"] as? String, "invalid_volume")
        XCTAssertEqual(MuseSpeechVolume.current, 40)
    }

    func testDeviceHealthReportsUsefulAppVisibleState() {
        let registry = IOSCommandRegistry.defaultRegistry(
            nativeServices: NativeCommandServices(permissions: PermissionCenter()),
            shortcuts: MuseShortcutsBridge(grants: MuseGrantStore(), approvals: MuseApprovalCenter()),
            grants: MuseGrantStore(),
            lan: MuseLANServices(permissions: PermissionCenter(), grants: MuseGrantStore(), approvals: MuseApprovalCenter()),
            images: MuseVMImageService()
        )
        let finished = expectation(description: "device health")
        registry.invoke(name: "device.health", arguments: [:]) { result in
            XCTAssertTrue(result.success)
            XCTAssertNotNil(result.value["system"] as? String)
            XCTAssertNotNil(result.value["system_version"] as? String)
            XCTAssertNotNil(result.value["model_identifier"] as? String)
            XCTAssertNotNil(result.value["battery_state"] as? String)
            XCTAssertNotNil(result.value["thermal_state"] as? String)
            XCTAssertNotNil(result.value["storage_free_bytes"])
            XCTAssertNotNil(result.value["app_version"] as? String)
            XCTAssertNotNil(result.value["foreground"] as? Bool)
            let permissions = result.value["permissions"] as? [String: String]
            XCTAssertEqual(Set(permissions?.keys.map { $0 } ?? []), [
                "bluetooth", "local_network", "notifications", "camera", "microphone", "location", "motion", "calendar", "reminders"
            ])
            finished.fulfill()
        }
        wait(for: [finished], timeout: 2)
    }

    func testLocationFailureKeepsCoreLocationDiagnostics() {
        let error = NSError(domain: "kCLErrorDomain", code: 0)
        let result = NativeCommandServices.locationFailure(error)
        XCTAssertFalse(result.success)
        XCTAssertEqual(result.value["error"] as? String, "location_failed")
        XCTAssertEqual(result.value["error_domain"] as? String, "kCLErrorDomain")
        XCTAssertEqual(result.value["error_code"] as? Int, 0)
    }

    func testChatMarkdownDropsItsMarkersAndKeepsLineBreaks() {
        let text = String(MuseChatMarkdown.attributed("- **Яркость** и `code`\n\nдальше").characters)
        XCTAssertEqual(text, "• Яркость и code\n\nдальше")
        XCTAssertEqual(String(MuseChatMarkdown.attributed("2 * 3 = 6").characters), "2 * 3 = 6")
    }

    func testToastsCoverActionsAndStayQuietForEverythingElse() {
        XCTAssertNotNil(MuseCommandToast(command: "torch.set", succeeded: true))
        XCTAssertNotNil(MuseCommandToast(command: "camera.capture", succeeded: false))
        XCTAssertNil(MuseCommandToast(command: "device.health", succeeded: true))
        XCTAssertNil(MuseCommandToast(command: "display.set_caption", succeeded: true))
    }

    func testDeviceSummaryLeavesOutWhatIsUnknown() {
        XCTAssertEqual(MuseDeviceSummary.text(batteryLevel: -1, batteryState: .unknown, freeBytes: nil), "")
        XCTAssertFalse(MuseDeviceSummary.text(batteryLevel: 0.5, batteryState: .charging, freeBytes: nil).isEmpty)
    }

    func testAvatarStoreShrinksAnImageKeepsItAndSurvivesBadFiles() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = MuseAvatarStore(directory: directory)
        XCTAssertNil(store.load())

        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let large = UIGraphicsImageRenderer(size: CGSize(width: 1024, height: 1024), format: format).image { context in
            UIColor.blue.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 1024, height: 1024))
        }
        let saved = try store.save(imageData: try XCTUnwrap(large.pngData()))
        XCTAssertEqual(UIImage(data: saved)?.cgImage?.width, MuseAvatarStore.maxPixelSize)
        XCTAssertEqual(MuseAvatarStore(directory: directory).load(), saved)

        XCTAssertThrowsError(try store.save(imageData: Data("not an image".utf8)))
        XCTAssertEqual(store.load(), saved)

        store.clear()
        XCTAssertNil(store.load())
    }

    func testDisplayNameTellsApartDevicesThatAreOnlyGivenTheirModel() {
        let identity = DeviceIdentity(mac: "02:11:22:aa:bb:cc")
        XCTAssertEqual(identity.displayName(deviceName: "iPhone", model: "iPhone"), "iPhone BBCC")
        XCTAssertEqual(identity.displayName(deviceName: "iPad", model: "iPad"), "iPad BBCC")
        XCTAssertEqual(
            identity.displayName(deviceName: "iPad (6th generation)", model: "iPad"),
            "iPad (6th generation) BBCC"
        )
        XCTAssertEqual(identity.displayName(deviceName: "Kitchen iPhone", model: "iPhone"), "Kitchen iPhone")
    }

    func testAvatarPlayerKeepsStatesReadyAndOnlyTheLastNamedMovement() {
        let names = MuseAvatarState.allCases.map(\.rawValue) + (1...28).map { "move\($0)" }
        let files = Dictionary(uniqueKeysWithValues: names.map {
            ($0, FileManager.default.temporaryDirectory.appendingPathComponent("\($0).mp4"))
        })
        let states = Set(MuseAvatarState.allCases.map(\.rawValue))
        let view = MuseAvatarPlayerView()
        let version = UUID()

        view.update(files: files, name: "idle", version: version)
        XCTAssertEqual(view.preparedMovements, states)

        view.update(files: files, name: "move1", version: version)
        XCTAssertEqual(view.preparedMovements, states.union(["move1"]))

        view.update(files: files, name: "move2", version: version)
        XCTAssertEqual(view.preparedMovements, states.union(["move2"]))

        view.update(files: files, name: "speaking", version: version)
        XCTAssertEqual(view.preparedMovements, states.union(["move2"]))

        view.update(files: files, name: "unknown", version: version)
        XCTAssertEqual(view.preparedMovements, states.union(["move2"]))
    }

    func testProblemReportHoldsTheLogAndDeviceButNothingElse() {
        let report = MuseProblemReport.text(
            appVersion: "1.0",
            system: "iOS 15.8.8",
            model: "iPhone8,1",
            connection: "Registered",
            log: ["Connecting to Muse VM", "Registered with Muse"]
        )
        XCTAssertTrue(report.contains("Pal Again 1.0"))
        XCTAssertTrue(report.contains("iOS 15.8.8"))
        XCTAssertTrue(report.contains("iPhone8,1"))
        XCTAssertTrue(report.contains("Connecting to Muse VM\nRegistered with Muse"))
        XCTAssertTrue(MuseProblemReport.text(
            appVersion: "1.0", system: "", model: "", connection: "", log: []
        ).contains("(empty)"))
    }

    func testWidgetContentCarriesTheCardAndWhenItsTimerEnds() throws {
        let shownAt = Date(timeIntervalSince1970: 1000)
        let card = MuseCard(title: "Tea", body: "Steeping", kind: .timer, durationSeconds: 300, shownAt: shownAt)
        let content = MuseWidgetPublisher.content(name: "Companion", card: card)
        XCTAssertEqual(content.name, "Companion")
        XCTAssertEqual(content.card?.title, "Tea")
        XCTAssertEqual(content.card?.endsAt, shownAt.addingTimeInterval(300))

        let decoded = try JSONDecoder().decode(MuseWidgetContent.self, from: JSONEncoder().encode(content))
        XCTAssertEqual(decoded, content)

        XCTAssertNil(MuseWidgetPublisher.content(name: nil, card: nil).card)
        XCTAssertNil(MuseWidgetPublisher.content(name: nil, card: MuseCard(title: "Note", body: "")).card?.endsAt)
    }

    func testAvatarStoreRemovesAnInterruptedBuildAndKeepsFinishedVideos() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let leftover = directory.appendingPathComponent("listening.mp4.building.mp4")
        let finished = directory.appendingPathComponent("idle.mp4")
        try Data("partial".utf8).write(to: leftover)
        try Data("video".utf8).write(to: finished)

        MuseAvatarStore(directory: directory).buildMissingVideos()

        XCTAssertFalse(FileManager.default.fileExists(atPath: leftover.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: finished.path))
    }

    func testCardInfersRussianAndEnglishTimersFromBasicTitleBody() {
        let russian = MuseCard.interpreted(
            title: "Таймер", body: "30 минут — время пошло",
            kind: nil, durationSeconds: nil, progress: nil,
            shownAt: Date(timeIntervalSince1970: 10)
        )
        XCTAssertEqual(russian.kind, .timer)
        XCTAssertEqual(russian.durationSeconds, 1_800)

        let english = MuseCard.interpreted(
            title: "Timer", body: "1.5 hours remaining",
            kind: nil, durationSeconds: nil, progress: nil
        )
        XCTAssertEqual(english.kind, .timer)
        XCTAssertEqual(english.durationSeconds, 5_400)
    }

    private func syncItem(
        _ text: String,
        at seconds: TimeInterval,
        updated: TimeInterval? = nil,
        museMessageID: String? = nil
    ) -> MuseChatItem {
        MuseChatItem(
            author: .muse,
            text: text,
            museMessageID: museMessageID,
            createdAt: Date(timeIntervalSince1970: seconds),
            updatedAt: updated.map(Date.init(timeIntervalSince1970:))
        )
    }

    private func syncedMessage(
        _ text: String,
        at seconds: TimeInterval,
        hasImage: Bool = false,
        museMessageID: String? = nil
    ) -> MuseSyncedMessage {
        let date = Date(timeIntervalSince1970: seconds)
        return MuseSyncedMessage(
            id: UUID(), author: "muse", text: text, museMessageID: museMessageID,
            createdAt: date, updatedAt: date, hasImage: hasImage
        )
    }

    private func temporaryChatDirectory() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    }

    private func jpegCount(in directory: URL) throws -> Int {
        try FileManager.default.contentsOfDirectory(atPath: directory.path).filter { $0.hasSuffix(".jpg") }.count
    }

    func testLateReplyArrivesAfterNextRequestWithoutEndingIt() {
        let timeline = acknowledgedTimeline()
        _ = timeline.feed(chatEvent("agent.status", [
            "reply_to_message_id": "user-1", "activity_code": "thinking", "activity_text": "Searching"
        ]))
        XCTAssertTrue(timeline.isMuseWorking)
        XCTAssertTrue(timeline.detachCurrentRequest())
        timeline.expectRequest()
        _ = timeline.acknowledge(["message_id": "user-2", "session_id": "main"])
        XCTAssertEqual(timeline.feed(chatEvent("message.assistant", [
            "message_id": "old-answer", "reply_to_message_id": "user-1", "display_text": "found it"
        ])), [.lateReply(messageID: "old-answer", text: "found it", done: true)])
        XCTAssertEqual(timeline.feed(chatEvent("delta.message_done", [
            "message_id": "new-answer", "reply_to_message_id": "user-2", "content": "now"
        ])), [.reply(messageID: "new-answer", text: "now", done: true)])
    }

    func testLateRequestOutlivesMuseSayingItIsIdle() {
        var clock = Date(timeIntervalSince1970: 1_000)
        let timeline = acknowledgedTimeline()
        timeline.now = { clock }
        var notes: [String] = []
        timeline.onNote = { notes.append($0) }
        timeline.detachCurrentRequest()
        _ = timeline.feed(chatEvent("agent.status", ["reply_to_message_id": "user-1", "activity_code": "idle"]))
        clock += 120
        XCTAssertEqual(timeline.feed(chatEvent("message.assistant", [
            "message_id": "answer", "reply_to_message_id": "user-1", "display_text": "after two minutes"
        ])), [.lateReply(messageID: "answer", text: "after two minutes", done: true)])
        XCTAssertEqual(notes.filter { !$0.hasPrefix("ev:") }, ["late_idle", "late_reply_done"])
        XCTAssertTrue(notes.contains("ev:message.assistant:p=late:s=none"))
    }

    func testStatusesWithoutAParentKeepALateRequestAlive() {
        var clock = Date(timeIntervalSince1970: 1_000)
        let timeline = acknowledgedTimeline()
        timeline.now = { clock }
        timeline.detachCurrentRequest()
        _ = timeline.feed(chatEvent("agent.status", ["reply_to_message_id": "user-1", "activity_code": "idle"]))
        clock += 8
        _ = timeline.feed(chatEvent("task.status", ["status": "running"]))
        clock += 60
        XCTAssertTrue(timeline.isWaitingForLateReply)
        XCTAssertEqual(timeline.feed(chatEvent("message.assistant", [
            "message_id": "answer", "reply_to_message_id": "user-1", "display_text": "done"
        ])), [.lateReply(messageID: "answer", text: "done", done: true)])
    }

    func testLateReplyMayAnswerAMessageItsTurnAlreadyShowed() {
        let timeline = acknowledgedTimeline()
        _ = timeline.feed(chatEvent("delta.message_done", [
            "message_id": "first", "reply_to_message_id": "user-1", "content": "Looking into it"
        ]))
        timeline.detachCurrentRequest()
        XCTAssertEqual(timeline.feed(chatEvent("message.assistant", [
            "message_id": "second", "reply_to_message_id": "first", "display_text": "Here it is"
        ])), [.lateReply(messageID: "second", text: "Here it is", done: true)])
    }

    func testSkippedLateRowsAreNoted() {
        let timeline = acknowledgedTimeline()
        var notes: [String] = []
        timeline.onNote = { notes.append($0) }
        timeline.detachCurrentRequest()
        _ = timeline.feed(chatEvent("message.assistant", ["message_id": "x", "display_text": "?"]))
        XCTAssertEqual(notes, ["ev:message.assistant:p=none:s=none", "late_skip:no_parent"])
    }

    func testLateRequestIsForgottenAfterThirtyMinutes() {
        var clock = Date(timeIntervalSince1970: 1_000)
        let timeline = acknowledgedTimeline()
        timeline.now = { clock }
        timeline.detachCurrentRequest()
        clock += 29 * 60
        XCTAssertTrue(timeline.isWaitingForLateReply)
        clock += 2 * 60
        XCTAssertFalse(timeline.isWaitingForLateReply)
    }

    func testPresentationShowsItsFallbackTextOnce() {
        let timeline = acknowledgedTimeline()
        let event = chatEvent("delta.presentation", [
            "id": "p1", "reply_to_message_id": "user-1",
            "data": ["videos": [["mime": "video/mp4", "path": "sandbox://workspace/x.mp4"]], "fallback_text": "A short clip"]
        ])
        XCTAssertEqual(
            timeline.feed(event),
            [.presentation(id: "p1#video", text: "[x.mp4](sandbox://workspace/x.mp4)\nA short clip", late: false)]
        )
        XCTAssertTrue(timeline.feed(event).isEmpty)
        XCTAssertTrue(timeline.feed(chatEvent("delta.presentation", [
            "id": "p2", "reply_to_message_id": "someone-else", "data": ["html": "<form></form>"]
        ])).isEmpty)
    }

    func testDeviceDescriptionFollowsTheSDKRules() {
        let guideBytes = MuseDeviceDescription.guide.utf8.count
        XCTAssertTrue((1...MuseDeviceDescription.maxGuideBytes).contains(guideBytes))
        XCTAssertTrue(MuseDeviceDescription.guide.hasPrefix("# Pal Again\n"))
        XCTAssertTrue(MuseDeviceDescription.guide.contains("Live registered commands and device.guide are authoritative"))
        XCTAssertTrue(MuseDeviceDescription.guide.contains("no spoken preamble, acknowledgment, progress, apology or completion"))
        XCTAssertTrue(MuseDeviceDescription.activeGuideSummary(arguments: []).contains("Silent owner request"))
        for isPad in [true, false] {
            let id = MuseDeviceDescription.modelID(isPad: isPad)
            XCTAssertNotNil(id.range(of: "^[a-z0-9-]{1,64}$", options: .regularExpression))
            XCTAssertFalse(id.hasPrefix("muse-") || id.hasPrefix("esp-link"))
        }
        XCTAssertEqual(MuseDeviceDescription.modelName(machine: "iPhone8,1", isPad: false), "iPhone 6s")
        XCTAssertEqual(MuseDeviceDescription.modelName(machine: "iPad7,5", isPad: true), "iPad (6th generation)")
        let unknown = MuseDeviceDescription.modelName(machine: "iPhone99,9\"\\", isPad: false)
        XCTAssertEqual(unknown, "iPhone (iPhone99,9)")
        XCTAssertTrue(unknown.unicodeScalars.allSatisfy { (0x20...0x7e).contains($0.value) })
    }

    func testAutomaticSyntheticGuideStaysWithinBudgetAndDoesNotRevealMarker() {
        let marker = "PAL-CANARY-SYNTHETIC-22"
        let normal = MuseDeviceDescription.activeGuide(arguments: [])
        XCTAssertEqual(normal, MuseDeviceDescription.guide)
        #if DEBUG
        let automatic = ["--pal-precall-auto-canary", marker]
        let guide = MuseDeviceDescription.activeGuide(arguments: automatic)
        XCTAssertTrue(guide.contains("before the first live call reply invoke debug.precall_auto_canary"))
        XCTAssertTrue(MuseDeviceDescription.activeGuideSummary(arguments: automatic).contains("debug.precall_auto_canary"))
        XCTAssertLessThanOrEqual(guide.utf8.count, MuseDeviceDescription.maxGuideBytes)
        XCTAssertFalse(guide.contains(marker))
        XCTAssertEqual(MuseDeviceDescription.activeGuide(arguments: ["--pal-precall-context-canary", "TEST2468", marker]), normal)
        #endif
    }

    func testDeviceGuideIsAnOrdinaryCommand() {
        let registry = IOSCommandRegistry()
        registry.register(CommandDefinition(name: MuseDeviceDescription.guideCommand, summary: "guide", parameters: [:])) { _, done in
            done(CommandResult(success: true, value: ["format": "markdown", "guide": MuseDeviceDescription.guide]))
        }
        let spec = registry.commandSpecs[MuseDeviceDescription.guideCommand] as? [String: Any]
        XCTAssertNotNil(spec)
    }

    func testSensorExtensionsAreAdditiveToLegacyCommands() {
        let registry = IOSCommandRegistry.defaultRegistry(
            nativeServices: NativeCommandServices(permissions: PermissionCenter()),
            shortcuts: MuseShortcutsBridge(grants: MuseGrantStore(), approvals: MuseApprovalCenter()),
            grants: MuseGrantStore(),
            lan: MuseLANServices(permissions: PermissionCenter(), grants: MuseGrantStore(), approvals: MuseApprovalCenter()),
            images: MuseVMImageService()
        )
        let names = Set(registry.names)
        XCTAssertFalse(names.contains("display.clear_avatar"))
        XCTAssertTrue(["display.set_avatar", "display.play_avatar", "display.stop_avatar", "display.list_animations"].allSatisfy(names.contains))
        let legacyCommandNames: Set<String> = [
            "device.guide", "device.health", "display.set_caption", "audio.speak",
            "haptics.impact", "display.set_brightness", "display.show_card", "display.clear_card",
            "display.set_name",
            "display.draw_file", "display.clear_image", "voice.configure", "torch.set",
            "shortcuts.run", "shortcuts.list", "lan.discover", "lan.request", "camera.capture",
            "location.current", "motion.snapshot", "voice.record"
        ]
        XCTAssertTrue(legacyCommandNames.isSubset(of: names))
        XCTAssertTrue(["haptics.play", "motion.sample", "motion.steps", "motion.barometer", "clipboard.set",
                       "notification.schedule", "notification.list", "notification.cancel",
                       "calendar.list", "calendar.create", "reminder.list", "reminder.create", "reminder.complete", "reminder.delete",
                       "call.start", "call.mute", "call.unmute"].allSatisfy(names.contains))
    }

    func testMotionSampleBoundsAndDefaults() throws {
        XCTAssertEqual(MuseMotionSampleRequest(["rate_hz": 30, "duration_ms": 2_000])?.sampleLimit, 60)
        XCTAssertEqual(MuseMotionSampleRequest([:]), MuseMotionSampleRequest(["rate_hz": 10, "duration_ms": 1_000]))
        XCTAssertNil(MuseMotionSampleRequest(["rate_hz": 0]))
        XCTAssertNil(MuseMotionSampleRequest(["rate_hz": 31]))
        XCTAssertNil(MuseMotionSampleRequest(["rate_hz": 10.5]))
        XCTAssertNil(MuseMotionSampleRequest(["rate_hz": true]))
        XCTAssertNil(MuseMotionSampleRequest(["duration_ms": 99]))
        XCTAssertNil(MuseMotionSampleRequest(["duration_ms": 2_001]))
    }

    func testHapticPatternValidationAndDefaults() {
        XCTAssertEqual(MuseHapticPlayRequest(["pattern": "double"]), MuseHapticPlayRequest(["pattern": "double", "intensity": 0.7]))
        XCTAssertNil(MuseHapticPlayRequest(["pattern": "unknown"]))
        XCTAssertNil(MuseHapticPlayRequest(["pattern": "tap", "intensity": true]))
        XCTAssertNil(MuseHapticPlayRequest(["pattern": "tap", "intensity": "1"]))
        XCTAssertNil(MuseHapticPlayRequest(["pattern": "tap", "intensity": 0]))
        XCTAssertNil(MuseHapticPlayRequest(["pattern": "tap", "intensity": 1.1]))
    }

    func testStepSampleBoundsAndDefaults() {
        XCTAssertEqual(MuseStepSampleRequest([:]), MuseStepSampleRequest(["duration_seconds": 5]))
        XCTAssertNotNil(MuseStepSampleRequest(["duration_seconds": 1]))
        XCTAssertNotNil(MuseStepSampleRequest(["duration_seconds": 10]))
        XCTAssertNil(MuseStepSampleRequest(["duration_seconds": 0]))
        XCTAssertNil(MuseStepSampleRequest(["duration_seconds": 11]))
        XCTAssertNil(MuseStepSampleRequest(["duration_seconds": 1.5]))
        XCTAssertNil(MuseStepSampleRequest(["duration_seconds": true]))
        XCTAssertNil(MuseStepSampleRequest(["duration_seconds": Double.greatestFiniteMagnitude]))
    }

    func testStructuredCapabilitiesDescribeOnlyAvailableHardware() throws {
        let ipad = MuseDeviceCapabilities.make(
            modelName: "iPad (6th generation)",
            screen: CGSize(width: 768, height: 1024),
            motionAvailable: true, stepAvailable: false,
            hapticAvailable: false, patternHapticsAvailable: false
        )
        let ipadDevices = try XCTUnwrap(ipad["devices"] as? [[String: Any]])
        XCTAssertEqual(Set(ipadDevices.compactMap { $0["name"] as? String }), ["accel", "gyro"])

        let iphone = MuseDeviceCapabilities.make(
            modelName: "iPhone",
            screen: CGSize(width: 393, height: 852),
            motionAvailable: false, stepAvailable: true,
            hapticAvailable: true, patternHapticsAvailable: false
        )
        let iphoneDevices = try XCTUnwrap(iphone["devices"] as? [[String: Any]])
        XCTAssertEqual(iphoneDevices.compactMap { $0["name"] as? String }, ["steps", "vibration"])
        let vibration = try XCTUnwrap(iphoneDevices.first { ($0["name"] as? String) == "vibration" })
        let actions = try XCTUnwrap(vibration["actions"] as? [[String: Any]])
        XCTAssertEqual(actions.compactMap { $0["name"] as? String }, ["impact"])
        XCTAssertTrue(JSONSerialization.isValidJSONObject(ipad))
        XCTAssertTrue(JSONSerialization.isValidJSONObject(iphone))
        XCTAssertNil(ipad["wasm"])
        XCTAssertNil(iphone["wasm"])
    }

    func testSubjectBoundsFindsTheAvatarOnWhite() {
        let width = 40, height = 80
        var luma = [UInt8](repeating: 250, count: width * height)
        for y in 20..<60 { for x in 8..<32 { luma[y * width + x] = 40 } }
        let box = luma.withUnsafeBufferPointer {
            MuseSubjectFraming.bounds(luma: $0.baseAddress!, width: width, height: height, rowBytes: width, step: 1)
        }
        XCTAssertEqual(box, CGRect(x: 8.0 / 40, y: 20.0 / 80, width: 24.0 / 40, height: 40.0 / 80))
        let blank = [UInt8](repeating: 255, count: width * height).withUnsafeBufferPointer {
            MuseSubjectFraming.bounds(luma: $0.baseAddress!, width: width, height: height, rowBytes: width)
        }
        XCTAssertNil(blank)
    }

    func testFramingFitsAnyAvatarWholeAndCentredInTheWindow() {
        let video = CGSize(width: 448, height: 768)
        let square = CGSize(width: 300, height: 300)
        let shapes: [CGRect] = [
            CGRect(x: 0.15, y: 0.02, width: 0.7, height: 0.96),   // tall: a figure filling the frame
            CGRect(x: 0.05, y: 0.35, width: 0.9, height: 0.3),    // wide
            CGRect(x: 0.3, y: 0.3, width: 0.4, height: 0.2),      // a small head in the middle
            CGRect(x: 0.0, y: 0.5, width: 0.4, height: 0.5)       // off to a corner
        ]
        for subject in shapes {
            let frame = MuseSubjectFraming.layerFrame(bounds: square, video: video, subject: subject)
            let shown = CGRect(x: frame.minX + subject.minX * frame.width, y: frame.minY + subject.minY * frame.height,
                               width: subject.width * frame.width, height: subject.height * frame.height)
            XCTAssertGreaterThanOrEqual(shown.minX, -0.5, "\(subject)")
            XCTAssertGreaterThanOrEqual(shown.minY, -0.5, "\(subject)")
            XCTAssertLessThanOrEqual(shown.maxX, square.width + 0.5, "\(subject)")
            XCTAssertLessThanOrEqual(shown.maxY, square.height + 0.5, "\(subject)")
            XCTAssertEqual(shown.midX, square.width / 2, accuracy: 0.5)
            XCTAssertEqual(shown.midY, square.height / 2, accuracy: 0.5)
            XCTAssertEqual(frame.width / frame.height, video.width / video.height, accuracy: 0.001)
            // The avatar uses the window: its longer side reaches the margin, unless capped.
            let filled = max(shown.width / square.width, shown.height / square.height)
            let scale = frame.width / video.width
            let capped = 1.5 * max(square.width / video.width, square.height / video.height)
            XCTAssertTrue(abs(filled - 0.94) < 0.01 || scale >= capped - 0.001, "\(subject) \(filled)")
        }
    }

    func testCameraOrientationFollowsPhysicalAndInterfaceLandscape() {
        XCTAssertEqual(
            MuseCameraOrientation.videoOrientation(deviceOrientation: .portrait, interfaceOrientation: .portrait),
            .portrait
        )
        XCTAssertEqual(
            MuseCameraOrientation.videoOrientation(deviceOrientation: .landscapeLeft, interfaceOrientation: .portrait),
            .landscapeRight
        )
        XCTAssertEqual(
            MuseCameraOrientation.videoOrientation(deviceOrientation: .landscapeRight, interfaceOrientation: .portrait),
            .landscapeLeft
        )
        XCTAssertEqual(
            MuseCameraOrientation.videoOrientation(deviceOrientation: .faceUp, interfaceOrientation: .landscapeRight),
            .landscapeRight
        )
        XCTAssertEqual(
            MuseCameraOrientation.videoOrientation(deviceOrientation: .faceUp, interfaceOrientation: .landscapeLeft),
            .landscapeLeft
        )
    }

    func testTimerCardSignatureAndRemainingTime() {
        let start = Date(timeIntervalSince1970: 1_000)
        let timer = MuseCard(title: "Чай", body: "", kind: .timer, durationSeconds: 60, shownAt: start)
        XCTAssertNotNil(timer.timerSignature)
        XCTAssertEqual(timer.remainingTimerSeconds(at: start.addingTimeInterval(15)) ?? 0, 45, accuracy: 0.001)
        XCTAssertEqual(timer.remainingTimerSeconds(at: start.addingTimeInterval(70)) ?? 0, -10, accuracy: 0.001)
        let info = MuseCard(title: "Заметка", body: "", kind: .info, shownAt: start)
        XCTAssertNil(info.timerSignature)
        XCTAssertNil(info.remainingTimerSeconds())
        let restarted = MuseCard(title: "Чай", body: "", kind: .timer, durationSeconds: 60, shownAt: start.addingTimeInterval(5))
        XCTAssertNotEqual(timer.timerSignature, restarted.timerSignature)
    }

    func testTimerChimeIsValidWAV() throws {
        let wav = MuseTimerChime.makeChimeWAV()
        XCTAssertEqual(String(data: wav.prefix(4), encoding: .ascii), "RIFF")
        XCTAssertGreaterThan(wav.count, 44 + 44_100)
        let player = try AVAudioPlayer(data: wav)
        XCTAssertGreaterThan(player.duration, 1.5)
    }

    func testCallEndpointPrefetchRespectsAdmissionScopeAndExpiry() {
        let endpoint = MuseVideoMediaEndpoint(host: "example.invalid", port: 443, vipCode: 2, cosmos: false)
        var prefetch = MuseVideoEndpointPrefetch()
        prefetch.begin(callID: "one")
        // Fast result alone cannot advance JOIN until select is called after admission.
        XCTAssertFalse(prefetch.complete(callID: "one", endpoint: endpoint, now: 1))
        XCTAssertEqual(prefetch.select(callID: "other", now: 2), .fetch)
        XCTAssertEqual(prefetch.select(callID: "one", now: 2), .use(endpoint))
        XCTAssertEqual(prefetch.select(callID: "one", now: 2), .fetch)

        prefetch.begin(callID: "two")
        XCTAssertEqual(prefetch.select(callID: "two", now: 2), .wait)
        XCTAssertFalse(prefetch.complete(callID: "one", endpoint: endpoint, now: 2))
        XCTAssertTrue(prefetch.complete(callID: "two", endpoint: endpoint, now: 2))
        XCTAssertEqual(prefetch.select(callID: "two", now: 2), .use(endpoint))

        prefetch.begin(callID: "three")
        XCTAssertFalse(prefetch.complete(callID: "three", endpoint: endpoint, now: 1))
        XCTAssertEqual(prefetch.select(callID: "three", now: 10), .fetch)
        prefetch.begin(callID: "four")
        XCTAssertEqual(prefetch.select(callID: "four", now: 1), .wait)
        XCTAssertTrue(prefetch.complete(callID: "four", endpoint: nil, now: 2))
        XCTAssertEqual(prefetch.select(callID: "four", now: 2), .fetch)
        XCTAssertFalse(prefetch.complete(callID: "four", endpoint: endpoint, now: 3))

        prefetch.begin(callID: "five")
        prefetch.cancel()
        XCTAssertFalse(prefetch.complete(callID: "five", endpoint: endpoint, now: 2))
        XCTAssertEqual(prefetch.select(callID: "five", now: 2), .fetch)
    }

    func testWakeWarmEndpointIdentityExpiryAndSingleUse() throws {
        let scope = MuseWakePhraseRegistrationScope(node: "n", vm: "v", registration: "r", generation: 1)
        let other = MuseWakePhraseRegistrationScope(node: "n", vm: "v", registration: "r", generation: 2)
        let endpoint = MuseVideoMediaEndpoint(host: "example.invalid", port: 443, vipCode: 2, cosmos: false)
        var warm = MuseWakeEndpointWarmup()
        let first = try XCTUnwrap(warm.begin(scope: scope, now: 0))
        XCTAssertNil(warm.begin(scope: scope, now: 0.3))
        XCTAssertEqual(warm.adopt(scope: scope, now: 0.4), .waiting(first))
        XCTAssertFalse(warm.complete(endpoint, for: first, scope: other, now: 0.5))
        XCTAssertTrue(warm.complete(endpoint, for: first, scope: scope, now: 0.6))
        XCTAssertFalse(warm.complete(endpoint, for: first, scope: scope, now: 0.7))
        XCTAssertEqual(warm.adopt(scope: scope, now: 0.7), .ready(endpoint))
        XCTAssertEqual(warm.adopt(scope: scope, now: 0.8), .none)
        let second = try XCTUnwrap(warm.begin(scope: scope, now: 1))
        XCTAssertFalse(warm.complete(endpoint, for: second, scope: scope, now: 3))
        XCTAssertEqual(warm.adopt(scope: scope, now: 4), .none)
        let third = try XCTUnwrap(warm.begin(scope: scope, now: 5))
        XCTAssertTrue(warm.complete(endpoint, for: third, scope: scope, now: 5.2))
        XCTAssertEqual(warm.adopt(scope: other, now: 5.3), .none)
        let fourth = try XCTUnwrap(warm.begin(scope: scope, now: 6))
        warm.clear()
        XCTAssertFalse(warm.complete(endpoint, for: fourth, scope: scope, now: 6.2))
    }

    func testCallEndpointParsingRejectsMalformedAndFailedResults() throws {
        func body(_ result: [String: Any]) throws -> Data {
            try JSONSerialization.data(withJSONObject: ["ok": true, "result": result])
        }
        let valid = try body(["host":"example.invalid", "port":443, "vip_type":"META_AI", "enable_media_to_cosmos":true])
        XCTAssertEqual(MuseVideoMediaEndpoint.parse(status: 200, body: valid),
                       .init(host:"example.invalid", port:443, vipCode:2, cosmos:true))
        XCTAssertNil(MuseVideoMediaEndpoint.parse(status: 403, body: valid))
        XCTAssertNil(MuseVideoMediaEndpoint.parse(status: 200, body: try body(["host":"", "port":0, "vip_type":"HATCH"])))
        XCTAssertNil(MuseVideoMediaEndpoint.parse(status: 200, body: try body(["host":"example.invalid", "port":443, "vip_type":"unknown"])))
    }

    func testCallKitProviderConfigurationKeepsRecentsCleanAndSupportsVideo() {
        let config = MuseCallKitCoordinator.providerConfiguration(appName: "Pal Again")
        XCTAssertTrue(config.supportsVideo)
        XCTAssertEqual(config.maximumCallGroups, 1)
        XCTAssertEqual(config.maximumCallsPerCallGroup, 1)
        XCTAssertEqual(config.supportedHandleTypes, [.generic])
        XCTAssertFalse(config.includesCallsInRecents)
    }

    func testCallKitProviderDidResetIgnoresIdleAudio() {
        let coordinator = MuseCallKitCoordinator()
        var deactivated = false
        coordinator.onAudioDeactivated = { deactivated = true }
        coordinator.providerDidReset(CXProvider(configuration: MuseCallKitCoordinator.providerConfiguration(appName: "Pal Again")))
        XCTAssertFalse(deactivated)
    }

    func testCallEndCausesHaveDistinctDiagnosticNames() {
        let causes: [MuseCallEndCause] = [
            .userHangup, .callKitEnd, .mediaTimeout, .transportLost, .serverEnd,
            .idleTimeout, .overallTimeout, .readyTimeout, .connectFailed, .audioFailed
        ]
        XCTAssertEqual(Set(causes.map(\.rawValue)).count, causes.count)
        XCTAssertEqual(MuseCallEndCause.userHangup.rawValue, "user_hangup")
        XCTAssertEqual(MuseCallEndCause.callKitEnd.rawValue, "callkit_end")
        XCTAssertEqual(MuseCallEndCause.mediaTimeout.rawValue, "media_timeout")
        XCTAssertEqual(MuseCallEndCause.transportLost.rawValue, "transport_lost")
        XCTAssertEqual(MuseCallEndCause.serverEnd.rawValue, "server_end")
    }

    func testApprovalCenterQueuesConcurrentRequestsInsteadOfReturningBusy() {
        let center = MuseApprovalCenter()
        var shownTitles: [String] = []
        center.onPromptChange = { prompt in
            if let prompt { shownTitles.append(prompt.title) }
        }
        var first: MuseApprovalDecision?
        var second: MuseApprovalDecision?
        center.ask(title: "First", message: "One") { first = $0 }
        center.ask(title: "Second", message: "Two") { second = $0 }
        XCTAssertEqual(shownTitles, ["First"])
        XCTAssertNil(first)
        XCTAssertNil(second)

        center.answer(granted: true)
        XCTAssertEqual(first, .granted)
        XCTAssertEqual(shownTitles, ["First", "Second"])
        XCTAssertNil(second)

        center.answer(granted: false)
        XCTAssertEqual(second, .denied)
    }

    func testShortcutsBridgeQueuesSecondRunUntilFirstApprovalCompletes() {
        let suiteName = "MuseGadgetLegacyTests.shortcutQueue.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let grants = MuseGrantStore(defaults: defaults)
        let approvals = MuseApprovalCenter()
        let bridge = MuseShortcutsBridge(grants: grants, approvals: approvals)

        var firstResult: CommandResult?
        var secondResult: CommandResult?
        let done = expectation(description: "Both queued shortcut prompts resolve in order")
        done.expectedFulfillmentCount = 2

        bridge.run(name: "FirstShortcut", input: nil) {
            firstResult = $0
            done.fulfill()
        }
        bridge.run(name: "SecondShortcut", input: nil) {
            secondResult = $0
            done.fulfill()
        }

        approvals.answer(granted: false)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
            approvals.answer(granted: false)
        }

        waitForExpectations(timeout: 2)
        XCTAssertEqual(firstResult?.success, false)
        XCTAssertEqual(firstResult?.value["error"] as? String, "denied_by_user")
        XCTAssertEqual(secondResult?.success, false)
        XCTAssertEqual(secondResult?.value["error"] as? String, "denied_by_user")
    }

    func testAudioRingBufferPrebuffersAndRenders48kAudio() {
        let ring = MuseAudioRingBuffer()
        let silence = Data(count: MuseAudioRingBuffer.packetSamples * 2)
        // Idle silence should not accumulate in the buffer.
        let idleSnap = ring.enqueuePCM16(silence, sampleRate: 48_000, audible: false, keepSilence: false)
        XCTAssertEqual(idleSnap.bufferedSamples, 0)
        XCTAssertFalse(idleSnap.isPlaying)

        // Feed 600 ms (30 packets of 960 samples) of audible PCM16 at 48 kHz.
        var toneSamples = [Int16](repeating: 16_384, count: MuseAudioRingBuffer.packetSamples)
        let tone = Data(bytes: &toneSamples, count: toneSamples.count * 2)
        for _ in 0..<29 {
            let snap = ring.enqueuePCM16(tone, sampleRate: 48_000, audible: true, keepSilence: false)
            XCTAssertFalse(snap.isPlaying)
        }
        let readySnap = ring.enqueuePCM16(tone, sampleRate: 48_000, audible: true, keepSilence: false)
        XCTAssertTrue(readySnap.isPlaying)
        XCTAssertEqual(readySnap.bufferedSamples, MuseAudioRingBuffer.prebufferSamples)

        var rendered = [Float](repeating: 0, count: MuseAudioRingBuffer.packetSamples)
        rendered.withUnsafeMutableBufferPointer { buf in
            ring.render(into: buf.baseAddress!, frameCount: buf.count)
        }
        XCTAssertEqual(rendered[0], 0.5, accuracy: 0.001)
        XCTAssertEqual(ring.snapshot().bufferedSamples, MuseAudioRingBuffer.prebufferSamples - MuseAudioRingBuffer.packetSamples)

        ring.flush()
        XCTAssertEqual(ring.snapshot().bufferedSamples, 0)
        XCTAssertFalse(ring.snapshot().isPlaying)
    }

    func testAudioRingBufferCapsLatencyAndUpsamples24k() {
        let ring = MuseAudioRingBuffer()
        var samples24 = [Int16](repeating: 8_192, count: 960) // 40 ms at 24 kHz -> 1920 samples at 48 kHz
        let pcm24 = Data(bytes: &samples24, count: samples24.count * 2)
        // Push 3 seconds worth (> 2.0 s maxBufferedSamples cap).
        for _ in 0..<75 {
            ring.enqueuePCM16(pcm24, sampleRate: 24_000, audible: true, keepSilence: true)
        }
        let snap = ring.snapshot()
        XCTAssertLessThanOrEqual(snap.bufferedSamples, MuseAudioRingBuffer.maxBufferedSamples)
        XCTAssertTrue(snap.isPlaying)

        var rendered = [Float](repeating: 0, count: 256)
        rendered.withUnsafeMutableBufferPointer { buf in
            ring.render(into: buf.baseAddress!, frameCount: buf.count)
        }
        XCTAssertEqual(rendered[0], 0.25, accuracy: 0.001)
    }

    func testVoiceResampler48kFastPathConvertsFloat32DirectlyToInt16() throws {
        let format = try XCTUnwrap(AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 48_000, channels: 1, interleaved: false))
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 4))
        buffer.frameLength = 4
        let channel = try XCTUnwrap(buffer.floatChannelData?[0])
        channel[0] = 0.0
        channel[1] = 0.5
        channel[2] = -0.5
        channel[3] = 1.5 // should clamp to +1.0

        let resampler = MuseVoiceResampler(sampleRate: 48_000)
        let data = resampler.convert(buffer)
        XCTAssertEqual(data.count, 8)
        let out = data.withUnsafeBytes { Array($0.bindMemory(to: Int16.self)).map(Int16.init(littleEndian:)) }
        XCTAssertEqual(out[0], 0)
        XCTAssertEqual(out[1], 16_383, accuracy: 1)
        XCTAssertEqual(out[2], -16_383, accuracy: 1)
        XCTAssertEqual(out[3], 32_767)
    }

    func testServerHistoryExtractsDeltaPresentationPayloadImages() throws {
        let json: [String: Any] = [
            "chat_events": [
                [
                    "role": "assistant",
                    "message_id": "msg-img-1",
                    "event_name": "delta.presentation",
                    "display_text": "Фото с задней камеры iPad — плата Raspberry Pi",
                    "payload": [
                        "kind": "image",
                        "image_path": "workspace/ipad-back-camera-2026-12-05.jpg",
                        "data": [
                            "images": [
                                ["path": "sandbox://workspace/ipad-back-camera-2026-12-05.jpg"]
                            ]
                        ]
                    ]
                ]
            ]
        ]
        let data = try JSONSerialization.data(withJSONObject: json)
        let messages = MuseServerHistory.parse(data)
        XCTAssertEqual(messages.count, 1)
        let markup = MuseSandboxMarkup.parse(messages[0].text)
        XCTAssertEqual(markup.attachments.count, 1)
        XCTAssertEqual(markup.attachments[0].vmPath, "workspace/ipad-back-camera-2026-12-05.jpg")
        XCTAssertTrue(markup.attachments[0].isImage)
    }

    func testServerHistoryExtractsNonImageDocumentAttachments() throws {
        let json: [String: Any] = [
            "chat_events": [
                [
                    "role": "assistant",
                    "message_id": "msg-doc-1",
                    "event_name": "delta.presentation",
                    "display_text": "Отчёт готов",
                    "payload": [
                        "kind": "file",
                        "data": [
                            "files": [
                                ["path": "sandbox://workspace/report-2026.pdf", "label": "Отчёт.pdf"]
                            ]
                        ]
                    ]
                ]
            ]
        ]
        let data = try JSONSerialization.data(withJSONObject: json)
        let messages = MuseServerHistory.parse(data)
        XCTAssertEqual(messages.count, 1)
        let markup = MuseSandboxMarkup.parse(messages[0].text)
        XCTAssertEqual(markup.attachments.count, 1)
        XCTAssertEqual(markup.attachments[0].vmPath, "workspace/report-2026.pdf")
        XCTAssertFalse(markup.attachments[0].isImage)
    }

    func testHealthKitBlockerOrder() {
        XCTAssertEqual(
            MuseHealthKit.evaluateBlocker(enabled: false, available: true, foreground: true, connected: true, remoteAllowed: true),
            "healthkit_unavailable_in_this_build"
        )
        XCTAssertEqual(
            MuseHealthKit.evaluateBlocker(enabled: true, available: false, foreground: true, connected: true, remoteAllowed: true),
            "healthkit_unavailable_on_device"
        )
        XCTAssertEqual(
            MuseHealthKit.evaluateBlocker(enabled: true, available: true, foreground: false, connected: true, remoteAllowed: true),
            "foreground_required"
        )
        XCTAssertEqual(
            MuseHealthKit.evaluateBlocker(enabled: true, available: true, foreground: true, connected: false, remoteAllowed: true),
            "healthkit_not_connected"
        )
        XCTAssertEqual(
            MuseHealthKit.evaluateBlocker(enabled: true, available: true, foreground: true, connected: true, remoteAllowed: false),
            "muse_health_turned_off_by_owner"
        )
        XCTAssertNil(
            MuseHealthKit.evaluateBlocker(enabled: true, available: true, foreground: true, connected: true, remoteAllowed: true)
        )
    }

    func testHealthKitIntParamParsing() {
        XCTAssertEqual(MuseHealthKit.parseIntParam([:], key: "days", defaultValue: 7, max: 30), 7)
        XCTAssertEqual(MuseHealthKit.parseIntParam(["days": 14, "extra_future_key": "ignored"], key: "days", defaultValue: 7, max: 30), 14)
        XCTAssertEqual(MuseHealthKit.parseIntParam(["days": 1], key: "days", defaultValue: 7, max: 30), 1)
        XCTAssertEqual(MuseHealthKit.parseIntParam(["days": 30], key: "days", defaultValue: 7, max: 30), 30)
        XCTAssertNil(MuseHealthKit.parseIntParam(["days": 0], key: "days", defaultValue: 7, max: 30))
        XCTAssertNil(MuseHealthKit.parseIntParam(["days": 31], key: "days", defaultValue: 7, max: 30))
        XCTAssertNil(MuseHealthKit.parseIntParam(["days": 3.5], key: "days", defaultValue: 7, max: 30))
        XCTAssertNil(MuseHealthKit.parseIntParam(["days": true], key: "days", defaultValue: 7, max: 30))
        XCTAssertNil(MuseHealthKit.parseIntParam(["days": "7"], key: "days", defaultValue: 7, max: 30))
    }

    func testHealthKitSleepAndWorkoutHelpers() {
        XCTAssertTrue(MuseHealthKit.isAsleepStage("asleep"))
        XCTAssertTrue(MuseHealthKit.isAsleepStage("core"))
        XCTAssertTrue(MuseHealthKit.isAsleepStage("deep"))
        XCTAssertTrue(MuseHealthKit.isAsleepStage("rem"))
        XCTAssertFalse(MuseHealthKit.isAsleepStage("awake"))
        XCTAssertFalse(MuseHealthKit.isAsleepStage("in_bed"))
        XCTAssertEqual(MuseHealthKit.workoutActivityName(.running), "running")
        XCTAssertEqual(MuseHealthKit.workoutActivityName(.cycling), "cycling")
        XCTAssertEqual(MuseHealthKit.workoutActivityName(.highIntensityIntervalTraining), "hiit")
    }

    func testHealthKitRegistersReadOnlyCommandsAndValidatesArgs() {
        let registry = IOSCommandRegistry()
        let service = MuseHealthKit()
        service.register(in: registry, force: true)
        let names = Set(registry.commandSpecs.keys)
        for expected in [
            "health.summary", "health.activity", "health.sleep", "health.heart_rate",
            "health.body", "health.vitals", "health.workouts", "health.profile",
            "health.log", "health.log_blood_pressure", "health.log_workout", "health.log_sleep",
            "health.delete"
        ] {
            XCTAssertTrue(names.contains(expected), "Missing command \(expected)")
        }
        XCTAssertNotNil(MuseHealthKit.deletableSampleType(for: "weight_kg"))
        XCTAssertNotNil(MuseHealthKit.deletableSampleType(for: "blood_pressure"))
        XCTAssertNotNil(MuseHealthKit.deletableSampleType(for: "workout"))
        XCTAssertNotNil(MuseHealthKit.deletableSampleType(for: "sleep"))
        XCTAssertNil(MuseHealthKit.deletableSampleType(for: "unknown_type"))
        XCTAssertNotNil(MuseHealthKit.logMetricSpec(for: "weight_kg"))
        XCTAssertNotNil(MuseHealthKit.logMetricSpec(for: "water_ml"))
        XCTAssertNotNil(MuseHealthKit.logMetricSpec(for: "oxygen_saturation_percent"))
        XCTAssertNil(MuseHealthKit.logMetricSpec(for: "nonexistent_metric"))
        XCTAssertEqual(MuseHealthKit.workoutActivityType(for: "running"), .running)
        XCTAssertEqual(MuseHealthKit.workoutActivityType(for: "strength"), .functionalStrengthTraining)
        XCTAssertNotNil(MuseHealthKit.sleepCategoryValue(for: "asleep"))
        XCTAssertNotNil(MuseHealthKit.sleepCategoryValue(for: "rem"))
        XCTAssertNil(MuseHealthKit.sleepCategoryValue(for: "unknown_stage"))
        let exp = expectation(description: "invalid_arguments")
        registry.invoke(name: "health.summary", arguments: ["days": 999]) { result in
            XCTAssertFalse(result.success)
            XCTAssertEqual(result.value["error"] as? String, "invalid_arguments")
            exp.fulfill()
        }
        wait(for: [exp], timeout: 2)
    }

    func testTimelineEmitsThinkingActivityForAgentAndTaskStatus() {
        let timeline = MuseChatTimeline()
        timeline.setActiveSession("main")

        // Real initial subscribe events from Muse server: online/online and pending_init
        XCTAssertEqual(timeline.feed(chatEvent("agent.status", [
            "session_id": "main", "activity_code": "online", "activity_text": "online"
        ])), [.activity(nil)])
        XCTAssertFalse(timeline.isMuseWorking)
        XCTAssertEqual(timeline.feed(chatEvent("task.status", [
            "session_id": "main", "status": "pending_init"
        ])), [.activity(nil)])
        XCTAssertFalse(timeline.isMuseWorking)

        // Server-reported non-idle agent.status reflects server state directly (even before a local send)
        let thinking = timeline.feed(chatEvent("agent.status", [
            "session_id": "main",
            "activity_code": "thinking",
            "activity_text": ""
        ]))
        XCTAssertEqual(thinking, [.activity("")])
        XCTAssertTrue(timeline.isMuseWorking)

        // task.status running emits activity
        let taskRunning = timeline.feed(chatEvent("task.status", [
            "session_id": "main",
            "status": "running",
            "status_text": "Проверяю данные…"
        ]))
        XCTAssertEqual(taskRunning, [.activity("Проверяю данные…")])
        XCTAssertTrue(timeline.isMuseWorking)

        // task.status terminal finishes (which clears waiting/thinking in the UI)
        let taskDone = timeline.feed(chatEvent("task.status", [
            "session_id": "main",
            "status": "completed",
            "is_terminal": true
        ]))
        XCTAssertEqual(taskDone, [.finished])
        XCTAssertFalse(timeline.isMuseWorking)

        // agent.status idle clears activity
        let idle = timeline.feed(chatEvent("agent.status", [
            "session_id": "main",
            "activity_code": "idle"
        ]))
        XCTAssertEqual(idle, [.activity(nil)])
        XCTAssertFalse(timeline.isMuseWorking)
    }

    func testDockPoseReturningAndAxisMatching() {
        let home = MuseDockPose(pitch: 0.1, yaw: 0.05)
        // A 185° turn on a boundless yaw stand (e.g. Flow 2 Pro) must unwind directly (-185°),
        // never wrapping +175° further in the same direction to +360°.
        let overshot = MuseDockPose(pitch: 0.14, yaw: 0.05 + 185 * .pi / 180)
        let infiniteYaw = -Double.greatestFiniteMagnitude..<Double.greatestFiniteMagnitude
        let unwind = overshot.returning(to: home, yawRange: infiniteYaw)
        XCTAssertEqual(unwind.yaw, -185 * .pi / 180, accuracy: 1e-6)
        XCTAssertEqual(unwind.pitch, -0.04, accuracy: 1e-6)

        // A wrapped 355° coordinate takes the short -5° path when allowed by yaw limits.
        let wrapped = MuseDockPose(pitch: 0.1, yaw: 0.05 + 355 * .pi / 180)
        let shortReturn = wrapped.returning(to: home, yawRange: infiniteYaw)
        XCTAssertEqual(shortReturn.yaw, 5 * .pi / 180, accuracy: 1e-6)

        // Single-axis turns tolerate pitch coupling during yaw pans, while saved places check both axes.
        let driftedPitch = MuseDockPose(pitch: home.pitch + 5 * .pi / 180, yaw: home.yaw + 1 * .pi / 180)
        XCTAssertTrue(driftedPitch.matches(home, horizontal: true))
        XCTAssertFalse(driftedPitch.matches(home, horizontal: false))
        XCTAssertFalse(driftedPitch.matches(home, horizontal: nil))
    }

    func testDockRestRequiresTwoFreshStationarySamplesAfterMotion() {
        var rest = PalDockRest()
        let p = MuseDockPose(pitch: 0.1, yaw: 0.4)
        rest.update(p, pitchRate: 0, yawRate: 0, at: 10.0, source: 100.0)
        XCTAssertNil(rest.pose(at: 10.05, after: 9.0))
        rest.update(p, pitchRate: 0.01, yawRate: -0.01, at: 10.25, source: 100.25)
        XCTAssertNotNil(rest.pose(at: 10.45, after: 9.0))
        // Pre-move samples must never confirm a move started at 10.1.
        XCTAssertNil(rest.pose(at: 10.45, after: 10.1))
        // High angular velocity clears stationary readiness.
        rest.update(p, pitchRate: 0, yawRate: 0.5, at: 10.50, source: 100.50)
        XCTAssertNil(rest.pose(at: 10.55, after: 9.0))
    }

    func testDockSequenceDecodingPlanningAndRegistryValidation() throws {
        let validArgs: [String: Any] = [
            "steps": [
                ["yaw": 60, "speed_deg_s": 60],
                ["save": "Midpoint"],
                ["gesture": "yes", "degrees": 8, "speed_deg_s": 24],
                ["yaw": -120, "pitch": -6, "speed_deg_s": 75],
                ["wait_s": 0.35],
                ["gesture": "no", "degrees": 10, "speed_deg_s": 36],
                ["go": "Desk", "speed_deg_s": 90],
                ["go": "Midpoint"],
                ["forget": "Midpoint"],
                ["yaw_deg_s": 45, "duration_s": 0.4],
                ["from_start_yaw": 30, "from_start_pitch": 0],
                ["to_yaw": 0],
                ["framing": "center"],
                ["roi": [0.1, 0.1, 0.8, 0.8]],
                ["focus_x": 0.5, "focus_y": 0.5],
                ["track": "follow"],
                ["track": "hold"],
                ["gesture": "wakeup"],
                ["home": "start"]
            ],
            "finish": "restore"
        ]
        let seq = try XCTUnwrap(PalDockSequence(validArgs))
        XCTAssertTrue(seq.resolvesToFollow(wasFollowing: true))
        XCTAssertFalse(seq.resolvesToFollow(wasFollowing: false))

        let limits = PalDockTelemetry.Limits(
            yaw: .init(radians: -Double.pi * 4 ..< Double.pi * 4, maximumRadiansPerSecond: 2.0),
            pitch: .init(radians: -0.67 ..< 0.48, maximumRadiansPerSecond: 2.0),
            roll: nil
        )
        let start = MuseDockPose(pitch: 0.1, yaw: 0.2)
        let places = ["desk": MuseDockPose(pitch: 0.05, yaw: -0.3)]
        let plan = try seq.plan(from: start, places: places, limits: limits)
        XCTAssertEqual(plan.first?.action, "move")
        XCTAssertEqual(plan.last?.action, "home")
        XCTAssertTrue(plan.map(\.action).contains("velocity"))
        XCTAssertTrue(plan.map(\.action).contains("framing"))
        XCTAssertTrue(plan.map(\.action).contains("wakeup"))

        // 360° spin + return is valid when yaw range allows multi-turn rotation.
        let spin360 = try XCTUnwrap(PalDockSequence(["steps": [["yaw": 360], ["home": "start"]]]))
        XCTAssertEqual(try spin360.plan(from: start, places: [:], limits: limits).count, 2)

        // Reject unknown places before suspending tracking.
        let unknownPlaceSeq = try XCTUnwrap(PalDockSequence(["steps": [["go": "nowhere"]]]))
        XCTAssertThrowsError(try unknownPlaceSeq.plan(from: start, places: [:], limits: limits)) { error in
            XCTAssertEqual(error as? PalDockSequence.Invalid, .unknown_place)
        }

        // Reject malformed inputs (booleans as numbers, empty steps, invalid finish, tiny angles < 1°).
        XCTAssertNil(PalDockSequence(["steps": []]))
        for field in ["speak", "caption", "avatar", "haptic"] {
            XCTAssertNil(PalDockSequence(["steps": [["yaw": 40], [field: "tap"]]]))
        }
        XCTAssertNil(PalDockSequence(["steps": [["yaw": 40]], "async": 1]))
        XCTAssertNil(PalDockSequence(["steps": [["yaw": true]]]))
        XCTAssertNil(PalDockSequence(["steps": [["yaw": 0.5]]]))
        XCTAssertNil(PalDockSequence(["steps": [["yaw": 30]], "finish": "spin"]))
        XCTAssertNil(PalDockSequence(["steps": [["roi": [0.5, 0.5, 0.8, 0.8]]]]))

        let registry = IOSCommandRegistry()
        registry.registerDockCommands()
        XCTAssertNotNil(registry.commandSpecs["dock.sequence"])
        XCTAssertNotNil(PalCommandBook.byID["dock.sequence"])
        let badExp = expectation(description: "invalid_sequence")
        registry.invoke(name: "dock.sequence", arguments: ["steps": []]) { result in
            XCTAssertFalse(result.success)
            XCTAssertEqual(result.value["error"] as? String, "invalid_sequence")
            badExp.fulfill()
        }
        wait(for: [badExp], timeout: 2)
    }

    private func acknowledgedTimeline() -> MuseChatTimeline {
        let timeline = MuseChatTimeline()
        timeline.expectRequest()
        _ = timeline.acknowledge(["message_id": "user-1", "session_id": "main"])
        return timeline
    }

    private func chatEvent(_ name: String, _ payload: [String: Any]) -> [String: Any] {
        ["type": "event", "event": name, "payload": payload]
    }
}

private final class FakeCloudKeyValues: MuseCloudKeyValues {
    private var values: [String: Data] = [:]
    private(set) var writes = 0

    func data(forKey key: String) -> Data? { values[key] }

    func set(_ value: Data?, forKey key: String) {
        values[key] = value
        writes += 1
    }

    @discardableResult func synchronize() -> Bool { true }
}

private extension Data {
    var hex: String { map { String(format: "%02x", $0) }.joined() }
}


final class MuseChatDirectoryProbeTests: XCTestCase {
    func testDirectoryCacheExpiresAndClears() {
        let suite = "MuseChatDirectoryTests." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let rows = [MuseChatDirectoryEntry(id: "5fa3eeb2-7e15-4c5b-bf0c-b48e6ecf2ab5", title: "Device")]
        MuseChatDirectorySnapshot.save(rows, defaults: defaults)
        XCTAssertEqual(MuseChatDirectorySnapshot.load(defaults: defaults), rows)
        XCTAssertTrue(MuseChatDirectorySnapshot.load(defaults: defaults, now: Date().addingTimeInterval(86_401)).isEmpty)
        MuseChatDirectorySnapshot.clear(defaults: defaults)
        XCTAssertTrue(MuseChatDirectorySnapshot.load(defaults: defaults).isEmpty)
    }

    func testDirectoryRequiresNonceSessionAndUnexpiredRequest() {
        let now = Date(timeIntervalSince1970: 100)
        let probe = MuseChatDirectoryProbe(sessionID: "current", now: now, nonce: "test")
        let uuid = "5fa3eeb2-7e15-4c5b-bf0c-b48e6ecf2ab5"
        let text = "{\"chats\":[{\"title\":\"Device\",\"session_id\":\"\(uuid)\",\"archived\":false}]}"
        let args = ["request_id": probe.nonce, "catalog_json": text]
        XCTAssertEqual(probe.parseSubmission(args, sessionID: "current", now: now), .directory([.init(id: uuid, title: "Device")], devices: []))
        XCTAssertNil(probe.parseSubmission(args, sessionID: "other", now: now))
        XCTAssertNil(probe.parseSubmission(args, sessionID: "current", now: now.addingTimeInterval(91)))
        XCTAssertNil(probe.parseSubmission(["request_id": "old", "catalog_json": text], sessionID: "current", now: now))
        XCTAssertNil(probe.parseSubmission(["request_id": probe.nonce, "catalog_json": text.replacingOccurrences(of: uuid, with: "not-a-uuid")], sessionID: "current", now: now))
    }

    func testDirectoryDeduplicatesAndOmitsArchivedChats() {
        let now = Date()
        let probe = MuseChatDirectoryProbe(sessionID: nil, now: now, nonce: "test")
        let entry = #"{"title":"A","session_id":"5fa3eeb2-7e15-4c5b-bf0c-b48e6ecf2ab5"}"#
        let archived = #"{"title":"B","session_id":"4fa3eeb2-7e15-4c5b-bf0c-b48e6ecf2ab5","archived":true}"#
        let text = "{\"chats\":[\(entry),\(entry),\(archived)]}"
        XCTAssertEqual(probe.parseSubmission(["request_id": probe.nonce, "catalog_json": text], sessionID: nil, now: now), .directory([.init(id: "5fa3eeb2-7e15-4c5b-bf0c-b48e6ecf2ab5", title: "A")], devices: []))
        XCTAssertEqual(probe.parseSubmission(["request_id": probe.nonce, "catalog_json": #"{"error":"unavailable"}"#], sessionID: nil, now: now), .unavailable)
    }

    func testStatusOnlyBindsByExplicitIdentityAndExpires() {
        let now = Date()
        let probe = MuseChatDirectoryProbe(sessionID: nil, now: now, nonce: "test")
        let a = "5fa3eeb2-7e15-4c5b-bf0c-b48e6ecf2ab5"
        let b = "4fa3eeb2-7e15-4c5b-bf0c-b48e6ecf2ab5"
        let payload: [String: Any] = [
            "chats": [["title":"Same", "session_id":a], ["title":"Same", "session_id":b]],
            "devices": [["id":"gadget-1", "title":"Same", "online":true]],
            "bindings": [["source":"title", "device_id":"gadget-1","session_id":b],
                         ["source":"device.chat_identity","device_id":"gadget-1","session_id":a]]
        ]
        let raw = String(data: try! JSONSerialization.data(withJSONObject: payload), encoding: .utf8)!
        guard case .directory(let chats, let devices) = probe.parseSubmission(["request_id":probe.nonce,"catalog_json":raw], sessionID:nil, now:now)
        else { return XCTFail("Expected catalog") }
        XCTAssertEqual(devices.count, 1)
        XCTAssertEqual(chats[0].device?.presence(now:now), true)
        XCTAssertNil(chats[1].device)
        XCTAssertNil(chats[0].device?.presence(now:now.addingTimeInterval(121)))
    }
}

// Synthetic bytes/metadata only; no physical camera access or network connection.
final class MuseCameraUploadTests: XCTestCase {
    private let jpeg = Data([0xff, 0xd8, 0, 0x0d, 0x0a, 0xff, 0xd9])

    func testCameraMultipartContractAndFilenameSanitization() {
        let date = Date(timeIntervalSince1970: 1_700_000_000)
        let path = MuseCameraUpload.path(gadget: "PAL/Б\r\n", date: date)
        XCTAssertEqual(path, "workspace/devices/camera/PAL------20231114-221320Z.jpg")
        XCTAssertEqual(MuseCameraUpload.path(gadget: "PAL", date: .distantPast, uptime: 3.141),
                       "workspace/devices/camera/PAL-boot3141.jpg")
        let body = MuseCameraUpload.multipart(path: path, jpeg: jpeg, boundary: "test-boundary")
        let expectedHeader = Data(("--test-boundary\r\nContent-Disposition: form-data; name=\"path\"\r\n\r\n"
            + path + "\r\n--test-boundary\r\nContent-Disposition: form-data; name=\"overwrite\"\r\n\r\ntrue\r\n"
            + "--test-boundary\r\nContent-Disposition: form-data; name=\"file\"; filename=\"PAL------20231114-221320Z.jpg\"\r\nContent-Type: image/jpeg\r\n\r\n").utf8)
        XCTAssertEqual(body, expectedHeader + jpeg + Data("\r\n--test-boundary--\r\n".utf8))
    }

    func testCameraUploadHTTPMapping() throws {
        let original = "workspace/devices/camera/one.jpg"
        XCTAssertEqual(try MuseCameraUpload.savedPath(status: 201,
            response: Data("{\"path\":\"workspace/devices/camera/saved.jpg\"}".utf8),
            requested: original).get(), "workspace/devices/camera/saved.jpg")
        XCTAssertEqual(try MuseCameraUpload.savedPath(status: 204, response: Data(), requested: original).get(), original)
        XCTAssertEqual(try MuseCameraUpload.savedPath(status: 200, response: Data("{}".utf8), requested: original).get(), original)
        for status in [400, 403, 404, 500, 501] {
            XCTAssertThrowsError(try MuseCameraUpload.savedPath(status: status, response: Data(), requested: original).get()) {
                XCTAssertEqual(MuseCameraUpload.failureReason($0), "HTTP \(status)")
            }
        }
    }

    func testCameraPhotoPathResultAndInlineFallback() {
        let raw = CommandResult(success: true, value: ["data_base64": jpeg.base64EncodedString(),
            "byte_count": jpeg.count, "mime_type": "image/jpeg", "width": 640, "height": 480,
            "camera": "front", "returned": true, "mode": "follow"])
        let path = "workspace/devices/camera/PAL.jpg"
        MuseCameraPhotoDelivery.finish(raw, uploader: { data, cancelled, reply in
            XCTAssertEqual(data, self.jpeg)
            XCTAssertFalse(cancelled())
            reply(.success(path))
        }, cancellation: .init()) { result in
            XCTAssertTrue(result.success)
            XCTAssertEqual(result.value["format"] as? String, "jpeg")
            XCTAssertEqual(result.value["path"] as? String, path)
            XCTAssertEqual(result.value["bytes"] as? Int, self.jpeg.count)
            XCTAssertEqual(result.value["width"] as? Int, 640)
            XCTAssertEqual(result.value["camera"] as? String, "front")
            XCTAssertEqual(result.value["returned"] as? Bool, true)
            XCTAssertNil(result.value["data_base64"])
        }
        let errors: [Error] = [MuseRuntimeError.requestFailed(403), MuseRuntimeError.requestFailed(404),
                               MuseRuntimeError.requestFailed(500), MuseRuntimeError.requestTimedOut,
                               MuseRuntimeError.notConnected, MuseCameraUploadError.busy]
        for error in errors {
            MuseCameraPhotoDelivery.finish(raw, uploader: { _, _, reply in reply(.failure(error)) },
                                           cancellation: .init()) { result in
                XCTAssertTrue(result.success)
                XCTAssertEqual(result.value["format"] as? String, "jpeg-base64")
                XCTAssertEqual(result.value["data_base64"] as? String, self.jpeg.base64EncodedString())
                XCTAssertEqual(result.value["note"] as? String,
                               "not saved to your files (\(MuseCameraUpload.failureReason(error))); sent inline")
                XCTAssertNil(result.value["path"])
            }
        }
    }

    func testCameraCancelledOrChangedRegistrationDoesNotReturnPhoto() {
        let raw = CommandResult(success: true, value: ["data_base64": jpeg.base64EncodedString()])
        let cancellation = MuseDockCommandCancellation()
        MuseCameraPhotoDelivery.finish(raw, uploader: { _, cancelled, reply in
            cancellation.cancel()
            XCTAssertTrue(cancelled())
            reply(.success("workspace/devices/camera/PAL.jpg"))
        }, cancellation: cancellation) { result in
            XCTAssertFalse(result.success)
            XCTAssertEqual(result.value["error"] as? String, "interrupted")
            XCTAssertNil(result.value["data_base64"])
            XCTAssertNil(result.value["path"])
        }
        MuseCameraPhotoDelivery.finish(raw, uploader: { _, _, reply in reply(.failure(MuseCameraUploadError.scopeChanged)) },
                                       cancellation: .init()) { result in
            XCTAssertFalse(result.success)
            XCTAssertNil(result.value["data_base64"])
        }
    }

    func testCameraUploadRunsOnlyAfterSuccessfulCapture() {
        for raw in [CommandResult(success: false, value: ["error": "permission_required"]),
                    CommandResult(success: false, value: ["error": "return_unconfirmed"])] {
            MuseCameraPhotoDelivery.finish(raw, uploader: { _, _, _ in XCTFail("should not upload") },
                                           cancellation: .init()) { result in
                XCTAssertFalse(result.success)
                XCTAssertEqual(result.value["error"] as? String, raw.value["error"] as? String)
            }
        }
    }
}

#if DEBUG
final class MusePrecallCanaryTests: XCTestCase {
    private let flag = "--pal-precall-context-canary"
    private let challenge = "TEST2468"
    private let marker = "PAL-CANARY-LIME-42"
    private let scope = MusePrecallRegistrationScope(node: "node1", vm: "vm1", registration: "r1", generation: 1)

    private var config: MusePrecallCanaryConfiguration {
        .init(challenge: challenge, marker: marker)
    }

    private func armed(thread: String? = "thread1", session: String? = "session1") -> MusePrecallCanary {
        var canary = MusePrecallCanary(configuration: config)
        canary.arm(localUserInitiated: true, registration: scope, requestedThread: thread, now: 100)
        canary.bindCall("call1")
        canary.bindAdmission(thread: thread, session: session)
        return canary
    }

    private func read(_ canary: inout MusePrecallCanary, challenge: String? = nil, active: Bool = true,
                      registration: MusePrecallRegistrationScope? = nil, call: String = "call1",
                      requested: String? = "thread1", admitted: String? = "thread1",
                      session: String? = "session1", now: TimeInterval = 110) -> CommandResult {
        canary.read(challenge: challenge ?? self.challenge, active: active, registration: registration ?? scope,
                    callID: call, requestedThread: requested, admittedThread: admitted,
                    admittedSession: session, now: now)
    }

    func testCanaryFlagStrictlySyntheticAndExplicit() {
        XCTAssertNil(MusePrecallCanaryConfiguration.parse([]))
        XCTAssertNil(MusePrecallCanaryConfiguration.parse([flag]))
        XCTAssertNil(MusePrecallCanaryConfiguration.parse([flag, "123", marker]))
        XCTAssertNil(MusePrecallCanaryConfiguration.parse([flag, challenge, "real private conversation"]))
        XCTAssertNil(MusePrecallCanaryConfiguration.parse([flag, challenge, "PAL-CANARY-TEST2468"]))
        XCTAssertNil(MusePrecallCanaryConfiguration.parse([flag, challenge, marker, flag]))
        XCTAssertEqual(MusePrecallCanaryConfiguration.parse([flag, challenge, marker]), config)
        let absent = IOSCommandRegistry()
        absent.registerPrecallCanaryIfEnabled(arguments: [])
        XCTAssertFalse(absent.names.contains("debug.precall_context_canary"))
        let present = IOSCommandRegistry()
        present.registerPrecallCanaryIfEnabled(arguments: [flag, challenge, marker])
        XCTAssertTrue(present.names.contains("debug.precall_context_canary"))
    }

    func testAutomaticCanaryRegistrationIsExplicitExclusiveAndArgumentFree() throws {
        let automatic = "--pal-precall-auto-canary"
        let command = "debug.precall_auto_canary"
        XCTAssertNil(MusePrecallCanaryConfiguration.parse([automatic]))
        XCTAssertNil(MusePrecallCanaryConfiguration.parse([automatic, "private speech"]))
        XCTAssertNil(MusePrecallCanaryConfiguration.parse([automatic, marker, automatic]))
        XCTAssertNil(MusePrecallCanaryConfiguration.parse([automatic, marker, flag, challenge, marker]))
        XCTAssertEqual(MusePrecallCanaryConfiguration.parse([automatic, marker]), .init(challenge: nil, marker: marker))
        let registry = IOSCommandRegistry()
        registry.registerPrecallCanaryIfEnabled(arguments: [automatic, marker])
        XCTAssertEqual(registry.names, [command])
        let spec = try XCTUnwrap(registry.commandSpecs[command] as? [String: Any])
        XCTAssertEqual((spec["required"] as? [String: [String: String]])?.count, 0)
        XCTAssertEqual((spec["optional"] as? [String: [String: String]])?.count, 0)
        let description = try XCTUnwrap(spec["description"] as? String)
        XCTAssertTrue(description.contains("before your first natural answer"))
        XCTAssertFalse(description.contains(marker))
        XCTAssertFalse(MuseDeviceDescription.guide.contains(marker))
        XCTAssertLessThanOrEqual(MuseDeviceDescription.guide.utf8.count, MuseDeviceDescription.maxGuideBytes)
        var received = 0
        registry.precallCanaryProvider = { challenge in
            XCTAssertNil(challenge)
            received += 1
            return .init(success: false, value: ["error": "active_call_required"])
        }
        let rejected = expectation(description: "unexpected parameter")
        registry.invoke(name: command, arguments: ["challenge": challenge]) { result in
            XCTAssertEqual(result.value["error"] as? String, "invalid_arguments")
            rejected.fulfill()
        }
        let accepted = expectation(description: "no parameter")
        registry.invoke(name: command, arguments: [:]) { result in
            XCTAssertEqual(result.value["error"] as? String, "active_call_required")
            accepted.fulfill()
        }
        wait(for: [rejected, accepted], timeout: 2)
        XCTAssertEqual(received, 1)
    }

    func testAutomaticCanaryOneShotAndScopeChecks() {
        func make(_ local: Bool = true) -> MusePrecallCanary {
            var canary = MusePrecallCanary(configuration: .init(challenge: nil, marker: marker))
            canary.arm(localUserInitiated: local, registration: scope, requestedThread: "thread1", now: 100)
            canary.bindCall("call1")
            canary.bindAdmission(thread: "thread1", session: "session1")
            return canary
        }
        func autoRead(_ canary: inout MusePrecallCanary, active: Bool = true,
                      registration: MusePrecallRegistrationScope? = nil, now: TimeInterval = 110) -> CommandResult {
            canary.read(challenge: nil, active: active, registration: registration ?? scope,
                callID: "call1", requestedThread: "thread1", admittedThread: "thread1",
                admittedSession: "session1", now: now)
        }
        var remote = make(false)
        XCTAssertFalse(autoRead(&remote).success)
        var valid = make()
        XCTAssertFalse(autoRead(&valid, active: false).success)
        XCTAssertEqual(autoRead(&valid).value["marker"] as? String, marker)
        XCTAssertEqual(autoRead(&valid).value["error"] as? String, "consumed")
        var expired = make()
        XCTAssertEqual(autoRead(&expired, now: 220).value["error"] as? String, "expired")
        var scopeChanged = make()
        let changed = MusePrecallRegistrationScope(node: "node1", vm: "vm1", registration: "r2", generation: 2)
        XCTAssertEqual(autoRead(&scopeChanged, registration: changed).value["error"] as? String, "scope_changed")
        for reason in ["muted", "call_ended", "call_ending", "background"] {
            var cleared = make()
            cleared.clear(reason: reason)
            XCTAssertNil(autoRead(&cleared).value["marker"])
        }
        var manual = armed()
        XCTAssertEqual(autoRead(&manual).value["error"] as? String, "challenge_invalid")
        var automatic = make()
        XCTAssertEqual(read(&automatic).value["error"] as? String, "challenge_invalid")
    }

    func testCanaryAbsentOutsideUserCallAndBeforeAdmission() {
        var remote = MusePrecallCanary(configuration: config)
        remote.arm(localUserInitiated: false, registration: scope, requestedThread: "thread1", now: 100)
        remote.bindCall("remote")
        remote.bindAdmission(thread: "thread1", session: "session1")
        XCTAssertFalse(read(&remote, call: "remote").success)
        var local = armed()
        XCTAssertEqual(read(&local, active: false).value["error"] as? String, "active_call_required")
        var notAdmitted = MusePrecallCanary(configuration: config)
        notAdmitted.arm(localUserInitiated: true, registration: scope, requestedThread: "thread1", now: 100)
        notAdmitted.bindCall("call1")
        XCTAssertFalse(read(&notAdmitted, active: true).success)
    }

    func testCanarySingleReadAfterAdmissionAndNeverRearm() {
        var canary = armed()
        let response = read(&canary)
        XCTAssertTrue(response.success)
        XCTAssertEqual(response.value.keys.sorted(), ["format", "marker", "synthetic"])
        XCTAssertEqual(response.value["marker"] as? String, marker)
        let replay = read(&canary)
        XCTAssertFalse(replay.success)
        XCTAssertNil(replay.value["marker"])
        XCTAssertEqual(replay.value["error"] as? String, "consumed")
        canary.arm(localUserInitiated: true, registration: scope, requestedThread: "thread1", now: 200)
        canary.bindCall("call2")
        XCTAssertFalse(read(&canary, call: "call2", now: 201).success)
    }

    func testCanaryExpiresAndClearsAfterMuteOrHangup() {
        var canary = armed()
        XCTAssertEqual(read(&canary, now: 220).value["error"] as? String, "expired")
        XCTAssertNil(read(&canary, now: 221).value["marker"])
        for reason in ["muted", "call_ended", "call_ending", "background"] {
            var cleared = armed()
            cleared.clear(reason: reason)
            XCTAssertFalse(read(&cleared).success)
            XCTAssertEqual(cleared.status, reason)
        }
    }

    func testCanaryExactCallThreadSessionAndRegistration() {
        var wrongRegistration = armed()
        let scope2 = MusePrecallRegistrationScope(node: scope.node, vm: scope.vm, registration: "r2", generation: scope.generation)
        XCTAssertEqual(read(&wrongRegistration, registration: scope2).value["error"] as? String, "scope_changed")
        XCTAssertFalse(read(&wrongRegistration).success)
        var wrongCall = armed()
        XCTAssertEqual(read(&wrongCall, call: "call2").value["error"] as? String, "scope_changed")
        var wrongThread = armed()
        XCTAssertFalse(read(&wrongThread, requested: "thread2").success)
        var wrongAdmitted = armed()
        XCTAssertFalse(read(&wrongAdmitted, admitted: "thread2").success)
        var wrongSession = armed()
        XCTAssertFalse(read(&wrongSession, session: "session2").success)
        var main = armed(thread: nil, session: nil)
        XCTAssertTrue(read(&main, requested: nil, admitted: nil, session: nil).success)
    }

    func testCanaryChallengeFailureLockoutWithoutMarker() {
        var canary = armed()
        for _ in 0..<3 {
            let response = read(&canary, challenge: "bad")
            XCTAssertFalse(response.success)
            XCTAssertNil(response.value["marker"])
        }
        XCTAssertEqual(read(&canary).value["error"] as? String, "challenge_locked")
    }
}
#endif

final class MusePrecallLocalContextTests: XCTestCase {
    private let first = UUID()
    private let second = UUID()

    private func word(_ text: String, _ at: TimeInterval, session: UUID? = nil) -> MusePrecallTextRing.Word {
        .init(session: session ?? first, start: at, end: at + 0.15, text: text, join: false)
    }

    func testLocalContextFiveAndTenMinuteMonotonicWindow() {
        var short = MusePrecallTextRing(minutes: 5)
        var long = MusePrecallTextRing(minutes: 10)
        let words = [word("old", 100), word("recent", 401), word("future", 1000)]
        short.update(session: first, words: words, replace: false, now: 500)
        long.update(session: first, words: words, replace: false, now: 500)
        XCTAssertEqual(short.words.map(\.text), ["recent"])
        XCTAssertEqual(long.words.map(\.text), ["old", "recent"])
        short.trim(now: 702)
        XCTAssertTrue(short.words.isEmpty)
        long.trim(now: 702)
        XCTAssertEqual(long.words.map(\.text), ["recent"])
        long.clear()
        XCTAssertEqual(long.byteCount, 0)
    }

    func testLocalContextRepeatedWordsAtDifferentTimesAndReplaceOnlyCurrentSession() {
        var ring = MusePrecallTextRing()
        let a = word("hello", 10)
        let b = word("hello", 11)
        let other = word("world", 12, session: second)
        ring.update(session: first, words: [a,b,a], replace: false, now: 20)
        ring.update(session: second, words: [other], replace: false, now: 20)
        XCTAssertEqual(ring.words.map(\.text), ["hello","hello","world"])
        ring.update(session: first, words: [word("corrected", 10)], replace: false, now: 20)
        XCTAssertEqual(ring.words.map(\.text), ["corrected","hello","world"])
        ring.update(session: first, words: [word("new", 11)], replace: true, now: 20)
        XCTAssertEqual(ring.words.map(\.text), ["new","world"])
        ring.update(session: first, words: [other], replace: false, now: 20)
        XCTAssertEqual(ring.words.count, 2)
    }

    func testLocalContextWordAndUTF8ByteCaps() {
        var ring = MusePrecallTextRing(maxBytes: 11, maxWords: 2)
        ring.update(session: first, words: [word("one", 1),word("two", 2),word("три", 3)], replace: false, now: 4)
        XCTAssertEqual(ring.words.map(\.text), ["two","три"])
        XCTAssertLessThanOrEqual(ring.byteCount, 11)
        ring.update(session: first, words: [word(String(repeating: "x", count: 600), 4)], replace: false, now: 5)
        XCTAssertEqual(ring.words.count, 2)
        ring.update(session: first, words: [word("next", 5)], replace: false, now: 6)
        XCTAssertEqual(ring.words.map(\.text), ["next"])
        XCTAssertLessThanOrEqual(ring.byteCount, 11)
    }

    func testLocalContextDiscardsInvalidAndStaleTime() {
        var ring = MusePrecallTextRing()
        let invalid = MusePrecallTextRing.Word(session: first, start: .nan, end: 10, text: "invalid", join: false)
        ring.update(session: first, words: [invalid, word("old", 1), word("good", 350)], replace: false, now: 400)
        XCTAssertEqual(ring.words.map(\.text), ["good"])
        ring.trim(now: .nan)
        XCTAssertTrue(ring.words.isEmpty)
    }

    func testLocalContextHardGatesAndSharedTapOnly() {
        func gate(enabled: Bool = true, paired: Bool = true, foreground: Bool = true,
                  permitted: Bool = true, muted: Bool = false, heyMuseEnabled: Bool = true,
                  runtimeReady: Bool = true, callsEnabled: Bool = true, interrupted: Bool = false) -> MusePrecallLocalGate {
            .init(enabled: enabled, paired: paired, foreground: foreground, permitted: permitted, muted: muted,
                  heyMuseEnabled: heyMuseEnabled, runtimeReady: runtimeReady, callsEnabled: callsEnabled,
                  interrupted: interrupted)
        }
        let good = gate()
        XCTAssertTrue(good.mayCollect(mainScreenVisible: true, callActive: false, sharedTapActive: true))
        XCTAssertFalse(good.mayCollect(mainScreenVisible: false, callActive: false, sharedTapActive: true))
        XCTAssertFalse(good.mayCollect(mainScreenVisible: true, callActive: true, sharedTapActive: true))
        XCTAssertFalse(good.mayCollect(mainScreenVisible: true, callActive: false, sharedTapActive: false))
        for bad in [gate(enabled: false), gate(paired: false), gate(foreground: false),
                    gate(permitted: false), gate(muted: true), gate(heyMuseEnabled: false),
                    gate(runtimeReady: false), gate(callsEnabled: false), gate(interrupted: true)] {
            XCTAssertFalse(bad.hardAllowed)
            XCTAssertFalse(bad.mayCollect(mainScreenVisible: true, callActive: false, sharedTapActive: true))
        }
    }
}

private final class MuseHangingLookupProtocol: URLProtocol {
    static var onStop: (() -> Void)?
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {} // deliberately never respond
    override func stopLoading() { Self.onStop?() }
}

final class MuseVMLookupDeadlineTests: XCTestCase {
    func testHungLookupCancelsAndCompletesOnce() {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [MuseHangingLookupProtocol.self]
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel(); MuseHangingLookupProtocol.onStop = nil }
        let deadline = expectation(description: "wall clock timeout")
        deadline.assertForOverFulfill = true
        let stopped = expectation(description: "underlying read-only task cancelled")
        stopped.assertForOverFulfill = true
        MuseHangingLookupProtocol.onStop = { stopped.fulfill() }
        let credentials = DeviceCredentials(accessToken: "test", refreshToken: "test", username: "test",
            apiURL: "https://example.invalid", apiURLV2: "https://example.invalid",
            noiseHost: "", savedAt: Date())
        let client = MuseAPIClient(session: session, lookupDeadline: 0.1)
        client.fetchVMs(credentials: credentials) { result in
            switch result {
            case .failure(let error): XCTAssertEqual((error as? URLError)?.code, .timedOut)
            case .success: XCTFail("hung lookup succeeded")
            }
            deadline.fulfill()
        }
        wait(for: [deadline, stopped], timeout: 2)
    }
}

final class MuseStartupWakeIntentTests: XCTestCase {
    func testOnlySameConnectionAndChatBeforeExpiry() {
        let wake = MuseStartupWakeIntent(generation: 7, chat: "chat", expires: 6)
        XCTAssertTrue(wake.matches(generation: 7, chat: "chat", now: 5.9))
        XCTAssertFalse(wake.matches(generation: 8, chat: "chat", now: 5.9))
        XCTAssertFalse(wake.matches(generation: nil, chat: "chat", now: 5.9))
        XCTAssertFalse(wake.matches(generation: 7, chat: nil, now: 5.9))
        XCTAssertFalse(wake.matches(generation: 7, chat: "chat", now: 6))
    }
}

final class MuseEchoCorrelationProbeTests: XCTestCase {
    func testDelayedScaledEchoMatchesButSilenceDoesNot() {
        var state: UInt32 = 23
        let reference = (0..<1200).map { _ -> Float in
            state = state &* 1664525 &+ 1013904223
            return Float(Int32(bitPattern: state)) / Float(Int32.max) * 0.4
        }
        let mic = reference[612..<772].map { $0 * 0.2 }
        let match = MuseEchoCorrelationProbe.correlate(reference: reference, mic: mic)
        XCTAssertGreaterThan(match?.correlation ?? 0, 0.98)
        XCTAssertEqual(match?.lagMS, (1200-772)/4)
        XCTAssertNil(MuseEchoCorrelationProbe.correlate(reference: reference, mic: Array(repeating: 0, count: 160)))
        let unrelated = (0..<160).map { _ -> Float in
            state = state &* 1664525 &+ 1013904223
            return Float(Int32(bitPattern: state)) / Float(Int32.max) * 0.2
        }
        XCTAssertLessThan(MuseEchoCorrelationProbe.correlate(reference: reference, mic: unrelated)?.correlation ?? 0, 0.5)
    }
}

final class MuseWakeCandidatePhraseTests: XCTestCase {
    func testRequiresInvocationAtBeginning() {
        XCTAssertTrue(MuseWakeCandidatePhrase.matches("Hey Muse, look left"))
        XCTAssertTrue(MuseWakeCandidatePhrase.matches("Хей Мьюз, скажи"))
        XCTAssertTrue(MuseWakeCandidatePhrase.matches("Hey Mews"))
        XCTAssertFalse(MuseWakeCandidatePhrase.matches("Hey, music is playing"))
        XCTAssertFalse(MuseWakeCandidatePhrase.matches("I told you to say Hey Muse"))
        XCTAssertFalse(MuseWakeCandidatePhrase.matches("Muse, say hello"))
        XCTAssertFalse(MuseWakeCandidatePhrase.matches("Hey, what is this?"))
    }
}

final class MusePostWakeCaptureTests: XCTestCase {
    func testConfirmedOnlyOrderedSingleUse() {
        let capture = MusePostWakeCapture()
        capture.append([99], now: 0)
        capture.begin(now: 1)
        capture.append([1, 2], now: 1.1)
        capture.append([3], now: 1.2)
        XCTAssertEqual(capture.take(now: 1.3), [1, 2, 3])
        capture.append([4], now: 1.4)
        XCTAssertTrue(capture.take(now: 1.5).isEmpty)
    }

    func testPrerollOnlyReleasedAfterConfirmedWakeAndNeverAcrossCancellation() {
        let capture = MusePostWakeCapture()
        capture.appendPreroll([99])
        XCTAssertTrue(capture.take(now: 0).isEmpty)
        capture.appendPreroll(Array(repeating: 7, count: MusePostWakeCapture.prerollSamples + 10))
        capture.appendPreroll([8, 9])
        capture.begin(now: 1)
        capture.append([10], now: 1.1)
        let samples = capture.take(now: 1.2)
        XCTAssertEqual(samples.count, MusePostWakeCapture.prerollSamples + 1)
        XCTAssertEqual(Array(samples.suffix(3)), [8, 9, 10])
        capture.appendPreroll([99])
        capture.clear()
        capture.begin(now: 2)
        XCTAssertTrue(capture.take(now: 2.1).isEmpty)
    }

    func testSpeechPauseSchedulesButDoesNotRemoveAudio() {
        let capture = MusePostWakeCapture()
        capture.begin(now: 1)
        let speech = Array(repeating: Int16(800), count: 1_600)
        let shortPause = Array(repeating: Int16(20), count: 3_200)
        XCTAssertFalse(capture.append(speech, now: 1.1))
        XCTAssertFalse(capture.append(shortPause, now: 1.3))
        XCTAssertFalse(capture.hasSpeechPause)
        XCTAssertFalse(capture.append(speech, now: 1.4))
        XCTAssertFalse(capture.append(shortPause, now: 1.6))
        XCTAssertTrue(capture.append(Array(repeating: 20, count: 1_600), now: 1.7))
        XCTAssertTrue(capture.hasSpeechPause)
        XCTAssertEqual(capture.take(now: 1.8), speech + shortPause + speech + shortPause + Array(repeating: 20, count: 1_600))
    }

    func testColdStartupHandoffSurvivesRegistrationWait() {
        let capture = MusePostWakeCapture()
        capture.begin(now: 1)
        capture.append([1, 2], now: 1.1)
        capture.append([3, 4], now: 4.4)
        XCTAssertEqual(capture.take(now: 5), [1, 2, 3, 4])
        XCTAssertTrue(capture.take(now: 5.1).isEmpty)
    }

    func testCancellationExpiryAndOverflowCannotReplay() {
        let capture = MusePostWakeCapture()
        capture.begin(now: 0)
        capture.append([1], now: 1)
        capture.clear()
        capture.append([2], now: 2)
        XCTAssertTrue(capture.take(now: 2.1).isEmpty)
        capture.begin(now: 3)
        capture.append([3], now: 3.1)
        XCTAssertTrue(capture.take(now: 3 + MusePostWakeCapture.lifetime).isEmpty)
        capture.begin(now: 7)
        capture.append(Array(repeating: 8, count: MusePostWakeCapture.maxSamples), now: 8)
        capture.append([9], now: 8.1)
        XCTAssertTrue(capture.take(now: 8.2).isEmpty)
    }
}

final class MuseWakePhraseBufferTests: XCTestCase {
    private let scope = MuseWakePhraseRegistrationScope(node: "n", vm: "v", registration: "r", generation: 1)

    func testPostActivationOnlyAndNoReplay() {
        var b = MuseWakePhraseBuffer()
        let pcm = Data(repeating: 7, count: 1920)
        XCTAssertFalse(b.append(pcm, now: 0))
        XCTAssertNil(b.take(now: 0))
        b.arm(scope: scope, now: 1)
        XCTAssertTrue(b.append(pcm, now: 1.1))
        XCTAssertNil(b.take(now: 1.2)) // never release before current media admission
        XCTAssertTrue(b.admit(scope: scope, now: 1.3))
        XCTAssertEqual(b.take(now: 1.4)?.packet, pcm)
        XCTAssertNil(b.take(now: 1.5))
        XCTAssertFalse(b.append(pcm, now: 1.6))
        XCTAssertFalse(b.admit(scope: scope, now: 1.7))
    }

    func testMonotonicFIFOWithConcurrentLiveBlocksAndFinalPadding() {
        var b = MuseWakePhraseBuffer()
        b.arm(scope: scope, now: 1)
        let initial = Data(repeating: 1, count: 2500)
        let live = Data(repeating: 2, count: 2000)
        XCTAssertTrue(b.append(initial, now: 1.1))
        XCTAssertTrue(b.admit(scope: scope, now: 1.2))
        XCTAssertTrue(b.append(live, now: 1.21))
        var output = Data()
        while let next = b.take(now: 1.3) { output.append(next.packet) }
        XCTAssertEqual(output.prefix(initial.count + live.count), initial + live)
        XCTAssertEqual(output.count, 3 * MuseWakePhraseBuffer.packetBytes)
        XCTAssertTrue(output.dropFirst(initial.count + live.count).allSatisfy { $0 == 0 })
        XCTAssertFalse(b.draining)
        XCTAssertEqual(b.bufferedBytes, 0)
        XCTAssertLessThan(MuseWakePhraseBuffer.catchUpIntervalMS, MuseWakePhraseBuffer.normalIntervalMS)
    }

    func testPacedCatchUpConvergesWithoutSampleLossOrBurst() {
        var b = MuseWakePhraseBuffer()
        b.arm(scope: scope, now: 0)
        let initial = Data(repeating: 0x41, count: MuseWakePhraseBuffer.maximumBytes)
        XCTAssertTrue(b.append(initial, now: 1))
        XCTAssertTrue(b.admit(scope: scope, now: 1.1))
        var expected = initial
        var observed = Data()
        var nextCapture = 20
        var nextSend = 20
        while b.draining && nextSend < 11000 {
            if nextCapture <= nextSend {
                let frame = Data(repeating: UInt8(truncatingIfNeeded: nextCapture / 20), count: 1920)
                XCTAssertTrue(b.append(frame, now: 1.1 + Double(nextCapture) / 1000))
                expected.append(frame)
                nextCapture += 20
            } else {
                guard let frame = b.take(now: 1.1 + Double(nextSend) / 1000) else {
                    XCTFail("startup FIFO expired or was dropped")
                    return
                }
                observed.append(frame.packet)
                nextSend += MuseWakePhraseBuffer.catchUpIntervalMS
            }
        }
        XCTAssertFalse(b.draining)
        XCTAssertLessThan(nextSend, 11000)
        XCTAssertEqual(observed, expected)
    }

    func testColdStartupPreservesLongerFIFOWithoutChangingNormalBudget() {
        var b = MuseWakePhraseBuffer()
        b.arm(scope: scope, now: 0, coldStartup: true)
        let initial = Data(repeating: 7, count: 672_000) // seven seconds
        XCTAssertTrue(b.append(initial, now: 2))
        XCTAssertTrue(b.admit(scope: scope, now: 3))
        var expected = initial
        var observed = Data()
        var nextCapture = 20
        var nextSend = 20
        while b.draining && nextSend < 14_000 {
            if nextCapture <= nextSend {
                let frame = Data(repeating: UInt8(truncatingIfNeeded: nextCapture / 20), count: 1920)
                XCTAssertTrue(b.append(frame, now: 3 + Double(nextCapture) / 1000))
                expected.append(frame)
                nextCapture += 20
            } else {
                guard let packet = b.take(now: 3 + Double(nextSend) / 1000) else {
                    XCTFail("cold FIFO expired during paced drain"); return
                }
                observed.append(packet.packet)
                nextSend += MuseWakePhraseBuffer.catchUpIntervalMS
            }
        }
        XCTAssertFalse(b.draining)
        XCTAssertLessThan(nextSend, 14_000)
        XCTAssertEqual(observed, expected)
        b.arm(scope: scope, now: 20)
        XCTAssertFalse(b.append(initial, now: 21))
    }

    func testScopeExpiryOverflowAndExplicitCancellationFailClosed() {
        var b = MuseWakePhraseBuffer()
        let pcm = Data(count: 1920)
        let different = MuseWakePhraseRegistrationScope(node: "n", vm: "v", registration: "r", generation: 2)
        b.arm(scope: scope, now: 1)
        XCTAssertTrue(b.append(pcm, now: 2))
        XCTAssertFalse(b.admit(scope: different, now: 3))
        XCTAssertEqual(b.bufferedBytes, 0)
        b.arm(scope: scope, now: 1)
        XCTAssertTrue(b.append(pcm, now: 2))
        XCTAssertFalse(b.admit(scope: scope, now: 7))
        XCTAssertEqual(b.bufferedBytes, 0)
        b.arm(scope: scope, now: 1)
        XCTAssertTrue(b.append(Data(count: MuseWakePhraseBuffer.maximumBytes), now: 2))
        XCTAssertFalse(b.append(pcm, now: 2.1))
        XCTAssertEqual(b.bufferedBytes, 0)
        b.arm(scope: scope, now: 1)
        XCTAssertTrue(b.append(pcm, now: 2))
        XCTAssertTrue(b.admit(scope: scope, now: 3))
        XCTAssertNil(b.take(now: 3 + MuseWakePhraseBuffer.drainSeconds))
        b.arm(scope: scope, now: 1)
        XCTAssertTrue(b.append(pcm, now: 2))
        b.clear()
        XCTAssertNil(b.take(now: 3))
        XCTAssertFalse(b.admit(scope: scope, now: 3))
    }
}

final class PalLocalVoicePreviewTests: XCTestCase {
    private func entry(_ id: String = "fixture", aliases: [String]? = ["проверь клип"], deleted: Bool = false) -> PalBehaviorEntry {
        .init(id: id, title: "Fixture title", description: "Synthetic fixture", revision: "r1", modifiedMS: 0,
              deleted: deleted, script: Data(#"{"command":"display.play_avatar","arguments":{"name":"fixture"}}"#.utf8),
              voiceAliases: aliases)
    }

    func testExplicitExactAliasesOnly() {
        let value = entry()
        func match(_ text: String) -> PalLocalTriggerResolution {
            PalLocalVoicePreview.resolve(text, entries: [value], enabled: true, explicitlyArmed: true, finalUtterance: true, callActive: false)
        }
        XCTAssertEqual(match("PAL локально проверь клип!"), .matched(.init(value)))
        for rejected in ["проверь клип", "PAL locally fixture", "PAL locally Fixture title",
                         "PAL локально не проверь клип", "я сказал PAL локально проверь клип",
                         "PAL локально проверь клип позже", "Hey Muse проверь клип"] {
            XCTAssertEqual(match(rejected), .noMatch)
        }
    }

    func testDisabledPartialNotArmedAndCallReject() {
        let text = "PAL локально проверь клип"
        for (enabled,armed,final,call) in [(false,true,true,false),(true,false,true,false),(true,true,false,false),(true,true,true,true)] {
            XCTAssertEqual(PalLocalVoicePreview.resolve(text, entries: [entry()], enabled: enabled, explicitlyArmed: armed,
                                                       finalUtterance: final, callActive: call), .noMatch)
        }
    }

    func testAmbiguousDeletedAndUnconfigured() {
        let text = "PAL локально проверь клип"
        func match(_ entries: [PalBehaviorEntry]) -> PalLocalTriggerResolution {
            PalLocalVoicePreview.resolve(text, entries: entries, enabled: true, explicitlyArmed: true, finalUtterance: true, callActive: false)
        }
        XCTAssertEqual(match([entry(), entry("second")]), .ambiguous)
        XCTAssertEqual(match([entry(deleted: true), entry("second", aliases: nil)]), .noMatch)
    }

    func testSharedWorkerFinalWordFixture() {
        let session = UUID()
        let values = ["PAL", "локально", "проверь", "клип", "!"].enumerated().map { index, text in
            MusePrecallTextRing.Word(session: session, start: Double(index), end: Double(index)+0.5,
                                   text: text, join: index == 4)
        }
        func match(_ words: [MusePrecallTextRing.Word], final: Bool = true) -> PalLocalTriggerResolution {
            PalLocalVoicePreview.resolveFinalWords(words, entries: [entry()], enabled: true, explicitlyArmed: true,
                                                  finalUtterance: final, callActive: false)
        }
        XCTAssertEqual(match(values), .matched(.init(entry())))
        XCTAssertEqual(match(values, final: false), .noMatch)
        XCTAssertEqual(match(Array(values.dropFirst())), .noMatch)
        XCTAssertEqual(match(Array(values.reversed())), .noMatch)
        let extra = MusePrecallTextRing.Word(session: UUID(), start: 5, end: 5.1, text: ".", join: true)
        XCTAssertEqual(match(values + [extra]), .noMatch)
    }

    func testAliasValidationAndCatalogRevisionPersistence() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let catalog = PalBehaviorCatalog(root: root)
        let scope = String(repeating: "a", count: 64)
        let script = ["command": "display.play_avatar"] as [String: Any]
        let first = try catalog.save(scope: scope, id: "fixture", title: "Fixture", description: "Fixture", script: script,
                                     expectedRevision: nil, voiceAliases: [" test "])
        XCTAssertEqual(first.voiceAliases, ["test"])
        let updated = try catalog.save(scope: scope, id: first.id, title: first.title, description: first.description,
                                       script: script, expectedRevision: first.revision)
        XCTAssertEqual(updated.voiceAliases, ["test"])
        XCTAssertNotEqual(updated.revision, first.revision)
        XCTAssertThrowsError(try catalog.save(scope: scope, id: first.id, title: first.title, description: first.description,
                                              script: script, expectedRevision: first.revision, voiceAliases: []))
        XCTAssertEqual(try catalog.delete(scope: scope, id: updated.id, expectedRevision: updated.revision).voiceAliases, [])
        for invalid in [["."], ["HEY MUSE"], ["PAL locally test"], ["test", "TEST!"], ["multi\nline"]] {
            XCTAssertThrowsError(try PalLocalVoicePreview.validatedAliases(invalid))
        }
    }
}

final class MuseChatDirectoryPresentationTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1000)
    func testExplicitBindingAndPresenceExpiry() {
        let device = MuseChatDirectoryDevice(id: "one", title: "Device", online: true, observed: now, lastSeen: nil, model: "iPhone")
        let directory = [MuseChatDirectoryEntry(id: "a", title: "Same title", device: device), .init(id: "b", title: "Device")]
        func row(_ id: String, title: String) -> MuseChatDirectoryPresentation {
            .init(chatID: id, title: title, directory: directory, devices: [device], currentChatID: nil, currentDeviceID: nil, currentTitle: "")
        }
        XCTAssertEqual(row("a", title: "Same title").kind, .device)
        XCTAssertEqual(row("a", title: "Same title").displayTitle, "Device · iPhone · Same title")
        XCTAssertEqual(row("a", title: "Same title").status(now: now.addingTimeInterval(119)), .online)
        XCTAssertEqual(row("a", title: "Same title").status(now: now.addingTimeInterval(120)), .stale(now))
        XCTAssertEqual(row("b", title: "Device").kind, .conversation)
        XCTAssertEqual(row("b", title: "Device").status(now: now), .unlinked)
    }

    func testLocalAliasAndCurrentDeviceDoNotInventPresence() {
        let other = MuseChatDirectoryDevice(id: "other", title: "Other", online: true, observed: now, lastSeen: nil)
        let directory = [MuseChatDirectoryEntry(id: "self", title: "Self", device: other)]
        let current = MuseChatDirectoryPresentation(chatID: "self", title: "Self", directory: directory, devices: [other],
            currentChatID: "self", currentDeviceID: "mine", currentTitle: "My Mac")
        XCTAssertEqual(current.kind, .current)
        XCTAssertEqual(current.status(now: now), .notReported)
        let alias = MuseChatDirectoryPresentation(chatID: "explicit", title: "Chat", directory: directory, devices: [other],
            currentChatID: "self", currentDeviceID: "mine", currentTitle: "My Mac", localAlias: "iPhone test")
        XCTAssertEqual(alias.kind, .configured)
        XCTAssertEqual(alias.displayTitle, "iPhone test · Chat")
        XCTAssertEqual(alias.status(now: now), .notReported)
    }

    func testOfflineAndUnreportedAreDistinct() {
        let offline = MuseChatDirectoryDevice(id: "off", title: "Off", online: false, observed: now, lastSeen: nil)
        let missing = MuseChatDirectoryDevice(id: "miss", title: "Missing", online: nil, observed: now, lastSeen: nil)
        XCTAssertEqual(MuseChatDirectoryPresentation.status(for: offline, now: now), .offline)
        XCTAssertEqual(MuseChatDirectoryPresentation.status(for: missing, now: now), .notReported)
        XCTAssertEqual(MuseChatDirectoryPresentation.status(for: offline, now: now.addingTimeInterval(120)), .stale(now))
        XCTAssertEqual(MuseChatDirectoryPresentation.status(for: missing, now: now.addingTimeInterval(-1)), .stale(now))
    }
}


final class MuseChatHistoryScopeTests: XCTestCase {
    func testUnscopedPageRequiresVerifiedMessageIDAndNoConflict() {
        let a = MuseChatHistoryScope.Row(id: "known", session: nil)
        let b = MuseChatHistoryScope.Row(id: "reply", session: nil)
        let c = MuseChatHistoryScope.Row(id: "other", session: "different")
        let d = MuseChatHistoryScope.Row(id: "explicit", session: "selected")
        XCTAssertEqual(MuseChatHistoryScope.indices([a,b], session:"selected", verifiedIDs:[]), [])
        XCTAssertEqual(MuseChatHistoryScope.indices([a,b], session:"selected", verifiedIDs:["known"]), [0,1])
        XCTAssertEqual(MuseChatHistoryScope.indices([a,b,c,d], session:"selected", verifiedIDs:["known"]), [3])
        XCTAssertEqual(MuseChatHistoryScope.indices([a,d], session:"selected", verifiedIDs:[]), [1])
    }
}

#if DEBUG
final class DebugInputMediaCanaryTests: XCTestCase {
    private let scope = MuseWakePhraseRegistrationScope(node: "n", vm: "v", registration: "r", generation: 1)

    func testFixtureIsBoundedNonEmptySpeechAndExact48kPCM() throws {
        let pcm = try XCTUnwrap(DebugSyntheticInputFixture.pcm48k())
        XCTAssertEqual(pcm.count, DebugSyntheticInputFixture.sampleCount16k * 6)
        XCTAssertLessThan(pcm.count, DebugInputMediaCanary.maxBytes)
        XCTAssertTrue(pcm.contains { $0 != 0 })
        XCTAssertEqual(pcm.count % 2, 0)
    }

    func testManualFlagRequiresExplicitArmAndRejectsMixedFlags() {
        var manual = DebugInputMediaCanary(arguments: [DebugInputMediaCanary.manualFlag])
        XCTAssertTrue(manual.manualMode)
        XCTAssertTrue(manual.wantsActivation)
        XCTAssertEqual(manual.status, "disabled")
        XCTAssertFalse(manual.begin(pcm: Data(repeating: 0, count: 1920), scope: scope, eligible: true, now: 1))
        manual.arm(localVideo: true, scope: scope, now: 2)
        XCTAssertEqual(manual.status, "armed")
        XCTAssertFalse(manual.wantsActivation)
        let mixed = DebugInputMediaCanary(arguments: [DebugInputMediaCanary.flag, DebugInputMediaCanary.manualFlag])
        XCTAssertFalse(mixed.wantsActivation)
    }

    func testExplicitActivationOneShotAndOrderedPaddedFrames() throws {
        let fixture = Data(repeating: 0x13, count: 4000)
        var absent = DebugInputMediaCanary(arguments: [])
        absent.arm(localVideo: true, scope: scope, now: 0)
        XCTAssertFalse(absent.begin(pcm: fixture, scope: scope, eligible: true, now: 1))
        var both = DebugInputMediaCanary(arguments: [DebugInputMediaCanary.flag, "--pal-precall-auto-canary"])
        both.arm(localVideo: true, scope: scope, now: 0)
        XCTAssertFalse(both.begin(pcm: fixture, scope: scope, eligible: true, now: 1))
        var canary = DebugInputMediaCanary(arguments: [DebugInputMediaCanary.flag])
        canary.arm(localVideo: false, scope: scope, now: 0)
        XCTAssertFalse(canary.begin(pcm: fixture, scope: scope, eligible: true, now: 1))
        canary.arm(localVideo: true, scope: scope, now: 2)
        XCTAssertFalse(canary.begin(pcm: fixture, scope: scope, eligible: false, now: 2.1))
        XCTAssertNil(canary.next(eligible: true, quiet: true, now: 2.2))
        XCTAssertTrue(canary.begin(pcm: fixture, scope: scope, eligible: true, now: 2.3))
        var output = Data()
        var last = false
        while let frame = canary.next(eligible: true, quiet: true, now: 2.4) {
            XCTAssertFalse(last)
            XCTAssertEqual(frame.pcm.count, 1920)
            XCTAssertEqual(frame.scope, scope)
            output.append(frame.pcm)
            last = frame.last
        }
        XCTAssertTrue(last)
        XCTAssertEqual(output.prefix(fixture.count), fixture)
        XCTAssertTrue(output.dropFirst(fixture.count).allSatisfy { $0 == 0 })
        XCTAssertTrue(canary.permits(scope: scope, eligible: true, quiet: true, now: 2.4))
        canary.clear(reason: "hangup")
        XCTAssertFalse(canary.permits(scope: scope, eligible: true, quiet: true, now: 2.5))
        canary.arm(localVideo: true, scope: scope, now: 3)
        XCTAssertFalse(canary.begin(pcm: fixture, scope: scope, eligible: true, now: 3.1))
    }

    func testScopeExpiryMuteAndSpeechPreemption() {
        let fixture = Data(count: 4000)
        let other = MuseWakePhraseRegistrationScope(node: "n", vm: "v", registration: "r2", generation: 2)
        func armed() -> DebugInputMediaCanary {
            var canary = DebugInputMediaCanary(arguments: [DebugInputMediaCanary.flag])
            canary.arm(localVideo: true, scope: scope, now: 0)
            return canary
        }
        var wrong = armed()
        XCTAssertFalse(wrong.begin(pcm: fixture, scope: other, eligible: true, now: 1))
        XCTAssertEqual(wrong.status, "scope_changed")
        var expired = armed()
        XCTAssertFalse(expired.begin(pcm: fixture, scope: scope, eligible: true, now: 30))
        for (eligible, quiet) in [(false, true), (true, false)] {
            var c = armed()
            XCTAssertTrue(c.begin(pcm: fixture, scope: scope, eligible: true, now: 1))
            XCTAssertNil(c.next(eligible: eligible, quiet: quiet, now: 1.1))
            XCTAssertFalse(c.permits(scope: scope, eligible: true, quiet: true, now: 1.2))
        }
        var c = armed()
        XCTAssertTrue(c.begin(pcm: fixture, scope: scope, eligible: true, now: 1))
        XCTAssertFalse(c.permits(scope: other, eligible: true, quiet: true, now: 1.1))
        XCTAssertFalse(c.permits(scope: scope, eligible: true, quiet: true, now: 4))
    }
}
#endif


final class MusePCMObservationTests: XCTestCase {
    func testEmptyZeroAndNonzeroAreDistinct() {
        var counters = MusePCMObservationCounts()
        counters.observe(Data())
        counters.observe(Data(count: 1_920))
        counters.observe(Data([1, 0])) // Quiet but not zero-filled.
        counters.observe(Data([0, 128])) // A negative PCM16 sample is not silence.
        XCTAssertEqual(counters.empty, 1)
        XCTAssertEqual(counters.zeroFilled, 1)
        XCTAssertEqual(counters.nonzero, 2)
    }
}

final class MuseRTPPaddingTests: XCTestCase {
    private func packet(_ sequence: UInt16, payload: [UInt8] = [42]) -> Data {
        MuseRTPPacket.build(payloadType: 111, sequence: sequence, timestamp: 960, ssrc: 200, payload: Data(payload))
    }

    private func padding(_ sequence: UInt16) -> Data {
        var data = packet(sequence, payload: [0, 2])
        data[0] |= 0x20
        return data
    }

    func testAuthenticatedPaddingDoesNotDiscardEarlierMediaOrCreateFalseGap() throws {
        let key = Data(repeating: 0x42, count: 30)
        let sender = try MuseSRTPSession(keyAndSalt: key)
        let receiver = try MuseSRTPSession(keyAndSalt: key)
        // Send in sequence order; simulate reordering only after authenticating each packet.
        let voice10 = try sender.protectRTP(packet(10))
        let voice11 = try sender.protectRTP(packet(11))
        let padding12 = try sender.protectRTP(padding(12))
        let voice13 = try sender.protectRTP(packet(13))
        var order = MuseRTPAudioOrder()
        var decoded: [UInt16] = []
        var missing = 0
        var late = 0
        var empty = 0
        for protected in [voice10, padding12, voice11, voice13] {
            let packet = try MuseRTPPacket.parse(try receiver.unprotectRTP(protected))
            switch order.admit(packet) {
            case .empty:
                XCTAssertTrue(packet.payload.isEmpty)
                XCTAssertEqual(order.lastMediaSequence, 10)
                empty += 1
            case .late: late += 1
            case .media(let count):
                decoded.append(packet.sequence)
                missing += count
            }
        }
        XCTAssertEqual(decoded, [10, 11, 13])
        XCTAssertEqual(empty, 1)
        XCTAssertEqual(late, 0)
        XCTAssertEqual(missing, 0)
    }

    func testPaddingAcrossWrapStillCountsActualMissingSequence() throws {
        var order = MuseRTPAudioOrder()
        XCTAssertEqual(order.admit(try MuseRTPPacket.parse(packet(65_534))), .media(missing: 0))
        XCTAssertEqual(order.admit(try MuseRTPPacket.parse(padding(0))), .empty)
        XCTAssertEqual(order.admit(try MuseRTPPacket.parse(packet(1))), .media(missing: 1))
        XCTAssertEqual(order.admit(try MuseRTPPacket.parse(packet(65_535))), .late(last: 1))
        XCTAssertEqual(order.admit(try MuseRTPPacket.parse(padding(65_535))), .empty)
        XCTAssertEqual(order.admit(try MuseRTPPacket.parse(packet(2))), .media(missing: 0))
    }

    func testValidPaddedPayloadAndMalformedPadding() throws {
        var padded = packet(10, payload: [0x42, 0, 2])
        padded[0] |= 0x20
        XCTAssertEqual(try MuseRTPPacket.parse(padded).payload, Data([0x42]))
        var zero = packet(10, payload: [0])
        zero[0] |= 0x20
        XCTAssertThrowsError(try MuseRTPPacket.parse(zero))
        var excess = packet(10, payload: [2])
        excess[0] |= 0x20
        XCTAssertThrowsError(try MuseRTPPacket.parse(excess))
        var noPaddingBytes = packet(200, payload: [])
        noPaddingBytes[0] |= 0x20
        XCTAssertThrowsError(try MuseRTPPacket.parse(noPaddingBytes))
        XCTAssertTrue(try MuseRTPPacket.parse(packet(10, payload: [])).payload.isEmpty)
    }
}
