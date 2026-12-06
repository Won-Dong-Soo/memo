import Foundation
import CryptoKit

enum NoteState: String, Codable {
    case queued
    case sending
    case sent
    case failed
    case manual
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

    var isPending: Bool { state == .queued || state == .failed }

    var idempotencyKey: String {
        let raw = "\(id.uuidString)|\(body)|\(createdAt.timeIntervalSince1970)"
        let digest = SHA256.hash(data: Data(raw.utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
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
