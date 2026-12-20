import CryptoKit
import Foundation

func nonce(direction: UInt8, counter: UInt64) -> Data {
    var value = counter.bigEndian
    return Data([direction, 0, 0, 0]) + withUnsafeBytes(of: &value) { Data($0) }
}

func aad(sessionID: String, direction: UInt8, counter: UInt64) -> Data {
    let arrow = direction == 0 ? "m2d" : "d2m"
    return Data("\(PairingConstants.recordLabel)|\(sessionID)|\(arrow)|\(counter)".utf8)
}

let identity = DeviceIdentity(mac: "02:11:22:aa:bb:cc")
let device = PairingSession(identity: identity, firmwareVersion: "smoke", sdkToken: "mgst_smoke_only")
let mobilePrivate = P256.KeyAgreement.PrivateKey()
let mobileNonce = Data((0..<16).map(UInt8.init))
let hello: [String: Any] = [
    "action": "pairing_client_hello",
    "version": 5,
    "pairing_auth": "none",
    "pairing_policy": "confirm_app",
    "mobile_pub": Base64URL.encode(mobilePrivate.publicKey.x963Representation),
    "mobile_nonce": Base64URL.encode(mobileNonce)
]

let ready = try device.handleHello(hello)
let devicePublic = try P256.KeyAgreement.PublicKey(x963Representation: Base64URL.decode(ready["device_pub"]))
let deviceNonce = try Base64URL.decode(ready["device_nonce"])
let transcriptHash = try Base64URL.decode(ready["transcript_hash"])
let sessionID = ready["session_id"] as! String
let shared = try mobilePrivate.sharedSecretFromKeyAgreement(with: devicePublic).withUnsafeBytes { Data($0) }
let salt = Data(SHA256.hash(data: mobileNonce + deviceNonce + transcriptHash))
let secret = HKDFTools.derive(input: shared, salt: salt, info: Data(PairingConstants.recordLabel.utf8), count: 32)
let mobileToDevice = HKDFTools.expand(prk: secret, info: Data("mobile->device".utf8), count: 32)
let deviceToMobile = HKDFTools.expand(prk: secret, info: Data("device->mobile".utf8), count: 32)

let finishedData = try JSONSerialization.data(withJSONObject: ["action": "pairing_client_finished"])
let finishedBox = try AES.GCM.seal(
    finishedData,
    using: SymmetricKey(data: mobileToDevice),
    nonce: AES.GCM.Nonce(data: nonce(direction: 0, counter: 0)),
    authenticating: aad(sessionID: sessionID, direction: 0, counter: 0)
)
let finishedEnvelope: [String: Any] = [
    "session_id": sessionID,
    "counter": "0",
    "ciphertext": Base64URL.encode(finishedBox.ciphertext),
    "tag": Base64URL.encode(finishedBox.tag)
]

let openedFinished = try device.decrypt(finishedEnvelope)
try device.confirmClientFinished(openedFinished)
let confirmation = try device.encryptStatus("pairing_confirmed")
let confirmationBox = try AES.GCM.SealedBox(
    nonce: AES.GCM.Nonce(data: nonce(direction: 1, counter: 0)),
    ciphertext: Base64URL.decode(confirmation["ciphertext"]),
    tag: Base64URL.decode(confirmation["tag"])
)
let openedConfirmation = try AES.GCM.open(
    confirmationBox,
    using: SymmetricKey(data: deviceToMobile),
    authenticating: aad(sessionID: sessionID, direction: 1, counter: 0)
)
let status = try JSONSerialization.jsonObject(with: openedConfirmation) as! [String: Any]
precondition(status["status"] as? String == "pairing_confirmed")

let payload = Data((0..<700).map { UInt8($0 % 251) })
let frames = try BLEFraming.encode(payload, mtu: 80)
let assembler = BLEChunkAssembler()
let rebuilt = frames.compactMap(assembler.feed).last
precondition(rebuilt == payload)

print("PAIRING_V5_SMOKE_OK")
print("BLE_FRAMING_SMOKE_OK frames=\(frames.count)")


