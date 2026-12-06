import Foundation
import Combine

final class AppSettings: ObservableObject {
    static let shared = AppSettings()
    static let defaultChainDelay = 1.5
    static let chainDelayRange = 0.5...3.0
    static let defaultUndoGateDuration = 0.6
    static let undoGateRange = 0.3...2.0
    static let defaultLinkBase = "http://127.0.0.1:8766/note"
    static let viewerPort: UInt16 = 8766

    private let defaults = UserDefaults.standard
    private enum Keys {
        static let redirectURI = "redirectURI"
        static let linkBase = "linkBase"
        static let apiKeyAccount = "kakao-rest-api-key"
        static let clientSecretAccount = "kakao-client-secret"
        static let contextSniffer = "contextSnifferEnabled"
        static let weeklyEcho = "weeklyEchoEnabled"
        static let captureRhythm = "captureRhythmEnabled"
        static let caretAnchoring = "caretAnchoringEnabled"
        static let kakaoAutomation = "kakaoAutomationEnabled"
        static let chainDelay = "chainDelay"
        static let undoGateDuration = "undoGateDuration"
        static let vaultSilentSend = "vaultSilentSend"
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

    /// ⑬ 메뉴바 캡처 리듬 표시 (기본 ON)
    @Published var captureRhythmEnabled: Bool {
        didSet { defaults.set(captureRhythmEnabled, forKey: Keys.captureRhythm) }
    }

    /// ② 커서 앵커드 패널 (기본 ON, 권한 없으면 자동 폴백)
    @Published var caretAnchoringEnabled: Bool {
        didSet { defaults.set(caretAnchoringEnabled, forKey: Keys.caretAnchoring) }
    }

    /// ③ Tier 1 AX 자동 입력 (실험적, 기본 OFF)
    @Published var kakaoAutomationEnabled: Bool {
        didSet { defaults.set(kakaoAutomationEnabled, forKey: Keys.kakaoAutomation) }
    }

    /// 더블 프레스로 메모를 이어 쓰는 판정 시간 (초, 기본 1.5)
    @Published var chainDelay: Double {
        didSet { defaults.set(chainDelay, forKey: Keys.chainDelay) }
    }

    /// 엔터 후 전송을 취소할 수 있는 언두 게이트 길이 (초, 기본 0.6)
    @Published var undoGateDuration: Double {
        didSet { defaults.set(undoGateDuration, forKey: Keys.undoGateDuration) }
    }

    /// 볼트 메모를 카톡에 아무 흔적도 남기지 않을지 여부 (기본 OFF: "🔒 볼트에 저장됨"만 전송)
    @Published var vaultSilentSend: Bool {
        didSet { defaults.set(vaultSilentSend, forKey: Keys.vaultSilentSend) }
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
        linkBase = Self.normalizedLinkBase(defaults.string(forKey: Keys.linkBase) ?? Self.defaultLinkBase)
        language = L10n.language
        contextSnifferEnabled = defaults.bool(forKey: Keys.contextSniffer)
        weeklyEchoEnabled = defaults.bool(forKey: Keys.weeklyEcho)
        captureRhythmEnabled = defaults.object(forKey: Keys.captureRhythm) as? Bool ?? true
        caretAnchoringEnabled = defaults.object(forKey: Keys.caretAnchoring) as? Bool ?? true
        kakaoAutomationEnabled = defaults.bool(forKey: Keys.kakaoAutomation)
        vaultSilentSend = defaults.bool(forKey: Keys.vaultSilentSend)
        let storedDelay = defaults.object(forKey: Keys.chainDelay) as? Double ?? Self.defaultChainDelay
        if storedDelay.isFinite {
            chainDelay = min(max(storedDelay, Self.chainDelayRange.lowerBound), Self.chainDelayRange.upperBound)
        } else {
            chainDelay = Self.defaultChainDelay
        }
        let storedGate = defaults.object(forKey: Keys.undoGateDuration) as? Double ?? Self.defaultUndoGateDuration
        if storedGate.isFinite {
            undoGateDuration = min(max(storedGate, Self.undoGateRange.lowerBound), Self.undoGateRange.upperBound)
        } else {
            undoGateDuration = Self.defaultUndoGateDuration
        }
        restAPIKey = KeychainStore.read(account: Keys.apiKeyAccount) ?? ""
        clientSecret = KeychainStore.read(account: Keys.clientSecretAccount) ?? ""
    }

    var isConfigured: Bool {
        !restAPIKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// 예전 기본값(example.com)은 죽은 링크였으므로 내장 노트 뷰어 주소로 옮깁니다.
    static func normalizedLinkBase(_ value: String) -> String {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return defaultLinkBase }
        if let url = URL(string: trimmed),
           url.host?.lowercased() == "example.com" {
            return defaultLinkBase
        }
        return trimmed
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
