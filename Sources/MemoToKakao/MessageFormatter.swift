import Foundation

struct FormattedMessage {
    let text: String
    let linkURL: String
    let overflow: String?
    let truncated: Bool
}

enum MessageFormatter {
    static let textLimit = 200

    static let timeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "ko_KR")
        formatter.dateFormat = "HH:mm"
        return formatter
    }()

    static func format(note: Note, linkBase: String, frontApp: String?) -> FormattedMessage {
        var headerParts = ["📥 \(timeFormatter.string(from: note.createdAt))"]
        if let tag = note.tags.first { headerParts.append("#\(tag)") }
        if let app = frontApp ?? note.context?.appName, !app.isEmpty {
            headerParts.append("via \(app)")
        }
        let header = headerParts.joined(separator: " · ")

        let source = note.isVaultNote ? "🔒 볼트에 저장됨 (본문 숨김)" : note.body
        let normalized = source
            .replacingOccurrences(of: "\r\n", with: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        let budget = textLimit - header.count - 1
        var body = normalized
        var overflow: String?
        var truncated = false

        if budget <= 2 {
            body = ""
            overflow = note.isVaultNote ? nil : normalized
            truncated = !note.isVaultNote
        } else if normalized.count > budget {
            // 잘린 본문에는 전문 길이를 남겨, 링크로 이어지는 이유를 메시지 안에서 알 수 있게 합니다.
            let tail = L10n.t("… → 전문 \(normalized.count)자", "… → \(normalized.count) chars")
            let keep = max(budget - tail.count, 0)
            body = keep > 0 ? String(normalized.prefix(keep)) + tail : String(tail.prefix(budget))
            overflow = note.isVaultNote ? nil : normalized
            truncated = !note.isVaultNote
        }

        let text = body.isEmpty ? header : header + "\n" + body
        let linkURL: String
        if let override = note.linkOverride, !override.isEmpty {
            linkURL = override
        } else {
            let base = linkBase.hasSuffix("/") ? String(linkBase.dropLast()) : linkBase
            linkURL = base + "/" + note.id.uuidString
        }
        return FormattedMessage(
            text: text,
            linkURL: linkURL,
            overflow: overflow,
            truncated: truncated
        )
    }
}
