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


// The official upstream fixture contains synthetic P-256 keys, not credentials.
// Read it in-place from the pinned SDK (CI checks out submodules recursively).
let sdkRoot = ProcessInfo.processInfo.environment["PAL_SMOKE_SDK_ROOT"] ?? "Vendor/muse-gadget-sdk"
let v5FixtureURL = URL(fileURLWithPath: sdkRoot).appendingPathComponent("esp32/tests/vectors/link_pairing_v5.json")
let v5Fixture = try JSONSerialization.jsonObject(with: Data(contentsOf: v5FixtureURL)) as! [String: Any]
let v5Vectors = v5Fixture["vectors"] as! [[String: Any]]
func bytesFromHex(_ input: String) -> Data {
    precondition(input.count % 2 == 0)
    return Data(stride(from: 0, to: input.count, by: 2).map { offset in
        let start = input.index(input.startIndex, offsetBy: offset)
        let end = input.index(start, offsetBy: 2)
        return UInt8(input[start..<end], radix: 16)!
    })
}
func reject(_ label: String, _ body: () throws -> Void) {
    do { try body() } catch { return }
    preconditionFailure("Expected rejection: \(label)")
}
precondition(!v5Vectors.isEmpty)
for vector in v5Vectors {
    func field(_ name: String) -> String { vector[name] as! String }
    let mobile = try P256.KeyAgreement.PrivateKey(rawRepresentation: bytesFromHex(field("mobile_private_scalar_hex")))
    let peer = try P256.KeyAgreement.PrivateKey(rawRepresentation: bytesFromHex(field("device_private_scalar_hex")))
    precondition(Base64URL.encode(mobile.publicKey.x963Representation) == field("mobile_pub"))
    precondition(Base64URL.encode(peer.publicKey.x963Representation) == field("device_pub"))
    let shared = try mobile.sharedSecretFromKeyAgreement(with: peer.publicKey).withUnsafeBytes { Data($0) }
    precondition(shared == bytesFromHex(field("ecdh_secret_hex")))
    let transcriptHash = Data(SHA256.hash(data: Data(field("transcript").utf8)))
    precondition(Base64URL.encode(transcriptHash) == field("transcript_hash"))
    let salt = SHA256.hash(data: try Base64URL.decode(field("mobile_nonce")) + Base64URL.decode(field("device_nonce")) + transcriptHash)
    let secret = HKDFTools.derive(input: shared, salt: Data(salt), info: Data(PairingConstants.recordLabel.utf8), count: 32)
    precondition(secret == bytesFromHex(field("session_secret_hex")))
    let tx = HKDFTools.expand(prk: secret, info: Data("mobile->device".utf8), count: 32)
    precondition(tx == bytesFromHex(field("mobile_tx_key_hex")))
    precondition(HKDFTools.expand(prk: secret, info: Data("device->mobile".utf8), count: 32) == bytesFromHex(field("mobile_rx_key_hex")))
    let sid = Base64URL.encode(Data(SHA256.hash(data: PairingConstants.sessionIDLabel + transcriptHash + shared)).prefix(16))
    precondition(sid == field("session_id"))
    let recordAAD = aad(sessionID: sid, direction: 0, counter: 0)
    precondition(recordAAD == Data(field("client_finished_aad").utf8))
    let record = try AES.GCM.seal(Data(field("client_finished_plaintext").utf8), using: SymmetricKey(data: tx), nonce: AES.GCM.Nonce(data: nonce(direction: 0, counter: 0)), authenticating: recordAAD)
    precondition(Base64URL.encode(record.ciphertext) == field("client_finished_ciphertext"))
    precondition(Base64URL.encode(record.tag) == field("client_finished_tag"))
}
print("OFFICIAL_PAIRING_V5_VECTORS_OK cases=\(v5Vectors.count) (cryptographic primitives; community confirm_app verified separately)")

// Actual production session refuses replays and drops a bad session.
reject("replayed finished record") { _ = try device.decrypt(finishedEnvelope) }
precondition(device.state == .idle)
let nextReady = try device.handleHello(hello)
var malformedEnvelope = finishedEnvelope
malformedEnvelope["session_id"] = nextReady["session_id"]
malformedEnvelope["ciphertext"] = "!"
reject("invalid ciphertext encoding") { _ = try device.decrypt(malformedEnvelope) }
precondition(device.state == .idle)
reject("unsupported pairing authentication") {
    var invalidHello = hello
    invalidHello["pairing_auth"] = "fleet_ecdsa_p256_v1"
    _ = try device.handleHello(invalidHello)
}

