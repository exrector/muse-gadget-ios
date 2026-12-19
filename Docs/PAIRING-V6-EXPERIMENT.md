# Pairing v6 compatibility experiment

**Not enabled.** The app still advertises v5, uses the existing v5 BLE session and retains existing pairings. No pairing migration or fallback protocol selection is added.

Reference: [Meta SDK experimental Linux branch, commit 9b17187](https://github.com/meta/muse-gadget-sdk/commit/9b171873b8a52e84adb5e840e790e82e8b7c9c29), including its public synthetic `linux/tests/vectors/link_pairing_v6.json`.

The isolated `PairingV6Codec` covers community `confirm_app` transcript hashing (SHA-384), P-384 public-key validation and the hybrid HKDF-SHA384 key schedule. The Apple test uses the upstream community-app vector and synthetic P-384 private scalar. In Debug, it obtains the ML-KEM ciphertext and shared secret from the portable backend and checks both byte-for-byte before deriving the session keys. Keys and randomness in the fixture are public test data, never used to pair a device. This is not a live BLE pairing test.

Portable ML-KEM: the SDK’s ESP32 branch vendors an unmodified mlkem-native 2.1.0 C subset and a device-side encapsulation wrapper. Pal Again uses the same source under `Vendor/mlkem-native-v6`, retaining the original licensing and provenance. The production-shaped adapter sources fresh coins from `SecRandomCopyBytes`, rejects malformed public keys, and has no live pairing caller. The C backend avoids imposing CryptoKit’s iOS 26 requirement on iOS 15 devices. The shared macOS target builds the same adapter with its existing deployment minimum.

Remaining prerequisites before offering v6:

- Optionally compare the native CryptoKit backend on a suitable SDK against the same vectors before offering it. Keep it availability-gated; don't make iOS 26 a new app minimum.
- Verify a genuine Muse mobile client that negotiates v6 and community app confirmation, BLE chunking of the larger hello/reply, authenticated records, replay/rejection and state-reset behavior. Do not advertise v6 before this end-to-end check.
- Keep iOS 15+ and macOS 12+ support and never force existing devices to re-pair.

Apple API reference: [MLKEM1024.PublicKey](https://developer.apple.com/documentation/cryptokit/mlkem1024/publickey).
