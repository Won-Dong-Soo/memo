import Foundation
import CryptoKit

enum NoteState: String, Codable {
    case queued
    case sending
    case sent
    case failed
    case manual
}

struct NoteContext: Codable, Equatable {
    var appName: String?
    var windowTitle: String?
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

    var isPending: Bool { state == .queued || state == .failed }
    var isVaultNote: Bool { isVault == true }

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
