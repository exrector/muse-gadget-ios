import Foundation
import Security

@main
struct MacStartupCredentialTests {
    static func main() throws {
        let existing = DeviceCredentials(accessToken: "fixture-access", refreshToken: "fixture-refresh",
                                         username: "fixture", apiURL: "", apiURLV2: "", noiseHost: "",
                                         savedAt: Date(timeIntervalSince1970: 0))
        let identity = DeviceIdentity(mac: "02:11:22:33:44:55")
        // Every unreadable record must stop startup before either resolver can write.
        for deniedRead in 0..<4 {
            var resolvers = 0
            var reads = 0
            func read<T>(_ value: T) throws -> T {
                defer { reads += 1 }
                if reads == deniedRead { throw CredentialStoreError.keychain(errSecAuthFailed) }
                return value
            }
            do {
                _ = try MacCredentialStartup.prepare(
                    readCredentials: { try read(existing) },
                    readSDKToken: { try read("fixture-token") },
                    readIdentityData: { try read(Data([1])) },
                    readChatID: { try read("fixture-chat") },
                    resolveIdentity: { _, _ in resolvers += 1; return identity },
                    resolveChatID: { _ in resolvers += 1; return "different" }
                )
                fatalError("Denied Keychain read was accepted")
            } catch CredentialStoreError.keychain(let status) {
                precondition(status == errSecAuthFailed)
                precondition(resolvers == 0)
                precondition(reads == deniedRead + 1)
            }
        }

        let restored = try MacCredentialStartup.prepare(
            readCredentials: { existing }, readSDKToken: { "fixture-token" },
            readIdentityData: { Data([1]) }, readChatID: { "fixture-chat" },
            resolveIdentity: { data, allowCreate in
                precondition(data == Data([1]) && !allowCreate)
                return identity
            },
            resolveChatID: { $0! }
        )
        precondition(restored.credentials == existing && restored.identity == identity)
        precondition(restored.chatID == "fixture-chat")

        do {
            _ = try MacCredentialStartup.prepare(
                readCredentials: { existing }, readSDKToken: { nil },
                readIdentityData: { nil }, readChatID: { nil },
                resolveIdentity: { _, allowCreate in precondition(!allowCreate); return nil },
                resolveChatID: { _ in fatalError("Existing pairing must not acquire new chat before identity restoration") }
            )
            fatalError("Existing pairing accepted without identity")
        } catch MacCredentialStartup.StartupError.missingIdentityForExistingPairing { }

        let fresh = try MacCredentialStartup.prepare(
            readCredentials: { nil }, readSDKToken: { nil },
            readIdentityData: { nil }, readChatID: { nil },
            resolveIdentity: { _, allowCreate in precondition(allowCreate); return identity },
            resolveChatID: { id in precondition(id == nil); return "new-fixture-chat" }
        )
        precondition(fresh.credentials == nil && fresh.chatID == "new-fixture-chat")
        print("PASS: 4 denied reads, restored identity/credentials, missing paired identity, fresh installation")
    }
}
