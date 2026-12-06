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
        static let contextSniffer = "contextSnifferEnabled"
        static let weeklyEcho = "weeklyEchoEnabled"
        static let caretAnchoring = "caretAnchoringEnabled"
        static let kakaoAutomation = "kakaoAutomationEnabled"
    }

    @Published var redirectURI: String {
        didSet { defaults.set(redirectURI, forKey: Keys.redirectURI) }
    }

    @Published var linkBase: String {
        didSet { defaults.set(linkBase, forKey: Keys.linkBase) }
    }

    /// 표시 언어 (시스템/한국어/English)
    @Published var language: AppLanguage {
        didSet { L10n.language = language }
    }

    /// ⑨ 컨텍스트 스니퍼 (기본 OFF)
    @Published var contextSnifferEnabled: Bool {
        didSet { defaults.set(contextSnifferEnabled, forKey: Keys.contextSniffer) }
    }

    /// ⑫ 위클리 에코 (기본 OFF)
    @Published var weeklyEchoEnabled: Bool {
        didSet {
            defaults.set(weeklyEchoEnabled, forKey: Keys.weeklyEcho)
            if weeklyEchoEnabled {
                defaults.set(Date(), forKey: WeeklyEchoKeys.enabledAt)
            }
        }
    }

    /// ② 커서 앵커드 패널 (기본 ON, 권한 없으면 자동 폴백)
    @Published var caretAnchoringEnabled: Bool {
        didSet { defaults.set(caretAnchoringEnabled, forKey: Keys.caretAnchoring) }
    }

    /// ③ Tier 1 AX 자동 입력 (실험적, 기본 OFF)
    @Published var kakaoAutomationEnabled: Bool {
        didSet { defaults.set(kakaoAutomationEnabled, forKey: Keys.kakaoAutomation) }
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
        language = L10n.language
        contextSnifferEnabled = defaults.bool(forKey: Keys.contextSniffer)
        weeklyEchoEnabled = defaults.bool(forKey: Keys.weeklyEcho)
        caretAnchoringEnabled = defaults.object(forKey: Keys.caretAnchoring) as? Bool ?? true
        kakaoAutomationEnabled = defaults.bool(forKey: Keys.kakaoAutomation)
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
