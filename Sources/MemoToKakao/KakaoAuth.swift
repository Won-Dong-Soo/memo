import Foundation
import AppKit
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

@MainActor
final class KakaoAuth: ObservableObject {
    @Published private(set) var tokens: KakaoTokens?
    @Published private(set) var lastError: String?
    @Published private(set) var isAuthorizing = false

    private let tokenAccount = "kakao-tokens"
    private var server: LoopbackRedirectServer?
    private var refreshTask: Task<String, Error>?
    private var refreshGeneration = 0

    init() {
        if let raw = KeychainStore.read(account: tokenAccount),
           let data = raw.data(using: .utf8) {
            tokens = try? JSONDecoder().decode(KakaoTokens.self, from: data)
        }
    }

    var isLoggedIn: Bool { tokens != nil }

    func report(_ message: String) {
        lastError = message
    }

    func login(settings: AppSettings, requestTalkScope: Bool = false) async throws {
        let key = settings.restAPIKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { throw KakaoError.message(L10n.t("REST API 키를 먼저 저장하세요.", "Save the REST API key first.")) }

        guard let redirectURL = URL(string: settings.redirectURI),
              let scheme = redirectURL.scheme?.lowercased(),
              scheme == "http" || scheme == "https" else {
            throw KakaoError.message(L10n.t(
                "리다이렉트 URI는 http:// 또는 https:// 주소여야 합니다. 카카오는 커스텀 스킴을 허용하지 않습니다. 예: http://127.0.0.1:8765/oauth",
                "The redirect URI must start with http:// or https://. Kakao does not allow custom schemes, e.g. http://127.0.0.1:8765/oauth"
            ))
        }
        guard let host = redirectURL.host, host == "127.0.0.1" || host == "localhost" else {
            throw KakaoError.message(L10n.t(
                "데스크톱 앱은 로컬 콜백을 사용해야 합니다. 리다이렉트 URI를 http://127.0.0.1:8765/oauth 로 바꾸세요.",
                "Desktop apps need a loopback callback. Set the redirect URI to http://127.0.0.1:8765/oauth"
            ))
        }
        guard let port = redirectURL.port, let port16 = UInt16(exactly: port) else {
            throw KakaoError.message(L10n.t(
                "리다이렉트 URI에 포트가 필요합니다. 예: http://127.0.0.1:8765/oauth",
                "The redirect URI needs a port, e.g. http://127.0.0.1:8765/oauth"
            ))
        }

        let server = try LoopbackRedirectServer(
            port: port16,
            path: redirectURL.path.isEmpty ? "/" : redirectURL.path
        )
        self.server = server
        defer { self.server = nil }

        // scope를 지정하지 않으면 콘솔 [카카오 로그인] > [동의항목] 설정을 그대로 사용합니다.
        // requestTalkScope는 이미 연결된 사용자에게 메시지 전송 권한을 추가 동의받을 때만 사용합니다.
        var queryItems = [
            URLQueryItem(name: "client_id", value: key),
            URLQueryItem(name: "redirect_uri", value: settings.redirectURI),
            URLQueryItem(name: "response_type", value: "code")
        ]
        if requestTalkScope {
            queryItems.append(URLQueryItem(name: "scope", value: "talk_message"))
        }
        var components = URLComponents(string: "https://kauth.kakao.com/oauth/authorize")
        components?.queryItems = queryItems
        guard let url = components?.url else {
            throw KakaoError.message(L10n.t("인가 URL을 만들지 못했습니다.", "Could not build the authorization URL."))
        }

        isAuthorizing = true
        defer { isAuthorizing = false }

        guard NSWorkspace.shared.open(url) else {
            throw KakaoError.message(L10n.t("브라우저를 열지 못했습니다.", "Could not open the browser."))
        }

        let code = try await server.start()
        try await requestToken(
            fields: [
                "grant_type": "authorization_code",
                "client_id": key,
                "redirect_uri": settings.redirectURI,
                "code": code
            ],
            settings: settings
        )
        refreshTask = nil
        lastError = nil
    }

    func refreshIfNeeded(settings: AppSettings) async throws -> String {
        guard let tokens else { throw KakaoError.message(L10n.t("카카오 로그인이 필요합니다.", "Kakao sign-in is required.")) }
        if tokens.accessExpiresAt.timeIntervalSinceNow > 300 {
            return tokens.accessToken
        }
        return try await refresh(settings: settings)
    }

    /// 강제 갱신을 포함한 단일 비행(single-flight) 갱신. 동시에 여러 노트가 만료를 만나도 요청은 한 번만 나갑니다.
    func refresh(settings: AppSettings) async throws -> String {
        guard let tokens else { throw KakaoError.message(L10n.t("카카오 로그인이 필요합니다.", "Kakao sign-in is required.")) }
        if let task = refreshTask {
            return try await task.value
        }
        guard let refreshToken = tokens.refreshToken else {
            throw KakaoError.message(L10n.t("리프레시 토큰이 없습니다. 다시 로그인하세요.", "No refresh token. Sign in again."))
        }

        refreshGeneration += 1
        let generation = refreshGeneration
        let task = Task { [weak self] () throws -> String in
            guard let self else {
                throw KakaoError.message(L10n.t("인증 객체가 해제되었습니다.", "The auth object was released."))
            }
            try await self.requestToken(
                fields: [
                    "grant_type": "refresh_token",
                    "client_id": settings.restAPIKey,
                    "refresh_token": refreshToken
                ],
                keepingRefresh: refreshToken,
                settings: settings
            )
            guard let refreshed = self.tokens else {
                throw KakaoError.message(L10n.t("토큰 갱신에 실패했습니다.", "Token refresh failed."))
            }
            return refreshed.accessToken
        }
        refreshTask = task
        defer {
            if refreshGeneration == generation {
                refreshTask = nil
            }
        }
        return try await task.value
    }

    func logout() {
        server?.cancel()
        server = nil
        refreshTask?.cancel()
        refreshTask = nil
        refreshGeneration += 1
        tokens = nil
        KeychainStore.delete(account: tokenAccount)
    }

    private func requestToken(
        fields: [String: String],
        keepingRefresh: String? = nil,
        settings: AppSettings
    ) async throws {
        guard let url = URL(string: "https://kauth.kakao.com/oauth/token") else {
            throw KakaoError.message(L10n.t("토큰 URL 생성 실패", "Could not build the token URL."))
        }

        var allFields = fields
        let secret = settings.clientSecret.trimmingCharacters(in: .whitespacesAndNewlines)
        if !secret.isEmpty {
            allFields["client_secret"] = secret
        }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded; charset=utf-8", forHTTPHeaderField: "Content-Type")

        var components = URLComponents()
        components.queryItems = allFields.map { URLQueryItem(name: $0.key, value: $0.value) }
        request.httpBody = components.percentEncodedQuery?.data(using: .utf8)

        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw KakaoError.message(L10n.t("토큰 응답을 받지 못했습니다.", "No token response received."))
        }
        guard (200..<300).contains(http.statusCode) else {
            let detail = (try? JSONDecoder().decode(TokenErrorResponse.self, from: data))?.errorDescription
                ?? String(data: data, encoding: .utf8)
                ?? "HTTP \(http.statusCode)"
            throw KakaoError.message(L10n.t("토큰 발급 실패: \(detail)", "Token request failed: \(detail)"))
        }

        let decoded = try JSONDecoder().decode(TokenResponse.self, from: data)
        guard let accessToken = decoded.access_token else {
            throw KakaoError.message(L10n.t("액세스 토큰이 응답에 없습니다.", "The response did not include an access token."))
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