// Actual wire decoders must reject corrupt lengths/varints without trapping.
for (name, hex) in [
    ("truncated field", "22"),
    ("oversized length", "22ffffffffffffffff7f"),
    ("length larger than Int", "2280808080808080808001"),
    ("invalid varint", "08ffffffffffffffffffff02"),
    ("zero chunk total", "1800"),
    ("index outside total", "10021802"),
    ("unsupported wire type", "0b")
] {
    reject(name) { _ = try MuseNoiseWire.decodeNoiseFrame(bytesFromHex(hex)) }
}
reject("response status conversion overflow") {
    _ = try MuseNoiseWire.decodeServiceFrame(bytesFromHex("0a0d1a0b08ffffffffffffffffff01"))
}
let frameDecoder = MuseNoiseFrameDecoder()
let packet1 = bytesFromHex("08071000180222026162")
let packet2 = bytesFromHex("08071001180222026364")
let partial = try frameDecoder.decode(packet2)
precondition(partial == nil)
let complete = try frameDecoder.decode(packet1)
precondition(complete == Data("abcd".utf8))
let duplicateDecoder = MuseNoiseFrameDecoder()
_ = try duplicateDecoder.decode(packet1)
reject("duplicate fragment") { _ = try duplicateDecoder.decode(packet1) }

let receiveCipher = MuseNoiseCipherState()
try receiveCipher.initializeKey(Data(0..<32))
let decodedHello = try receiveCipher.decrypt(ad: Data("ad".utf8), ciphertext: bytesFromHex("66d9d9b2da11bae424ce671b6e7ef04a4d98656a32"))
precondition(decodedHello == Data("hello".utf8))
let decodedEmpty = try receiveCipher.decrypt(ad: Data(), ciphertext: bytesFromHex("367ef8288831557408e102950a16e26a"))
precondition(decodedEmpty.isEmpty)
reject("replayed Noise record") { _ = try receiveCipher.decrypt(ad: Data("ad".utf8), ciphertext: bytesFromHex("66d9d9b2da11bae424ce671b6e7ef04a4d98656a32")) }
// BLE-framing format belongs to the JSON pairing transport, not upstream mg-framed-v1.
let recoveryAssembler = BLEChunkAssembler()
precondition(recoveryAssembler.feed(Data([BLEFraming.magic, 0, 0])) == nil)
precondition(recoveryAssembler.feed(Data([BLEFraming.magic, 1, 2, 9])) == nil)
precondition(recoveryAssembler.feed(Data([BLEFraming.magic, 0, 2, 1])) == nil)
precondition(recoveryAssembler.feed(Data([BLEFraming.magic, 1, 3, 2])) == nil)
precondition(recoveryAssembler.feed(Data([BLEFraming.magic, 0, 1, 3])) == Data([3]))
let oversizeAssembler = BLEChunkAssembler()
precondition(oversizeAssembler.feed(Data([BLEFraming.magic, 0, 1]) + Data(repeating: 0, count: BLEFraming.maxMessageBytes + 1)) == nil)
precondition(oversizeAssembler.feed(Data([BLEFraming.magic, 0, 1, 4])) == Data([4]))
print("PAIRING_AND_NOISE_NEGATIVE_VECTORS_OK")

