import Foundation
import Security

/// Experimental device-side FIPS 203 backend. The unmodified Meta wrapper delegates
/// encapsulation to mlkem-native; none of this is reachable from the v5 BLE session.
enum MusePortableMLKEM {
    enum Error: Swift.Error, Equatable {
        case invalidPublicKey, randomUnavailable, encapsulationFailed
    }

    struct Encapsulation {
        let ciphertext: Data
        let sharedSecret: Data
    }

    static func encapsulate(publicKey: Data) throws -> Encapsulation {
        guard publicKey.count == Int(MLKEM1024_PUBLIC_KEY_BYTES) else { throw Error.invalidPublicKey }
        var coins = Data(count: Int(MLKEM1024_COINS_BYTES))
        defer { coins.resetBytes(in: 0..<Int(MLKEM1024_COINS_BYTES)) }
        let status = coins.withUnsafeMutableBytes { bytes in
            SecRandomCopyBytes(kSecRandomDefault, bytes.count, bytes.baseAddress!)
        }
        guard status == errSecSuccess else { throw Error.randomUnavailable }
        return try encapsulate(publicKey: publicKey, coins: coins)
    }

    #if DEBUG
    // Only fixed public upstream fixtures may supply test coins.
    static func encapsulateFixture(publicKey: Data, coins: Data) throws -> Encapsulation {
        try encapsulate(publicKey: publicKey, coins: coins)
    }
    #endif

    private static func encapsulate(publicKey: Data, coins: Data) throws -> Encapsulation {
        guard publicKey.count == Int(MLKEM1024_PUBLIC_KEY_BYTES) else { throw Error.invalidPublicKey }
        guard coins.count == Int(MLKEM1024_COINS_BYTES) else { throw Error.encapsulationFailed }
        var ciphertext = Data(count: Int(MLKEM1024_CIPHERTEXT_BYTES))
        var secret = Data(count: Int(MLKEM1024_SHARED_SECRET_BYTES))
        let result = publicKey.withUnsafeBytes { pk in
            coins.withUnsafeBytes { entropy in
                ciphertext.withUnsafeMutableBytes { ct in
                    secret.withUnsafeMutableBytes { ss in
                        mlkem1024_encaps(
                            ct.bindMemory(to: UInt8.self).baseAddress!,
                            ss.bindMemory(to: UInt8.self).baseAddress!,
                            pk.bindMemory(to: UInt8.self).baseAddress!,
                            entropy.bindMemory(to: UInt8.self).baseAddress!
                        )
                    }
                }
            }
        }
        // The vendor wrapper clears both outputs on all errors.
        guard result == MLKEM1024_OK else {
            throw result == MLKEM1024_ERR_INVALID_PUBLIC_KEY ? Error.invalidPublicKey : Error.encapsulationFailed
        }
        return Encapsulation(ciphertext: ciphertext, sharedSecret: secret)
    }
}
