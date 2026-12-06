import Foundation
import CryptoKit

enum NoteState: String, Codable {
    case queued
    case sending
    case sent
    /// 서버가 처리했을 수도 있는 전송(응답 유실·타임아웃). 중복을 막기 위해 자동 재전송하지 않습니다.
    case uncertain
    case failed
    case manual
}

struct NoteContext: Codable, Equatable {
    var appName: String?
    var windowTitle: String?
    /// 옵트인 컨텍스트: 전면 창이 노출하는 문서 URL(브라우저 주소 등). 로컬에만 저장합니다.
    var url: String?
    /// 옵트인 컨텍스트: 편집기 등이 노출하는 파일 경로. 로컬에만 저장합니다.
    var filePath: String?
}

enum DeviceIdentity {
    static let id: String = {
        let key = "deviceId"
        if let existing = UserDefaults.standard.string(forKey: key), !existing.isEmpty {
            return existing
        }
        let value = UUID().uuidString
        UserDefaults.standard.set(value, forKey: key)
        return value
    }()
}

struct Note: Codable, Identifiable, Equatable {
    var id: UUID = UUID()
    var body: String
    var tags: [String] = []
    var createdAt: Date = Date()
    var sourceApp: String?
    var state: NoteState = .queued
    var attempts: Int = 0
    var lastError: String?
    var externalID: String?
    var deliveredTier: String?
    var nextAttemptAt: Date?

    // ⑨ 컨텍스트 스니퍼 (옵트인)
    var context: NoteContext?
    // ⑩ 슬래시 커맨드 라우팅
    var linkOverride: String?
    var routedAction: String?
    // ⑪ 프라이버시 볼트 라우팅
    var isVault: Bool?
    // ⑫ 위클리 에코가 만든 메시지 (집계에서 제외)
    var isWeekly: Bool?
    // 체이닝 스레드: 이 메모를 이어 쓴 직전 메모
    var threadID: UUID?

    var isPending: Bool { state == .queued || state == .failed }
    var isVaultNote: Bool { isVault == true }
    /// 사용자가 확인해야 할 상태(자동 재시도로 해결되지 않음)
    var needsAttention: Bool { state == .failed || state == .manual || state == .uncertain }

    var idempotencyKey: String {
        let raw = "\(DeviceIdentity.id)|\(body)|\(createdAt.timeIntervalSince1970)"
        let digest = SHA256.hash(data: Data(raw.utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }
}

enum VaultTag {
    static let names: Set<String> = ["private", "vault"]

    static func isVault(body: String) -> Bool {
        TagParser.tags(in: body).contains { names.contains($0.lowercased()) }
    }
}

enum TagParser {
    static func tags(in text: String) -> [String] {
        let separators = CharacterSet.whitespacesAndNewlines
            .union(CharacterSet(charactersIn: ",.;:!?()[]{}\"'"))
        var result: [String] = []
        for token in text.components(separatedBy: separators) {
            guard token.hasPrefix("#"), token.count > 1 else { continue }
            let cleaned = token.dropFirst()
            guard !cleaned.isEmpty, !result.contains(String(cleaned)) else { continue }
            result.append(String(cleaned))
        }
        return result
    }
}
