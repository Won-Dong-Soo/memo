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
        if let app = frontApp, !app.isEmpty { headerParts.append("via \(app)") }
        let header = headerParts.joined(separator: " · ")

        let normalized = note.body
            .replacingOccurrences(of: "\r\n", with: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        let budget = textLimit - header.count - 1
        var body = normalized
        var overflow: String?
        var truncated = false

        if budget <= 2 {
            body = ""
            overflow = normalized
            truncated = true
        } else if normalized.count > budget {
            body = String(normalized.prefix(budget - 1)) + "…"
            overflow = normalized
            truncated = true
        }

        let text = body.isEmpty ? header : header + "\n" + body
        let base = linkBase.hasSuffix("/") ? String(linkBase.dropLast()) : linkBase
        return FormattedMessage(
            text: text,
            linkURL: base + "/" + note.id.uuidString,
            overflow: overflow,
            truncated: truncated
        )
    }
}
