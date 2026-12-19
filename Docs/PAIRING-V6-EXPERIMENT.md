# Pairing v6 compatibility experiment

**Not enabled.** The app still advertises v5, uses the existing v5 BLE session and retains existing pairings. No pairing migration or fallback protocol selection is added.

Reference: [Meta SDK experimental Linux branch, commit 9b17187](https://github.com/meta/muse-gadget-sdk/commit/9b171873b8a52e84adb5e840e790e82e8b7c9c29), including its public synthetic `linux/tests/vectors/link_pairing_v6.json`.

The isolated `PairingV6Codec` covers community `confirm_app` transcript hashing (SHA-384), P-384 public-key validation and the hybrid HKDF-SHA384 key schedule. The test uses the upstream community-app vector and its synthetic P-384 private scalar and ML-KEM shared secret. It does not claim to test ML-KEM encapsulation or a live BLE pairing.

Remaining prerequisites before offering v6:

- The current GitHub runner uses Xcode 16.4 / iOS 18.5 SDK; Apple CryptoKit's ML-KEM-1024 API requires the newer SDK/runtime. Do not build a substitute cryptographic implementation or make iOS 26 a new app minimum.
- Verify native ML-KEM-1024 encapsulation, including malformed-key rejection and cross-implementation vectors, on a suitable SDK. Keep it availability-gated, separate from v5.
- Verify a genuine Muse mobile client that negotiates v6 and community app confirmation, BLE chunking of the larger hello/reply, authenticated records, replay/rejection and state-reset behavior. Do not advertise v6 before this end-to-end check.
- Keep iOS 15+ and macOS 12+ support and never force existing devices to re-pair.

Apple API reference: [MLKEM1024.PublicKey](https://developer.apple.com/documentation/cryptokit/mlkem1024/publickey).
