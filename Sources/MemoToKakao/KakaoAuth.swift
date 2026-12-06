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

final class KakaoAuth: ObservableObject {
    @Published private(set) var tokens: KakaoTokens?
    @Published private(set) var lastError: String?
    @Published private(set) var isAuthorizing = false

    private let tokenAccount = "kakao-tokens"
    private var server: LoopbackRedirectServer?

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
        guard !key.isEmpty else { throw KakaoError.message("REST API 키를 먼저 저장하세요.") }

        guard let redirectURL = URL(string: settings.redirectURI),
              let scheme = redirectURL.scheme?.lowercased(),
              scheme == "http" || scheme == "https" else {
            throw KakaoError.message("리다이렉트 URI는 http:// 또는 https:// 주소여야 합니다. 카카오는 커스텀 스킴을 허용하지 않습니다. 예: http://127.0.0.1:8765/oauth")
        }
        guard let host = redirectURL.host, host == "127.0.0.1" || host == "localhost" else {
            throw KakaoError.message("데스크톱 앱은 로컬 콜백을 사용해야 합니다. 리다이렉트 URI를 http://127.0.0.1:8765/oauth 로 바꾸세요.")
        }
        guard let port = redirectURL.port, let port16 = UInt16(exactly: port) else {
            throw KakaoError.message("리다이렉트 URI에 포트가 필요합니다. 예: http://127.0.0.1:8765/oauth")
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
            throw KakaoError.message("인가 URL을 만들지 못했습니다.")
        }

        isAuthorizing = true
        defer { isAuthorizing = false }

        guard NSWorkspace.shared.open(url) else {
            throw KakaoError.message("브라우저를 열지 못했습니다.")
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
        try await requestToken(
            fields: [
                "grant_type": "refresh_token",
                "client_id": settings.restAPIKey,
                "refresh_token": refresh
            ],
            keepingRefresh: refresh,
            settings: settings
        )
        guard let refreshed = self.tokens else {
            throw KakaoError.message("토큰 갱신에 실패했습니다.")
        }
        return refreshed.accessToken
    }

    func logout() {
        server?.cancel()
        server = nil
        tokens = nil
        KeychainStore.delete(account: tokenAccount)
    }

    private func requestToken(
        fields: [String: String],
        keepingRefresh: String? = nil,
        settings: AppSettings
    ) async throws {
        guard let url = URL(string: "https://kauth.kakao.com/oauth/token") else {
            throw KakaoError.message("토큰 URL 생성 실패")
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