// Extension core: offline deterministic checks; no live Muse credentials or avatar mutations.
let extensionGate = MuseExtensionGate(enabled: [.replyOptions], supported: [.replyOptions, .avatarSync])
precondition(extensionGate.allows(.replyOptions) && !extensionGate.allows(.avatarSync))
precondition(!MuseExtensionGate().allows(.replyOptions))
let oldNode = try MuseNodeIdentity.resolve(mac: "02:11:22:aa:bb:cc", stored: nil, hasCredentials: true, newPrefix: true)
let newNode = try MuseNodeIdentity.resolve(mac: "02:11:22:aa:bb:cc", stored: nil, hasCredentials: false, newPrefix: true)
precondition(oldNode == "homelink-aabbcc" && newNode == "gadget-aabbcc")
let keptNode = try MuseNodeIdentity.resolve(mac: "02:11:22:aa:bb:cc", stored: oldNode, hasCredentials: false, newPrefix: true)
precondition(keptNode == oldNode)
precondition(!MuseGadgetRoute.avatar("https://example.com/api/gadget/identity/avatar?a=b"))
let avatarRef = try MuseAvatarReference(path: "/api/gadget/identity/avatar?id=1", revision: "1", etag: "\"v1\"")
precondition(avatarRef.conditionalHeaders(for: avatarRef.path)["If-None-Match"] == "\"v1\"")
precondition(avatarRef.conditionalHeaders(for: "/api/gadget/identity/avatar?id=2").isEmpty)
precondition(avatarRef.acceptsRange(etag: "\"v1\"") && !avatarRef.acceptsRange(etag: "\"v2\""))
precondition(MuseAvatarReference.retryDelay("999") == 60)
precondition(MuseAvatarReference.rendition(for: 466, sizes: [128, 512, 1024]) == 512)
let origin = URL(string: "https://example.com/a")!
let sameOrigin = URL(string: "https://example.com/b")!
let otherOrigin = URL(string: "https://other.example/b")!
precondition(MuseRedirectPolicy.allows(from: origin, to: sameOrigin, method: "POST", status: 307, hops: 0))
precondition(!MuseRedirectPolicy.allows(from: origin, to: sameOrigin, method: "POST", status: 302, hops: 0))
precondition(!MuseRedirectPolicy.allows(from: origin, to: otherOrigin, method: "GET", status: 307, hops: 0))
let profile = try MuseProxyProfile(kind: .socks5, host: "proxy.example", port: 1080)
precondition(MuseNetworkPolicy.route(isLAN: true, proxy: profile) == .directLAN)
precondition(MuseNetworkPolicy.route(isLAN: false, proxy: profile) == .proxy(profile))
let question = try MuseReplyQuestion(chatID: "chat", messageID: "msg", widget: [
    "kind": "option", "id": "widget", "state_version": 1,
    "data": ["options": ["Red", "Зелёный"]]
], fallbackTitle: "Choose")
var selectionGate = MuseReplySelectionGate(question: question)
let selection = try selectionGate.select(index: 1, chatID: "chat")
precondition(selection.label == "Зелёный")
precondition(selection.messageOrigin["option_index"] as? Int == 1)
precondition((try? selectionGate.select(index: 0, chatID: "chat")) == nil)
let nativeJSON = Data(#"{"id":"timer","title":"Timer","elements":[{"id":"clock","kind":"timer","title":"Time","value":0}]}"#.utf8)
let nativeApp = try MuseNativeApp.decode(nativeJSON)
var appSession = MuseNativeAppSession(app: nativeApp)
try appSession.update(id: "clock", value: 10)
precondition(appSession.values["clock"] == 10)
appSession.stop()
do { try appSession.update(id: "clock", value: 11); preconditionFailure() } catch MuseExtensionError.invalid {}
let owner = "gadget-owner"
var voiceOutbox = MuseVoiceOutbox(pairingID: owner)
let wav = Data("RIFF0000WAVE".utf8) + Data(repeating: 0, count: 32)
let clipID = try voiceOutbox.enqueue(chatID: "chat", wav: wav, durationSeconds: 1)
let sendingClip = try voiceOutbox.begin(id: clipID, pairingID: owner)
precondition(sendingClip.state == .sending)
precondition(voiceOutbox.recoverInterruptedSends())
precondition((try? voiceOutbox.begin(id: clipID, pairingID: owner)) == nil)
voiceOutbox.clear()
precondition(voiceOutbox.entries.isEmpty)
var registry = MuseCapabilityRegistry()
try registry.register(MuseCapabilityDescriptor(name: "motion", operations: ["read"], permission: .sensors))
precondition(registry.available(granted: []).isEmpty)
precondition(registry.available(granted: [.sensors]).count == 1)
let policy = MuseExtensionCommandPolicy(rules: ["device.health": .allow])
precondition(policy.evaluate("system.run", registered: []) == .block)
precondition(policy.evaluate("device.health", registered: ["device.health"]) == .allow)
precondition(!MuseMirrorInput.tap(x: 1.1, y: 0).valid)
print("GADGET_EXTENSION_CORE_SMOKE_OK")

// Meta Muse Gadget SDK PR #807, protocols/test-vectors/reply-text-v1.json (Apache-2.0).
let vectorData = try Data(contentsOf: URL(fileURLWithPath: "Tools/ProtocolSmoke/reply-text-v1.json"))
let vectors = try JSONSerialization.jsonObject(with: vectorData) as! [String: Any]
let scenarios = vectors["cases"] as! [[String: Any]]
precondition(scenarios.count == 17)
for scenario in scenarios {
    let timeline = MuseChatTimeline()
    _ = timeline.acknowledge(["message_id": "note"])
    var order: [String] = []
    var replies: [String: String] = [:]
    var finished = Set<String>()
    for var event in scenario["events"] as! [[String: Any]] {
        event["type"] = "event"
        for update in timeline.feed(event) {
            guard case let .reply(key, text, done) = update else { continue }
            if replies[key] == nil { order.append(key) }
            replies[key] = text
            if done { finished.insert(key) } else { finished.remove(key) }
        }
    }
    precondition(order.map { replies[$0]! } == (scenario["replies"] as! [String]) && finished == Set(order),
                 scenario["name"] as! String)
}
print("Muse public replies: \(scenarios.count) scenarios passed")

// Optional official Meta mg-subtitle-v1 fixture, kept outside the app bundle.
if let path = ProcessInfo.processInfo.environment["MUSE_SUBTITLE_VECTORS"] {
    let data = try Data(contentsOf: URL(fileURLWithPath: path))
    let root = try JSONSerialization.jsonObject(with: data) as! [String: Any]
    let splits = root["splits"] as! [[String: Any]]
    precondition(!splits.isEmpty)
    for test in splits {
        let pieces = MuseCallBand.words(test["text"] as! String, offset: test["from_offset"] as! Int,
                                        maxWordsBytes: test["max_words_bytes"] as! Int)
        let expected = test["words"] as! [[String: Any]]
        precondition(pieces.count == expected.count)
        for (part, item) in zip(pieces, expected) {
            precondition(part.0 == item["offset"] as? Int && part.1 == item["text"] as? String)
        }
    }
    print("Meta subtitle word splits: \(splits.count) scenarios passed")
}
