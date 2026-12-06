import Foundation
import AppKit
import AuthenticationServices
import Combine

enum KakaoError: LocalizedError {
    case message(String)

    var errorDescription: String? {
        switch self {
        case .message(let text): return text
        }
    }
}

struct KakaoTokens: Codable {
    var accessToken: String
    var refreshToken: String?
    var accessExpiresAt: Date
    var refreshExpiresAt: Date?
}

final class KakaoAuth: NSObject, ObservableObject, ASWebAuthenticationPresentationContextProviding {
    @Published private(set) var tokens: KakaoTokens?
    @Published private(set) var lastError: String?
    @Published private(set) var isAuthorizing = false

    private let tokenAccount = "kakao-tokens"
    private var session: ASWebAuthenticationSession?
    private weak var anchorWindow: NSWindow?

    override init() {
        super.init()
        if let raw = KeychainStore.read(account: tokenAccount),
           let data = raw.data(using: .utf8) {
            tokens = try? JSONDecoder().decode(KakaoTokens.self, from: data)
        }
    }

    var isLoggedIn: Bool { tokens != nil }

    func setAnchorWindow(_ window: NSWindow?) {
        anchorWindow = window
    }

    func report(_ message: String) {
        lastError = message
    }

    func login(settings: AppSettings) async throws {
        let key = settings.restAPIKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { throw KakaoError.message("REST API 키를 먼저 저장하세요.") }
        guard let redirect = URL(string: settings.redirectURI), let scheme = redirect.scheme else {
            throw KakaoError.message("리다이렉트 URI 형식이 올바르지 않습니다.")
        }

        var components = URLComponents(string: "https://kauth.kakao.com/oauth/authorize")
        components?.queryItems = [
            URLQueryItem(name: "client_id", value: key),
            URLQueryItem(name: "redirect_uri", value: settings.redirectURI),
            URLQueryItem(name: "response_type", value: "code"),
            URLQueryItem(name: "scope", value: "talk_message")
        ]
        guard let url = components?.url else {
            throw KakaoError.message("인가 URL을 만들지 못했습니다.")
        }

        let code = try await authorize(url: url, callbackScheme: scheme)
        try await requestToken(fields: [
            "grant_type": "authorization_code",
            "client_id": key,
            "redirect_uri": settings.redirectURI,
            "code": code
        ])
        lastError = nil
    }

    func refreshIfNeeded(settings: AppSettings) async throws -> String {
        guard let tokens else { throw KakaoError.message("카카오 로그인이 필요합니다.") }
        if tokens.accessExpiresAt.timeIntervalSinceNow > 300 {
            return tokens.accessToken
        }
        guard let refresh = tokens.refreshToken else {
            throw KakaoError.message("리프레시 토큰이 없습니다. 다시 로그인하세요.")
        }
        try await requestToken(fields: [
            "grant_type": "refresh_token",
            "client_id": settings.restAPIKey,
            "refresh_token": refresh
        ], keepingRefresh: refresh)
        guard let refreshed = self.tokens else {
            throw KakaoError.message("토큰 갱신에 실패했습니다.")
        }
        return refreshed.accessToken
    }

    func logout() {
        tokens = nil
        KeychainStore.delete(account: tokenAccount)
        session?.cancel()
        session = nil
    }

    private func authorize(url: URL, callbackScheme: String) async throws -> String {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<String, Error>) in
            isAuthorizing = true
            let session = ASWebAuthenticationSession(url: url, callbackURLScheme: callbackScheme) { [weak self] callbackURL, error in
                DispatchQueue.main.async {
                    guard let self else { return }
                    self.session = nil
                    self.isAuthorizing = false
                    if let error {
                        continuation.resume(throwing: KakaoError.message("로그인 실패: \(error.localizedDescription)"))
                        return
                    }
                    guard let callbackURL,
                          let components = URLComponents(url: callbackURL, resolvingAgainstBaseURL: false),
                          let code = components.queryItems?.first(where: { $0.name == "code" })?.value else {
                        continuation.resume(throwing: KakaoError.message("인가 코드를 받지 못했습니다."))
                        return
                    }
                    continuation.resume(returning: code)
                }
            }
            session.presentationContextProvider = self
            session.prefersEphemeralWebBrowserSession = false
            self.session = session
            if !session.start() {
                self.session = nil
                self.isAuthorizing = false
                continuation.resume(throwing: KakaoError.message("로그인 창을 열지 못했습니다. 설정 창이 화면에 있는지 확인하세요."))
            }
        }
    }

    private func requestToken(fields: [String: String], keepingRefresh: String? = nil) async throws {
        guard let url = URL(string: "https://kauth.kakao.com/oauth/token") else {
            throw KakaoError.message("토큰 URL 생성 실패")
        }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded; charset=utf-8", forHTTPHeaderField: "Content-Type")

        var components = URLComponents()
        components.queryItems = fields.map { URLQueryItem(name: $0.key, value: $0.value) }
        request.httpBody = components.percentEncodedQuery?.data(using: .utf8)

        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw KakaoError.message("토큰 응답을 받지 못했습니다.")
        }
        guard (200..<300).contains(http.statusCode) else {
            let detail = (try? JSONDecoder().decode(TokenErrorResponse.self, from: data))?.errorDescription
                ?? String(data: data, encoding: .utf8)
                ?? "HTTP \(http.statusCode)"
            throw KakaoError.message("토큰 발급 실패: \(detail)")
        }

        let decoded = try JSONDecoder().decode(TokenResponse.self, from: data)
        guard let accessToken = decoded.access_token else {
            throw KakaoError.message("액세스 토큰이 응답에 없습니다.")
        }
        let now = Date()
        let newTokens = KakaoTokens(
            accessToken: accessToken,
            refreshToken: decoded.refresh_token ?? keepingRefresh,
            accessExpiresAt: now.addingTimeInterval(TimeInterval(decoded.expires_in ?? 21600)),
            refreshExpiresAt: decoded.refresh_token_expires_in.map { now.addingTimeInterval(TimeInterval($0)) }
        )
        tokens = newTokens
        if let encoded = try? JSONEncoder().encode(newTokens),
           let raw = String(data: encoded, encoding: .utf8) {
            KeychainStore.save(raw, account: tokenAccount)
        }
    }

    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        if let anchorWindow, anchorWindow.isVisible { return anchorWindow }
        if let window = NSApp.keyWindow ?? NSApp.windows.first(where: { $0.isVisible }) { return window }
        return NSWindow()
    }
}

private struct TokenResponse: Decodable {
    let access_token: String?
    let refresh_token: String?
    let expires_in: Int?
    let refresh_token_expires_in: Int?
}

private struct TokenErrorResponse: Decodable {
    let error: String?
    let errorDescription: String?

    enum CodingKeys: String, CodingKey {
        case error
        case errorDescription = "error_description"
    }
}
