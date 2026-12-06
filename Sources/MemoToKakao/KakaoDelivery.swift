import Foundation

struct DeliveryReceipt {
    let tier: String
    let externalID: String?
}

enum KakaoSendError: LocalizedError {
    case unauthorized(String)
    case failed(String)

    var errorDescription: String? {
        switch self {
        case .unauthorized(let message): return L10n.t("인증 실패: \(message)", "Auth failed: \(message)")
        case .failed(let message): return message
        }
    }
}

enum KakaoDelivery {
    static func send(formatted: FormattedMessage, accessToken: String) async throws -> DeliveryReceipt {
        let template: [String: Any] = [
            "object_type": "text",
            "text": formatted.text,
            "link": [
                "web_url": formatted.linkURL,
                "mobile_web_url": formatted.linkURL
            ],
            "button_title": L10n.t("노트 열기", "Open note")
        ]

        let jsonData = try JSONSerialization.data(withJSONObject: template)
        guard let jsonString = String(data: jsonData, encoding: .utf8) else {
            throw KakaoSendError.failed("메시지 템플릿 인코딩에 실패했습니다.")
        }

        var components = URLComponents()
        components.queryItems = [URLQueryItem(name: "template_object", value: jsonString)]

        guard let url = URL(string: "https://kapi.kakao.com/v2/api/talk/memo/default/send") else {
            throw KakaoSendError.failed("전송 URL을 만들지 못했습니다.")
        }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
        request.setValue("application/x-www-form-urlencoded; charset=utf-8", forHTTPHeaderField: "Content-Type")
        request.httpBody = components.percentEncodedQuery?.data(using: .utf8)

        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw KakaoSendError.failed("전송 응답을 받지 못했습니다.")
        }
        guard (200..<300).contains(http.statusCode) else {
            let body = try? JSONDecoder().decode(KakaoMessageErrorBody.self, from: data)
            let message = body?.msg
                ?? String(data: data, encoding: .utf8)
                ?? "알 수 없는 오류"
            if http.statusCode == 401 {
                throw KakaoSendError.unauthorized(message)
            }
            if body?.code == -402 {
                throw KakaoSendError.failed(L10n.t(
                    "권한 부족: 카카오 콘솔 [카카오 로그인] > [동의항목]에서 '카카오톡 메시지 전송(talk_message)'을 켠 뒤 설정의 '메시지 전송 권한 다시 받기'를 누르세요.",
                    "Permission missing: enable 'Talk message (talk_message)' under [Kakao Login] > [Consent items], then press 'Re-request message permission' in Settings."
                ))
            }
            throw KakaoSendError.failed(L10n.t("카카오 전송 실패 (\(http.statusCode)): \(message)", "Kakao send failed (\(http.statusCode)): \(message)"))
        }

        // 카카오는 HTTP 200이어도 result_code가 0이 아니면 실패입니다.
        let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        if let resultCode = object?["result_code"] as? Int, resultCode != 0 {
            let message = object?["msg"] as? String ?? "result_code \(resultCode)"
            throw KakaoSendError.failed(L10n.t(
                "카카오 전송 실패 (result_code \(resultCode)): \(message)",
                "Kakao send failed (result_code \(resultCode)): \(message)"
            ))
        }

        var externalID: String?
        if let sent = object?["sent_message_id"] {
            externalID = "\(sent)"
        }
        return DeliveryReceipt(tier: "api", externalID: externalID)
    }
}

private struct KakaoMessageErrorBody: Decodable {
    let msg: String?
    let code: Int?
}
