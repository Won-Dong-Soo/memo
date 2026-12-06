import Foundation
import Combine

final class AppSettings: ObservableObject {
    static let shared = AppSettings()

    private let defaults = UserDefaults.standard
    private enum Keys {
        static let redirectURI = "redirectURI"
        static let linkBase = "linkBase"
        static let apiKeyAccount = "kakao-rest-api-key"
        static let clientSecretAccount = "kakao-client-secret"
    }

    @Published var redirectURI: String {
        didSet { defaults.set(redirectURI, forKey: Keys.redirectURI) }
    }

    @Published var linkBase: String {
        didSet { defaults.set(linkBase, forKey: Keys.linkBase) }
    }

    @Published private(set) var restAPIKey: String
    @Published private(set) var clientSecret: String

    init() {
        let storedRedirect = defaults.string(forKey: Keys.redirectURI)
        if let storedRedirect, storedRedirect.lowercased().hasPrefix("http") {
            redirectURI = storedRedirect
        } else {
            redirectURI = "http://127.0.0.1:8765/oauth"
        }
        linkBase = defaults.string(forKey: Keys.linkBase) ?? "https://example.com/n"
        restAPIKey = KeychainStore.read(account: Keys.apiKeyAccount) ?? ""
        clientSecret = KeychainStore.read(account: Keys.clientSecretAccount) ?? ""
    }

    var isConfigured: Bool {
        !restAPIKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    func setRestAPIKey(_ value: String) {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        restAPIKey = trimmed
        if trimmed.isEmpty {
            KeychainStore.delete(account: Keys.apiKeyAccount)
        } else {
            KeychainStore.save(trimmed, account: Keys.apiKeyAccount)
        }
    }

    func setClientSecret(_ value: String) {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        clientSecret = trimmed
        if trimmed.isEmpty {
            KeychainStore.delete(account: Keys.clientSecretAccount)
        } else {
            KeychainStore.save(trimmed, account: Keys.clientSecretAccount)
        }
    }
}