// Upstream PR #944: bound the packet count before fragmentation, and keep
// the smallest legal MTU and the exact supported message boundary working.
for mtu in [4, 5, 6] {
    reject("BLE MTU \(mtu) without payload room") { _ = try BLEFraming.encode(Data([1]), mtu: mtu) }
}
let minimalPackets = try BLEFraming.encode(Data([1, 2, 3]), mtu: 7)
precondition(minimalPackets == [Data([0xfe, 0, 3, 1]), Data([0xfe, 1, 3, 2]), Data([0xfe, 2, 3, 3])])
let exactChunkLimit = try BLEFraming.encode(Data(repeating: 1, count: 255), mtu: 7)
precondition(exactChunkLimit.count == 255)
reject("BLE chunk count above protocol maximum") { _ = try BLEFraming.encode(Data(repeating: 1, count: 256), mtu: 7) }
let exactByteLimit = Data(repeating: 0xa5, count: BLEFraming.maxMessageBytes)
let byteLimitPackets = try BLEFraming.encode(exactByteLimit, mtu: 163)
let byteLimitAssembler = BLEChunkAssembler()
precondition(byteLimitPackets.compactMap(byteLimitAssembler.feed) == [exactByteLimit])
reject("BLE message beyond receiver limit") { _ = try BLEFraming.encode(exactByteLimit + Data([0]), mtu: 163) }
let slicedPayload = Data([0, 1, 2, 3, 4]).dropFirst(2)
let slicedPackets = try BLEFraming.encode(slicedPayload, mtu: 7)
let slicedAssembler = BLEChunkAssembler()
precondition(slicedPackets.compactMap(slicedAssembler.feed) == [Data([2, 3, 4])])
print("BLE_BOUNDARY_VECTORS_OK")

// Upstream PR #938: replayed pending user rows cannot crowd out new rows
// and assistant deltas before the response to /chat/stream arrives.
func queuedChatEvent(_ name: String, _ payload: [String: Any]) -> [String: Any] {
    ["type": "event", "event": name, "payload": payload]
}
let replayTimeline = MuseChatTimeline()
replayTimeline.setActiveSession("current")
replayTimeline.expectRequest()
for seq in 0..<70 {
    var event = queuedChatEvent("message.user", ["message_id": "phone", "session_id": "current", "text": "same words"])
    event["seq"] = seq
    precondition(replayTimeline.feed(event).isEmpty)
}
precondition(replayTimeline.feed(queuedChatEvent("message.user", ["message_id": "web", "session_id": "current", "text": "same words"])).isEmpty)
precondition(replayTimeline.feed(queuedChatEvent("message.user", ["message_id": "phone", "session_id": "current", "text": "corrected"])).isEmpty)
precondition(replayTimeline.feed(queuedChatEvent("message.user", ["message_id": "phone", "session_id": "current"])).isEmpty)
let replyDelta = queuedChatEvent("delta.text_append", ["message_id": "r1", "reply_to_message_id": "local", "session_id": "current", "text": "ha"])
precondition(replayTimeline.feed(replyDelta).isEmpty)
precondition(replayTimeline.feed(replyDelta).isEmpty)
let replayResults = replayTimeline.acknowledge(["result": ["message_id": "local", "session_id": "current"]])
precondition(replayResults.contains(.userMessage(messageID: "phone", text: "corrected")))
precondition(replayResults.contains(.userMessage(messageID: "web", text: "same words")))
precondition(replayResults.contains(.reply(messageID: "r1", text: "haha", done: false)))
let capacityTimeline = MuseChatTimeline()
capacityTimeline.expectRequest()
for index in 0..<64 {
    precondition(capacityTimeline.feed(queuedChatEvent("message.user", ["message_id": "remote-\(index)", "text": "same"])).isEmpty)
}
precondition(capacityTimeline.feed(queuedChatEvent("message.user", ["message_id": "remote-0", "text": "updated"])).isEmpty)
let capacityResults = capacityTimeline.acknowledge(["message_id": "local"])
precondition(capacityResults.count == 64)
precondition(capacityResults.first == .userMessage(messageID: "remote-0", text: "updated"))
let scopedTimeline = MuseChatTimeline()
scopedTimeline.expectRequest()
precondition(scopedTimeline.feed(queuedChatEvent("message.user", ["message_id": "same-id", "session_id": "local", "text": "ours"])).isEmpty)
precondition(scopedTimeline.feed(queuedChatEvent("message.user", ["message_id": "same-id", "session_id": "foreign", "text": "not ours"])).isEmpty)
let scopedResults = scopedTimeline.acknowledge(["message_id": "local-request", "session_id": "local"])
precondition(scopedResults == [.userMessage(messageID: "same-id", text: "ours")])
print("CHAT_HELD_REPLAY_VECTORS_OK")


// Scope: mg-token-proof-v1, mg-session-v1, mg-session-seal-v1, mg-framed-v1 and
// mg-update-v2 describe the binary BLE mgcommands session, not Pal Again's JSON
// pairing/Noise service transport. Do not count reference-only executions of
// those fixtures as conformance of Pal Again or as proof that SMP updates work.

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
