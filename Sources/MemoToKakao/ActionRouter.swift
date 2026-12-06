import Foundation

struct RoutedAction: Codable, Identifiable {
    var id = UUID()
    var kind: String
    var text: String
    var createdAt = Date()
}

/// ⑩ 슬래시 커맨드 & 액션 라우터.
///     /link <url>  → 메시지 링크를 해당 URL로 교체
///     /todo <text> → 미리알림 초안으로 로컬 기록
///     /cal <text>  → 캘린더 초안으로 로컬 기록
/// 커맨드는 본문에서 제거되어 카톡에는 나머지 텍스트만 전송됩니다.
enum ActionRouter {
    struct Result {
        var body: String
        var linkOverride: String?
        var actions: [RoutedAction]
    }

    static func route(_ text: String) -> Result {
        var bodyLines: [String] = []
        var linkOverride: String?
        var actions: [RoutedAction] = []

        for line in text.components(separatedBy: .newlines) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            let lower = trimmed.lowercased()

            if lower.hasPrefix("/link ") {
                let value = String(trimmed.dropFirst("/link ".count)).trimmingCharacters(in: .whitespaces)
                if let url = URL(string: value),
                   let scheme = url.scheme?.lowercased(),
                   scheme == "http" || scheme == "https" {
                    linkOverride = value
                    continue
                }
            } else if lower.hasPrefix("/todo ") {
                let value = String(trimmed.dropFirst("/todo ".count)).trimmingCharacters(in: .whitespaces)
                if !value.isEmpty {
                    actions.append(RoutedAction(kind: "todo", text: value))
                    continue
                }
            } else if lower.hasPrefix("/cal ") {
                let value = String(trimmed.dropFirst("/cal ".count)).trimmingCharacters(in: .whitespaces)
                if !value.isEmpty {
                    actions.append(RoutedAction(kind: "calendar", text: value))
                    continue
                }
            }

            bodyLines.append(line)
        }

        let body = bodyLines
            .joined(separator: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return Result(body: body, linkOverride: linkOverride, actions: actions)
    }
}

enum ActionLog {
    static var fileURL: URL {
        FileManager.default
            .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("MemoToKakao/actions.json")
    }

    static func append(_ action: RoutedAction) {
        var all = read()
        all.insert(action, at: 0)
        if all.count > 500 { all = Array(all.prefix(500)) }
        guard let data = try? JSONEncoder().encode(all) else { return }
        try? FileManager.default.createDirectory(
            at: fileURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try? data.write(to: fileURL, options: .atomic)
    }

    static func read() -> [RoutedAction] {
        guard let data = try? Data(contentsOf: fileURL),
              let decoded = try? JSONDecoder().decode([RoutedAction].self, from: data) else {
            return []
        }
        return decoded
    }
}
